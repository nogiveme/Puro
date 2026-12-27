"""R2 publisher tests. No real credentials or network access."""
from io import BytesIO
import json
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import patch

from botocore.exceptions import ClientError
import deploy
import publish


class TargetTest(unittest.TestCase):
    @patch("deploy.time.sleep")
    @patch("deploy.urllib.request.urlopen")
    def test_public_retry(self, fetch, sleep):
        url = "https://cards.example.com/manifest.json"
        response = BytesIO(b"release")
        response.geturl = lambda: url
        fetch.side_effect = [TimeoutError(), response]
        deploy.verify_public(url, b"release")
        sleep.assert_called_once_with(1)
        fetch.side_effect = deploy.urllib.error.HTTPError(url, 403, "Forbidden", {}, None)
        with self.assertRaisesRegex(ValueError, "R2 updated.*403"):
            deploy.verify_public(url, b"release")
        self.assertEqual(fetch.call_count, 3)

    def test_credentials_and_endpoint(self):
        with tempfile.TemporaryDirectory() as directory:
            file = Path(directory) / "r2.env"
            valid = "R2_BUCKET=puro-card-art\nR2_PUBLIC_URL=https://cards.example.com\n" + (
                "R2_ACCESS_KEY_ID='id'\nR2_SECRET_ACCESS_KEY='test'\nR2_ENDPOINT=https://" +
                "a" * 32 + ".r2.cloudflarestorage.com/")
            file.write_text(valid)
            file.chmod(0o600)
            self.assertEqual(deploy.settings(file)["R2_ACCESS_KEY_ID"], "id")
            for text in [valid + "bad", valid.replace(".com/"," .com/"), valid.replace("puro-card-art","wrong"),
                         valid.replace(".com/",".com.other/"), valid + "\nR2_ACCOUNT_ID=wrong"]:
                file.write_text(text)
                with self.assertRaises(ValueError):
                    deploy.settings(file)
            file.write_text(valid)
            file.chmod(0o644)
            with self.assertRaises(ValueError):
                deploy.settings(file)

    def test_revocation_covers_reencoded_versions(self):
        aid, old, current = "id-1", "a" * 64, "b" * 64
        first = {"issuedAt": 10, "expiresAt": int(time.time()) + 200,
                 "revokedArtworkIDs": [], "revokedHashes": []}
        state = {}
        for i, digest in enumerate([old, current], 1):
            image = {f"images/{digest}.jpg": digest}
            state, removed = deploy.state_for_release(
                state, dict(first, issuedAt=10+i), image, {aid: [digest]}, str(i), "key")
            self.assertFalse(removed)
        update = dict(first, issuedAt=13, revokedArtworkIDs=[aid], revokedHashes=[current])
        with self.assertRaisesRegex(ValueError, "related artwork"):
            deploy.state_for_release(state, dict(update, revokedArtworkIDs=[]), {}, {}, "3", "key")
        state, removed = deploy.state_for_release(state, update, {}, {}, "3", "key")
        self.assertCountEqual(removed, [f"images/{digest}.jpg" for digest in [old, current]])
        with self.assertRaisesRegex(ValueError, "withdrawal"):
            deploy.state_for_release(state, dict(update, issuedAt=14),
                                     {f"images/{old}.jpg": old}, {"other": [old]}, "4", "key")

    def test_expired_references_and_signing_key(self):
        now = int(time.time())
        first = {"issuedAt": now - 2, "expiresAt": now + 10,
                 "revokedArtworkIDs": [], "revokedHashes": []}
        image = {"images/" + "a" * 64 + ".jpg": "a" * 64}
        state, _ = deploy.state_for_release({}, first, image, {}, "one", "key")
        current = dict(first, issuedAt=now, expiresAt=now + 20)
        with self.assertRaisesRegex(ValueError, "signing key"):
            deploy.state_for_release(state, current, {}, {}, "two", "other")
        with patch.object(deploy.time, "time", return_value=now):
            state, remove = deploy.state_for_release(state, current, {}, {}, "two", "key")
            self.assertFalse(remove)
        with patch.object(deploy.time, "time", return_value=now + 11):
            _, remove = deploy.state_for_release(state, current, {}, {}, "two", "key")
            self.assertEqual(remove, list(image))


class Store:
    def __init__(self):
        self.files = {}
        self.writes = []
        self.corrupt = False
        self.conflict = False

    def get_paginator(self, name):
        assert name == "list_objects_v2"
        return self

    def paginate(self, Bucket, Prefix):
        yield {}
        for key, body in self.files.items():
            if key.startswith(Prefix):
                yield {"Contents": [{"Key": key, "ETag": publish.sha(body)}]}

    def get_object(self, Bucket, Key):
        if Key not in self.files:
            raise ClientError({"Error":{"Code":"NoSuchKey"}}, "GetObject")
        body = self.files[Key]
        return {"Body": BytesIO(body), "ETag": publish.sha(body), "ContentLength": len(body)}

    def put_object(self, Bucket, Key, Body, ContentType, CacheControl, IfMatch=None, IfNoneMatch=None):
        if Key in self.files:
            assert IfMatch == publish.sha(self.files[Key])
        else:
            assert IfNoneMatch == "*"
        if Key.endswith("manifest.json"):
            assert "no-cache" in CacheControl
            if self.conflict:
                raise ClientError({"Error":{"Code":"PreconditionFailed"}}, "PutObject")
        else:
            assert "max-age=3600" in CacheControl
        self.files[Key] = b"broken" if self.corrupt else Body
        self.writes.append(Key)

    def delete_object(self, Bucket, Key):
        self.files.pop(Key, None)


class OfflineDeployTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name).resolve()
        self.store = Store()
        self.live = deploy.PREFIX + deploy.MANIFEST
        self.private = self.base / "test.pem"
        self.public = self.base / "test.pub"
        self.source = self.base / "source"
        self.clock = int(time.time()) - 120
        publish.keygen(self.private, self.public)
        publish.demo_source(self.source)
    def release(self, name, revoke=None):
        self.clock += 1
        output = self.base / name
        with patch.object(publish.time, "time", return_value=self.clock):
            publish.export(self.source, output, self.private, revoked=revoke)
        return output

    def send(self, source):
        release = publish.verify(source, publish.public_key(self.public))
        site = source / deploy.SITE
        deploy.activate(self.store, "test", site, self.base, release,
                        (site / deploy.MANIFEST).read_bytes(), "test-key")

    def test_dry_run_and_bad_signatures_stay_local(self):
        root = self.release("one")
        with patch.object(deploy, "client") as connect:
            deploy.deploy(root, self.public, None, self.base, True)
            manifest = root / deploy.SITE / deploy.MANIFEST
            data = json.loads(manifest.read_bytes())
            data["signature"] = "AA=="
            manifest.write_text(json.dumps(data))
            with self.assertRaises(deploy.InvalidSignature):
                deploy.deploy(root, self.public, None, self.base, False)
            connect.assert_not_called()

    def test_refresh_withdrawal_and_rollback_guards(self):
        first = self.release("first")
        self.send(first)
        self.assertEqual(self.store.writes[-1], self.live)
        self.assertEqual(len(self.store.writes), 8)
        second = self.release("second")
        self.send(second)
        self.send(second)
        self.assertEqual(len(self.store.writes), 9)
        self.store.files["other"] = b"keep"
        catalog = next((second / deploy.SITE).glob("files/*/catalog.json"))
        row = json.loads(catalog.read_bytes())[0]
        revoked = self.base / "withdraw.json"
        revoked.write_text(json.dumps(dict(revokedArtworkIDs=[row["artworkID"]], revokedHashes=[])))
        self.send(self.release("third", revoked))
        for size in ("display", "thumb"):
            self.assertNotIn(deploy.PREFIX + "images/" + row[size]["sha256"] + ".jpg", self.store.files)
        self.assertEqual(self.store.files["other"], b"keep")
        with self.assertRaisesRegex(ValueError, "Stale"):
            self.send(first)
        with self.assertRaisesRegex(ValueError, "Missing prior"):
            self.send(self.release("undo"))

    def test_failed_readback_and_conflict_preserve_manifest(self):
        self.store.corrupt = True
        with self.assertRaisesRegex(ValueError, "checksum"):
            self.send(self.release("broken"))
        self.assertNotIn(self.live, self.store.files)
        self.store = Store()
        self.send(self.release("first"))
        original = self.store.files[self.live]
        self.store.conflict = True
        second = self.release("second")
        with self.assertRaises(ClientError):
            self.send(second)
        self.assertEqual(original, self.store.files[self.live])
        self.store.conflict = False
        self.send(second)

    @patch("deploy.time.sleep")
    def test_short_read_retries_without_overwriting_uploaded_object(self, sleep):
        root = self.release("retry")
        get = self.store.get_object
        reads = []

        def interrupted(**args):
            result = get(**args)
            if args["Key"].endswith("vectors.f16"):
                reads.append(args["Key"])
                if len(reads) == 1:
                    result["Body"] = BytesIO(b"short")
            return result

        with patch.object(self.store, "get_object", interrupted):
            self.send(root)
        self.assertEqual(len(reads), 2)
        sleep.assert_called_once_with(1)
        self.assertEqual(self.store.writes.count(reads[0]), 1)
        self.assertEqual(self.store.writes[-1], self.live)

    def test_unknown_live_release_blocked_and_interrupted_commit_recoverable(self):
        root = self.release("one")
        self.send(root)
        ledger = self.base / "state.json"
        ledger.rename(self.base / "pending.json")
        self.send(root)
        self.assertTrue(ledger.exists())
        self.store.files[self.live] = b"changed elsewhere"
        with self.assertRaisesRegex(ValueError, "differ"):
            self.send(root)
