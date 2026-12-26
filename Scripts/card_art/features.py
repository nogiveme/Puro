"""Extract visual features once per distinct source file from a read-only snapshot."""

import argparse
import hashlib
import io
import os
import sqlite3
import struct
from pathlib import Path
from time import monotonic

import numpy as np
from PIL import Image
import torch

from encoder import LOCAL, MODEL, PREPROCESS, CardEncoder, prepare, decode, regions

CACHE = LOCAL / "features" / (MODEL + "-" + PREPROCESS + "-icc")
BANKS = ("中国工商银行", "中国农业银行", "中国银行", "中国建设银行", "交通银行", "中国邮政储蓄银行", "招商银行")


def database(path):
    db = sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)
    db.row_factory = sqlite3.Row
    db.execute("PRAGMA query_only=ON")
    if db.execute("PRAGMA foreign_key_check").fetchone():
        raise ValueError("Broken source catalog references")
    row = db.execute("SELECT original_json,sha256 FROM gallery").fetchone()
    if hashlib.sha256(row[0].encode()).hexdigest() != row[1]:
        raise ValueError("Invalid gallery hash")
    return db


def cache_path(folder, key):
    return folder / key[:2] / (key + ".npz")


def write_batch(model, batch, folder):
    vectors = model.predict([item[0] for item in batch])
    for ((pixels, sha, info), vector) in zip(batch, vectors):
        dest = cache_path(folder, sha)
        dest.parent.mkdir(exist_ok=True, parents=True)
        temporary = dest.with_suffix(".partial")
        with temporary.open("wb") as f:
            np.savez(f, feature=vector.astype("<f2"), regions=regions(pixels), **info)
        os.replace(temporary, dest)


def prepare_record(sha, data):
    if hashlib.sha256(data).hexdigest() != sha:
        raise ValueError("Invalid source image SHA-256 " + sha)
    image, animated = decode(data)
    size = image.size
    pixels = prepare(image)
    digest = hashlib.sha256(struct.pack("<II", *size) + image.tobytes()).hexdigest()
    image.thumbnail((1024, 1024), Image.Resampling.LANCZOS)
    jpeg = io.BytesIO()
    image.save(jpeg, "JPEG", quality=89, subsampling=0)
    return pixels, sha, dict(digest=digest, size=size, animated=animated,
                             jpeg=np.frombuffer(jpeg.getvalue(), dtype=np.uint8))


def extract(db, folder=CACHE, batch_size=8, force=False):
    start = monotonic()
    keys = [row[0] for row in db.execute("""
        SELECT sha256 FROM card_catalog WHERE type IN ('Debit','Credit') AND sha256 IS NOT NULL
        GROUP BY sha256 ORDER BY MAX(issuer IN (?,?,?,?,?,?,?)) DESC, sha256
        """, BANKS)]
    todo = [k for k in keys if force or not cache_path(folder, k).is_file()]
    print(f"{len(keys)} independent fronts, {len(todo)} embeddings to generate", flush=True)
    if not todo:
        return
    model = CardEncoder()
    for offset in range(0, len(todo), batch_size):
        batch = []
        for sha in todo[offset:offset + batch_size]:
            raw, = db.execute("SELECT data FROM images WHERE sha256=?", (sha,)).fetchone()
            batch.append(prepare_record(sha, raw))
        write_batch(model, batch, folder)
        if offset % (batch_size * 12) == 0 or offset + batch_size >= len(todo):
            print(f"{offset + len(batch)} / {len(todo)} · {monotonic() - start:.1f} s", flush=True)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--db", type=Path, default=LOCAL / "cards.sqlite3")
    p.add_argument("--batch", type=int, default=8)
    p.add_argument("--threads", type=int, default=5)
    p.add_argument("--force", action="store_true")
    args = p.parse_args()
    torch.set_num_threads(args.threads)
    with database(args.db) as source:
        extract(source, batch_size=args.batch, force=args.force)
