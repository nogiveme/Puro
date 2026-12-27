"""Export an approved offline index as signed static card resources. No network access."""

import argparse
import base64
import io
import json
import os
from pathlib import Path
import struct
import tempfile
import time
import uuid

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey
from PIL import Image

from catalog import (
    CONFIG_DIR, DEFAULT_THRESHOLDS, DIM, MAX_CATALOG, MAX_JPEG, PARTS, REGION_BYTES, bounded,
    canonical, check_features, check_model, check_rows, digest, identifier, jpeg,
    read_file, read_image, read_source, require, sha, write_image, write_source,
)


BASE = Path("v1/card-art")
MAX_MANIFEST = 512 * 1024
DAY = 86_400


def keygen(private_key, public_key):
    require(private_key.resolve() != public_key.resolve(), "Use distinct key paths")
    for path in (private_key, public_key):
        require(not path.exists() and not path.is_symlink(), "Key file already exists")
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    key = Ed25519PrivateKey.generate()
    pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                            serialization.NoEncryption())
    with os.fdopen(os.open(private_key, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as out:
        out.write(pem)
    raw = key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    with public_key.open("xb") as out:
        out.write(base64.b64encode(raw) + b"\n")


def signing_key(path):
    require(path.stat().st_mode & 0o077 == 0, "Restrict private key permissions with chmod 600")
    key = serialization.load_pem_private_key(path.read_bytes(), password=None)
    require(isinstance(key, Ed25519PrivateKey), "Expected Ed25519 signing key")
    return key


def public_key(path):
    return Ed25519PublicKey.from_public_bytes(base64.b64decode(path.read_bytes().strip(), validate=True))


def revocations(data):
    ids, hashes = data["revokedArtworkIDs"], data["revokedHashes"]
    require(isinstance(ids, list) and isinstance(hashes, list), "Invalid revocation lists")
    return set(map(identifier, ids)), set(map(digest, hashes))


def save_revocations(payload, root, destination):
    require(not destination.resolve().is_relative_to(root.resolve()), "Save revocations outside the public tree")
    with destination.open("xb") as out:
        out.write(canonical({k: payload[k] for k in ("revokedArtworkIDs", "revokedHashes")}) + b"\n")


def image_part(data, size):
    return dict(sha256=sha(data), bytes=len(data), width=size[0], height=size[1])


def export_images(source, base, rows, revoked_ids, revoked_hashes):
    images = base / "images"
    images.mkdir(parents=True)
    result, selected = [], []
    for i, row in enumerate(rows):
        data, image = read_image(source, row)
        display = image_part(data, image.size)
        image.thumbnail((320, 320), Image.Resampling.LANCZOS)
        buffer = io.BytesIO()
        image.save(buffer, "JPEG", quality=82, optimize=True)
        small = buffer.getvalue()
        thumb = image_part(small, image.size)
        hashes = {display["sha256"], thumb["sha256"]}
        if row["artworkID"] in revoked_ids or hashes & revoked_hashes:
            revoked_ids.add(row["artworkID"])
            revoked_hashes.update(hashes)
            continue
        for item, content in ((thumb, small), (display, data)):
            (images / (item["sha256"] + ".jpg")).write_bytes(content)
        selected.append(i)
        result.append(dict(artworkID=row["artworkID"], choices=row["choices"], review=row["review"],
                           display=display, thumb=thumb))
    require(result, "No publishable artwork remains")
    return result, selected


def write_part(base, name, data):
    part = dict(name=name, bytes=len(data), sha256=sha(data))
    directory = base / "files" / part["sha256"]
    directory.mkdir(parents=True, exist_ok=True)
    (directory / name).write_bytes(data)
    return part


def export(source, output, private_key, valid_days=7, revoked=None, allow_automatic=False):
    require(bounded(valid_days, 7), "Validity must be 1 to 7 days")
    require(not output.exists() and not output.is_symlink(), "Choose a new output directory")
    key = signing_key(private_key)
    ids, hashes = revocations(json.loads(revoked.read_bytes())) if revoked else (set(), set())
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        root = Path(tmp) / "public"
        base = root / BASE
        info, rows, vectors, regions = read_source(source, require_approval=True)
        catalog, selected = export_images(source, base, rows, ids, hashes)

        def subset(data, width):
            return b"".join(data[i * width:(i+1) * width] for i in selected)

        recognition = {k: info[k] for k in ("model", "preprocess", "dimension", "thresholdVersion", "thresholds")}
        recognition.update(allowAutomatic=bool(allow_automatic and not ids and not hashes),
                           vectors=write_part(base, PARTS[1], subset(vectors, DIM * 2)),
                           regions=write_part(base, PARTS[2], subset(regions, REGION_BYTES)))
        now = int(time.time())
        payload = canonical(dict(format=2, releaseID=str(uuid.uuid4()), issuedAt=now, expiresAt=now+valid_days*DAY,
                                 count=len(catalog), visibility="approved", recognition=recognition,
                                 revokedArtworkIDs=sorted(ids), revokedHashes=sorted(hashes),
                                 catalog=write_part(base, PARTS[0], canonical(catalog))))
        envelope = dict(payload=base64.b64encode(payload).decode(),
                        signature=base64.b64encode(key.sign(payload)).decode())
        (base / "manifest.json").write_bytes(canonical(envelope) + b"\n")
        verified = verify(root, key.public_key())
        root.rename(output)
        return verified


def verify(root, key):
    """Verify the exact upload tree, including an allowlist of every deployable path."""
    require(root.is_dir() and not root.is_symlink(), "Missing or symlinked release root")
    files = set()
    for path in root.rglob("*"):
        require(not path.is_symlink(), "Symlinks are not allowed in a release")
        if not path.is_dir():
            require(path.is_file(), "Unexpected file type")
            files.add(path)
    base = root / BASE
    manifest = base / "manifest.json"
    require(manifest in files and bounded(manifest.stat().st_size, MAX_MANIFEST), "Missing or oversized manifest")
    files.remove(manifest)
    envelope = json.loads(manifest.read_bytes())
    require(set(envelope) == {"signature", "payload"}, "Invalid signed envelope")
    raw = base64.b64decode(envelope["payload"], validate=True)
    key.verify(base64.b64decode(envelope["signature"], validate=True), raw)
    payload = json.loads(raw)
    now = time.time()
    require(payload["format"] == 2 and payload["visibility"] == "approved"
            and bounded(payload["count"], 30_000), "Invalid public catalog")
    identifier(payload["releaseID"])
    start, end = payload["issuedAt"], payload["expiresAt"]
    require(type(start) is int and type(end) is int and start <= now < end <= start+7*DAY,
            "Invalid or expired release time")
    ids, hashes = revocations(payload)
    rec = payload["recognition"]
    check_model(rec)
    require(type(rec["allowAutomatic"]) is bool and not (rec["allowAutomatic"] and (ids or hashes)),
            "Unexpected automatic matching")

    def checked(part, name, limit):
        sha256 = digest(part["sha256"])
        if name:
            require(part["name"] == name, "Unexpected resource name")
            path = base / "files" / sha256 / name
        else:
            path = base / "images" / (sha256 + ".jpg")
        require(sha256 not in hashes, "Revoked resource")
        files.discard(path)  # Two valid rows can share an identical encoded image.
        return read_file(path, limit, part)

    count = payload["count"]
    rows = json.loads(checked(payload["catalog"], PARTS[0], MAX_CATALOG))
    check_rows(rows, count)
    check_features(checked(rec["vectors"], PARTS[1], count*DIM*2),
                   checked(rec["regions"], PARTS[2], count*REGION_BYTES), count)
    for row in rows:
        require(row["artworkID"] not in ids, "Revoked artwork in catalog")
        for variant, limit in (("display", 1024), ("thumb", 320)):
            part = row[variant]
            image = jpeg(checked(part, None, MAX_JPEG), limit)
            require([part["width"], part["height"]] == list(image.size), "Image dimension mismatch")
    require(not files, "Extra files detected in public tree")
    return payload


def demo_source(path):
    """Two blank JPEG test fixtures with dummy vectors, never for matching real cards."""
    (path / "images").mkdir(parents=True)
    rows = []
    for i, size in enumerate(((640, 400), (400, 640)), start=1):
        out = io.BytesIO()
        Image.new("RGB", size, (60*i, 95, 145)).save(out, "JPEG")
        data = out.getvalue()
        aid = str(uuid.UUID(int=i))
        choice = dict(artworkID=aid, productID=str(uuid.UUID(int=i+2)), issuer="测试银行",
                      name=f"联调样卡 {i}", organization="", tier="", isCredit=False, isPortrait=i == 2)
        row = dict(artworkID=aid, review=True, choices=[choice], sha=sha(data))
        write_image(path, row, data)
        rows.append(row)
    vectors = bytearray(2 * DIM * 2)
    for offset in (0, (DIM+1)*2):
        struct.pack_into("<e", vectors, offset, 1)
    write_source(path, rows, vectors, bytes(REGION_BYTES * 2), visibility="approved", scope="all",
                 thresholds=DEFAULT_THRESHOLDS, mapping=sha(canonical(rows)), snapshot=sha(b"demo"),
                 image_set=sha(canonical(sorted(row["sha"] for row in rows))))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    gen = commands.add_parser("keygen", help="Create a private signing key and public base64 file")
    gen.add_argument("--private-key", type=Path, default=CONFIG_DIR / "signing.pem")
    gen.add_argument("--public-key", type=Path, default=CONFIG_DIR / "key.pub")
    build = commands.add_parser("build", help="Export a new static release from an approved index directory")
    build.add_argument("--source", type=Path, required=True)
    build.add_argument("--confirm-public", action="store_true", required=True,
                       help="Confirm publication, derivative and caching rights for all included data")
    build.add_argument("--allow-automatic", action="store_true", help="Only after real-device evaluation")
    demo = commands.add_parser("demo", help="Create two synthetic cards for deployment checks only")
    for cmd in (demo, build):
        cmd.add_argument("--output", type=Path, required=True, help="New, nonexistent public root")
        cmd.add_argument("--private-key", type=Path, default=CONFIG_DIR / "signing.pem")
        cmd.add_argument("--valid-days", type=int, choices=range(1, 8), default=7)
        cmd.add_argument("--revocations", type=Path, help="JSON with revokedArtworkIDs and revokedHashes arrays")
    check = commands.add_parser("verify", help="Check the signature and all release files before deployment")
    check.add_argument("--root", "--source", type=Path, required=True)
    check.add_argument("--public-key", type=Path, default=CONFIG_DIR / "key.pub")
    check.add_argument("--save-revocations", type=Path,
                       help="Save expanded revocations to a new private file for the next build")
    args = parser.parse_args()
    try:
        if args.command == "keygen":
            keygen(args.private_key, args.public_key)
            print("Public verification key:", args.public_key.read_text().strip())
            return
        if args.command == "verify":
            result = verify(args.root, public_key(args.public_key))
            if args.save_revocations:
                save_revocations(result, args.root, args.save_revocations)
        elif args.command == "demo":
            with tempfile.TemporaryDirectory() as temp:
                source = Path(temp) / "index"
                demo_source(source)
                result = export(source, args.output, args.private_key, args.valid_days, args.revocations)
        else:
            result = export(args.source, args.output, args.private_key, args.valid_days,
                            args.revocations, args.allow_automatic)
    except InvalidSignature:
        parser.error("Invalid release signature or public key")
    except (OSError, ValueError, KeyError, TypeError, Image.DecompressionBombError) as exc:
        parser.error(str(exc))
    print(f"Verified release {result['releaseID']}, {result['count']} artworks, "
          f"automatic={result['recognition']['allowAutomatic']}, expiresAt={result['expiresAt']}")


if __name__ == "__main__":
    main()
