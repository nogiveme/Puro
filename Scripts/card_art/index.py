"""Build offline, versioned local card packs, independent of SQLite row order."""

import argparse
import collections
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import struct
import tempfile
import unicodedata
import uuid

import numpy as np
import torch

from encoder import LOCAL, MODEL, PREPROCESS, DIM, REGION_BYTES
from features import database, CACHE, BANKS, cache_path, extract

MAGIC = b"PUROART1"
NAMESPACE = uuid.UUID("21c70bf6-225e-435e-a3d5-e554e295ee23")
# Require a clearly separated winner; visually close editions remain selectable.
DEFAULT_THRESHOLDS = {"minimum": .65, "automatic": .96, "margin": .25, "regionWeight": 0.0}
MAX_PACK_SIZE = 1024 * 1024 * 1024


def canonical(obj):
    return json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def write_json(file, data):
    tmp = file.with_suffix(".partial")
    tmp.write_bytes(canonical(data) + b"\n")
    tmp.replace(file)


def load_json(file, default):
    return json.loads(file.read_bytes()) if file and file.is_file() else default


def product_key(entry):
    return canonical([unicodedata.normalize("NFC", entry[col] or "").strip()
                      for col in ("issuer_key", "name", "type", "organization", "tier")]).decode()


def register(registry, table, key):
    values = registry.setdefault(table, {})
    if key not in values:
        values[key] = str(uuid.uuid5(NAMESPACE, table + "/" + key))
    return str(uuid.UUID(values[key]))


def catalog_rows(db):
    return db.execute("""
        SELECT b.issuer_key, c.* FROM card_catalog c JOIN cards p ON p.id=c.id
        JOIN issuers b ON p.issuer_id=b.id
        WHERE c.type IN ('Debit','Credit')
        ORDER BY b.issuer_key,c.type,c.name,c.organization,c.tier
    """).fetchall()


def inspect_catalog(db, registry, folder=CACHE, scope="all", approval=None):
    all_rows = catalog_rows(db)
    source = db.execute("SELECT sha256 FROM gallery").fetchone()[0]
    # A face can appear on multiple products. Keep all candidates and never promote
    # a subset to unique just because another region / product was filtered out.
    all_products = collections.defaultdict(set)
    conflicts = {row[0] for row in db.execute("SELECT sha256 FROM card_art WHERE role='back'")}
    meta, selected, issues, seen = {}, {}, [], set()
    reviewed = set(registry.get("reviewed", []))
    active = {}
    former = registry.get("previous", {})
    available = set()
    for row in all_rows:
        sha, key = row["sha256"], product_key(row)
        pid = register(registry, "products", key)
        if pid in seen:
            raise ValueError(f"Ambiguous mapping for {pid}, check product aliases")
        seen.add(pid)
        item = dict(productID=pid, issuer=row["issuer"], name=row["name"],
                    organization=row["organization"] or "", tier=row["tier"] or "",
                    isCredit=row["type"] == "Credit")
        if not sha:
            issues.append(dict(**item, issue="missing-front"))
            continue
        if sha not in meta:
            with np.load(cache_path(folder, sha), allow_pickle=False) as data:
                digest = str(data["digest"])
                w, h = map(int, data["size"])
                animated = bool(data["animated"])
            flags = []
            if sha in conflicts:
                flags.append("also-back")
            if animated:
                flags.append("animated")
            if min(w,h) < 250:
                flags.append("small")
            if abs(max(w,h)/min(w,h) - 1.586) > .1:
                flags.append("shape")
            meta[sha] = (register(registry, "artwork", digest), h > w, flags, w*h)
        aid, portrait, flags, pixels = meta[sha]
        item.update(artworkID=aid, isPortrait=portrait)
        active[pid] = aid
        all_products[aid].add(pid)
        if former.get(pid, aid) != aid:
            issues.append(dict(**item, issue="edition-changed", previous=former[pid]))
        if scope == "seven" and row["issuer"] not in BANKS:
            continue
        if scope == "cn" and row["region"] != "CN":
            continue
        if approval is not None and sha not in approval:
            continue
        available.add(sha)
        if flags:
            issues.append(dict(**item, issue=",".join(flags), sha256=sha))
        if ("also-back" in flags or "animated" in flags) and sha not in reviewed:
            continue
        conflict = "普卡" in row["name"] and row["tier"] in ("Gold", "Platinum", "Diamond")
        if conflict:
            issues.append(dict(**item, issue="tier-conflict", sha256=sha))
            item["tier"] = ""
        group = selected.setdefault(aid, dict(artworkID=aid, sha=sha, choices=[], review=False))
        if pixels > meta[group["sha"]][3]:
            group["sha"] = sha
        group["choices"].append(item)
        group["review"] |= conflict or (bool(flags) and sha not in reviewed)
    registry["previous"] = active
    for pid in sorted(former.keys() - active.keys()):
        issues.append(dict(issue="missing-product", productID=pid, previous=former[pid]))
    for group in selected.values():
        aid = group["artworkID"]
        if len(all_products[aid]) > 1:
            group["review"] = True
            issues.append(dict(issue="shared-front", artworkID=aid, products=sorted(all_products[aid])))
    extra = [dict(role=row[0], sha256=row[1]) for row in db.execute("""
        SELECT a.role,a.sha256 FROM card_art a JOIN cards c ON c.id=a.card_id
        WHERE a.role!='front' AND c.type IN ('Debit','Credit') ORDER BY a.role,a.sha256
        """)]
    summary = dict(snapshot=source, scope=scope, rows=len(all_rows), fileCount=len(available),
                   unique=len(selected), references=sum(len(g["choices"]) for g in selected.values()),
                   imageSet=hashlib.sha256(canonical(sorted(available))).hexdigest())
    return [selected[k] for k in sorted(selected)], dict(**summary, issues=issues, excludedSides=extra)


def nearest(features, groups, threshold=.8):
    vectors = features.astype("f4")
    pairs = []
    for start in range(0,len(groups),128):
        scores = vectors[start:start+128] @ vectors.T
        for i, line in enumerate(scores, start=start):
            line[i] = -1
            j = int(np.argmax(line))
            if line[j] >= threshold and j != i:
                pairs.append([groups[i]["artworkID"], groups[j]["artworkID"], round(float(line[j]),5)])
    return pairs


def assemble(folder, groups, report, thresholds, mapping, visibility, cache=CACHE):
    if not groups:
        raise ValueError("No approved and usable artwork in this selection")
    folder.mkdir(parents=True, exist_ok=True)
    vectors = np.empty((len(groups), DIM), dtype="<f2")
    with (folder/"art.dat").open("wb") as images, (folder/"regions.u8").open("wb") as regions:
        for i,g in enumerate(groups):
            with np.load(cache_path(cache, g["sha"]), allow_pickle=False) as rec:
                vectors[i] = rec["feature"]
                jpeg = rec["jpeg"].tobytes()
                if len(jpeg) > 4_000_000 or rec["regions"].size != REGION_BYTES or not jpeg.startswith(b"\xff\xd8"):
                    raise ValueError("Invalid cached display image or regions " + g["sha"])
                g.update(offset=images.tell(), length=len(jpeg), imageHash=hashlib.sha256(jpeg).hexdigest())
                regions.write(rec["regions"].tobytes())
                images.write(jpeg)
    if not np.allclose(np.linalg.norm(vectors.astype("f4"), axis=1), 1, atol=.002):
        raise ValueError("Corrupt feature in cache")
    vectors.tofile(folder/"vectors.f16")
    write_json(folder/"catalog.json",groups)
    write_json(folder/"review.json",report)
    write_json(folder/"neighbors.json",nearest(vectors, groups))
    with sqlite3.connect(folder/"catalog.sqlite3") as target:
        target.executescript("""
            CREATE TABLE artwork(id TEXT PRIMARY KEY, vector_row INTEGER UNIQUE, image_hash TEXT, byte_offset INTEGER, byte_count INTEGER);
            CREATE TABLE products(id TEXT PRIMARY KEY, issuer TEXT, name TEXT, organization TEXT, tier TEXT, is_credit INTEGER);
            CREATE TABLE links(artwork TEXT REFERENCES artwork(id), product TEXT REFERENCES products(id), PRIMARY KEY(artwork,product));
            CREATE INDEX by_product ON links(product);
        """)
        for i, g in enumerate(groups):
            target.execute("INSERT INTO artwork VALUES (?,?,?,?,?)",
                           (g["artworkID"], i, g["imageHash"], g["offset"], g["length"]))
            for p in g["choices"]:
                target.execute("INSERT OR IGNORE INTO products VALUES (?,?,?,?,?,?)",
                               tuple(p[k] for k in ("productID","issuer","name","organization","tier","isCredit")))
                target.execute("INSERT INTO links VALUES (?,?)", (g["artworkID"], p["productID"]))
    target.close()
    # Runtime receives only data, never a database or executable model from an imported file.
    names = ["catalog.json", "vectors.f16", "regions.u8", "art.dat"]
    manifest = dict(format=1, model=MODEL, preprocess=PREPROCESS, dimension=DIM, count=len(groups),
                    snapshot=report["snapshot"], scope=report["scope"], imageSet=report["imageSet"],
                    visibility=visibility, mapping=hashlib.sha256(canonical(mapping)).hexdigest(),
                    thresholdVersion=hashlib.sha256(canonical(thresholds)).hexdigest()[:12],
                    thresholds=thresholds, files=[])
    for name in names:
        file = folder/name
        with file.open("rb") as f:
            digest = hashlib.file_digest(f, "sha256").hexdigest()
        manifest["files"].append(dict(name=name,length=file.stat().st_size,sha256=digest))
    header = canonical(manifest)
    pack = folder/"Catalog.purocards"
    with pack.open("wb") as output:
        output.write(MAGIC + struct.pack("<I",len(header)) + header)
        for name in names:
            with (folder/name).open("rb") as file:
                shutil.copyfileobj(file,output)
    if pack.stat().st_size > MAX_PACK_SIZE:
        raise ValueError("Pack too large, split into smaller scopes")
    write_json(folder/"manifest.json",manifest)
    return pack


def verify_pack(pack):
    with pack.open("rb") as file:
        if file.read(8) != MAGIC:
            raise ValueError("Not a Puro card pack")
        size, = struct.unpack("<I",file.read(4))
        if not 0 < size <= 65536:
            raise ValueError("Invalid header length")
        info = json.loads(file.read(size))
        if info["model"] != MODEL or info["preprocess"] != PREPROCESS or info["dimension"] != DIM:
            raise ValueError("Wrong model version")
        names = ["catalog.json", "vectors.f16", "regions.u8", "art.dat"]
        if [f["name"] for f in info["files"]] != names:
            raise ValueError("Invalid file list")
        for section in info["files"]:
            left, checksum = section["length"], hashlib.sha256()
            while left > 0:
                data = file.read(min(1024*1024, left))
                if not data:
                    raise ValueError("Truncated pack")
                left -= len(data)
                checksum.update(data)
            if left != 0 or checksum.hexdigest() != section["sha256"]:
                raise ValueError("Section checksum mismatch")
        if file.read(1):
            raise ValueError("Unexpected trailing bytes")
        return info


def build(db, base, scope, thresholds, approval=None, cache=CACHE):
    registry_file = base / "identity.json"
    registry = load_json(registry_file, {})
    groups, report = inspect_catalog(db, registry, cache, scope, approval)
    visibility = "local" if approval is None else "approved"
    output = base / "index"
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output) as temporary:
        folder = Path(temporary) / "pack"
        pack = assemble(folder, groups, report, thresholds, registry, visibility, cache)
        verify_pack(pack)
        version = hashlib.sha256((folder/"manifest.json").read_bytes()).hexdigest()[:16]
        final = output / f"{scope}-{visibility}-{version}"
        if not final.exists():
            folder.rename(final)
        verify_pack(final/pack.name)
        write_json(registry_file,registry)
        write_json(output/f"{scope}-{visibility}.json",dict(directory=final.name))
    print(f"{report['references']} products · {len(groups)} artworks · {final/pack.name}",flush=True)
    return final


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db",type=Path,default=LOCAL/"cards.sqlite3")
    parser.add_argument("--scope",choices=["all","cn","seven"],default="all")
    parser.add_argument("--approved",type=Path,help="JSON array of SHA-256 values cleared for distribution")
    parser.add_argument("--cached",action="store_true",help="Skip feature extraction, fail on missing features")
    parser.add_argument("--verify",type=Path,metavar="PACK")
    args=parser.parse_args()
    if args.verify:
        info=verify_pack(args.verify)
        print(info["scope"],info["visibility"],info["count"],"verified")
        return
    approved = None
    if args.approved:
        approved = set(json.loads(args.approved.read_bytes()))
        if any(len(k)!=64 or not all(c in "0123456789abcdef" for c in k) for k in approved):
            raise ValueError("Approval must list lowercase source file SHA-256 digests")
    db = database(args.db)
    torch.set_num_threads(5)
    if not args.cached:
        extract(db)
    build(db, args.db.parent,args.scope,DEFAULT_THRESHOLDS,approved)


if __name__ == "__main__":
    main()
