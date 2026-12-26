"""Build a portable SQLite copy of the public card gallery, with optional HTML export."""

import argparse
import csv
import hashlib
import json
import sqlite3
from pathlib import Path

import requests

from fetch import FORMATS, HEADERS, INDEX, display_bytes, inspect_image, references, synchronize


HERE = Path(__file__).resolve().parent
OUTPUT = HERE.parents[1] / "local" / "card-art"


def import_gallery(db, raw):
    gallery = json.loads(raw)
    if not gallery["cards"] or not gallery["issuers"]:
        raise ValueError("Empty gallery")
    refs = list(references(gallery))
    if sum(role == "front" for _, role, _, _ in refs) != len(gallery["cards"]):
        raise ValueError("Missing front image reference")
    db.executescript((HERE / "schema.sql").read_text(encoding="utf-8"))
    # Source IDs are offsets within a snapshot. Replace the related tables together.
    with db:
        db.execute("DELETE FROM card_images")
        db.execute("DELETE FROM cards")
        db.execute("DELETE FROM issuers")
        db.execute("INSERT OR REPLACE INTO gallery(id, url, sha256, original_json) VALUES (1,?,?,?)",
                   (INDEX, hashlib.sha256(raw).hexdigest(), raw.decode("utf-8")))
        db.executemany("INSERT INTO issuers VALUES (?,?,?,?,?,?,?,?)", (
            (n, b["key"], b["name"], b.get("englishName"), b["region"],
             b.get("province"), b.get("tag"), b.get("parentName"))
            for n, b in enumerate(gallery["issuers"])
        ))
        db.executemany("INSERT INTO cards VALUES (?,?,?,?,?,?,?,?,?,?,?)", (
            (n, c["issuer"], c["name"], c["type"], c.get("organization"), c.get("tier"),
             c.get("bin"), c.get("length"), json.dumps(c.get("currency", [])),
             c.get("desc"), c.get("benefit"))
            for n, c in enumerate(gallery["cards"], 1)
        ))
        db.executemany("INSERT OR IGNORE INTO sources(url) VALUES (?)", ((r[3],) for r in refs))
        db.executemany("INSERT INTO card_images VALUES (?,?,?,?)", refs)
    return refs


def verify(db):
    if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
        raise ValueError("SQLite integrity check failed")
    if db.execute("PRAGMA foreign_key_check").fetchone():
        raise ValueError("Broken foreign key")
    raw, digest = db.execute("SELECT original_json, sha256 FROM gallery").fetchone()
    gallery = json.loads(raw)
    if hashlib.sha256(raw.encode()).hexdigest() != digest:
        raise ValueError("Gallery hash mismatch")
    if db.execute("SELECT count(*) FROM card_catalog").fetchone()[0] != len(gallery["cards"]):
        raise ValueError("Card count mismatch")
    if set(db.execute("SELECT * FROM card_images")) != set(references(gallery)):
        raise ValueError("Image reference mismatch")
    for sha, fmt, w, h, data in db.execute("SELECT sha256, format, width, height, data FROM images"):
        if hashlib.sha256(data).hexdigest() != sha or inspect_image(data) != (fmt, w, h):
            raise ValueError(f"Damaged image: {sha}")
    print("SQLite integrity, references, SHA-256 hashes and stored image decoding verified.")


def image_path(sha, fmt):
    return f"images/{sha[:2]}/{sha}.{FORMATS[fmt]}" if sha else None


def export_gallery(db, directory):
    directory.mkdir(parents=True, exist_ok=True)
    with (directory / "missing.csv").open("w", newline="", encoding="utf-8-sig") as file:
        writer = csv.writer(file)
        writer.writerow(["图鉴序号", "发行方", "卡名", "图片类型", "原因", "原链接"])
        writer.writerows(db.execute("""
            SELECT c.id, c.issuer, c.name, a.role, coalesce(a.error, 'pending'), a.url
            FROM card_catalog c JOIN card_art a ON a.card_id = c.id
            WHERE a.sha256 IS NULL ORDER BY c.id, a.position"""))

    # Only export images referenced by this snapshot. Keep the database self-contained.
    for sha, fmt, data in db.execute("""
            SELECT sha256, format, data FROM images
            WHERE sha256 IN (SELECT sha256 FROM card_art)"""):
        path = directory / image_path(sha, fmt)
        path.parent.mkdir(parents=True, exist_ok=True)
        display = display_bytes(data)
        if not path.exists() or path.read_bytes() != display:
            path.write_bytes(display)

    query = db.execute("""
        SELECT id, issuer, region, name, type, organization, tier, bin FROM card_catalog
        ORDER BY issuer NOT IN ('招商银行','中国建设银行','中国工商银行','交通银行',
                                '中国银行','中国农业银行','中国邮政储蓄银行','上海银行'),
                 region != 'CN', type != 'Debit',
                 row_number() OVER (PARTITION BY issuer, type ORDER BY id), id""")
    fields = [col[0] for col in query.description]
    rows = {row[0]: dict(zip(fields, row), images=[]) for row in query}
    for key, role, sha, fmt, w, h in db.execute("""
            SELECT card_id, role, sha256, format, width, height FROM card_art
            ORDER BY card_id, role = 'front' DESC, role = 'back' DESC, position"""):
        rows[key]["images"].append(dict(role=role, path=image_path(sha, fmt), width=w, height=h))
    template = (HERE / "gallery.html").read_text(encoding="utf-8")
    payload = json.dumps(list(rows.values()), ensure_ascii=False).replace("<", r"\u003c")
    (directory / "index.html").write_text(template.replace("__CARD_ROWS__", payload), encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=OUTPUT, help="directory containing cards.sqlite3")
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--index", type=Path, help="use a saved gallery.json for the sync")
    source.add_argument("--offline", action="store_true", help="read the local database without syncing")
    parser.add_argument("--export", action="store_true", help="export preview/index.html and image files")
    parser.add_argument("--verify", action="store_true", help="check database and decode each image")
    args = parser.parse_args()

    path = args.output / "cards.sqlite3"
    if args.offline and not path.is_file():
        parser.error(f"No database at {path}")
    args.output.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(path)
    db.execute("PRAGMA foreign_keys = ON")
    try:
        tables = {row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        if tables and not {"images", "sources"}.issubset(tables):
            parser.error(f"Unrecognized database at {path}")
        if not args.offline:
            if args.index:
                raw = args.index.read_bytes()
            else:
                response = requests.get(INDEX, timeout=(10, 60), headers=HEADERS, allow_redirects=False)
                response.raise_for_status()
                raw = response.content
            refs = import_gallery(db, raw)
            synchronize(db, refs)
        counts = db.execute("""SELECT count(DISTINCT card_id), count(*), count(DISTINCT url),
                               count(DISTINCT sha256), count(*) - count(sha256) FROM card_art""").fetchone()
        print("%d cards, %d references, %d URLs, %d distinct images, %d missing references" % counts)
        if args.verify:
            verify(db)
        if args.export:
            export_gallery(db, args.output / "preview")
        return int(counts[-1] > 0)
    finally:
        db.close()


if __name__ == "__main__":
    raise SystemExit(main())
