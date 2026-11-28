#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "${ROOT_DIR}"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/diva-inferencert.XXXXXX")"
cleanup() {
    rm -rf "${WORK}"
}
trap cleanup EXIT INT TERM

fail() {
    failed=$((failed + 1))
    printf '[inferencert] FAIL %s\n' "$1" >&2
}

has_line() {
    if ! grep -Fq -- "$2" "$1"; then
        fail "missing '$2'"
    fi
}

if ! command -v timeout >/dev/null 2>&1; then
    fail "timeout is required"
    exit 1
fi

DRIVER="${DIVA_PURE_DRIVER:-}"
if [ -z "${DRIVER}" ] || [ ! -x "${DRIVER}" ]; then
    DRIVER="${WORK}/driver"
    printf '[inferencert] building driver from bootstrap seed\n'
    if ! ROOT_DIR="${ROOT_DIR}" DI_STDLIB_DIR="${ROOT_DIR}/stdlib" DIVA_NO_EXTERNAL=1 \
         DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o" \
         timeout 900 "${ROOT_DIR}/bootstrap/diva-linux-amd64" build "${ROOT_DIR}/compiler" "${DRIVER}" \
         >"${WORK}/driver-build.log" 2>&1; then
        sed -n '1,80p' "${WORK}/driver-build.log" >&2
        fail "driver build failed"
        exit 1
    fi
fi

printf '[inferencert] DRIVER=%s\n' "${DRIVER}"

run_env() {
    DI_STDLIB_DIR="${ROOT_DIR}/stdlib" DIVA_NO_EXTERNAL=1 \
      DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o" "$@"
}

CASES="${ROOT_DIR}/tests/cases/inferencert"
total=0
failed=0

total=$((total + 1))
if ! run_env timeout 60 "${DRIVER}" infer "${CASES}/two_nodes.txt" --print \
      >"${WORK}/infer.out" 2>"${WORK}/infer.err"; then
    fail "infer --print exit"
    sed -n '1,40p' "${WORK}/infer.err" >&2
else
    has_line "${WORK}/infer.out" 'y: 12 14 16 18'
    printf '[inferencert] OK   two-node graph execution\n'
fi

total=$((total + 1))
if ! run_env timeout 60 "${DRIVER}" infer "${CASES}/two_nodes.txt" \
      >"${WORK}/quiet.out" 2>"${WORK}/quiet.err"; then
    fail "infer quiet exit"
    sed -n '1,40p' "${WORK}/quiet.err" >&2
else
    if [ -s "${WORK}/quiet.out" ]; then
        fail "infer without --print wrote output"
    fi
    if [ -s "${WORK}/quiet.err" ]; then
        fail "infer without --print wrote to stderr"
    fi
    printf '[inferencert] OK   quiet execution without --print\n'
fi

total=$((total + 1))
if ! run_env timeout 60 "${DRIVER}" infer "${CASES}/relu_matmul.txt" --print \
      >"${WORK}/ops.out" 2>"${WORK}/ops.err"; then
    fail "relu/matmul exit"
    sed -n '1,40p' "${WORK}/ops.err" >&2
else
    has_line "${WORK}/ops.out" 'r: 0 2 0 4'
    has_line "${WORK}/ops.out" 'z: 19 22 43 50'
    printf '[inferencert] OK   rank-2 Relu and MatMul execution\n'
fi

total=$((total + 1))
if ! run_env timeout 60 "${DRIVER}" onnx-run "${CASES}/two_nodes.txt" \
      >"${WORK}/onnx-run.out" 2>"${WORK}/onnx-run.err"; then
    fail "onnx-run exit"
    sed -n '1,40p' "${WORK}/onnx-run.err" >&2
else
    has_line "${WORK}/onnx-run.out" 'y: 12 14 16 18'
    printf '[inferencert] OK   onnx-run shares the inference runtime\n'
fi

total=$((total + 1))
if ! run_env timeout 300 "${DRIVER}" build "${CASES}/api.diva" "${WORK}/api.exe" \
      >"${WORK}/api-build.log" 2>&1; then
    fail "API program build"
    sed -n '1,60p' "${WORK}/api-build.log" >&2
else
    set +e
    timeout 60 "${WORK}/api.exe" >"${WORK}/api.out" 2>"${WORK}/api.err"
    api_rc=$?
    set -e
    if [ "${api_rc}" -ne 0 ]; then
        fail "API program exit ${api_rc}"
        sed -n '1,40p' "${WORK}/api.err" >&2
    else
        has_line "${WORK}/api.out" 'y: 12 14 16 18'
        printf '[inferencert] OK   model_load/model_run/model_free API\n'
    fi
fi

total=$((total + 1))
set +e
run_env timeout 60 "${DRIVER}" infer "${CASES}/missing.txt" --print \
  >"${WORK}/missing.out" 2>"${WORK}/missing.err"
missing_rc=$?
set -e
if [ "${missing_rc}" -eq 0 ]; then
    fail "missing model (expected non-zero exit)"
else
    has_line "${WORK}/missing.err" 'error: cannot read ONNX text file'
    printf '[inferencert] OK   missing model load error\n'
fi

total=$((total + 1))
set +e
run_env timeout 60 "${DRIVER}" infer "${CASES}/bad_graph.txt" --print \
  >"${WORK}/bad.out" 2>"${WORK}/bad.err"
bad_rc=$?
set -e
if [ "${bad_rc}" -eq 0 ]; then
    fail "invalid graph (expected non-zero exit)"
else
    has_line "${WORK}/bad.err" 'Add shape mismatch'
    printf '[inferencert] OK   invalid graph load error\n'
fi

total=$((total + 1))
set +e
run_env timeout 60 "${DRIVER}" infer "${CASES}/dynamic_input.txt" --print \
  >"${WORK}/dynamic.out" 2>"${WORK}/dynamic.err"
dynamic_rc=$?
set -e
if [ "${dynamic_rc}" -eq 0 ]; then
    fail "dynamic input (expected non-zero exit)"
else
    has_line "${WORK}/dynamic.err" 'runtime inputs are deferred'
    printf '[inferencert] OK   dynamic inputs deferred\n'
fi

total=$((total + 1))
MARKER="${WORK}/python-invoked"
mkdir -p "${WORK}/no-python"
for name in python python3 python3.11 python3.12; do
    printf '%s\n' '#!/bin/sh' "printf used > '${MARKER}'" 'exit 99' \
      >"${WORK}/no-python/${name}"
    chmod +x "${WORK}/no-python/${name}"
done
set +e
env PATH="${WORK}/no-python:${PATH}" DI_STDLIB_DIR="${ROOT_DIR}/stdlib" DIVA_NO_EXTERNAL=1 \
  DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o" \
  timeout 60 "${DRIVER}" infer "${CASES}/two_nodes.txt" --print \
  >"${WORK}/no-python.out" 2>"${WORK}/no-python.err"
no_python_rc=$?
set -e
if [ "${no_python_rc}" -ne 0 ]; then
    fail "inference with Python hidden (exit ${no_python_rc})"
    sed -n '1,40p' "${WORK}/no-python.err" >&2
elif [ -e "${MARKER}" ]; then
    fail "Python was invoked during inference"
else
    has_line "${WORK}/no-python.out" 'y: 12 14 16 18'
    printf '[inferencert] OK   no Python invocation\n'
fi

printf '[inferencert] total=%s failed=%s\n' "${total}" "${failed}"
[ "${failed}" -eq 0 ]
printf '[inferencert] all tests passed\n'
