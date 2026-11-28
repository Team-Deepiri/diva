#!/usr/bin/env sh
# Issue #31: tagged-value layout round trips and benchmark smoke test.
#
# Usage (repo root):
#   sh tests/layouts.sh
# Optional: DIVA_PURE_DRIVER=/path/to/diva to reuse a freshly built driver.
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "${ROOT_DIR}"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/diva-layouts.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

if [ -n "${DIVA_PURE_DRIVER:-}" ] && [ -x "${DIVA_PURE_DRIVER}" ]; then
  DRIVER="${DIVA_PURE_DRIVER}"
else
  DRIVER="${WORK}/driver"
  echo "[layouts] building driver from bootstrap seed"
  if ! ROOT_DIR="${ROOT_DIR}" DI_STDLIB_DIR="${ROOT_DIR}/stdlib" DIVA_NO_EXTERNAL=1 \
       DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o" \
       timeout 600 "${ROOT_DIR}/bootstrap/diva-linux-amd64" build compiler "${DRIVER}" \
       >"${WORK}/driver-build.log" 2>&1; then
    sed -n '1,60p' "${WORK}/driver-build.log" >&2
    echo "[layouts] driver build failed" >&2
    exit 1
  fi
fi

echo "[layouts] DRIVER=${DRIVER}"

export DI_STDLIB_DIR="${ROOT_DIR}/stdlib"
export DIVA_NO_EXTERNAL=1
export DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o"

total=0
failed=0
fail() {
  failed=$((failed + 1))
  echo "[layouts] FAIL $1" >&2
}

if ! timeout 120 "${DRIVER}" build "${ROOT_DIR}/tools/layout_bench.diva" "${WORK}/bench.exe" \
    >"${WORK}/bench-build.log" 2>&1; then
  sed -n '1,60p' "${WORK}/bench-build.log" >&2
  fail "benchmark build"
  echo "[layouts] total=${total} failed=${failed}"
  exit 1
fi

set +e
timeout 120 "${WORK}/bench.exe" >"${WORK}/bench.out" 2>&1
bench_rc=$?
set -e
if [ "${bench_rc}" -ne 0 ]; then
  sed -n '1,60p' "${WORK}/bench.out" >&2
  fail "benchmark exit ${bench_rc}"
  echo "[layouts] total=${total} failed=${failed}"
  exit 1
fi

sed -n '1,20p' "${WORK}/bench.out"

total=$((total + 1))
if ! grep -Fx "ROUNDTRIP high=ok nan=ok slot=ok" "${WORK}/bench.out" >/dev/null; then
  fail "roundtrip summary"
else
  echo "[layouts] OK   roundtrips"
fi

for layout in tag_high nan_box slot_index; do
  total=$((total + 1))
  if ! grep -Eq "^BENCH layout=${layout} ops=1000000 ns=[1-9][0-9]* ops_per_s=[1-9][0-9]* checksum=[0-9]+$" \
       "${WORK}/bench.out"; then
    fail "${layout} timing line"
  else
    echo "[layouts] OK   ${layout}"
  fi
done

total=$((total + 1))
if ! grep -Eq "^SUMMARY best=(tag_high|nan_box|slot_index) ns=[1-9][0-9]* ops=1000000$" \
     "${WORK}/bench.out"; then
  fail "benchmark summary"
else
  echo "[layouts] OK   summary"
fi

echo "[layouts] total=${total} failed=${failed}"
[ "${failed}" -eq 0 ]
