"""Synthetic file-retrieval regression. Does not measure real-world precision."""
from itertools import islice

import numpy as np
import onnx

from encoder import DIM, WORK, Encoder, prepare, graph
from gallery import images, catalog


def examples(rows):
    positions = {row["artworkID"]: i for i, row in enumerate(rows)}
    for aid, rgb in images():
        if aid in positions:
            yield positions.pop(aid), rgb


def perturb(image):
    h, w = image.shape[:2]
    query = image[h // 24:, :w - w // 25].astype(np.float32) * [.72, .79, .86] + 15
    query[:, w * 5 // 8:w * 6 // 8] = 250
    return query.astype(np.uint8)


def compare_inputs(rows):
    sample = [rgb for _, rgb in islice(examples(rows), 256)]
    for width, height, padded in ((224, 224, False), (224, 224, True), (320, 200, False)):
        source = onnx.load_from_string(graph())
        dims = source.graph.input[0].type.tensor_type.shape.dim
        dims[2].dim_value, dims[3].dim_value = height, width
        model = Encoder(source.SerializeToString())

        def feature(rgb):
            return model(prepare(rgb, width, height, padded))

        gallery = np.stack([feature(rgb) for rgb in sample])
        scores = np.stack([feature(perturb(rgb)) for rgb in sample]) @ gallery.T
        ranks = (scores >= scores.diagonal()[:, None]).sum(axis=1)
        print(width, height, padded, len(sample), [int(sum(ranks <= k)) for k in (1, 3, 20)],
              "min/p05/median", np.percentile(scores.diagonal(), [0, 5, 50]), flush=True)


def compare_gallery(info, rows):
    path = WORK / (info["catalog"]["sha256"] + ".f16")
    vectors = np.fromfile(path, dtype="<f2").astype(np.float32).reshape(len(rows), DIM)
    vectors /= np.linalg.norm(vectors, axis=1, keepdims=True)
    model = Encoder()
    ranks, scores = [], []
    for i, rgb in islice(examples(rows), 512):
        query = perturb(rgb)
        best = np.maximum(vectors @ model(prepare(query)), vectors @ model(prepare(query[::-1, ::-1])))
        scores.append(best[i])
        ranks.append((best >= best[i]).sum())
    for threshold in (-1, .5, .65):
        accepted = np.array(scores) >= threshold
        print("gallery", len(rows), "queries", len(scores), "threshold", threshold,
              [int(sum(accepted & (np.array(ranks) <= k))) for k in (1, 3, 20)])


if __name__ == "__main__":
    info, _, rows = catalog()
    compare_inputs(rows)
    compare_gallery(info, rows)
