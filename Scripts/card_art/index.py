"""Build offline, versioned card indexes, independent of SQLite row order."""

import argparse
import collections
import hashlib
import json
from pathlib import Path
import tempfile
import unicodedata
import uuid

import numpy as np
import torch

from catalog import (
    CONFIG_DIR, DEFAULT_THRESHOLDS, DIM, REGION_BYTES, canonical, digest, read_image, read_source,
    write_image, write_source,
)
from encoder import LOCAL
from features import database, CACHE, BANKS, cache_path, extract

NAMESPACE = uuid.UUID("21c70bf6-225e-435e-a3d5-e554e295ee23")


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
            with np.load(cache_path(folder, digest(sha)), allow_pickle=False) as data:
                pixel_hash = digest(str(data["digest"]))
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
            meta[sha] = (register(registry, "artwork", pixel_hash), h > w, flags, w*h)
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
    (folder / "images").mkdir(parents=True)
    vectors = np.empty((len(groups), DIM), dtype="<f2")
    regions = np.empty((len(groups), REGION_BYTES), dtype=np.uint8)
    for i, group in enumerate(groups):
        with np.load(cache_path(cache, group["sha"]), allow_pickle=False) as rec:
            vector, region = rec["feature"], rec["regions"]
            if vector.shape != (DIM,) or region.shape != (REGION_BYTES,) or region.dtype != np.uint8:
                raise ValueError("Invalid cached feature dimensions " + group["sha"])
            vectors[i], regions[i] = vector, region
            write_image(folder, group, rec["jpeg"].tobytes())
    write_source(folder, groups, vectors.tobytes(), regions.tobytes(), visibility=visibility,
                 scope=report["scope"], snapshot=report["snapshot"], image_set=report["imageSet"],
                 mapping=hashlib.sha256(canonical(mapping)).hexdigest(), thresholds=thresholds)
    write_json(folder / "review.json", report)
    write_json(folder / "neighbors.json", nearest(vectors, groups))


def verify_index(folder):
    info, rows, _, _ = read_source(folder)
    for row in rows:
        read_image(folder, row)
    return info


def build(db, base, scope, thresholds, approval=None, cache=CACHE):
    # Keep independent test databases isolated from the production registry.
    registry_file = (CONFIG_DIR if base.resolve() == LOCAL.resolve() else base) / "identity.json"
    registry_file.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    registry = load_json(registry_file, {})
    groups, report = inspect_catalog(db, registry, cache, scope, approval)
    visibility = "local" if approval is None else "approved"
    output = base / "index"
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output) as temporary:
        folder = Path(temporary) / "index"
        assemble(folder, groups, report, thresholds, registry, visibility, cache)
        manifest = (folder / "manifest.json").read_bytes()
        version = hashlib.sha256(manifest).hexdigest()[:16]
        final = output / f"{scope}-{visibility}-v2-{version}"
        if final.exists():
            if (final / "manifest.json").read_bytes() != manifest:
                raise ValueError("Existing index does not match generated manifest")
            verify_index(final)
        else:
            verify_index(folder)
            folder.rename(final)
        if load_json(registry_file, None) != registry:
            write_json(registry_file, registry)
            registry_file.chmod(0o600)
        write_json(output / f"{scope}-{visibility}.json", dict(directory=final.name))
    print(f"{report['references']} products · {len(groups)} artworks · {final}", flush=True)
    return final


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path, default=LOCAL / "cards.sqlite3")
    parser.add_argument("--scope", choices=["all", "cn", "seven"], default="all")
    parser.add_argument("--approved", type=Path, help="JSON array of SHA-256 values cleared for distribution")
    parser.add_argument("--cached", action="store_true", help="Skip extraction, fail on missing features")
    parser.add_argument("--verify", type=Path, metavar="DIR", help="Check an existing offline index")
    args = parser.parse_args()
    if args.verify:
        info = verify_index(args.verify)
        print(info["scope"], info["visibility"], info["count"], "verified")
        return
    approved = None
    if args.approved:
        values = json.loads(args.approved.read_bytes())
        if not isinstance(values, list) or not values:
            raise ValueError("Approval must be a nonempty JSON array of lowercase source file SHA-256 digests")
        approved = set(map(digest, values))
    db = database(args.db)
    torch.set_num_threads(5)
    if not args.cached:
        extract(db)
    build(db, args.db.parent, args.scope, DEFAULT_THRESHOLDS, approved)


if __name__ == "__main__":
    main()
