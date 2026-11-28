#!/usr/bin/env sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK="$(mktemp -d "${TMPDIR:-/tmp}/diva-grammar.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

REPL="${WORK}/grammar_repl"
CALC="${ROOT_DIR}/grammars/calc.grammar"
CALC_LOW="${ROOT_DIR}/grammars/calc_mul_low.grammar"

if ! env ROOT_DIR="${ROOT_DIR}" DI_STDLIB_DIR="${ROOT_DIR}/stdlib" DIVA_NO_EXTERNAL=1 \
     DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o" \
     timeout 900 "${ROOT_DIR}/bootstrap/diva-linux-amd64" \
     build "${ROOT_DIR}/tools/grammar_repl.diva" "${REPL}" >"${WORK}/build.log" 2>&1; then
    cat "${WORK}/build.log" >&2
    echo "[grammar] build failed" >&2
    exit 1
fi

total=0
failed=0

fail() {
    failed=$((failed + 1))
    echo "[grammar] FAIL $1" >&2
}

assert_line() {
    if ! grep -F -- "$2" "$1" >/dev/null 2>&1; then
        fail "missing '$2'"
        cat "$1" >&2
    fi
}

check_case() {
    _name=$1
    _grammar=$2
    _expr=$3
    _ast=$4
    _value=$5
    total=$((total + 1))
    if ! env DI_STDLIB_DIR="${ROOT_DIR}/stdlib" DIVA_NO_EXTERNAL=1 \
         DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o" \
         timeout 60 "${REPL}" "${_grammar}" "${_expr}" >"${WORK}/out" 2>"${WORK}/err"; then
        fail "${_name} (exit status)"
        cat "${WORK}/err" >&2
        return 0
    fi
    assert_line "${WORK}/out" "${_ast}"
    assert_line "${WORK}/out" "value: ${_value}"
    if [ -s "${WORK}/err" ]; then
        fail "${_name} (unexpected stderr)"
        cat "${WORK}/err" >&2
    fi
    echo "[grammar] OK   ${_name}"
}

expect_error() {
    _name=$1
    _expr=$2
    _needle=$3
    total=$((total + 1))
    if env DI_STDLIB_DIR="${ROOT_DIR}/stdlib" DIVA_NO_EXTERNAL=1 \
         DI_RUNTIME_O="${ROOT_DIR}/bootstrap/runtime-linux-amd64.o" \
         timeout 60 "${REPL}" "${CALC}" "${_expr}" >"${WORK}/out" 2>"${WORK}/err"; then
        fail "${_name} (expected non-zero exit)"
        cat "${WORK}/out" >&2
        return 0
    fi
    assert_line "${WORK}/err" "${_needle}"
    echo "[grammar] OK   ${_name}"
}

check_case precedence-default "${CALC}" '2+3*4' '(add 2 (mul 3 4))' 14
check_case precedence-data-change "${CALC_LOW}" '2+3*4' '(mul (add 2 3) 4)' 20
check_case paren-override "${CALC}" '(2+3)*4' '(mul (add 2 3) 4)' 20
check_case left-associativity "${CALC}" '10-3-2' '(sub (sub 10 3) 2)' 5
check_case division "${CALC}" '8/2' '(div 8 2)' 4
check_case whitespace "${CALC}" '  2 * ( 3 + 4 )  ' '(mul 2 (add 3 4))' 14

expect_error syntax-error '1+' 'parse: expected expression'
expect_error lexical-error '1 @ 2' 'lex: unexpected character'
expect_error trailing-tokens '1 2' 'parse: trailing tokens'

echo "[grammar] total=${total} failed=${failed}"
[ "${failed}" -eq 0 ]
