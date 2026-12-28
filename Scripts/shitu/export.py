"""Lower the pinned ONNX graph directly to Core ML MIL, without executing model code."""
import coremltools as ct
from coremltools.converters.mil import Builder as mb
import numpy as np
import onnx

from encoder import DIM, ENCODER, MEAN, PREPROCESS, SHA, STD, WORK, graph


def export():
    source = onnx.load_from_string(graph())
    onnx.checker.check_model(source)
    consts = {n.output[0]: onnx.numpy_helper.to_array(n.attribute[0].t).copy()
              for n in source.graph.node if n.op_type == "Constant"}

    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 224, 224, 3))], opset_version=ct.target.iOS16)
    def program(pixels):
        scaled = mb.mul(x=pixels, y=np.float32(1 / 255))
        normalized = mb.mul(x=mb.sub(x=scaled, y=MEAN), y=1 / STD)
        values = {"x": mb.transpose(x=normalized, perm=[0, 3, 1, 2]), **consts}
        for node in source.graph.node:
            op = node.op_type
            # The only shape computations in this graph specify two consecutive flattens.
            if op in ("Constant", "Shape", "Slice", "Concat"):
                continue
            val = values[node.input[0]]
            attrs = {a.name: onnx.helper.get_attribute_value(a) for a in node.attribute}
            if op == "Conv":
                top, left, bottom, right = attrs["pads"]
                out = mb.conv(x=val, weight=values[node.input[1]],
                              bias=values[node.input[2]] if len(node.input) == 3 else None,
                              strides=attrs["strides"], dilations=attrs["dilations"],
                              pad_type="custom", pad=[top, bottom, left, right], groups=attrs["group"])
            elif op == "BatchNormalization":
                gamma, beta, mean, var = [values[k] for k in node.input[1:]]
                # Fold the final 1D normalization into a broadcast affine transform.
                if val.rank == 2:
                    gain = gamma / np.sqrt(var + attrs["epsilon"])
                    out = mb.add(x=mb.mul(x=val, y=gain), y=beta - mean * gain, name="embedding")
                else:
                    out = mb.batch_norm(x=val, gamma=gamma, beta=beta, mean=mean,
                                        variance=var, epsilon=attrs["epsilon"])
            elif op == "Relu":
                out = mb.relu(x=val)
            elif op == "Sigmoid":
                out = mb.sigmoid(x=val)
            elif op == "GlobalAveragePool":
                out = mb.reduce_mean(x=val, axes=[2, 3], keep_dims=True)
            elif op == "Reshape":
                out = mb.reshape(x=val, shape=[1, DIM])
            elif op in ("Mul", "Add"):
                out = (mb.add if op == "Add" else mb.mul)(x=val, y=values[node.input[1]])
            else:
                raise ValueError(op)
            values[node.output[0]] = out
        return values[source.graph.output[0].name]

    model = ct.convert(program, source="milinternal", convert_to="mlprogram",
                       minimum_deployment_target=ct.target.iOS16,
                       compute_precision=ct.precision.FLOAT16, skip_model_load=True)
    model.user_defined_metadata.update({"encoder": ENCODER, "preprocess": PREPROCESS, "onnx_sha256": SHA})
    model.short_description = "PP-ShiTuV2 image features for card artwork retrieval"
    model.author = "PaddlePaddle / DEEPX ONNX export / Puro Core ML conversion"
    spec = model.get_spec().description
    print(spec.input, spec.output)
    if spec.output[0].name != "embedding" or list(spec.output[0].type.multiArrayType.shape) != [1, DIM]:
        raise ValueError("Invalid feature interface")
    model.save(str(WORK / "CardEncoder.mlpackage"))


if __name__ == "__main__":
    export()
