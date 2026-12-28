"""Pinned PP-ShiTuV2 inference graph, shared by the release builder and Core ML exporter."""
from pathlib import Path
import hashlib

import numpy as np
import onnxruntime as ort

ROOT = Path(__file__).resolve().parents[2]
LOCAL = ROOT / "local/card-art"
WORK = LOCAL / "shitu"
MODEL = WORK / "shitu.onnx"
SHA = "6253fdc9da6af4b66e4339aa8868e2710bf39cac4de60d64f4f2999930c0ac32"
ENCODER = "pp-shituv2-lcnetv2-base-" + SHA[:12]
PREPROCESS = "rgb-bilinear-stretch-224-cw-v1"
MEAN = np.array([.485, .456, .406], dtype=np.float32)
STD = np.array([.229, .224, .225], dtype=np.float32)
DIM = 512


def graph():
    data = MODEL.read_bytes()
    if hashlib.sha256(data).hexdigest() != SHA:
        raise ValueError("Unexpected ONNX weights")
    return data


def prepare(rgb, width=224, height=224, letterbox=False):
    """Match CardPixels, including portrait rotation and bilinear pixel centers."""
    if rgb.shape[0] > rgb.shape[1]:
        rgb = np.rot90(rgb, -1)
    h, w = rgb.shape[:2]
    rows = max(1, (h * width + w // 2) // w) if letterbox else height

    def axis(src, dst):
        points = np.clip((np.arange(dst) + .5) * src / dst - .5, 0, src - 1)
        left = points.astype(np.int32)
        return left, np.minimum(left + 1, src - 1), points - left

    x, right, dx = axis(w, width)
    y, bottom, dy = axis(h, rows)
    dx, dy = dx[None, :, None], dy[:, None, None]

    def row(ys):
        return rgb[ys[:, None], x] * (1 - dx) + rgb[ys[:, None], right] * dx

    result = np.full((height, width, 3), 127, dtype=np.uint8)
    offset = (height - rows) // 2
    result[offset:offset + rows] = row(y) * (1 - dy) + row(bottom) * dy + .5
    return result


class Encoder:
    def __init__(self, data=None):
        options = ort.SessionOptions()
        options.intra_op_num_threads = 3
        self.session = ort.InferenceSession(graph() if data is None else data, options,
                                            providers=["CPUExecutionProvider"])

    def __call__(self, rgb):
        pixels = (rgb.astype(np.float32) / 255 - MEAN) / STD
        result, = self.session.run(None, {"x": pixels.transpose(2, 0, 1)[None]})
        norm = np.linalg.norm(result)
        if result.shape != (1, DIM) or not np.isfinite(norm) or norm <= 0:
            raise ValueError("Invalid feature vector")
        return result[0] / norm
