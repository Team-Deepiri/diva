# Diva Language Spec

This document describes the current implemented surface of `Diva`.

## Overview

`Diva` is a compiled language with:

- `.diva` source files
- `diva` as the CLI command (install also provides `di` → `diva`)
- explicit function signatures
- `var` bindings with optional type annotations
- class-based data and methods
- arrays, ranges, imports, and straightforward control flow

## Design Direction

The current language direction is:

- readable brace-based syntax
- explicit types where they add clarity
- lightweight syntax for common code
- no required parentheses around `if` and `while` conditions
- simple lowering into LLVM IR and a native executable path

## File Extension

All `Diva` source files use the `.diva` extension.

Examples:

- `main.diva`
- `math.diva`
- `game_loop.diva`

## Program Structure

A minimal program looks like this:

```diva
extern func print_int(x: int): void

func main(): int {
    var x = 10
    print_int(x)
    return 0
}
```

## Keywords

- `func`
- `extern`
- `class`
- `enum`
- `var`
- `if`
- `else`
- `while`
- `flux`
- `in`
- `return`
- `true`
- `false`
- `match`
- `package`
- `import`
- `module`
- `pub`
- `use`
- `as`

## Types

Built-in types:

- `int`
- `bool`
- `str`
- `void`

Other supported type forms:

- arrays like `int[]`
- user-defined class names like `Point`
- user-defined enum names like `Color` (see [Enums](#enums))

## Declarations

### Functions

```diva
func add(a: int, b: int): int {
    return a + b
}
```

### External Functions

```diva
extern func print_str(x: str): void
```

An explicit C ABI can be given as a string. It may decorate a single
declaration or group several in a block:

```diva
extern "C" func print_str(x: str): void

extern "C" {
    func print_int(x: int): void
    func host_argc(): int
}
```

> Foundation status (#95): the ABI string is accepted and extern declarations
> are linked as before. `#[repr(C)]`, function-pointer types, variadics,
> `#[export_name]`, and `diva bindgen` are follow-ups.

Hosted runtime hooks currently exposed through `extern func` include:

- `print_int(x: int): void`
- `print_str(x: str): void`
- `print_hex(x: int): void`
- `write(fd: int, x: str): int`
- `exit(status: int): void`
- `abort(): void`

### Classes

Classes contain `var` fields and `func` methods:

```diva
class Counter {
    var value :: int

    func bump(amount: int): int {
        self.value = self.value + amount
        return self.value
    }
}
```

Current implementation note:

- class fields lower to struct-like fields
- methods lower to functions with an explicit receiver
- method calls use `obj.method(...)`

### Enums

An `enum` is a tagged union: a named type with an ordered set of variants.
Unit variants carry no data; payload variants carry one value of a declared
type. Variants are constructed by their bare name (`None`), or called with a
single argument (`Some(x)`), in the surrounding scope — no `Type::Variant`
qualifier is required.

```diva
enum Color { Red, Green, Blue }

enum Option[T] {
    None,
    Some(T)
}

var c: Color = Red
var n: Option[int] = Some(0)
```

Variants can also be constructed with their enum qualifier: `Enum::Variant`
for a unit variant, `Enum::Variant(payload)` for a payload variant. The
qualifier must name a declared enum, and the variant must belong to it.

```diva
var c: Color = Color::Blue
var n: Option[int] = Option::Some(0)
```

Supported on enum values (Issue #93, Phase 1):

- declaration and construction of unit and single-payload variants, bare or
  qualified (`Red`, `Color::Red`, `Some(0)`, `Option::Some(0)`)
- assignment, reassignment, and enum-typed parameters/returns
- equality against a variant, e.g. `o == None`, `c == Green`
- the `.tag` field, which reads the variant's declaration index as an `int`
  (`Red = 0`, `Green = 1`, …)
- the `.data` field, which reads the payload of a local enum binding (`0` for
  unit-only enums)
- generic parameter syntax `[T]` / `[T, E]`; parameters are parsed but not
  enforced in Phase 1

Runtime model: an enum binding in a local scope occupies two slots when its
enum declares a payload variant — the tag slot, then the payload slot — and a
single slot otherwise. Storing a variant writes the tag, plus the payload
when the variant has one; storing a unit variant resets the payload slot to
`0`.

Phase 1 limitations: outside a local binding an enum value is just its `int`
tag, so payloads are **not carried across a function boundary** — a parameter
or a return value carries the tag only, and the standard library's
`option_unwrap` still returns `0`. Equality compares tags. `match` expressions
can match variants (see [Match Expressions](#match-expressions)); `?`,
`map`/`and_then`, and niche optimization are not implemented yet.

The standard library ships ready-made `Option[T]` and `Result[T, E]` enums with
accessor helpers; see `stdlib/std/option.diva` and `stdlib/std/result.diva`.

## Variables

Use `var` for local bindings.

Type annotations are optional and use `::`.

Semicolons are optional statement and declaration terminators. They are still accepted for compatibility, but the recommended style is to leave them out.

```diva
var total = 0
var nums :: int[] = [1, 2, 3]
var point :: Point = Point { x: 3, y: 4 }
```

## Statements

Supported statements:

- variable declarations
- assignments
- field assignments
- index assignments
- expression statements
- `if` / `else`
- `while`
- `flux`
- `return`

## Expressions

Supported expressions:

- integer literals
- boolean literals
- string literals
- identifiers
- function calls
- method calls
- grouped expressions with `()`
- arithmetic: `+`, `-`, `*`, `/`
- comparisons: `==`, `!=`, `<`, `>`, `<=`, `>=`
- logic: `&`, `|`, `!`
- field access: `user.score`
- array indexing: `numbers[i]`
- object literals: `Point { x: 1, y: 2 }`
- array literals: `[1, 2, 3]`
- ranges: `0..5`
- `match` expressions
- casts: `x as i32`

### Casts

`expr as Type` converts a value to another numeric or boolean type:

```diva
let a: int = 3
let b: i32 = a as i32
let flag: bool = a as bool
```

`as` binds tighter than binary operators and looser than unary operators, so
`a as i32 * 2` parses as `(a as i32) * 2`.

Integer widths narrow and extend with sign/zero semantics: `as i8`/`i16`/`i32`
sign-extends from 8/16/32 bits, `as u8`/`u16`/`u32` zero-extends, and `i64`/
`u64` are identity. For example `300 as i8` is `44`, `-1 as u8` is `255`, and
`200 as i8` is `-56`.

> Foundation status (#86): integer narrowing/extension is implemented on the
> machine-word representation. `f32`/`f64` are accepted but still share the
> machine-word representation, so float casts are identity; width-aware storage
> and float representation are follow-ups. Assignment remains strict: crossing
> numeric/bool types requires an explicit `as`. See `docs/integer-widths.md`.

### Raw pointers

`&x` takes the address of a local variable, `*p` loads through a pointer, and
`*T` is the pointer type:

```diva
func main(): int {
    let x: int = 41;
    let p: *mut int = &x;
    unsafe {
        *p = 42;      // store through the pointer
        return *p;    // 42
    }
}
```

Raw dereferences (`*p`, `*p = v`) must appear inside an `unsafe { ... }` block;
taking an address (`&x`) does not. `*mut T` is an alias for `*T`, and `null`
with `p.is_null()` are supported. Because the grammar is newline-insensitive, a
statement that *begins* with `*` or `&` must be separated from the previous
statement with `;` (otherwise the token binds as multiplication / logical-and).

> Foundation status (#94): pointers address stack slots directly. `p.add(n)` and
> `p.sub(n)` offset by `n` machine-word elements (8 bytes each) and require an
> unsafe context. Element-width-aware scaling, provenance/aliasing analysis, and
> lifetime tracking are follow-ups. See `docs/unsafe-blocks.md` and
> `docs/pointer-arithmetic.md`.

### Structs

`struct` declares a value type; locals live on the stack, fields are read/written
with `.`, and assignment copies all fields:

```diva
struct Point {
    var x: int
    var y: int
}

func main(): int {
    let a: Point = Point { x: 1, y: 2 }
    let b: Point = a
    b.x = 9
    return a.x + b.x    // 10 (a is unchanged by mutating b)
}
```

> Foundation status (#87): flat structs (no nested fields yet), no struct
> parameters/returns, and `let`-field immutability is not enforced. See
> `docs/structs.md`.

Attributes may precede a top-level item. `#[repr(C)]` marks a C-compatible
layout and `#[repr(iN)]` sets an enum's integer representation:

```diva
#[repr(C)]
struct Header {
    var kind: int
    var len: int
}
```

> Foundation status (#95): attributes are parsed and validated; `repr(C)` is
> accepted (flat structs are already word layout) and `repr(iN)` is recorded
> syntactically. Stored attribute metadata, layout enforcement, and fn-pointer/
> variadic FFI are follow-ups. See `docs/repr-c.md`.

### References

`&T` and `&mut T` are reference types; `&x` / `&mut x` create a reference, and
reading a reference auto-dereferences:

```diva
func main(): int {
    let x: int = 41;
    let r: &int = &x;
    return r + 1        // 42
}
```

> Foundation status (#90): creation and read-through only. Borrow checking,
> lifetimes, `&mut` exclusivity, and field writes through references are
> deferred. See `docs/references.md`.

### Ownership and moves

Value types (structs) are moved on assignment; copy types (`int`, `bool`,
`str`, `text`) are copied. Using a moved value is an error until it is
reassigned:

```diva
let a: Point = Point { x: 1, y: 2 }
let b: Point = a        // moves `a`
b.x = 9                 // ok
// a.x                  // error: use of moved value 'a'
a = Point { x: 3, y: 4 } // reassignment revives `a`
```

> Foundation status (#88): local move checking only. Globals, returns-as-moves,
> partial moves, and control-flow-sensitive joins are deferred. See
> `docs/ownership.md`.

### Type inference

Untyped bindings and `if`/`match` expressions infer their type from context:

```diva
let n = add(2, 3)              // int, from the callee's return type
let m = if n > 0 { 1 } else { 0 }
```

> Foundation status (#96): local inference; no unification variables,
> generics, or polymorphic functions. Branch types must agree. See
> `docs/type-inference.md`.

### Trait objects

`dyn Trait` values dispatch a trait method to the concrete implementation:

```diva
let d: dyn Shape = Circle { r: 2 }
let a = d.area()
```

> Foundation status (#135): closed-set tag dispatch over known impls, single
> receiver word, identifier receivers only. No vtable ABI, dyn params/returns,
> or object-safety checking. See `docs/trait-objects.md`.

`match` is an expression: it picks an arm by pattern and yields that arm's
value. The scrutinee is any expression; each arm is a pattern, an optional
guard, and an arm expression.

```diva
var label = match status {
    0 => "idle",
    1 => "running",
    _ => "unknown",
}
```

Arms are tried top to bottom. The first arm whose pattern matches **and**
whose guard holds wins. A guard is written `if <expr>` after the pattern and
may read names the pattern binds:

```diva
var size = match n {
    x if x > 100 => "big",
    _ => "small",
}
```

### Patterns

| Pattern | Matches |
| --- | --- |
| `42`, `-1` | an `int` literal |
| `true`, `false` | a `bool` literal |
| `"text"` | a `str` literal |
| `_` | anything (the wildcard) |
| `x` | anything, binding the whole value to `x` |
| `Red` | a unit variant of the scrutinee's enum |
| `Color::Red` | the same, qualified with the enum name |
| `Opt::Some(x)` | a payload variant, binding its payload to `x` |

A bare name is a unit-variant pattern when the name is a declared variant of
the scrutinee's enum, and a whole-value binding otherwise. A name that names a
variant of a *different* enum is rejected as an unknown pattern.

### Exhaustiveness and reachability

The compiler rejects a `match` that can miss a case:

- over an enum, every variant must be covered — the error lists the missing
  variant names
- over a `bool`, both `true` and `false` must be covered
- over an `int` or `str`, a wildcard arm is required (there are too many
  values to enumerate)

An arm that can never run — one that follows an arm covering everything, or
one whose pattern is already covered by an earlier unguarded arm — is
rejected as an unreachable pattern.

All arms must agree on a type: a `match` has the type of its arms, and
mismatched arm types are rejected.

### Phase 1 limitations

- one level of destructuring: a payload variant binds its payload, but nested
  patterns inside a payload are not supported yet
- a payload can only be bound when the scrutinee is a local enum binding;
  Phase 1 does not carry enum payloads through expressions, so
  `match Opt::None { Opt::Some(x) => x }` is rejected
- a `match` on an enum needs a variant pattern, not a whole-value binding
- no `|` alternatives in a single pattern, and no range patterns

## Control Flow

Conditions do not require extra parentheses.

### If / Else

```diva
if score > 10 & ready {
    return 1
} else {
    return 0
}
```

### While

`while` supports an update clause:

```diva
while i < 5 => i = i + 1 {
    total = total + i
}
```

## Iteration

`flux` iterates over ranges and arrays.

```diva
flux value in 0..5 {
    print_int(value)
}
```

```diva
flux value in nums {
    print_int(value)
}
```

## Arrays

Array literals and indexing are supported today.

```diva
var values :: int[] = [3, 4, 5]
var second = values[1]
```

Array element assignment is also supported:

```diva
values[1] = 9
```

## Imports

Files may optionally declare a package at the top:

```diva
package imports_demo
```

Top-level imports can use relative `.diva` file paths:

```diva
import "math.diva"
```

Package manifests can also declare dependencies with `dep.<name> = "../path"` and import them by package name:

```diva
import "pkg/math_lib"
```

`pkg/<name>` resolves to that dependency package's manifest entry file.

Imports are resolved as a file graph and merged into a single program for semantic analysis and code generation.

### Modules (`module`, `pub`, `use`)

A source file may name its module and use path-based imports:

```diva
module math

pub func add(a: int, b: int): int {
    return a + b
}

use std::io
use std::io::*
pub use math::add
```

`module <name>` names the current module. `use a::b` imports a path; a trailing
`::*` imports all public symbols from that path. `pub` marks a declaration as
exported, including `pub use` re-exports.

> Foundation status (#97): `module`, `pub`, and `use` parse into the AST, but
> namespaces, per-symbol visibility enforcement, and re-export resolution are
> follow-ups. Today `module`/`use` nodes are skipped by sema and the IR builder,
> so a `pub` item behaves like an ordinary top-level item.

## Example

```diva
import "math.diva"

extern func print_int(x: int): void

func main(): int {
    var nums :: int[] = [1, 2, 3]

    flux value in nums {
        print_int(value)
    }

    print_int(twice(21))
    return 0
}
```

## Implemented Today

- `func` and `extern func`
- **Optimization passes (Issue #105):** conservative constant folding,
  algebraic simplification, and dead-code elimination run before codegen;
  inspect with `diva opt <file>` (and `diva opt --no-opt <file>`). See
  `docs/optimizations.md`.
- **CFG analysis (Issue #136):** `diva analyze <file>` builds a per-function
  control-flow graph, reports blocks/edges/unreachable instructions, and warns
  about unreachable code. See `docs/cfg-analysis.md`.
- **Atomics (Issue #98):** `atomic_load`, `atomic_store`, `atomic_add`,
  `atomic_xchg`, `atomic_cas`, and `fence` lower to real x86-64 atomic
  instructions and require an `unsafe` context. See `docs/atomics.md`.
- **SIMD vectors (Issue #99):** `vec4` with `vec4_splat`, `vec4_load`,
  `vec4_get`, `vec4_sum`, and lane-wise `+ - *`, lowered to scalar lanes.
  See `docs/simd.md`.
- **Inlining/LTO (Issue #116):** conservative whole-program IR inlining of
  small leaf functions; disable with `--no-inline`. See `docs/inlining.md`.
- **Incremental builds (Issue #115):** content-addressed whole-program build
  cache under `.diva-cache/`; disable with `--no-cache` or `DIVA_NO_CACHE=1`.
  See `docs/incremental.md`.
- **Typed MIR (Issue #100):** vreg type inference with optional `diva ir --types`;
  see `docs/typed-mir.md`.
- **Escape analysis (Issue #101):** `diva analyze --escape` classifies
  address-taken locals; see `docs/escape-analysis.md`.
- **Targets (Issue #108):** `--target <triple>`, `diva target list|current`;
  only `x86_64-linux-gnu` is implemented; see `docs/targets.md`.
- **Debug info (Issue #114):** DWARF line tables behind `--debug-info`/`-g`;
  see `docs/debug-info.md`.
- **Tensors (Issue #112):** `tensor<int, N>` / `tensor<int, N, M>` with
  `@cpu`/`@gpu` annotations, heap-backed descriptors, and get/set/len/rank
  builtins; see `docs/tensor-type.md`.
- **MLIR emitter (Issue #119):** `diva emit-mlir` lowers IR to textual MLIR;
  see `docs/mlir-architecture.md`.
- **Forward-mode AD (Issue #121):** `Dual` builtins, `#[differentiate]`, and
  `diva grad`; see `docs/autodiff.md`.
- **GPU kernels (Issue #117):** `kernel func` / `#[kernel]` with `launch`,
  `thread_idx()` and `block_idx()`; serial CPU fallback today. See
  `docs/gpu-kernels.md`.
- **Tensor op lowering (Issue #120):** `tensor_add`, `tensor_dot` and
  `tensor_matmul` with Linalg emission in `diva emit-mlir`; see
  `docs/linalg-lowering.md`.
- **ONNX import (Issue #122):** `onnx-check`, `onnx-run` and `onnx-mlir` for
  text-format graphs; see `docs/onnx-import.md`.
- **Inference runtime (Issue #134):** `std/infer` and `diva infer` execute the
  supported ONNX subset without Python; see `docs/inference-runtime.md`.
- **HTTP server (Issue #126):** `std/net` socket FFI and `std/http` request
  parsing/response building; see `docs/http-server.md`.
- **Standard library growth (Issue #127):** `std/sync`, `std/time`, `std/fs`,
  `std/process` and `std/fmt`; see `docs/stdlib.md`.
- **Tensor library (Issue #130):** `std/tensor` with zeros/eye/transpose/
  elementwise/matmul/reductions and a `vec4` elementwise path; see
  `docs/tensor-library.md`.
- **Robotics controller (Issue #132):** `std/robotics` fixed-point PID with
  simulated sensor/actuator FFI; see `docs/robotics.md`.
- **Sensor pipeline (Issue #133):** `std/sensor` zero-copy frame descriptors
  with ring buffers and filters; see `docs/sensor-pipeline.md`.
- **Runtime layout research (Issue #31):** tagged-value layout benchmark and
  recommendation; see `docs/runtime-layouts.md`.
- **Grammar-as-data spike (Issue #240):** table-driven tokenizer/precedence
  parser from plaintext grammars; see `docs/grammar-as-data.md`.
- **Micro-optimization (Issue #16):** one-time HT flag-page probes with
  measured loop improvements; see `docs/microopt-16.md`.
- explicit generic functions with call-site type arguments like `identity[int](7)`
- class declarations with methods
- `enum` declarations with unit and single-payload variants, bare-name and
  qualified (`Color::Red`) construction, `==` against variants, and `.tag` /
  `.data` reads (Issue #93 Phase 1); see `stdlib/std/option.diva` /
  `stdlib/std/result.diva`, `tests/enums.sh`, and `tests/optres.sh`
- **`match` expressions (Issue #91 Phase 1):** int/bool/str literal
  patterns, wildcard, whole-value binding, enum variant patterns (bare and
  qualified) with payload binding, guard clauses, exhaustiveness and
  reachability checking, and a typed match value; see `tests/match.sh` and
  `tests/cases/match/`
- `trait` declarations and `impl Trait for Type` validation
- **Native sema (Issue #53):** scoped symbol table (globals, funcs, locals); unknown identifiers rejected; call/generic-call arity; assign/return/binop type checks for `int`/`bool`/`str`; object-literal and method-call name lookup. Diagnostics use `path:line:col:` (Issue #54). See `tests/cases/sema/` and `tests/run-sema.sh`.
- `var` bindings with optional `::` type annotations
- `if` / `else`
- `while condition => update`
- `flux item in iterable`
- primitive types: `int`, `bool`, `str`, `void`
- arrays as `int[]` (fixed-size stack arrays)
- slices as `[T]` (heap-backed, `s.len`, `s[i]`, `s[a:b]`, bounds-checked)
- arithmetic, comparisons, and boolean logic
- field access and field mutation
- array indexing and mutation
- object literals
- optional top-level `package` declarations
- package manifests via `package.diva` with `kind = "app" | "lib" | "kernel"`
- relative file imports
- shipped standard library imports like `std/math.diva` and `std/range.diva`
- utility modules like `std/io.diva`, `std/int.diva`, and `std/assert.diva`

## Not Implemented Yet

- full assign/return/binop type checking (beyond names/arity)
- generic classes
- generic methods
- trait bounds on generic parameters
- trait-based dynamic dispatch
- `@field` sugar for receiver access
- custom packed-value runtime as the default representation
- NaN boxing
- sub-byte addressing experiments
- enum payloads carried across function boundaries (Phase 1 carries the payload
  only in local enum bindings; elsewhere an enum value is its tag)
- `?`, `map`/`and_then`, and niche optimization
- nested patterns inside an enum payload, `|` alternatives, and range patterns
