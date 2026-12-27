"""Package only a verified public release's catalog and features for the iOS app."""
import argparse
import base64
import json
from pathlib import Path
import plistlib
import tempfile

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

from catalog import read_file
from configure import CONFIG
from publish import BASE, verify


def bundle(root, config=CONFIG):
    key = base64.b64decode(json.loads(config.read_bytes())["publicKey"], validate=True)
    release = verify(root, Ed25519PublicKey.from_public_bytes(key))
    source = root / BASE
    data = {"manifest": (source / "manifest.json").read_bytes()}
    for name in ("catalog", "vectors", "regions"):
        resource = release["catalog"] if name == "catalog" else release["recognition"][name]
        path = source / "files" / resource["sha256"] / resource["name"]
        data[name] = read_file(path, resource["bytes"], resource)
    destination = config.with_name("CardArtIndex.plist")
    with tempfile.TemporaryDirectory(dir=config.parent) as tmp:
        output = Path(tmp) / destination.name
        output.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_BINARY))
        output.replace(destination)
    return destination


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("release", type=Path, help="Verified public directory containing v1/card-art")
    index = bundle(parser.parse_args().release)
    print(f"{index.name} ({index.stat().st_size:,} bytes)")
