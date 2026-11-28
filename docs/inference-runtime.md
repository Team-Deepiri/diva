# Pure-Diva inference runtime (issue #134)

The inference runtime executes the text ONNX graphs imported by issue #122
directly in the Diva compiler driver. It is implemented in pure Diva: the text
graph is parsed and validated by `compiler/src/onnx.diva`, and executed by
`stdlib/std/infer.diva` using Diva vectors and integer arithmetic. No Python,
ONNX Runtime, C/C++ source, or external native library is involved.

For the graph text format and ONNX-to-Diva naming, see [onnx-import.md](onnx-import.md).

## CLI

```text
diva infer <model.txt> [--print]
diva onnx-run <model.txt>
```

`diva infer` loads the graph, executes it, and exits `0` on success. It is quiet
by default; pass `--print` to print one line per declared output:

```text
y: 12 14 16 18
```

`diva onnx-run` uses the same executor and always prints outputs, preserving the
issue #122 behavior. Both commands share `cmd_infer_exec` in
`compiler/src/main.diva`, so there is no second execution path.

Load and execution errors are written to stderr with a non-zero exit status.
Missing files produce `error: cannot read ONNX text file`; invalid graphs print
the ONNX parser/validator errors; graphs with dynamic inputs are rejected by
the executor.

## API

`stdlib/std/infer.diva` exposes the runtime to Diva programs:

```text
model_load(path: str): int
model_run(model: int, inputs: int): int
model_output_count(model: int): int
model_output_name(model: int, index: int): str
model_output_len(model: int, outputs: int, index: int): int
model_output_value(model: int, outputs: int, index: int, position: int): int
model_print_outputs(model: int, outputs: int): int
model_free_outputs(outputs: int): int
model_free(model: int): int
```

A handle of `0` from `model_load` or `model_run` indicates failure. Callers own
the returned handles and should call `model_free_outputs(outputs)` and then
`model_free(model)` when finished. `tests/cases/inferencert/api.diva` is a
complete example.

`model_run` currently requires `inputs == 0`. Runtime input binding is not
implemented yet; a graph containing an `input` declaration is rejected even
when the caller passes `0`.

## Supported subset

- Text `.onnx.txt` graphs from issue #122 only; binary `.onnx` protobuf files,
  opsets, and attributes are not parsed.
- Integer tensors only, represented as Diva `int` (i64). Floating-point,
  boolean, quantization, and other ONNX data types are deferred.
- Rank 1 and rank 2 tensors with dimensions in `1..999`. Higher ranks are
  deferred.
- `Add`, `Mul`, `MatMul`, and `Relu`. `Add` and `Mul` require equal shapes;
  ONNX broadcasting is deferred. `MatMul` requires two rank-2 tensors with
  matching inner dimensions.
- Topologically ordered nodes, unique value names, and at least one declared
  `output`, as enforced by `onnx_validate`.

Execution allocates tensor vectors at load time for constants and one vector
per node output during `model_run`. The issue #134 goal of pre-allocating all
intermediates with zero hot-path allocation is deferred.

## Deferred work

- GPU execution, including CUDA/NVVM lowering and Jetson targets. The MLIR
  emitter can print Linalg-style output for inspection, but the inference
  runtime has no GPU device path.
- Dynamic and constant-only graph inputs, external weights, and sidecar data.
- Binary protobuf ONNX, floating-point types, broadcasting, higher ranks, and
  the remaining ONNX operators (`Conv`, `BatchNormalization`, `MaxPool`, `Gemm`,
  `Concat`, `Softmax`, `Reshape`).
- Large models (ResNet-50, MobileNet, BERT encoder), top-1 classification, and
  ONNX Runtime/TensorRT benchmark comparisons.

## Tests

`tests/inferencert.sh` checks the 2-node graph output, quiet and `--print`
modes, rank-2 `Relu`/`MatMul`, shared `onnx-run` behavior, the standalone Diva
API, load errors, deferred dynamic inputs, and that no Python executable is
invoked. The full repository suite remains `DIVA_TEST_FAST=1 bash tests/run.sh`.
