#!/usr/bin/env python3
"""Make a Hugging Face ONNX export fit the course's tensor table.

Copied from the probe batch's proven script (cloud/stages/probe/assets/triton/prep_onnx.py); the only changes are
the shorter printout and the note of what the edit did.

--mode embedder : inputs input_ids, attention_mask (INT64); output `embedding` [batch, D] (masked mean pool + L2 norm added
                  when the graph returns token vectors). token_type_ids, if the graph has it, becomes an internal zeros tensor.
--mode reranker : inputs pair_input_ids, pair_attention_mask; output `score` [batch, 1]. Renames only (plus the zeros tensor).
--info          : print the inputs and outputs of --src and exit.
usage: uv run --no-project --with onnx --with onnxruntime --with numpy python prepare_onnx.py --mode embedder --src in.onnx --out out.onnx --meta m.json"""
import argparse
import json

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper


def opset(m):
    return max([o.version for o in m.opset_import if o.domain in ("", "ai.onnx")] or [11])


def desc(vi):
    t = vi.type.tensor_type
    dims = [d.dim_value if d.HasField("dim_value") else (d.dim_param or "?") for d in t.shape.dim]
    return {"name": vi.name, "dtype": TensorProto.DataType.Name(t.elem_type), "shape": dims}


def real_inputs(g):
    init = {i.name for i in g.initializer}
    return [v for v in g.input if v.name not in init]


def rename(g, old, new):
    if old == new:
        return
    for coll in (g.input, g.output, g.value_info):
        for v in coll:
            if v.name == old:
                v.name = new
    for n in g.node:
        for i, x in enumerate(n.input):
            if x == old:
                n.input[i] = new
        for i, x in enumerate(n.output):
            if x == old:
                n.output[i] = new


def prepend(g, nodes):
    rest = list(g.node)
    del g.node[:]
    g.node.extend(nodes + rest)


def drop_token_type(g):
    for v in list(g.input):
        if v.name == "token_type_ids":
            g.input.remove(v)
            prepend(g, [helper.make_node("Shape", ["input_ids"], ["tti_shape"]),
                        helper.make_node("ConstantOfShape", ["tti_shape"], ["token_type_ids"],
                                         value=helper.make_tensor("value", TensorProto.INT64, [1], [0]))])
            return True
    return False


def pool(m, hidden, mask):
    g, ops = m.graph, opset(m)

    def const(name, arr):  # one initializer per name: ONNX Runtime tolerates a duplicate, the TensorRT parser refuses it
        if name not in {i.name for i in g.initializer}:
            g.initializer.append(numpy_helper.from_array(arr, name))
        return name
    nodes = [helper.make_node("Cast", [mask], ["pool_mask_f"], to=TensorProto.FLOAT)]
    if ops >= 13:
        nodes.append(helper.make_node("Unsqueeze", ["pool_mask_f", const("pool_ax2", np.array([2], np.int64))], ["pool_mask3"]))
    else:
        nodes.append(helper.make_node("Unsqueeze", ["pool_mask_f"], ["pool_mask3"], axes=[2]))
    nodes.append(helper.make_node("Mul", [hidden, "pool_mask3"], ["pool_masked"]))

    def rsum(x, y):
        if ops >= 13:
            return helper.make_node("ReduceSum", [x, const("pool_ax1", np.array([1], np.int64))], [y], keepdims=0)
        return helper.make_node("ReduceSum", [x], [y], axes=[1], keepdims=0)
    nodes += [rsum("pool_masked", "pool_sum"), rsum("pool_mask3", "pool_cnt"),
              helper.make_node("Max", ["pool_cnt", const("pool_eps", np.array(1e-9, np.float32))], ["pool_cnt_c"]),
              helper.make_node("Div", ["pool_sum", "pool_cnt_c"], ["pool_mean"]),
              helper.make_node("LpNormalization", ["pool_mean"], ["embedding"], axis=1, p=2)]
    g.node.extend(nodes)


def pick(names, key, fallback_index):
    for n in names:
        if n == key:
            return n
    for n in names:
        if key.split("_")[-1] in n or key in n:
            return n
    return names[fallback_index] if len(names) > fallback_index else None


def ort_run(path, feed):
    import onnxruntime as ort
    s = ort.InferenceSession(path, providers=["CPUExecutionProvider"])
    return s.run(None, {k: v for k, v in feed.items() if k in [i.name for i in s.get_inputs()]})


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mode", choices=["embedder", "reranker"])
    ap.add_argument("--src", required=True)
    ap.add_argument("--out")
    ap.add_argument("--meta")
    ap.add_argument("--info", action="store_true")
    a = ap.parse_args()
    m = onnx.load(a.src)
    g = m.graph
    meta = {"src": a.src, "opset": opset(m), "ir_version": m.ir_version,
            "original_inputs": [desc(v) for v in real_inputs(g)], "original_outputs": [desc(v) for v in g.output]}
    if a.info:
        print(json.dumps(meta, indent=1))
        return
    names = [v.name for v in real_inputs(g)]
    ids = pick(names, "input_ids", 0)
    mask = pick([n for n in names if n != ids], "attention_mask", 0)
    tt = "token_type_ids" if "token_type_ids" in names else None
    meta["had_token_type_ids"] = tt is not None
    ids_new, mask_new = ("input_ids", "attention_mask") if a.mode == "embedder" else ("pair_input_ids", "pair_attention_mask")
    # reference run of the original graph (also answers: is token_type_ids required?)
    rng = np.random.default_rng(3)
    x = rng.integers(1000, 2000, size=(2, 12)).astype(np.int64)
    mk = np.ones((2, 12), np.int64)
    mk[1, 9:] = 0
    feed = {ids: x, mask: mk, "token_type_ids": np.zeros((2, 12), np.int64)}
    try:
        ref = ort_run(a.src, feed)
    except Exception as e:  # keep going: the finding is the text
        ref = None
        meta["original_run_error"] = str(e)[:500]
    if tt:
        try:
            ort_run(a.src, {ids: x, mask: mk})
            meta["token_type_ids_required"] = False
        except Exception as e:
            meta["token_type_ids_required"] = True
            meta["without_token_type_ids_error"] = str(e)[:500]
    # edit
    rename(g, ids, "input_ids")
    rename(g, mask, "attention_mask")
    drop_token_type(g)
    out0 = g.output[0]
    if a.mode == "embedder":
        shp = desc(out0)["shape"]
        if len(shp) == 3:
            pool(m, out0.name, "attention_mask")
            dim = shp[-1]
            del g.output[:]
            g.output.append(helper.make_tensor_value_info("embedding", TensorProto.FLOAT, ["batch", dim]))
            meta["pooling_added"] = True
        else:
            rename(g, out0.name, "embedding")
            dim = shp[-1]
            meta["pooling_added"] = False
        meta["dim"] = dim
    else:
        rename(g, out0.name, "score")
        meta["score_shape"] = desc(g.output[0])["shape"]
    rename(g, "input_ids", ids_new)
    rename(g, "attention_mask", mask_new)
    try:
        onnx.checker.check_model(m)
        meta["checker"] = "ok"
    except Exception as e:
        meta["checker"] = str(e)[:300]
    if a.out:
        onnx.save(m, a.out)
    meta["new_inputs"] = [desc(v) for v in real_inputs(m.graph)]
    meta["new_outputs"] = [desc(v) for v in m.graph.output]
    # compare the edited graph with a numpy re-computation from the original
    try:
        got = ort_run(a.out, {ids_new: x, mask_new: mk})[0]
        meta["new_output_shape"] = list(got.shape)
        if ref is not None and a.mode == "embedder" and meta["pooling_added"]:
            h = ref[0] * mk[:, :, None]
            e = h.sum(1) / np.maximum(mk.sum(1, keepdims=True), 1e-9)
            e = e / np.linalg.norm(e, axis=1, keepdims=True)
            meta["max_abs_diff_vs_numpy_pooling"] = float(np.abs(e - got).max())
    except Exception as e:
        meta["new_run_error"] = str(e)[:500]
    show = lambda vs: "; ".join("%s %s %s" % (v["name"], v["dtype"], v["shape"]) for v in vs)  # noqa: E731
    print("stock file inputs : " + show(meta["original_inputs"]))
    print("stock file outputs: " + show(meta["original_outputs"]))
    if meta.get("token_type_ids_required"):
        print("the stock file refuses a request without token_type_ids; the prepared one feeds zeros inside the graph")
    if meta.get("pooling_added"):
        print("added: masked mean pooling and L2 normalisation (one vector for each sentence)")
    print("prepared inputs   : " + show(meta["new_inputs"]))
    print("prepared outputs  : " + show(meta["new_outputs"]))
    print("embedding width   : %s" % meta.get("dim"))
    if a.meta:
        json.dump(meta, open(a.meta, "w"), indent=1)
    if "new_run_error" in meta or "new_output_shape" not in meta:
        raise SystemExit("the edited graph does not run")


if __name__ == "__main__":
    main()
