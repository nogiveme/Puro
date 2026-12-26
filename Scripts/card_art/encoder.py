"""Frozen 224px DINOv2-S/14 encoder for CPU indexing and iOS Core ML export.

Weights: facebook/dinov2-small, Apache-2.0. No remote code is loaded.
Only the CLS token is needed at runtime. Position interpolation runs once.
"""
from pathlib import Path
import argparse
import hashlib
import io

import numpy as np
from PIL import Image, ImageCms, ImageOps
import torch
from torch import nn
from torch.nn import functional as F
from safetensors.torch import load_file

from fetch import display_bytes

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
LOCAL = ROOT / "local" / "card-art"
WEIGHTS = LOCAL / "model" / "model.safetensors"
REVISION = "ed25f3a31f01632728cabb09d1542f84ab7b0056"
SHA = "ae1e99fcefd534ed978cdeb8326f08030c96e28b7a81ffcbc98a857c84d14be1"
MODEL = "dinov2-s14-224-" + SHA[:12] + "-v1"
PREPROCESS = "rgb-bilinear-center-127-cw-v1"
DIM = 384
EDGE = 224
REGION_BYTES = 8 * 5 * 4


def decode(data):
    with Image.open(io.BytesIO(display_bytes(data))) as im:
        if im.width * im.height > 32_000_000:
            raise ValueError("Image too large")
        animated = getattr(im, "is_animated", False)
        original = ImageOps.exif_transpose(im)
        rgba = original.convert("RGBA")
        # Match the sRGB CGContext on iOS, including CMYK prints and Display P3.
        profile = im.info.get("icc_profile")
        if profile:
            source = ImageCms.ImageCmsProfile(io.BytesIO(profile))
            if ImageCms.getProfileDescription(source).strip().casefold() not in ("srgb", "srgb iec61966-2.1"):
                color = original if original.mode in ("CMYK", "L") else original.convert("RGB")
                converted = ImageCms.profileToProfile(color, source, ImageCms.createProfile("sRGB"), outputMode="RGB")
                converted.putalpha(rgba.getchannel("A"))
                rgba = converted
        rgb = Image.new("RGB", rgba.size, (127, 127, 127))
        rgb.paste(rgba, mask=rgba.getchannel("A"))
        return rgb, animated


def prepare(image):
    """Pixel-centre bilinear sampling, kept identical to CardPixels.swift."""
    if image.height > image.width:
        image = image.transpose(Image.Transpose.ROTATE_270)
    width, height = image.size
    rows = max(1, (height * EDGE + width // 2) // width)
    pixels = np.asarray(image)

    def axis(src_size, dst_size):
        coordinate = np.clip((np.arange(dst_size) + .5) * src_size / dst_size - .5, 0, src_size - 1)
        left = coordinate.astype(np.int32)
        return left, np.minimum(left + 1, src_size - 1), (coordinate - left)

    x0, x1, tx = axis(width, EDGE)
    y0, y1, ty = axis(height, rows)
    tx, ty = tx[None, :, None], ty[:, None, None]

    def sample(y):
        return pixels[y[:, None], x0] * (1 - tx) + pixels[y[:, None], x1] * tx

    top = (EDGE - rows) // 2
    canvas = np.full((EDGE, EDGE, 3), 127, dtype=np.uint8)
    canvas[top:top+rows] = np.floor(sample(y0) * (1 - ty) + sample(y1) * ty + .5)
    return canvas


def regions(pixels):
    """Five rows of eight RGB and horizontal edge means, outside the padding."""
    patch = pixels[42:182].astype(np.float32)
    luma = patch.mean(axis=2)
    edges = np.abs(np.diff(luma, axis=1, prepend=luma[:, :1]))
    blocks = np.concatenate((patch, edges[..., None]), axis=2).reshape(5, 28, 8, 28, 4)
    return np.rint(blocks.mean(axis=(1, 3))).astype(np.uint8).reshape(-1)


class Block(nn.Module):
    def __init__(self, weights, prefix):
        super().__init__()
        def get(key):
            return weights[prefix + "." + key]

        def linear(name):
            layer = nn.Linear(1, 1)
            layer.weight = nn.Parameter(get(name + ".weight"), requires_grad=False)
            layer.bias = nn.Parameter(get(name + ".bias"), requires_grad=False)
            return layer

        for index in [1, 2]:
            norm = nn.LayerNorm(DIM, eps=1e-6)
            name = f"norm{index}"
            norm.load_state_dict({k: get(name + "." + k) for k in ("weight", "bias")})
            setattr(self, name, norm)
            self.register_buffer(f"scale{index}", get(f"layer_scale{index}.lambda1"))

        self.attention = nn.ModuleList(linear("attention.attention." + k) for k in ("query", "key", "value"))
        self.output = linear("attention.output.dense")
        self.up = linear("mlp.fc1")
        self.down = linear("mlp.fc2")

    def forward(self, x):
        norm = self.norm1(x)
        q, k, v = (proj(norm).reshape(-1, 257, 6, 64).transpose(1, 2) for proj in self.attention)
        probs = torch.softmax(torch.matmul(q * .125, k.transpose(2, 3)), dim=-1)
        value = torch.matmul(probs, v).transpose(1, 2).reshape(-1, 257, DIM)
        x = x + self.output(value) * self.scale1
        return x + self.down(F.gelu(self.up(self.norm2(x)))) * self.scale2


class CardEncoder(nn.Module):
    def __init__(self, path=WEIGHTS):
        super().__init__()
        if hashlib.sha256(path.read_bytes()).hexdigest() != SHA:
            raise ValueError("DINOv2 checkpoint SHA-256 mismatch")
        weights = load_file(str(path))
        self.patch = nn.Conv2d(3, DIM, 14, 14)
        self.patch.load_state_dict({k: weights["embeddings.patch_embeddings.projection." + k]
                                    for k in ("weight", "bias")})
        pos = weights["embeddings.position_embeddings"]
        grid = pos[:, 1:].reshape(1, 37, 37, DIM).permute(0, 3, 1, 2)
        adjusted = F.interpolate(grid, size=(16, 16), mode="bicubic", align_corners=False)
        self.register_buffer("positions", adjusted.flatten(2).transpose(1, 2))
        self.register_buffer("cls", weights["embeddings.cls_token"] + pos[:, :1])
        self.register_buffer("mean", torch.tensor([.485, .456, .406]).reshape(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor([.229, .224, .225]).reshape(1, 3, 1, 1))
        self.blocks = nn.Sequential(*(Block(weights, f"encoder.layer.{i}") for i in range(12)))
        self.norm = nn.LayerNorm(DIM, eps=1e-6)
        self.norm.load_state_dict({k: weights["layernorm." + k] for k in ("weight", "bias")})
        self.requires_grad_(False).eval()

    def forward(self, pixels):
        # Input is unnormalized, channel-last RGB in [0, 255] on both platforms.
        x = (pixels.permute(0, 3, 1, 2) / 255.0 - self.mean) / self.std
        tokens = self.patch(x).flatten(2).transpose(1, 2) + self.positions
        sequence = torch.cat((self.cls.expand(x.shape[0], -1, -1), tokens), dim=1)
        return F.normalize(self.norm(self.blocks(sequence)[:, 0]), dim=1)

    @torch.inference_mode()
    def predict(self, batch):
        inputs = torch.from_numpy(np.stack(batch)).float()
        out = self(inputs).cpu().numpy()
        if not np.isfinite(out).all() or not np.allclose(np.linalg.norm(out, axis=1), 1, atol=.0001):
            raise ValueError("Invalid feature output")
        return out


def export(path):
    import coremltools as ct
    torch.set_num_threads(4)
    model = CardEncoder()
    probe = torch.arange(EDGE * EDGE * 3).remainder(256).float().reshape(1, EDGE, EDGE, 3)
    trace = torch.jit.trace(model, probe, check_trace=True)
    with torch.no_grad():
        torch.testing.assert_close(trace(probe.flip(2)), model(probe.flip(2)))
    converted = ct.convert(trace, convert_to="mlprogram", minimum_deployment_target=ct.target.iOS18,
                           inputs=[ct.TensorType(name="pixels", shape=probe.shape, dtype=np.float32)],
                           outputs=[ct.TensorType(name="embedding", dtype=np.float32)],
                           compute_precision=ct.precision.FLOAT16, skip_model_load=True)
    converted.author = "Puro · DINOv2 by Meta AI"
    converted.license = "Apache-2.0"
    converted.short_description = "L2-normalized CLS descriptor for a rectified bank card."
    converted.user_defined_metadata["encoder"] = MODEL
    converted.user_defined_metadata["preprocess"] = PREPROCESS
    converted.save(str(path))
    expected = model(probe).detach().numpy().astype("<f4")
    print("Core ML package:", path, "Probe (first five):", expected[0, :5])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--export", type=Path, required=True)
    export(parser.parse_args().export)
