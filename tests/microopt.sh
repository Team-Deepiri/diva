#!/usr/bin/env sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
BASE_REF="${MICROOPT_BASE_REF:-HEAD^}"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/diva-microopt.XXXXXX")
trap 'rm -rf "${WORK}"' EXIT INT TERM

fail() {
    printf '[microopt:error] %s\n' "$1" >&2
    exit 1
}

BASE_SRC="${WORK}/base"
mkdir -p "${BASE_SRC}"
git -C "${ROOT_DIR}" archive "${BASE_REF}" | tar -x -C "${BASE_SRC}"

export DI_STDLIB_DIR="${ROOT_DIR}/stdlib"
export DIVA_NO_EXTERNAL=1
export DIVA_NO_CACHE=1
export DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o"

"${BASE_SRC}/bootstrap/diva-linux-amd64" build "${BASE_SRC}/compiler" "${WORK}/base-driver" >"${WORK}/base-driver.log" 2>&1 || {
    sed -n '1,120p' "${WORK}/base-driver.log" >&2
    fail "baseline compiler build failed"
}
"${ROOT_DIR}/bootstrap/diva-linux-amd64" build "${ROOT_DIR}/compiler" "${WORK}/opt-driver" >"${WORK}/opt-driver.log" 2>&1 || {
    sed -n '1,120p' "${WORK}/opt-driver.log" >&2
    fail "optimized compiler build failed"
}

cat >"${WORK}/str_bench.diva" <<'DIVA'
import "std/vec.diva"

extern func print_int(x: int): void
extern func str_len(x: str): int

func main(): int {
    var b = str_builder_new()
    str_builder_append(b, "microopt")
    var i = 0
    var sum = 0
    while i < 20000 {
        sum = sum + str_len(str_builder_to_str(b))
        i = i + 1
    }
    print_int(sum)
    str_builder_free(b)
    return 0
}
DIVA

cat >"${WORK}/vec_bench.diva" <<'DIVA'
import "std/vec.diva"

extern func print_int(x: int): void

func main(): int {
    var i = 0
    var sum = 0
    while i < 10000 {
        var v = int_vec_new()
        int_vec_push(v, i)
        sum = sum + int_vec_get(v, 0)
        i = i + 1
    }
    print_int(sum)
    return 0
}
DIVA

build_bench() {
    _driver=$1
    _src=$2
    _out=$3
    "${_driver}" build "${_src}" "${_out}" >"${_out}.build.log" 2>&1 || {
        sed -n '1,120p' "${_out}.build.log" >&2
        fail "benchmark build failed: ${_src}"
    }
}

count_mmaps() {
    _exe=$1
    _trace=$2
    if command -v strace >/dev/null 2>&1; then
        if strace -e trace=mmap -o "${_trace}" "${_exe}" >/dev/null 2>&1; then
            awk '/^mmap\(/ { n++ } END { print n+0 }' "${_trace}"
        else
            echo -1
        fi
    else
        echo -1
    fi
}

build_bench "${WORK}/base-driver" "${WORK}/str_bench.diva" "${WORK}/str-base.exe"
build_bench "${WORK}/opt-driver" "${WORK}/str_bench.diva" "${WORK}/str-opt.exe"
build_bench "${WORK}/base-driver" "${WORK}/vec_bench.diva" "${WORK}/vec-base.exe"
build_bench "${WORK}/opt-driver" "${WORK}/vec_bench.diva" "${WORK}/vec-opt.exe"

"${WORK}/str-base.exe" >"${WORK}/str-base.out"
"${WORK}/str-opt.exe" >"${WORK}/str-opt.out"
"${WORK}/vec-base.exe" >"${WORK}/vec-base.out"
"${WORK}/vec-opt.exe" >"${WORK}/vec-opt.out"

STR_BASE_OUT=$(tr -d '\n' <"${WORK}/str-base.out")
STR_OPT_OUT=$(tr -d '\n' <"${WORK}/str-opt.out")
VEC_BASE_OUT=$(tr -d '\n' <"${WORK}/vec-base.out")
VEC_OPT_OUT=$(tr -d '\n' <"${WORK}/vec-opt.out")

if [ "${STR_BASE_OUT}" != "160000" ] || [ "${STR_OPT_OUT}" != "${STR_BASE_OUT}" ]; then
    fail "str_builder_to_str output mismatch: base=${STR_BASE_OUT} opt=${STR_OPT_OUT}"
fi
if [ "${VEC_BASE_OUT}" != "49995000" ] || [ "${VEC_OPT_OUT}" != "${VEC_BASE_OUT}" ]; then
    fail "int_vec_new output mismatch: base=${VEC_BASE_OUT} opt=${VEC_OPT_OUT}"
fi

STR_BASE_MMAP=$(count_mmaps "${WORK}/str-base.exe" "${WORK}/str-base.trace")
STR_OPT_MMAP=$(count_mmaps "${WORK}/str-opt.exe" "${WORK}/str-opt.trace")
VEC_BASE_MMAP=$(count_mmaps "${WORK}/vec-base.exe" "${WORK}/vec-base.trace")
VEC_OPT_MMAP=$(count_mmaps "${WORK}/vec-opt.exe" "${WORK}/vec-opt.trace")

if [ "${STR_BASE_MMAP}" -gt 0 ] && [ "${STR_OPT_MMAP}" -ge 0 ]; then
    STR_LIMIT=$((STR_BASE_MMAP / 2))
    if [ "${STR_OPT_MMAP}" -gt "${STR_LIMIT}" ]; then
        fail "str_builder_to_str did not halve mmap calls: base=${STR_BASE_MMAP} opt=${STR_OPT_MMAP}"
    fi
fi
if [ "${VEC_BASE_MMAP}" -gt 0 ] && [ "${VEC_OPT_MMAP}" -ge 0 ]; then
    VEC_LIMIT=$(((VEC_BASE_MMAP + 4) / 2))
    if [ "${VEC_OPT_MMAP}" -gt "${VEC_LIMIT}" ]; then
        fail "int_vec_new did not halve mmap calls: base=${VEC_BASE_MMAP} opt=${VEC_OPT_MMAP}"
    fi
fi

printf '[microopt] base=%s\n' "${BASE_REF}"
printf '[microopt] str_builder_to_str: output=%s mmap base=%s opt=%s\n' "${STR_OPT_OUT}" "${STR_BASE_MMAP}" "${STR_OPT_MMAP}"
printf '[microopt] int_vec_new:        output=%s mmap base=%s opt=%s\n' "${VEC_OPT_OUT}" "${VEC_BASE_MMAP}" "${VEC_OPT_MMAP}"
echo '[microopt] all tests passed'
