"""Offline retrieval benchmark. Never persist query images, IDs or descriptors."""
import argparse
import json
from pathlib import Path
import time

import numpy as np
import torch
from PIL import Image

from encoder import CardEncoder, LOCAL, DIM, REGION_BYTES, prepare, decode, regions
from index import verify_pack


def evidence(a, b):
    a, b = a.reshape(-1, 4).astype(int), b.reshape(-1, 4).astype(int)
    x, y = np.arange(40) % 8, np.arange(40) // 8
    exclude = ((y >= 3) & (x < 6)) | ((y == 2) & (x < 3))
    exclude |= (a[:, :3].min(1) > 247) & (b[:, :3].min(1) < 200)
    diff = abs(a - b)
    agreement = (diff[:, :3].sum(1) < 165) & (diff[:, 3] < 38)
    usable = int((~exclude).sum())
    return usable >= 12 and (agreement & ~exclude).sum() * 10 >= usable * 7


def trials(source, groups, count, external):
    if external:
        # Rectified images are supplied locally. Use null artworkID for nonmembers.
        for sample in json.loads(external.read_bytes()):
            image, _ = decode((external.parent / sample["path"]).read_bytes())
            yield sample["artworkID"], image
        return
    rng = np.random.default_rng(314)
    with (source / "art.dat").open("rb") as f:
        for i, row in enumerate(rng.permutation(len(groups))[:count]):
            group = groups[row]
            f.seek(group["offset"])
            image, _ = decode(f.read(group["length"]))
            # Stress index consistency with recompressed display images, a mild
            # colour cast, localized occlusion, noise, light crop and half-turns.
            a = np.asarray(image).astype(np.float32)
            h, w = a.shape[:2]
            a *= rng.uniform(.80, 1.06, size=3)
            a += rng.normal(5, 3, a.shape)
            a[h*4//10:h*5//10, w//10:w//4] = 146
            a = a[h//80:, w//80:]
            if i % 2:
                a = a[::-1, ::-1]
            yield group["artworkID"], Image.fromarray(a.clip(0, 255).astype("u1"))


class Library:
    def __init__(self, folder):
        self.folder = folder
        self.meta = verify_pack(folder / "Catalog.purocards")
        self.groups = json.loads((folder / "catalog.json").read_bytes())
        self.keys = {g["artworkID"]: i for i, g in enumerate(self.groups)}
        self.features = np.fromfile(folder / "vectors.f16", dtype="<f2").reshape(-1, DIM).astype("f4")
        self.regions = np.fromfile(folder / "regions.u8", dtype="u1").reshape(-1, REGION_BYTES)

    def predict(self, features, local, omit=None):
        scores = self.features @ features.T
        best = scores.max(1)
        if omit is not None:
            best[omit] = -2
        order = np.argsort(-best)
        th = self.meta["thresholds"]
        matches = [int(i) for i in order[:3] if best[i] >= th["minimum"]]
        automatic = False
        if len(order) > 1 and matches:
            first, second = order[:2]
            g = self.groups[first]
            if not g["review"] and len(g["choices"]) == 1 and best[first] >= th["automatic"] \
                    and best[first] - best[second] >= th["margin"]:
                automatic = evidence(local[scores[first].argmax()], self.regions[first])
        return matches, bool(automatic)


def run(library, samples, model):
    counts = dict(positive=0, top1=0, top3=0, automatic=0, incorrectAutomatic=0, missed=0,
                  negative=0, falseAutomatic=0, withheld=0, falseWhenWithheld=0)
    elapsed = []
    for key, image in samples:
        start = time.perf_counter()
        batch = [prepare(image), prepare(image.transpose(Image.Transpose.ROTATE_180))]
        features = model.predict(batch)
        local = list(map(regions, batch))
        matches, automatic = library.predict(features, local)
        elapsed.append((time.perf_counter() - start) * 1000)
        if key is None:
            counts["negative"] += 1
            counts["falseAutomatic"] += int(automatic)
            continue
        target = library.keys[key]
        counts["positive"] += 1
        counts["top1"] += int(matches[:1] == [target])
        counts["top3"] += int(target in matches)
        counts["automatic"] += int(automatic)
        counts["incorrectAutomatic"] += int(automatic and matches[0] != target)
        counts["missed"] += int(not matches)
        _, unexpected = library.predict(features, local, omit=target)
        counts["withheld"] += 1
        counts["falseWhenWithheld"] += int(unexpected)
    if not elapsed:
        raise ValueError("No evaluation samples")
    return dict(counts, cpuP95ms=round(float(np.percentile(elapsed, 95)), 2))


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--scope", choices=["all", "cn", "seven"], default="all")
    p.add_argument("--folder", type=Path, help="override local index directory")
    p.add_argument("--samples", type=Path, help="JSON sample list for independent, already rectified queries")
    p.add_argument("--count", type=int, default=100)
    p.add_argument("--threads", type=int, default=4)
    args = p.parse_args()
    torch.set_num_threads(args.threads)
    root = LOCAL / "index"
    folder = args.folder or root / json.loads((root / (args.scope + "-local.json")).read_bytes())["directory"]
    library = Library(folder)
    samples = trials(folder, library.groups, args.count, args.samples)
    result = run(library, samples, CardEncoder())
    print(json.dumps(dict(series="external" if args.samples else "synthetic",
                          index=folder.name, **result), ensure_ascii=False))
