"""Offline publisher tests. All keys, fixtures and releases are temporary."""

import base64
import json
from pathlib import Path
import plistlib
import struct
import tempfile
import unittest
from unittest.mock import patch

from cryptography.exceptions import InvalidSignature
from bundle import bundle
import publish


class PublishTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)
        self.pem = self.folder / "test.pem"
        self.pub = self.folder / "test.pub"
        publish.keygen(self.pem, self.pub)
        self.key = publish.public_key(self.pub)
        self.source = self.folder / "approved"
        publish.demo_source(self.source)
        self.root = self.folder / "public"
        self.base = self.root / publish.BASE

    def build(self, **kwargs):
        return publish.export(self.source, self.root, self.pem, **kwargs)

    def rows(self):
        return json.loads(next(self.base.glob("files/*/catalog.json")).read_bytes())

    def test_app_index_only_contains_verified_public_parts(self):
        doc = self.build()
        config = self.folder / "CardArtService.json"
        config.write_text(json.dumps({"publicKey": self.pub.read_text().strip()}))
        output = bundle(self.root, config)
        saved = output.read_bytes()
        data = plistlib.loads(saved)
        self.assertEqual(set(data), {"manifest", "catalog", "vectors", "regions"})
        self.assertEqual(data["manifest"], (self.base / "manifest.json").read_bytes())
        self.assertEqual(json.loads(data["catalog"]), self.rows())
        for part in ("vectors", "regions"):
            self.assertEqual(publish.sha(data[part]), doc["recognition"][part]["sha256"])
        config.write_text(json.dumps({"publicKey": base64.b64encode(bytes(32)).decode()}))
        with self.assertRaises(InvalidSignature):
            bundle(self.root, config)
        self.assertEqual(output.read_bytes(), saved)

    def test_keygen_does_not_replace_keys(self):
        old = self.pem.read_bytes()
        self.assertEqual(self.pem.stat().st_mode & 0o777, 0o600)
        self.assertEqual(len(base64.b64decode(self.pub.read_bytes())), 32)
        with self.assertRaises(ValueError):
            publish.keygen(self.pem, self.pub)
        self.assertEqual(old, self.pem.read_bytes())

    def test_build_requires_explicit_consent(self):
        with patch("sys.argv", ["publish.py", "build", "--source", str(self.source),
                                "--private-key", str(self.pem), "--output", str(self.root)]), \
                patch("sys.stderr"), self.assertRaises(SystemExit) as exit_code:
            publish.main()
        self.assertEqual(exit_code.exception.code, 2)
        self.assertFalse(self.root.exists())

    def test_release_shape_and_signature(self):
        doc = self.build()
        self.assertEqual(doc, publish.verify(self.root, self.key))
        self.assertFalse(doc["recognition"]["allowAutomatic"])
        self.assertEqual(doc["count"], 2)
        self.assertEqual(doc["expiresAt"]-doc["issuedAt"], 7*86400)
        self.assertEqual(len(list((self.base / "images").iterdir())), 4)
        rows = self.rows()
        self.assertTrue(rows[0]["review"])
        self.assertEqual(rows[0]["thumb"]["width"], 320)
        self.assertEqual(rows[1]["display"]["height"], 640)
        self.assertEqual(set(rows[0]), {"artworkID", "review", "choices", "thumb", "display"})
        with self.assertRaises(ValueError):
            self.build()
        with patch("publish.time.time", return_value=doc["expiresAt"]), self.assertRaises(ValueError):
            publish.verify(self.root, self.key)
        manifest = self.base / "manifest.json"
        envelope = json.loads(manifest.read_bytes())
        doc["recognition"]["allowAutomatic"] = True
        envelope["payload"] = base64.b64encode(publish.canonical(doc)).decode()
        manifest.write_bytes(publish.canonical(envelope))
        with self.assertRaises(InvalidSignature):
            publish.verify(self.root, self.key)

    def test_rejects_private_or_corrupt_source_before_switch(self):
        manifest = self.source / "manifest.json"
        raw = manifest.read_bytes()
        for bad in [raw.replace(b'"approved"', b'"local"'), raw.replace(b'"format":2', b'"format":1'),
                    raw.replace(b'"dimension":384', b'"dimension":32')]:
            manifest.write_bytes(bad)
            with self.assertRaises(ValueError):
                self.build()
            self.assertFalse(self.root.exists())
        manifest.write_bytes(raw)
        for path in [self.source / "catalog.json", self.source / "vectors.f16",
                     self.source / "regions.u8", next((self.source / "images").glob("*.jpg"))]:
            content = path.read_bytes()
            for bad in (content[:-1], content + b"x", content[:-1] + b"x"):
                path.write_bytes(bad)
                with self.subTest(name=path.name), self.assertRaises(ValueError):
                    self.build()
                self.assertFalse(self.root.exists())
            hidden = self.folder / path.name
            path.rename(hidden)
            hidden.write_bytes(content)
            path.symlink_to(hidden)
            with self.assertRaises(ValueError):
                self.build()
            path.unlink()
            hidden.rename(path)

    def test_rejects_invalid_product_metadata_even_with_matching_checksum(self):
        manifest = self.source / "manifest.json"
        info = json.loads(manifest.read_bytes())
        catalog = self.source / "catalog.json"
        rows = json.loads(catalog.read_bytes())
        rows[1]["choices"][0]["productID"] = rows[0]["choices"][0]["productID"]
        data = publish.canonical(rows)
        info["files"][0].update(bytes=len(data), sha256=publish.sha(data))
        catalog.write_bytes(data)
        manifest.write_bytes(publish.canonical(info))
        with self.assertRaisesRegex(ValueError, "product mapping"):
            self.build()
        self.assertFalse(self.root.exists())

    def test_rejects_unexpected_files_symlinks_and_mutated_resource(self):
        self.build()
        extra = self.root / "secret.pem"
        extra.symlink_to(self.pem)
        with self.assertRaises(ValueError):
            publish.verify(self.root, self.key)
        extra.unlink()
        extra.write_bytes(b"not approved")
        with self.assertRaises(ValueError):
            publish.verify(self.root, self.key)
        extra.unlink()
        path = next((self.base / "images").glob("*.jpg"))
        path.write_bytes(b"x" * path.stat().st_size)
        with self.assertRaises(ValueError):
            publish.verify(self.root, self.key)

    def test_revocation_preserves_alignment_and_disables_automatic_suggestions(self):
        self.build(allow_automatic=True)
        first, second = self.rows()
        for variant in ("artworkID", "display", "thumb"):
            self.root = self.folder / variant
            self.base = self.root / publish.BASE
            revocations = self.folder / "revoked.json"
            revocations.write_bytes(publish.canonical(dict(
                revokedArtworkIDs=[first["artworkID"]] if variant == "artworkID" else [],
                revokedHashes=[] if variant == "artworkID" else [first[variant]["sha256"]])))
            result = self.build(revoked=revocations, allow_automatic=True)
            self.assertEqual(result["revokedArtworkIDs"], [first["artworkID"]])
            self.assertEqual(set(result["revokedHashes"]), {first[k]["sha256"] for k in ("display", "thumb")})
            self.assertEqual(self.rows(), [second])
            self.assertFalse(result["recognition"]["allowAutomatic"])
            next_revocations = self.folder / (variant + ".json")
            publish.save_revocations(result, self.root, next_revocations)
            self.assertEqual(publish.revocations(result),
                             publish.revocations(json.loads(next_revocations.read_bytes())))
            vector = next(self.base.glob("files/*/vectors.f16")).read_bytes()
            self.assertEqual(len(vector), 768)
            self.assertEqual(struct.unpack_from("<ee", vector), (0, 1))
            self.assertEqual(len(list((self.base / "images").iterdir())), 2)


if __name__ == "__main__":
    unittest.main()
