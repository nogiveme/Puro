"""Exercise iOS card service configuration in a temporary checkout only."""

import base64
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

import configure


ORIGIN = "https://cards.example.com"
KEY = base64.b64encode(bytes(range(32))).decode()


class ConfigTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.config = self.root / "Puro" / "CardArtService.json"
        self.config.parent.mkdir()
        self.empty = b'{"origin":"","publicKey":""}\n'
        self.config.write_bytes(self.empty)

    def test_origin(self):
        self.assertEqual(configure.check_origin(ORIGIN + "/"), ORIGIN)
        self.assertEqual(configure.check_origin(ORIGIN + ":8443"), ORIGIN + ":8443")
        for invalid in ("http://cards.example.com", "https://", "https://user@cards.example.com",
                        "https://user:password@cards.example.com", "https://bad..label",
                        "https://[::1]suffix", "https://-cards.com", "https://cards.example.com\n",
                        ORIGIN + "/v1", ORIGIN + "?", ORIGIN + "#", ORIGIN + ":65536"):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                configure.check_origin(invalid)

    def test_fail_closed(self):
        for values in ({"PURO_CARD_PUBLIC_KEY": KEY}, {"PURO_CARD_ORIGIN": ORIGIN},
                       {"PURO_CARD_ORIGIN": "", "PURO_CARD_PUBLIC_KEY": ""}):
            with self.assertRaises(ValueError):
                configure.from_environment(values, self.config)
        for bad in ("", KEY[:-4], KEY + "\n-----BEGIN PRIVATE KEY-----", KEY + KEY, "not base64"):
            with self.assertRaises(ValueError):
                configure.configure(ORIGIN, bad, self.config)
        self.assertEqual(self.config.read_bytes(), self.empty)
        self.config.write_text(json.dumps({"origin": ORIGIN, "publicKey": KEY, "privateKey": "secret"}))
        with self.assertRaises(ValueError):
            configure.from_environment({}, self.config)

    def test_cli_and_cloud_hook(self):
        script = self.root / "ci_scripts" / "configure.py"
        script.parent.mkdir(parents=True)
        shutil.copyfile(configure.__file__, script)
        checker = Path(__file__).resolve().parents[1] / "Scripts" / "check-typography.py"
        (self.root / "Scripts").mkdir()
        shutil.copy(checker, self.root / "Scripts")
        keyfile = self.root / "key.pub"
        keyfile.write_text(KEY + "\n")
        subprocess.run([sys.executable, script, "--origin", ORIGIN, "--public-key", keyfile], check=True)
        self.assertEqual(json.loads(self.config.read_bytes()), {"origin": ORIGIN, "publicKey": KEY})
        previous = self.config.read_bytes()
        hook = Path(__file__).resolve().parent / "ci_post_clone.sh"
        env = {"CI_PRIMARY_REPOSITORY_PATH": str(self.root)}
        subprocess.run(["sh", hook], env=env, capture_output=True, check=True)
        self.assertEqual(self.config.read_bytes(), previous)
        self.config.write_bytes(self.empty)
        subprocess.run(["sh", hook], env=env, capture_output=True, check=True)
        self.assertEqual(self.config.read_bytes(), self.empty)
        env.update(PURO_CARD_ORIGIN=ORIGIN, PURO_CARD_PUBLIC_KEY=KEY)
        subprocess.run(["sh", hook], env=env, capture_output=True, check=True)
        self.assertEqual(self.config.read_bytes(), previous)
        (self.config.parent / "vectors.f16").touch()
        result = subprocess.run(["sh", hook], env=env, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"vectors.f16", result.stderr)

    def test_private_files_are_blocked(self):
        folder = self.config.parent / "Data"
        folder.mkdir()
        for filename in ("signing.pem", "cards.sqlite3", "identity.json", "image.npz", "features.u8",
                         "r2.env", "AuthKey.p8", "approved.json", "revocations.json", "cert.p12"):
            file = folder / filename
            file.touch()
            with self.subTest(name=filename), self.assertRaises(ValueError):
                configure.from_environment({}, self.config)
            file.unlink()


if __name__ == "__main__":
    unittest.main()
