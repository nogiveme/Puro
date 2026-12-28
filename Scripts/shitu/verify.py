"""Read the serialized Core ML weights back and compare in FP32. No Apple runtime required."""
from itertools import islice
import plistlib

import coremltools as ct
from coremltools.converters.mil.frontend.milproto.load import load
import numpy as np
import onnx
from onnx import helper, numpy_helper
import onnxruntime as ort

from encoder import DIM, ENCODER, PREPROCESS, ROOT, SHA, Encoder, prepare
from gallery import BUNDLE, catalog, images, sha


def readback(package):
    spec = ct.utils.load_spec(str(package))
    metadata = spec.description.metadata.userDefined
    if (metadata["encoder"], metadata["preprocess"], metadata["onnx_sha256"]) != (ENCODER, PREPROCESS, SHA):
        raise ValueError("Unexpected Core ML metadata")
    program = load(spec, spec.specificationVersion,
                   file_weights_dir=str(package / "Data/com.apple.CoreML/weights"))
    nodes, weights = [], {}
    # Reinterpret only the operators emitted by export.py. Casts are deliberately
    # identities here so this checks the graph and stored weights, not device arithmetic.
    for op in program.functions["main"].operations:
        kind = op.op_type
        if kind == "const":
            continue
        attrs = {}
        args = [op.x]
        if kind == "conv":
            args.append(op.weight)
            if op.bias is not None:
                args.append(op.bias)
            attrs = dict(strides=list(op.strides.val), group=int(op.groups.val),
                         pads=op.pad.val[[0, 2, 1, 3]].tolist(), dilations=list(op.dilations.val))
        elif kind in ("mul", "sub", "add"):
            args.append(op.y)
        elif kind == "reshape":
            args.append(op.shape)
        elif kind == "transpose":
            attrs = dict(perm=list(op.perm.val))
        elif kind == "reduce_mean":
            attrs = dict(axes=list(op.axes.val), keepdims=int(op.keep_dims.val))
        elif kind not in ("cast", "relu", "sigmoid"):
            raise ValueError(f"Unsupported Core ML operator {kind}")
        for arg in args:
            if arg.val is not None:
                value = np.array(arg.val, dtype=np.int64 if kind == "reshape" else np.float32)
                weights[arg.name] = numpy_helper.from_array(value, arg.name)
        name = {"cast": "Identity", "reduce_mean": "ReduceMean"}.get(kind, kind.title())
        nodes.append(helper.make_node(name, [arg.name for arg in args], [op.outputs[0].name], **attrs))
    graph = helper.make_graph(nodes, "check",
                              [helper.make_tensor_value_info("pixels", onnx.TensorProto.FLOAT, [1, 224, 224, 3])],
                              [helper.make_tensor_value_info("embedding", onnx.TensorProto.FLOAT, [1, DIM])],
                              list(weights.values()))
    model = helper.make_model(graph, opset_imports=[helper.make_opsetid("", 13)])
    onnx.checker.check_model(model)
    return ort.InferenceSession(model.SerializeToString(), providers=["CPUExecutionProvider"])


def verify():
    bundle = plistlib.loads(BUNDLE.read_bytes())
    info, _, rows = catalog(bundle)
    rec = info["recognition"]
    vectors = bundle["vectors"]
    if sha(vectors) != rec["vectors"]["sha256"] or len(vectors) != len(rows) * DIM * 2:
        raise ValueError("Invalid vectors")
    gallery = np.frombuffer(vectors, "<f2").reshape(len(rows), DIM).astype(np.float32)
    if not np.allclose(np.linalg.norm(gallery, axis=1), 1, rtol=0, atol=.001):
        raise ValueError("Invalid norms")
    positions = {row["artworkID"]: i for i, row in enumerate(rows)}
    session, reference = readback(ROOT / "Puro/CardEncoder.mlpackage"), Encoder()

    def compare(pixels, index=None):
        target = reference(pixels)
        if index is not None and not np.allclose(target, gallery[index], atol=0.00025):
            raise ValueError("Misaligned catalog row")
        result = session.run(None, {"pixels": pixels.astype(np.float32)[None]})[0][0]
        return target @ result / np.linalg.norm(result)

    scores = [compare(np.arange(224 * 224 * 3, dtype=np.uint8).reshape(224, 224, 3))]
    sample = ((aid, rgb) for aid, rgb in images() if aid in positions)
    scores.extend(compare(prepare(rgb), positions[aid]) for aid, rgb in islice(sample, 16))
    print(len(rows), "rows,", len(scores), "samples, minimum cosine", min(scores))
    if not np.all(np.array(scores) >= .999):
        raise ValueError("Conversion mismatch")


if __name__ == "__main__":
    verify()
