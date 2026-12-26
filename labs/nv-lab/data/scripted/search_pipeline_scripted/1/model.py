"""search_pipeline_scripted: the same four steps as the search_pipeline ensemble, written as code (BLS, business logic scripting).

BLS lets one Python model call other models of the same server from inside execute(). Read it next to the ensemble's
config.pbtxt: the order of the calls is the order of the ensemble's steps, but here the order is a few lines of Python, so
a branch, a loop or a retry is one more line. The price is a Python model in every request's path.
"""
import numpy as np
import triton_python_backend_utils as pb_utils


def call(model, inputs, outputs):
    """One BLS call: returns the named outputs as arrays, or raises with the server's message."""
    request = pb_utils.InferenceRequest(model_name=model, requested_output_names=outputs, inputs=inputs)
    response = request.exec()
    if response.has_error():
        raise RuntimeError("%s: %s" % (model, response.error().message()))
    return [pb_utils.get_output_tensor_by_name(response, n).as_numpy() for n in outputs]


class TritonPythonModel:
    def execute(self, requests):
        responses = []
        for request in requests:
            try:
                query = pb_utils.get_input_tensor_by_name(request, "query")
                ids, mask = call("query_tokenizer", [query], ["input_ids", "attention_mask"])
                (vec,) = call("embedder_trt", [pb_utils.Tensor("input_ids", ids), pb_utils.Tensor("attention_mask", mask)], ["embedding"])
                cand, pair_ids, pair_mask = call(
                    "index_lookup", [query, pb_utils.Tensor("embedding", vec.reshape(1, -1))],
                    ["passage_ids", "pair_input_ids", "pair_attention_mask"])
                if cand.size == 0 or int(cand[0]) < 0:
                    # A branch the ensemble cannot have: with nothing to rerank, skip the reranker and answer with the padding value -1.
                    cand = np.full((8,), -1, np.int64)
                    scores = np.zeros((8, 1), np.float32)
                else:
                    (scores,) = call("reranker", [pb_utils.Tensor("pair_input_ids", pair_ids), pb_utils.Tensor("pair_attention_mask", pair_mask)], ["score"])
                responses.append(pb_utils.InferenceResponse(output_tensors=[
                    pb_utils.Tensor("passage_ids", cand.astype(np.int64)), pb_utils.Tensor("scores", scores.astype(np.float32))]))
            except Exception as e:
                responses.append(pb_utils.InferenceResponse(error=pb_utils.TritonError(repr(e))))
        return responses
