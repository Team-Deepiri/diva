# Issue #16 micro-optimization: skip redundant fixed-map probes

## Outcome

Implemented. The handle table (HT) map now reserves a flag page. Once a flag is set, hot paths skip the redundant `MAP_FIXED_NOREPLACE` probes that used to run on every call.

- `str_builder_to_str`: skips the string-arena (STRA) probe when `STRA_READY` is set. A valid builder handle implies the HT page is already mapped, so the flag can be read safely.
- `int_vec_new`: keeps the single HT probe needed to reach the HT flag page, then skips the AST-arena (ASTA) probe when `ASTA_READY` is set.
- `str_builder_new`: HT map grown to `0x801000` so both flags live in the anonymous, zero-initialized flag page at `HT_BASE + 0x800000`.

Flags use plain stores, matching the prior unmerged prototype (`837dd86`). No C/C++ sources were added. No `break` or `continue` was introduced in Diva code.

## Why the issue was still open

`origin/joe_black/feat/fixed-noreplace` contained commit `837dd86` with a to_str-only version of this fix, but it was not an ancestor of main (`git merge-base --is-ancestor 837dd86 origin/main` exits `1`). Current main still had per-call probes in `pure_str_builder_to_str.s`, `pure_int_vec_new.s`, `pure_str_builder_new.s`, `pure_int_to_str.s`, and `pure_str_slice.s`. This change implements the fix on main and extends it to `int_vec_new`.

Per-call probes in `pure_int_to_str.s` and `pure_str_slice.s` were deliberately left unchanged: those helpers can run before any HT map exists, so reading the flag page there would fault.

## Evidence

`tests/microopt.sh` builds the pre-change compiler from `MICROOPT_BASE_REF` (default `HEAD^`) and the current compiler from the worktree, then builds the same two benchmark programs with both drivers and counts `mmap` calls with `strace`.

Measured on this worktree:

| Workload | Calls | Output | Baseline mmap | Optimized mmap |
| --- | ---: | ---: | ---: | ---: |
| `str_builder_to_str` loop | 20000 | `160000` | `20002` | `3` |
| `int_vec_new` + push/get loop | 10000 | `49995000` | `20000` | `10001` |

The string loop drops from one failed arena probe per call to three startup maps total. The vector loop drops from two failed probes per call to one retained HT probe per call.

Reproduce:

```sh
sh tests/microopt.sh
DIVA_TEST_FAST=1 timeout 1500 bash tests/run.sh
python3 scripts/check-pure-mmap-math.py .
```

`check-pure-mmap-math.py` validates blob length against the emitted return size and the arena/flag constants: id 9 = `381`, id 14 = `198`, id 17 = `256`.

## Files changed

- `compiler/res/pure_str_builder_new.s`
- `compiler/res/pure_str_builder_to_str.s`
- `compiler/res/pure_int_vec_new.s`
- `compiler/src/pure_elf_builtins.diva`
- `compiler/src/codegen_x86.diva`
- `tests/microopt.sh`
- `docs/microopt-16.md`
