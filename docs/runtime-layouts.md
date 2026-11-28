# Runtime tagged-value layout benchmark (issue #31)

Measured prototype for three candidate encodings of a tagged value in one
64-bit Diva machine word. This is research only: the default runtime was not
changed, and no C/C++ sources were added.

## Encodings

| Layout | Bits | Helper module |
| --- | --- | --- |
| `tag_high` | 16-bit tag in bits 48..63, 48-bit payload in bits 0..47 | `stdlib/std/layout.diva` |
| `nan_box` | quiet-NaN base `0x7ff8000000000000`, 4-bit tag in bits 47..50, 47-bit payload in bits 0..46 | `stdlib/std/layout.diva` |
| `slot_index` | 12-bit type tag in bits 52..63, 52-bit slot index in bits 0..51 | `stdlib/std/layout.diva` |

The NaN layout is a **bit-layout helper only**. Diva accepts `f32`/`f64` names
but has no floating-point representation or IEEE-754 conversion in the current
backend, so no word is ever reinterpreted as a double. The quiet bit at bit 51
is reserved, which is why the NaN payload is 47 bits rather than 48.

## Workload

`tools/layout_bench.diva` runs 1,000,000 iterations per layout. Each iteration
computes a repeating tag and slot, packs one word, stores it with `mem_set`,
loads it with `mem_get`, unpacks tag and payload/index, and accumulates a
checksum. Time comes from `std/time.diva` (`host_now_ns` via clock_gettime).

The `tag_high` and `nan_box` layouts use a contiguous 16-word ring. The
`slot_index` layout uses 16 descriptors at 64-byte strides. That models slot
reuse and cache-line padding; these are benchmark models only and are **not
wired into codegen**.

## Measured results

Best and median wall time over 10 process invocations on Linux
`7.0.0-43-generic x86_64`, 2026-11-28, using the self-hosted driver built from
the current `compiler/` tree and pure-ELF output:

| Layout | Best (ms) | Median (ms) | Best ops/s | Checksum |
| --- | ---: | ---: | ---: | ---: |
| `tag_high` | 19.25 | 21.18 | 51,959,798 | 18499984000000 |
| `nan_box` | 23.11 | 25.92 | 43,270,195 | 18499985000000 |
| `slot_index` | 18.81 | 22.29 | 53,170,178 | 10000000 |

The `nan_box` checksum is exactly 1,000,000 higher than `tag_high` because the
workload accumulates the box-identity check bit once per iteration. The slot
checksum sums type tags and slot indexes, not a payload.

Run the benchmark with:

```sh
DI_STDLIB_DIR="$PWD/stdlib" DIVA_NO_EXTERNAL=1 \
  DI_RUNTIME_O="$PWD/bootstrap/runtime-linux-amd64.o" \
  ./bootstrap/diva-linux-amd64 build "$PWD/compiler" /tmp/opencode/drv-runtime
DIVA_PURE_DRIVER=/tmp/opencode/drv-runtime sh tests/layouts.sh
```

## Tradeoffs

- `tag_high` is the simplest path: one shift, one mask, no reserved NaN bits,
  and the widest direct payload (48 bits). It had the best median time.
- `nan_box` preserves a double-shaped bit pattern for a future float
  representation, but costs a larger constant/mask path, gives up one payload
  bit to the quiet NaN bit, and was consistently the slowest here. It cannot be
  validated as a true NaN box until Diva has IEEE-754 conversion.
- `slot_index` has the fastest single run but a worse median than `tag_high`.
  Its win depends on a small reused arena and 64-byte padding; it moves the
  value out of the word and therefore needs real slot allocation/lifetime
  support before it is meaningful in the runtime.

## Recommendation

Keep the current-style tag-in-high-bits layout as the default runtime encoding.
Its median performance is at least as good as the alternatives here, it keeps
the full 48-bit payload, and it introduces no new representation constraints.
Revisit NaN boxing when Diva has a real float representation, and revisit slot
encoding only alongside allocator/GC and codegen work. These results are
microbenchmarks in the current interpreter/compiler and include call overhead
from `mem_get`/`mem_set`; they are not evidence of production runtime behavior.
