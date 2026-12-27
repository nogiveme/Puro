"""Run offline with python -m unittest discover -s Scripts/card_art."""
import hashlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image

import evaluate
import features
import index
import publish
from encoder import prepare, regions


class FakeDatabase:
    def execute(self, sql):
        if "FROM gallery" in sql:
            return self
        if "role='back'" in sql:
            return [[sha("back")]]
        return []

    def fetchone(self):
        return [sha("gallery")]


def sha(name):
    return hashlib.sha256(name.encode()).hexdigest()


def product(name, image, issuer="中国银行"):
    return dict(name=name, issuer_key=issuer, issuer=issuer, type="Debit", region="CN",
                sha256=sha(image) if image else None, organization="UnionPay", tier="Classic")


class IndexTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.rows = [product("A", "shared"), product("B", "shared", "乙行"),
                     product("C", "copy"), product("D", "back"), product("E", None),
                     product("F", "animated"), product("G", "front")]
        for i, image in enumerate(["shared", "copy", "back", "animated", "front"]):
            path = features.cache_path(self.folder, sha(image))
            path.parent.mkdir(parents=True, exist_ok=True)
            vector = np.zeros(384, dtype="<f2")
            vector[i] = 1
            jpeg = io.BytesIO()
            Image.new("RGB", (540, 340), (24, 25, 26)).save(jpeg, "JPEG")
            np.savez(path, digest=sha("shared" if image == "copy" else image), animated=image == "animated",
                     size=(540, 340), regions=np.zeros(160, dtype=np.uint8),
                     feature=vector, jpeg=np.frombuffer(jpeg.getvalue(), dtype=np.uint8))
        self.patch = patch.object(index, "catalog_rows", side_effect=lambda _: self.rows)
        self.patch.start()
        self.addCleanup(self.patch.stop)

    def test_stability_reorder_and_ambiguity(self):
        registry = {}
        groups, report = index.inspect_catalog(FakeDatabase(), registry, self.folder)
        self.assertEqual(report["unique"], 2)
        self.assertEqual(report["references"], 4)
        self.assertEqual(set(i["issue"] for i in report["issues"]),
                         {"shared-front", "animated", "missing-front", "also-back"})
        original = json.dumps(registry, sort_keys=True)
        self.rows.reverse()
        again, _ = index.inspect_catalog(FakeDatabase(), registry, self.folder)
        self.assertEqual(original, json.dumps(registry, sort_keys=True))
        self.assertEqual([g["artworkID"] for g in groups], [g["artworkID"] for g in again])
        single, _ = index.inspect_catalog(FakeDatabase(), registry, self.folder, "seven", {sha("shared")})
        self.assertEqual(len(single[0]["choices"]), 1)
        self.assertTrue(single[0]["review"])
        self.rows[0]["sha256"] = sha("shared")
        _, changed = index.inspect_catalog(FakeDatabase(), registry, self.folder)
        self.assertIn("edition-changed", [i["issue"] for i in changed["issues"]])

    def test_rebuild_and_publish_approved_source(self):
        def build(approval):
            return index.build(FakeDatabase(), self.folder, "all", index.DEFAULT_THRESHOLDS,
                               approval, self.folder)

        old = self.folder / "index" / "all-local-previous"
        old.mkdir(parents=True)
        pointer = old.parent / "all-local.json"
        pointer.write_text(json.dumps(dict(directory=old.name)))
        local = build(None)
        self.assertTrue(old.exists())
        self.assertNotEqual(local, old)
        self.assertTrue(local.name.startswith("all-local-v2-"))
        self.assertEqual(json.loads(pointer.read_bytes()), dict(directory=local.name))
        self.assertEqual(local, build(None))
        self.assertEqual(index.verify_index(local)["count"], 2)
        self.assertEqual({p.name for p in local.iterdir()},
                         {"manifest.json", "catalog.json", "vectors.f16", "regions.u8",
                          "images", "review.json", "neighbors.json"})
        approved = build({sha("front")})
        self.assertEqual(index.verify_index(approved)["count"], 1)
        pem, pub = self.folder / "test.pem", self.folder / "test.pub"
        public = self.folder / "public"
        publish.keygen(pem, pub)
        with self.assertRaises(ValueError):
            publish.export(local, public, pem)
        doc = publish.export(approved, public, pem)
        self.assertEqual(publish.verify(public, publish.public_key(pub)), doc)
        self.assertEqual(doc["count"], 1)
        artifact = next((approved / "images").glob("*.jpg"))
        artifact.write_bytes(b"broken")
        with self.assertRaises(ValueError):
            index.verify_index(approved)
        with self.assertRaises(ValueError):
            build({sha("front")})

    def test_offline_evaluation_uses_aligned_index_and_individual_images(self):
        local = index.build(FakeDatabase(), self.folder, "all", index.DEFAULT_THRESHOLDS, cache=self.folder)
        library = evaluate.Library(local)
        samples = list(evaluate.trials(local, library.groups, 2, None))
        self.assertEqual({aid for aid, _ in samples}, set(library.keys))
        for aid, image in samples:
            self.assertGreater(image.width, 0)
            i = library.keys[aid]
            matches, _ = library.predict(library.features[[i]], library.regions[[i]])
            self.assertEqual(matches, [i])

    def test_portrait_and_reverse(self):
        rgba = np.arange(28 * 45 * 4, dtype=np.uint8).reshape((45, 28, 4))
        pixels = prepare(Image.fromarray(rgba[::-1, ::-1, :3]))
        self.assertEqual(hashlib.sha256(pixels).hexdigest(),
                         "593528f38b8a073fdfa1876afaadf2d3893a0329e90b9ab7edb45588da281c83")
        self.assertEqual(hashlib.sha256(regions(pixels)).hexdigest(),
                         "4b80ecef64caacf259028f060c0ce06975a6dced022de491f0320d258226246c")


if __name__ == "__main__":
    unittest.main()
