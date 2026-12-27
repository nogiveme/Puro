"""Shared offline card index format and validation, independent of Torch and signing keys."""

import hashlib
import io
import json
from pathlib import Path
import re
import struct
import unicodedata
import uuid

from PIL import Image


CONFIG_DIR = Path.home() / ".config/puro"
MODEL_SHA = "ae1e99fcefd534ed978cdeb8326f08030c96e28b7a81ffcbc98a857c84d14be1"
MODEL = "dinov2-s14-224-" + MODEL_SHA[:12] + "-v1"
PREPROCESS = "rgb-bilinear-center-127-cw-v1"
PARTS = ("catalog.json", "vectors.f16", "regions.u8")
DIM, REGION_BYTES = 384, 8 * 5 * 4
MAX_CATALOG, MAX_JPEG = 32_000_000, 4_000_000
DEFAULT_THRESHOLDS = {"minimum": .65, "automatic": .96, "margin": .25, "regionWeight": 0.0}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def canonical(data):
    return json.dumps(data, ensure_ascii=False, separators=(",", ":"), sort_keys=True, allow_nan=False).encode()


def sha(data):
    return hashlib.sha256(data).hexdigest()


def digest(value):
    require(isinstance(value, str) and re.fullmatch("[0-9a-f]{64}", value), "Invalid SHA-256")
    return value


def identifier(value):
    require(isinstance(value, str) and str(uuid.UUID(value)) == value, "Expected lowercase UUID")
    return value


def bounded(value, limit):
    return type(value) is int and 0 < value <= limit


def check_model(info):
    require(info["model"] == MODEL and info["preprocess"] == PREPROCESS and info["dimension"] == DIM,
            "Incompatible model")
    t = info["thresholds"]
    require(set(t) == {"minimum", "automatic", "margin", "regionWeight"}
            and all(type(n) in (int, float) for n in t.values())
            and .65 <= t["minimum"] <= t["automatic"] <= 1 and t["automatic"] >= .96
            and .25 <= t["margin"] <= 1 and t["regionWeight"] == 0
            and info["thresholdVersion"] == sha(canonical(t))[:12], "Invalid thresholds")


def check_rows(rows, count):
    require(isinstance(rows, list) and len(rows) == count, "Wrong number of catalog rows")
    last, products = "", set()
    for group in rows:
        aid, choices = identifier(group["artworkID"]), group["choices"]
        require(last < aid, "Duplicate or unsorted artwork IDs")
        last = aid
        require(type(group["review"]) is bool and isinstance(choices, list) and 1 <= len(choices) <= 64
                and (len(choices) == 1 or group["review"]), "Invalid product group")
        for p in choices:
            require(set(p) == {"artworkID", "productID", "issuer", "name", "tier", "organization",
                               "isCredit", "isPortrait"}, "Unexpected product fields")
            pid = identifier(p["productID"])
            require(p["artworkID"] == aid and pid not in products, "Inconsistent product mapping")
            products.add(pid)
            require(type(p["isCredit"]) is bool and type(p["isPortrait"]) is bool
                    and p["issuer"] and p["name"], "Invalid product metadata")
            for field in ("issuer", "name", "tier", "organization"):
                text = p[field]
                require(isinstance(text, str) and len(text.encode()) <= 512
                        and all(unicodedata.category(c) not in ("Cc", "Cf") for c in text),
                        "Invalid product text")


def check_features(vectors, regions, count):
    require(len(vectors) == count * DIM * 2 and len(regions) == count * REGION_BYTES,
            "Mismatched feature dimensions")
    for row in struct.iter_unpack(f"<{DIM}e", vectors):
        require(.995 <= sum(x*x for x in row) <= 1.005, "Invalid embedding")


def jpeg(data, limit):
    require(bounded(len(data), MAX_JPEG) and data.endswith(b"\xff\xd9"), "Invalid JPEG length or end")
    image = Image.open(io.BytesIO(data), formats=["JPEG"])
    require(image.format == "JPEG" and image.mode == "RGB" and max(image.size) <= limit
            and not image.info.get("exif") and not image.info.get("comment"), "Unexpected JPEG metadata or size")
    image.load()
    return image


def write_image(folder, row, data):
    checksum = sha(data)
    row["display"] = {"sha256": checksum, "bytes": len(data)}
    (folder / "images" / (checksum + ".jpg")).write_bytes(data)


def write_source(folder, rows, vectors, regions, *, visibility, scope, thresholds, snapshot, image_set, mapping):
    info = dict(format=2, model=MODEL, preprocess=PREPROCESS, dimension=DIM, count=len(rows),
                scope=scope, visibility=visibility, snapshot=snapshot, imageSet=image_set, mapping=mapping,
                thresholds=thresholds, thresholdVersion=sha(canonical(thresholds))[:12], files=[])
    for name, data in zip(PARTS, (canonical(rows), vectors, regions)):
        (folder / name).write_bytes(data)
        info["files"].append(dict(name=name, bytes=len(data), sha256=sha(data)))
    (folder / "manifest.json").write_bytes(canonical(info) + b"\n")


def read_file(path, limit, descriptor=None):
    require(path.is_file() and not path.is_symlink() and bounded(path.stat().st_size, limit),
            f"Missing, symlinked or oversized file: {path.name}")
    data = path.read_bytes()
    if descriptor is not None:
        require(bounded(descriptor["bytes"], limit) and descriptor["bytes"] == len(data)
                and descriptor["sha256"] == sha(data),
                f"Checksum or size mismatch: {path.name}")
    return data


def read_image(folder, row):
    part = row["display"]
    name = digest(part["sha256"]) + ".jpg"
    data = read_file(folder / "images" / name, MAX_JPEG, part)
    return data, jpeg(data, 1024)


def read_source(folder, *, require_approval=False):
    """Validate metadata and aligned feature rows. JPEGs are verified on access."""
    require(folder.is_dir() and not folder.is_symlink(), "Expected an offline index directory")
    info = json.loads(read_file(folder / "manifest.json", 65_536))
    require(info["format"] == 2 and info["visibility"] in ("approved", "local"),
            "Invalid offline index, regenerate with index.py")
    require(not require_approval or info["visibility"] == "approved", "Only approved indexes may be published")
    require((folder / "images").is_dir() and not (folder / "images").is_symlink(), "Invalid images directory")
    count = info["count"]
    require(bounded(count, 30_000) and info["scope"] in ("all", "cn", "seven"), "Invalid index scope or count")
    check_model(info)
    for key in ("snapshot", "mapping", "imageSet"):
        digest(info[key])
    parts = info["files"]
    require(tuple(f["name"] for f in parts) == PARTS, "Invalid index file list")
    limits = (MAX_CATALOG, count * DIM * 2, count * REGION_BYTES)
    catalog, vectors, regions = (read_file(folder / name, limit, desc)
                                 for name, limit, desc in zip(PARTS, limits, parts))
    rows = json.loads(catalog)
    check_rows(rows, count)
    for row in rows:
        digest(row["sha"])
    check_features(vectors, regions, count)
    return info, rows, vectors, regions
