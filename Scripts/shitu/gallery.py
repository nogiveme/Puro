"""Re-encode only approved images mapped to the existing signed catalog."""
import base64
import hashlib
import io
import json
import plistlib
import sqlite3
import struct
from pathlib import Path

import numpy as np
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from PIL import Image, ImageCms, ImageOps

from encoder import DIM, ENCODER, LOCAL, PREPROCESS, ROOT, WORK, Encoder, prepare

PRIVATE = Path.home() / ".config/puro"
BUNDLE = ROOT / "Puro/CardArtIndex.plist"
PUBLIC_KEY = base64.b64decode(json.loads((ROOT / "Puro/CardArtService.json").read_bytes())["publicKey"])


def sha(data):
    return hashlib.sha256(data).hexdigest()


def catalog(parts=None):
    if parts is None:
        parts = plistlib.loads(BUNDLE.read_bytes())
    envelope = json.loads(parts["manifest"])
    payload = base64.b64decode(envelope["payload"])
    Ed25519PublicKey.from_public_bytes(PUBLIC_KEY).verify(base64.b64decode(envelope["signature"]), payload)
    info = json.loads(payload)
    rec = info["recognition"]
    if (info["format"], rec["model"], rec["dimension"], rec["preprocess"]) != (3, ENCODER, DIM, PREPROCESS):
        raise ValueError("Unexpected encoder or manifest format")
    rows = json.loads(parts["catalog"])
    if (sha(parts["catalog"]) != info["catalog"]["sha256"] or len(rows) != info["count"]
            or info["visibility"] != "approved"):
        raise ValueError("Invalid signed catalog")
    return info, parts["catalog"], rows


def display_bytes(data):
    """Decode the default PNG frame if a one-frame APNG declares swapped dimensions."""
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        return data
    offset = 8
    while offset + 12 <= len(data):
        length, kind = struct.unpack_from(">I4s", data, offset)
        if kind == b"IDAT":
            break
        if kind == b"acTL" and length == 8 and len(data) >= offset + 58:
            frames = struct.unpack_from(">I", data, offset + 8)[0]
            control = offset + 20
            if frames == 1 and data[control:control+8] == b"\x00\x00\x00\x1afcTL":
                canvas = struct.unpack_from(">II", data, 16)
                frame = struct.unpack_from(">II", data, control + 12)
                if frame != canvas and frame == canvas[::-1]:
                    # Ignore only the two animation controls. The IDAT and SQLite BLOB stay intact.
                    return data[:offset] + data[control + 38:]
            break
        offset += length + 12
    return data


def decode(data):
    with Image.open(io.BytesIO(data)) as im:
        if im.width * im.height > 32_000_000:
            raise ValueError("Oversized source")
        original = ImageOps.exif_transpose(im)
        rgba = original.convert("RGBA")
        if profile := im.info.get("icc_profile"):
            source = ImageCms.ImageCmsProfile(io.BytesIO(profile))
            if ImageCms.getProfileDescription(source).strip().casefold() not in ("srgb", "srgb iec61966-2.1"):
                color = original if original.mode in ("CMYK", "L") else original.convert("RGB")
                converted = ImageCms.profileToProfile(color, source, ImageCms.createProfile("sRGB"), outputMode="RGB")
                converted.putalpha(rgba.getchannel("A"))
                rgba = converted
        rgb = Image.new("RGB", rgba.size, (127, 127, 127))
        rgb.paste(rgba, mask=rgba.getchannel("A"))
        return rgb


def images():
    ids = json.loads((PRIVATE / "identity.json").read_bytes())["artwork"]
    allowed = json.loads((PRIVATE / "approved.json").read_bytes())
    with sqlite3.connect((LOCAL / "cards.sqlite3").as_uri() + "?mode=ro", uri=True) as db:
        for digest in sorted(allowed):
            raw, = db.execute("SELECT data FROM images WHERE sha256 = ?", (digest,)).fetchone()
            if sha(raw) != digest:
                raise ValueError("Corrupt image")
            image = decode(display_bytes(raw))
            key = sha(struct.pack("<II", *image.size) + image.tobytes())
            yield ids[key], np.asarray(image)


def build():
    info, _, rows = catalog()
    positions = {row["artworkID"]: i for i, row in enumerate(rows)}
    if len(positions) != len(rows):
        raise ValueError("Duplicate artwork")
    vectors = np.full((len(rows), DIM), np.nan, dtype="<f2")
    model = Encoder()
    for n, (aid, rgb) in enumerate(images()):
        if aid in positions:
            vectors[positions.pop(aid)] = model(prepare(rgb))
        if n % 500 == 0:
            print(n, flush=True)
    if positions or not np.isfinite(vectors).all():
        raise ValueError(f"Missing {len(positions)} designs")
    path = WORK / (info["catalog"]["sha256"] + ".f16")
    path.write_bytes(vectors.tobytes())
    print(len(rows), sha(path.read_bytes()))


if __name__ == "__main__":
    build()
