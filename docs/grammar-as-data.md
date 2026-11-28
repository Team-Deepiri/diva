# Grammar as data (issue #240) — research spike

Status: prototype only. The production lexer (`compiler/src/lexer.diva`) and parser
(`compiler/src/parser.diva`) remain hardcoded today; this spike does not replace or
wire into them. No C/C++ sources were added.

## Files

- `grammars/calc.grammar` — default integer-expression grammar.
- `grammars/calc_mul_low.grammar` — identical except `*` and `/` have precedence 5.
- `tools/grammar_repl.diva` — self-hosted Diva loader, lexer, precedence-climbing parser,
  S-expression printer and evaluator.
- `tests/grammar.sh` — standalone tests for parse/eval, errors and a data-only precedence change.

## Build and run

```sh
DI_STDLIB_DIR=$PWD/stdlib DIVA_NO_EXTERNAL=1 \
DI_RUNTIME_O=$PWD/bootstrap/runtime-linux-amd64.o \
./bootstrap/diva-linux-amd64 build tools/grammar_repl.diva /tmp/opencode/grammar_repl

/tmp/opencode/grammar_repl grammars/calc.grammar '2+3*4'
# (add 2 (mul 3 4))
# value: 14

/tmp/opencode/grammar_repl grammars/calc_mul_low.grammar '2+3*4'
# (mul (add 2 3) 4)
# value: 20
```

With no expression argument the tool reads one expression from stdin. Output is two lines:
the AST as an S-expression, then `value: N`. Errors go to stderr and exit non-zero.

## Exact grammar format

The format is line oriented and ASCII-only for this spike. Each line is one of:

- Empty line — ignored.
- `# ...` — comment. A `#` outside a quoted literal starts a comment; everything after it is ignored.
- `skip ws` — enable whitespace skipping (space, tab, CR, LF) in the lexer. Exactly one is expected.
- `lex NAME digits` — token rule `NAME` matches one or more decimal digits (`0-9`).
- `lex NAME "literal"` — token rule `NAME` matches the exact text between the quotes.
  Quotes are not part of the literal. The longest matching rule wins; ties keep the first
  rule in file order.
- `start NAME` — the single nonterminal of the grammar.
- `production NAME INT` — atom production; `INT` names a `digits` token rule.
- `production NAME LPAREN NAME RPAREN` — parenthesized grouping; `LPAREN`/`RPAREN` name
  literal token rules and the inner symbol must equal `NAME`.
- `production NAME NAME OP NAME` — infix template. `OP` is a placeholder meaning "any
  operator declared below"; this is what enables the table-driven parser.
- `operator TOKEN left|right N LABEL` — infix operator rule. `TOKEN` must be declared by a
  `lex` line, `N` is a positive integer precedence (larger binds tighter), and `LABEL` is
  the AST/evaluator tag. Left associativity parses `a op b op c` as `(op (op a b) c)`;
  right associativity as `(op a (op b c))`.

`NAME` and `TOKEN` are `[A-Za-z_][A-Za-z0-9_]*`. `LABEL` is a nonempty unquoted word.
The loader rejects unknown directives, wrong word counts, undeclared token names,
non-positive precedence and missing required lines.

Only one nonterminal and binary infix operators are supported. There are no unary
operators, regexes, character classes, semantic actions, precedence declarations on
productions, or error recovery.

## How it is data-driven

`load_grammar` reads the file into memory and builds parallel tables: token
name/pattern/literal tables, an operator table (token id, precedence, associativity,
label), and flags for the three supported production shapes. `tokenize` uses only the
lexical table, so adding a token rule changes lexing without touching Diva code.
`parse_expr(min_prec)` uses only the operator table: it consumes a token whose precedence
is at least `min_prec`, then parses the right side with `prec + 1` for left-associative
operators or `prec` for right-associative ones. AST labels are slices of the grammar
file, so the printed tree reflects the grammar's operator labels.

The evaluator is intentionally separate: it interprets the labels `add`, `sub`, `mul`
and `div`. Thus the grammar controls syntax, shape and precedence, while arithmetic
semantics are still hardcoded in the tool.

Changing `operator STAR left 20 mul` to `operator STAR left 5 mul` (and likewise
`SLASH`) in the grammar data changes `2+3*4` from `(add 2 (mul 3 4))` to
`(mul (add 2 3) 4)` with no change to `tools/grammar_repl.diva`. `tests/grammar.sh`
asserts both outcomes.

## Findings

### What worked

- A line-oriented grammar can be parsed by a small Diva loader (~500 lines including
  lexer, parser, printer and evaluator) with no external dependencies.
- Lexing from the token table and precedence climbing from the operator table are both
  genuinely data-driven; the precedence-change case proves the parser is not hardcoded
  to `*` binding tighter than `+`.
- Parentheses, left associativity, whitespace, error cases and division all behave as
  expected under the self-hosted bootstrap.
- Keeping AST labels as slices of the grammar file avoids a second hardcoded operator
  name table in the printer.

### What did not work / open limitations

- This is a restricted grammar schema, not a general CFG. productions are shape flags,
  not a generalized production engine; a new grammar form needs new Diva code.
- Literal token rules have no escaping, ranges, regexes or Unicode classes.
- Diagnostics are fixed strings without source offsets, and there is no error recovery.
- Only integer leaves are supported; no unary minus, floats, strings or identifiers.
- The evaluator still hardcodes operator semantics by label; the grammar cannot supply
  semantic actions or types.
- The tool interprets tables on every invocation; it does not generate a parser.
- It is not wired into the compiler CLI. `tests/grammar.sh` is standalone because
  `tests/run.sh` and CI config are shared files outside this spike.

### Concrete path toward a v2 front-end

1. Version the grammar format and turn the loader into a validating grammar module with
   source spans in diagnostics. Keep `grammars/calc.grammar` as the first fixture.
2. Extend lexical rules to named character classes and longest-match patterns, then add
   token spans so errors can point at input offsets.
3. Generate a parser table (Pratt/precedence or LALR) from the grammar data at build time
   and ship it as a data file; the runtime parser should only interpret the generated table.
4. Add typed semantic actions to operator rules so AST construction and evaluation are no
   longer tied to four hardcoded labels.
5. Expose it as an opt-in compiler command, for example `diva grammar <file> <input>`,
   behind the existing CLI dispatch. Keep the current lexer/parser as the default.
6. Build a golden corpus of `.diva` sources, run old and new front-ends side by side, and
   migrate syntax categories only after AST/IR parity is proven.
7. Once parity and bootstrap speed are established, remove the hardcoded front-end and
   make the generated tables the single source of truth.

## Verification

```sh
bash tests/grammar.sh
# [grammar] total=9 failed=0

DIVA_TEST_FAST=1 timeout 1500 bash tests/run.sh
# all tests passed
```
