#!/usr/bin/env bash
# Issue #133: zero-copy sensor frame pipeline foundation.
set -u

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "${ROOT_DIR}"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/diva-sensor.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

if [ -n "${DIVA_PURE_DRIVER:-}" ] && [ -x "${DIVA_PURE_DRIVER}" ]; then
  DRIVER="${DIVA_PURE_DRIVER}"
else
  DRIVER="${WORK}/driver"
  echo "[sensor] building driver from bootstrap seed"
  if ! ROOT_DIR="${ROOT_DIR}" DI_STDLIB_DIR="${ROOT_DIR}/stdlib" DIVA_NO_EXTERNAL=1 \
       DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o" \
       timeout 900 "${ROOT_DIR}/bootstrap/diva-linux-amd64" build compiler "${DRIVER}" \
       >"${WORK}/driver-build.log" 2>&1; then
    sed -n '1,60p' "${WORK}/driver-build.log" >&2
    echo "[sensor] driver build failed" >&2
    exit 1
  fi
fi

echo "[sensor] DRIVER=${DRIVER}"

total=0
failed=0
fail() {
  failed=$((failed + 1))
  echo "[sensor] FAIL $1" >&2
}

run_env() {
  DI_STDLIB_DIR="${ROOT_DIR}/stdlib" DIVA_NO_EXTERNAL=1 \
    DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o" "$@"
}

build() {
  if ! run_env timeout 120 "${DRIVER}" build "$1" "$2" >"${WORK}/build.log" 2>&1; then
    sed -n '1,60p' "${WORK}/build.log" >&2
    return 1
  fi
  return 0
}

check_case() {
  name=$1
  src=$2
  want=$3
  total=$((total + 1))
  exe="${WORK}/${name}.exe"
  if ! build "${src}" "${exe}"; then
    fail "${name} (build)"
    return 0
  fi
  out=$(timeout 60 "${exe}" </dev/null 2>&1) || true
  if [ "$out" != "$want" ]; then
    fail "${name} (output)"
    printf '[sensor] expected:\n%s\n[sensor] actual:\n%s\n' "$want" "$out" >&2
    return 0
  fi
  echo "[sensor] OK ${name}"
}

cat > "${WORK}/fifo_order.diva" <<'DIV'
import "std/io.diva"
import "std/mem.diva"
import "std/sensor.diva"

func make_frame(seq: int): int {
    var p = mem_alloc(8)
    mem_set(p, 0, seq * 10 + 7)
    return frame_new(p, 1, 1000 + seq, seq)
}

func main(): int {
    var r = ring_new(3)
    print_int(ring_len(r))
    print_int(ring_push(r, make_frame(1)))
    print_int(ring_push(r, make_frame(2)))
    print_int(ring_push(r, make_frame(3)))
    print_int(ring_len(r))
    var i = 0
    while i < 3 {
        var f = ring_pop(r)
        print_int(frame_seq(f))
        print_int(frame_timestamp_ns(f))
        print_int(frame_sample(f, 0))
        frame_release(f)
        i = i + 1
    }
    print_int(ring_len(r))
    ring_free(r)
    return 0
}
DIV
check_case fifo_order "${WORK}/fifo_order.diva" $'0\n0\n0\n0\n3\n1\n1001\n17\n2\n1002\n27\n3\n1003\n37\n0'

cat > "${WORK}/wraparound.diva" <<'DIV'
import "std/io.diva"
import "std/mem.diva"
import "std/sensor.diva"

func make_frame(data: int, seq: int): int {
    mem_set(data, 0, seq * 10 + 1)
    return frame_new(data, 1, 500 + seq, seq)
}

func main(): int {
    var r = ring_new(3)
    var p1 = mem_alloc(8)
    var p2 = mem_alloc(8)
    var p3 = mem_alloc(8)
    var p4 = mem_alloc(8)
    ring_push(r, make_frame(p1, 1))
    ring_push(r, make_frame(p2, 2))
    ring_push(r, make_frame(p3, 3))
    var first = ring_pop(r)
    print_int(frame_seq(first))
    frame_release(first)
    ring_push(r, make_frame(p4, 4))
    print_int(ring_len(r))
    var extra_data = mem_alloc(8)
    var extra = make_frame(extra_data, 5)
    print_int(ring_push(r, extra))
    frame_release(extra)
    var i = 0
    while i < 3 {
        var f = ring_pop(r)
        print_int(frame_seq(f))
        if frame_seq(f) == 4 {
            print_int(frame_data_ptr(f) == p4)
        }
        frame_release(f)
        i = i + 1
    }
    print_int(ring_len(r))
    ring_free(r)
    return 0
}
DIV
check_case wraparound "${WORK}/wraparound.diva" $'1\n3\n1\n2\n3\n4\n1\n0'

cat > "${WORK}/timestamps_sequence.diva" <<'DIV'
import "std/io.diva"
import "std/sensor.diva"

func main(): int {
    sensor_sim_reset()
    var r = ring_new(4)
    var i = 0
    while i < 4 {
        ring_push(r, sensor_sim_next())
        i = i + 1
    }
    print_int(ring_len(r))
    i = 0
    while i < 4 {
        var f = ring_pop(r)
        print_int(frame_seq(f))
        print_int(frame_timestamp_ns(f))
        if i == 0 {
            print_int(frame_sample(f, 2))
        }
        frame_release(f)
        i = i + 1
    }
    print_int(ring_len(r))
    ring_free(r)
    return 0
}
DIV
check_case timestamps_sequence "${WORK}/timestamps_sequence.diva" $'4\n0\n1000000000\n90\n1\n1033333333\n2\n1066666666\n3\n1099999999\n0'

cat > "${WORK}/filter_median3.diva" <<'DIV'
import "std/io.diva"
import "std/mem.diva"
import "std/sensor.diva"

func main(): int {
    var p = mem_alloc(40)
    mem_set(p, 0, 10)
    mem_set(p, 1, 20)
    mem_set(p, 2, 90)
    mem_set(p, 3, 20)
    mem_set(p, 4, 10)
    var f = frame_new(p, 5, 777, 42)
    var before = frame_data_ptr(f)
    print_int(filter_median3(f))
    print_int(frame_data_ptr(f) == before)
    var i = 0
    while i < 5 {
        print_int(frame_sample(f, i))
        i = i + 1
    }
    print_int(frame_timestamp_ns(f))
    print_int(frame_seq(f))
    frame_release(f)
    return 0
}
DIV
check_case filter_median3 "${WORK}/filter_median3.diva" $'0\n1\n10\n20\n20\n20\n10\n777\n42'

cat > "${WORK}/filter_chain.diva" <<'DIV'
import "std/io.diva"
import "std/sensor.diva"

func main(): int {
    sensor_sim_reset()
    var f = sensor_sim_next()
    var before = frame_data_ptr(f)
    print_int(filter_ema(f, 101))
    print_int(frame_sample(f, 2))
    print_int(filter_chain(f))
    print_int(frame_data_ptr(f) == before)
    var i = 0
    while i < 5 {
        print_int(frame_sample(f, i))
        i = i + 1
    }
    print_int(frame_timestamp_ns(f))
    print_int(frame_seq(f))
    frame_release(f)
    return 0
}
DIV
check_case filter_chain "${WORK}/filter_chain.diva" $'1\n90\n0\n1\n10\n15\n17\n18\n14\n1000000000\n0'

cat > "${WORK}/throughput.diva" <<'DIV'
import "std/io.diva"
import "std/sensor.diva"

func main(): int {
    sensor_sim_reset()
    var r = ring_new(32)
    var bad = 0
    var checksum = 0
    var i = 0
    while i < 10000 {
        var f = sensor_sim_next()
        var data = frame_data_ptr(f)
        if ring_push(r, f) != 0 {
            bad = 1
        }
        var g = ring_pop(r)
        if frame_seq(g) != i {
            bad = 1
        }
        if frame_data_ptr(g) != data {
            bad = 1
        }
        filter_chain(g)
        checksum = checksum + frame_sample(g, 2)
        frame_release(g)
        i = i + 1
    }
    print_int(i)
    print_int(bad)
    print_int(checksum)
    print_int(ring_len(r))
    ring_free(r)
    return 0
}
DIV

total=$((total + 1))
if ! build "${WORK}/throughput.diva" "${WORK}/throughput.exe"; then
  fail "throughput (build)"
else
  start_ns=$(date +%s%N)
  out=$(timeout 180 "${WORK}/throughput.exe" </dev/null 2>&1)
  rc=$?
  end_ns=$(date +%s%N)
  elapsed_ms=$(((end_ns - start_ns) / 1000000))
  want=$'10000\n0\n500120000\n0'
  if [ "${rc}" != 0 ]; then
    fail "throughput (exit ${rc})"
  elif [ "$out" != "$want" ]; then
    fail "throughput (output)"
    printf '[sensor] expected:\n%s\n[sensor] actual:\n%s\n' "$want" "$out" >&2
  else
    mapfile -t throughput_lines <<< "$out"
    echo "[sensor] OK throughput (${elapsed_ms} ms, 10000 frames, checksum ${throughput_lines[2]})"
  fi
fi

printf '[sensor] %d/%d passed\n' "$((total - failed))" "$total"
if [ "${failed}" -ne 0 ]; then
  exit 1
fi
echo "[sensor] all tests passed"
