"""Stage an explicitly approved, digest-pinned bundle for Xcode Cloud (stdlib only)."""
import hashlib
import json
import os
from pathlib import Path
import struct
import tempfile
import urllib.request


def stage(source, expected, destination):
    if len(expected) != 64 or any(c not in "0123456789abcdef" for c in expected):
        raise ValueError("Invalid PURO_CARD_PACK_SHA256")
    with tempfile.TemporaryDirectory(dir=destination.parent) as folder:
        staged = Path(folder) / "archive"
        digest = hashlib.sha256()
        with staged.open("wb") as out:
            while chunk := source.read(1024 * 1024):
                out.write(chunk)
                digest.update(chunk)
                if out.tell() > 1024 ** 3:
                    raise ValueError("Card pack too large")
        if digest.hexdigest() != expected:
            raise ValueError("Unexpected card pack digest")
        with staged.open("rb") as f:
            if f.read(8) != b"PUROART1":
                raise ValueError("Not a card pack")
            n, = struct.unpack("<I", f.read(4))
            if not 0 < n <= 65536:
                raise ValueError("Invalid header")
            manifest = json.loads(f.read(n))
            if (manifest["visibility"] != "approved" or manifest["format"] != 1
                    or manifest["model"] != "dinov2-s14-224-ae1e99fcefd5-v1"
                    or manifest["preprocess"] != "rgb-bilinear-center-127-cw-v1"
                    or manifest["dimension"] != 384 or not 0 < manifest["count"] <= 30_000):
                raise ValueError("Incompatible or private card pack")
            if [part["name"] for part in manifest["files"]] != ["catalog.json", "vectors.f16", "regions.u8", "art.dat"]:
                raise ValueError("Invalid card pack section names")
            for part in manifest["files"]:
                remaining = part["length"]
                if not 0 < remaining <= 1024 ** 3:
                    raise ValueError("Invalid card pack section length")
                sha = hashlib.sha256()
                while remaining:
                    data = f.read(min(remaining, 1024 * 1024))
                    if not data:
                        raise ValueError("Card pack incomplete")
                    sha.update(data)
                    remaining -= len(data)
                if sha.hexdigest() != part["sha256"]:
                    raise ValueError("Invalid card pack section digest")
            if f.read(1):
                raise ValueError("Unexpected trailing bytes")
        staged.replace(destination)


if __name__ == "__main__":
    url = os.environ.get("PURO_CARD_PACK_URL")
    checksum = os.environ.get("PURO_CARD_PACK_SHA256")
    if url or checksum:
        if not url or not url.startswith("https://") or not checksum:
            raise SystemExit("Both a secure URL and a pinned pack digest are required")
        try:
            with urllib.request.urlopen(url, timeout=90) as stream:
                if not stream.url.startswith("https://"):
                    raise ValueError("Invalid redirect")
                stage(stream, checksum, Path(__file__).resolve().parents[2] / "Puro" / "ApprovedCatalog.purocards")
        except Exception:
            raise SystemExit("Could not fetch or verify the approved card pack") from None
    else:
        print("Offline card library may be imported from Files.")
