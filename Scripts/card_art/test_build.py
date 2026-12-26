"""Offline checks for the gallery importer."""

import base64
import csv
import json
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import build
import fetch


class GalleryTest(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        self.db.execute("PRAGMA foreign_keys = ON")
        self.gallery = {
            "issuers": [{"key": "Bank", "name": "银行", "region": "CN",
                         "imageFolder": "issuers/CN/A Bank/"}],
            "cards": [
                {"issuer": 0, "name": "</script>", "type": "Debit", "bin": "012345",
                 "image": "a#1.png", "backImageUrl": "../back.png",
                 "altImageUrl": ["a 2.png", "a 3.png"]},
                {"issuer": 0, "name": "B", "type": "Transit", "image": "a#1.png",
                 "altImageUrl": "a 2.png"},
            ],
        }

    def load(self):
        return build.import_gallery(self.db, json.dumps(self.gallery).encode())

    def test_sync_and_resume(self):
        refs = self.load()
        self.assertEqual(len(refs), 6)
        self.assertTrue(refs[0][-1].endswith("/A%20Bank/a%231.png"))
        self.assertTrue(refs[1][-1].endswith("/CN/back.png"))
        gif = base64.b64decode("R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==")

        def download(url):
            if url.endswith("back.png"):
                raise ValueError("HTTP 404")
            return gif, fetch.inspect_image(gif)

        with patch.object(fetch.Downloader, "fetch", side_effect=download) as mock:
            fetch.synchronize(self.db, refs)
            self.assertEqual(mock.call_count, 4)
            self.assertEqual(self.db.execute("SELECT count(*) FROM images").fetchone(), (1,))
            self.assertEqual(self.db.execute("SELECT bin FROM cn_bank_cards").fetchall(), [("012345",)])
            with tempfile.TemporaryDirectory() as tmp:
                build.export_gallery(self.db, Path(tmp))
                with (Path(tmp) / "missing.csv").open(encoding="utf-8-sig") as file:
                    self.assertEqual(list(csv.reader(file))[1][3:5], ["back", "HTTP 404"])
                html = (Path(tmp) / "index.html").read_text(encoding="utf-8")
                self.assertIn(r"\u003c/script>", html)
            mock.reset_mock()
            mock.side_effect = None
            mock.return_value = gif, fetch.inspect_image(gif)
            fetch.synchronize(self.db, self.load())
            mock.assert_called_once_with(refs[1][-1])
            self.assertEqual(self.db.execute("SELECT count(sha256) FROM card_art").fetchone(), (6,))
        build.verify(self.db)

    def test_invalid_update_leaves_snapshot_intact(self):
        self.load()
        self.gallery["cards"][0]["image"] = "../../../outside.png"
        with self.assertRaises(ValueError):
            self.load()
        self.assertEqual(self.db.execute("SELECT count(*) FROM cards").fetchone(), (2,))
        with self.assertRaises(OSError):
            fetch.inspect_image(b"<html>not an image</html>")


if __name__ == "__main__":
    unittest.main()
