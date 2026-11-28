#!/usr/bin/env sh
# Issue #132: robotics PID controller and simulated sensor/actuator FFI.
# Self-contained: builds a driver from the bootstrap seed unless DIVA_PURE_DRIVER is set.
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "${ROOT_DIR}"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/diva-robotics.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

if [ -n "${DIVA_PURE_DRIVER:-}" ] && [ -x "${DIVA_PURE_DRIVER}" ]; then
  DRIVER="${DIVA_PURE_DRIVER}"
else
  DRIVER="${WORK}/driver"
  echo "[robotics] building driver from bootstrap seed"
  if ! ROOT_DIR="${ROOT_DIR}" DI_STDLIB_DIR="${ROOT_DIR}/stdlib" DIVA_NO_EXTERNAL=1 \
       DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o" \
       timeout 900 "${ROOT_DIR}/bootstrap/diva-linux-amd64" build compiler "${DRIVER}" \
       >"${WORK}/driver-build.log" 2>&1; then
    sed -n '1,60p' "${WORK}/driver-build.log" >&2
    echo "[robotics] driver build failed" >&2
    exit 1
  fi
fi

echo "[robotics] DRIVER=${DRIVER}"

export DI_STDLIB_DIR="${ROOT_DIR}/stdlib"
export DIVA_NO_EXTERNAL=1
export DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o"

total=0
failed=0

fail() {
  failed=$((failed + 1))
  echo "[robotics] FAIL $1" >&2
}

check_rc() {
  _name=$1
  _src=$2
  _want=$3
  total=$((total + 1))
  _exe="${WORK}/${_name}.exe"
  if ! timeout 60 "${DRIVER}" build "${_src}" "${_exe}" >"${WORK}/${_name}.build.log" 2>&1; then
    fail "${_name} (build)"
    sed -n '1,60p' "${WORK}/${_name}.build.log" >&2
    return 0
  fi
  set +e
  timeout 60 "${_exe}" </dev/null >"${WORK}/${_name}.out" 2>&1
  _rc=$?
  set -e
  if [ "${_rc}" -ne "${_want}" ]; then
    fail "${_name} (exit ${_rc}, want ${_want})"
    sed -n '1,40p' "${WORK}/${_name}.out" >&2
    return 0
  fi
  echo "[robotics] OK   ${_name}"
}

CASES="${ROOT_DIR}/tests/cases/robotics"

check_rc pid_convergence  "${CASES}/pid_convergence.diva"  0
check_rc reset_behavior   "${CASES}/reset_behavior.diva"   0
check_rc actuator_writes  "${CASES}/actuator_writes.diva"  0
check_rc ffi_contract     "${CASES}/ffi_contract.diva"     0

total=$((total + 1))
if ! timeout 60 "${DRIVER}" parse "${ROOT_DIR}/stdlib/std/robot_ffi.diva" \
     >"${WORK}/robot-ffi.parse.log" 2>&1; then
  fail "robot_ffi (parse)"
  sed -n '1,40p' "${WORK}/robot-ffi.parse.log" >&2
else
  echo "[robotics] OK   robot_ffi (contract declarations parse)"
fi

total=$((total + 1))
if ! timeout 60 "${DRIVER}" build "${ROOT_DIR}/examples/robot_loop.diva" \
     "${WORK}/robot-loop.exe" >"${WORK}/robot-loop.build.log" 2>&1; then
  fail "robot_loop (build)"
  sed -n '1,60p' "${WORK}/robot-loop.build.log" >&2
else
  if ! timeout 60 "${WORK}/robot-loop.exe" >"${WORK}/robot-loop.out" 2>&1; then
    fail "robot_loop (run)"
    sed -n '1,40p' "${WORK}/robot-loop.out" >&2
  else
    printf '23\n17\n31\n9\n36\n4\n38\n2\n39\n1\n40\n0\n40\n0\n41\n1\n' >"${WORK}/robot-loop.expected"
    if ! diff -u "${WORK}/robot-loop.expected" "${WORK}/robot-loop.out" >"${WORK}/robot-loop.diff" 2>&1; then
      fail "robot_loop (output)"
      sed -n '1,60p' "${WORK}/robot-loop.diff" >&2
    else
      echo "[robotics] OK   robot_loop (plant/error trace)"
    fi
  fi
fi

echo "[robotics] total=${total} failed=${failed}"
[ "${failed}" -eq 0 ]
echo "[robotics] all checks passed"
