"""Offline sensitivity check on reference features. No photographs or trained weights."""

from io import BytesIO
from pathlib import Path
import sqlite3
import sys

import numpy as np
from PIL import Image


ROOT = Path(__file__).resolve().parents[2] / "local" / "card-art"
sys.path.insert(0, str(ROOT / "tools"))
from fetch import display_bytes  # Local gallery decoder for single-frame APNG files.


def load(db):
    print("catalog", db.execute("SELECT sha256 FROM gallery").fetchone()[0])
    print("rows, with front, issuers", db.execute(
        "SELECT count(*), count(sha256), count(DISTINCT issuer) FROM cn_bank_cards"
    ).fetchone())
    rows = db.execute("""
        SELECT sha256, width, height, count(*) FROM cn_bank_cards
        WHERE sha256 IS NOT NULL GROUP BY sha256 ORDER BY sha256
    """).fetchall()
    print("unique files, shared files, portrait, ratio 1.5-1.7, long side <480",
          len(rows), sum(n > 1 for _, _, _, n in rows),
          sum(h > w for _, w, h, _ in rows),
          sum(1.5 <= max(w, h) / min(w, h) <= 1.7 for _, w, h, _ in rows),
          sum(max(w, h) < 480 for _, w, h, _ in rows))
    grids = []
    for sha, w, h, _ in rows:
        data, = db.execute("SELECT data FROM images WHERE sha256 = ?", (sha,)).fetchone()
        with Image.open(BytesIO(display_bytes(data))) as source:
            assert source.size == (w, h)
            rgba = source.convert("RGBA")
            rgb = Image.new("RGB", source.size, (127, 127, 127))
            rgb.paste(rgba, mask=rgba.getchannel("A"))
            grid = np.asarray(rgb.resize((20, 32) if h > w else (32, 20), Image.Resampling.BOX))
            grids.append(np.rot90(grid, -1) if h > w else grid)
    return np.asarray(grids, dtype=np.float32) / 255


def descriptor(grids, color):
    if not color:
        grids = grids @ np.array([.299, .587, .114], dtype=np.float32)
    x = grids.reshape(len(grids), -1)
    # Subtract one scalar per card, retaining the difference between color channels.
    x = x - x.mean(axis=1, keepdims=True)
    return x / np.maximum(np.linalg.norm(x, axis=1, keepdims=True), 1e-8)


def refine(gallery, query, scores, color):
    # Recheck the shortlist at all nine offsets. Keep the same query area for each.
    ids = np.argsort(-scores, axis=1, kind="stable")[:, :20]
    q = descriptor(query[:, 1:-1, 1:-1], color)
    best = np.full(ids.shape, -np.inf, dtype=np.float32)
    for y in range(3):
        for x in range(3):
            g = descriptor(gallery[:, y:y+18, x:x+30], color)
            for start in range(0, len(q), 64):
                batch = slice(start, start + 64)
                local = np.einsum("nd,nkd->nk", q[batch], g[ids[batch]])
                best[batch] = np.maximum(best[batch], local)
    truth = ids == np.arange(len(ids))[:, None]
    own = np.where(truth, best, -np.inf).max(axis=1)
    return (best >= own[:, None]).sum(axis=1)


def check(label, gallery, query, align=False):
    for color in (False, True):
        q = descriptor(query, color)
        g = descriptor(gallery, color)
        scores = q @ g.T
        if align:
            reranked = refine(gallery, query, scores, color)
            print(label, "RGB" if color else "gray", "refined hits@1/3",
                  *(int((reranked <= k).sum()) for k in (1, 3)))
        own = scores.diagonal().copy()
        np.fill_diagonal(scores, -np.inf)
        # Count ties against the true file. Ground truth is file identity only.
        rank = 1 + (scores >= own[:, None]).sum(axis=1)
        print(label, "RGB" if color else "gray",
              "hits@1/3/20", *(int((rank <= k).sum()) for k in (1, 3, 20)))


if __name__ == "__main__":
    with sqlite3.connect((ROOT / "cards.sqlite3").as_uri() + "?mode=ro", uri=True) as db:
        ref = load(db)
    # Fixed perturbations to the small feature grid, with known orientation.
    check("self", ref, ref)
    query = np.clip(ref * .8 + np.array([.15, .10, .05], dtype=np.float32), 0, 1)
    check("color-cast", ref, query)
    shifted = np.pad(query, ((0, 0), (1, 0), (1, 0), (0, 0)), mode="edge")[:, :-1, :-1]
    check("cast+shift", ref, shifted, align=True)
    blocked = query.copy()
    blocked[:, :, 12:20] = 1
    check("cast+white-band", ref, blocked)
    visible = np.ones(32, dtype=bool)
    visible[12:20] = False
    check("cast+known-mask", ref[:, :, visible], blocked[:, :, visible])
