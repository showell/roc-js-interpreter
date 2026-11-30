# The quadratic ledger

The code here was written by AI coding agents (Claude), with human supervision.

Every slowdown found in this repository's own Roc code that grows faster than it should, with its class, where it was, and what became of it. The compile-scaling tier (`shale check.shale scaling=1`, described in kava/README.md, "The compiler's own cost") finds most of them, and `tools/consumed_read.shale` keeps one class at zero.

The ledger is history, kept so that a pattern across findings stays visible. Line numbers and counts in it were true when each entry was written, and will drift.

## The classes

- **A, a Roc cliff.** The compiler or its runtime copies a value where nothing should share it. None found so far.
- **B, use after consume.** Roc behaves as specified, but the code looks innocent: a record is read after it was passed to a call that consumed it, so the old record stays alive, its list field is shared, and every append copies the list. Dev builds show it and `--opt=speed` builds often don't, so it is measured on dev builds.
- **C, our own algorithm.** Plain quadratic code, such as a linear search inside a loop, with nothing to do with Roc.

## The entries

| # | Where | Class | What happened |
|---|---|---|---|
| 1 | kava/roc/KavaTokens.roc, `spanned_tokens_of` | B | read `$scan.tokens.len()` after `Lexer.scan_one` took `$scan`; fixed by reading the length first (571fad9) |
| 2 | js/roc/Lexer.roc, `scan_punct` and `scan_close_brace` | B | built `{ ..made, at: scanner.at + ... }` after `made = with_token(scanner, ...)`; fixed by binding `scanner.at` first (f554d21). 1,600 lines of kava input went from 8.2 s to 0.48 s. The minimal shape is `step = \|s\| { ..set_items(s, 7), at: s.at + 1 }` |
| 3 | kava/roc/KavaTyping.roc, `bound`, `value_given`, `binding_of`, `signature_at` | C | scanned a list of every variable on each lookup, on every round of the fixed point; fixed with Dicts (typing-scans lane) |
| 4 | kava/roc/KavaOwnership.roc, `join` | C | compares every pair of entries across two branches; read from the code, not measured, not fixed |
| 5 | kava/roc/KavaReader.roc, four sites | B | read `reader.at` or `ended.at` after `with_edits` or `with_loop_body` took the record; found by `tools/consumed_read.shale`, fixed (b7a55a9) |
| 6 | kava/roc/KavaCostCheck.roc, `function_reaches` | C | rebuilt for every claimed function, each a fixed point with list searches, near n^5 on a chain of calls; fixed by building it once into a Dict of Sets (2710b52). The `cost_chain` kernel went from 11.35 G instructions at n = 32 to 1.24 G |
| 7 | x86/roc/Lowering.roc `$fused`, wasm/roc/Lower.roc `$texts` | C | lists searched once per instruction or per text; fixed with Sets beside them (ad86c29, bb9f086) |
| 8 | kava/roc/KavaCostCheck.roc, per-claim scans | C | `find_first_index` from the token list's start for each claim, and list lookups in the summaries; fixed with sorted indexes and binary search (cost-claims lane) |
| 9 | kava/roc/KavaTyping.roc, `binary` | C | built an operator's text eagerly at every operator, cubic on a long chain since each level copies a growing string; fixed by building it only for a refusal (typing-scans lane) |
| 10 | checked mode's trap messages | C | each overflow trap's message quoted the source of its whole operation, so a long expression's output grew quadratically; `kava/tests/compile/long_expression.kava` holds it as known until a trap names only its operator |
| 11 | kava/roc/KavaRules.roc `early_calls_held`; KavaTyping.roc `block`, `statements`, `function`; KavaOwnership.roc `statements`, `function_made`, `callee_known` | B and C | B: a value kept alive past a call that took it, so what grew next was copied whole: a Dict's list or Set grown while the Dict still held it (each function's reads, copied at every read), and an outer walk or flow read after its body was walked (`walk.scopes`, `flow.walk`), so every function and block copied the type rules' tables and the ownership rules' gathered lists. C: the ownership rules' callees, a list dropped from and searched at every function and call, now a Dict. Measured with each pass cut off in turn under cachegrind on the `calls` shape at n = 40, 80, 160: the static rules grew 2.15 and 2.32 a doubling (2.00 after), ownership 2.27 and 2.51, typing 2.10 and 2.23. Whole, `kava checked` at n = 200, 400, 800 went from 392, 882, 2216 ms of CPU to 352, 696, 1395 (min of three), and `kava strip` at 1,600 from 6.5 s to 3.2 s. The `calls` kernel's sizes (4 to 32) hide it: a pass's fixed work a function is large beside the copies there |
| 12 | kava/roc/KavaReader.roc `while`, `for`, `lending`, `clause`, `do_while`; KavaOwnership.roc `callee_known`, `scope_entered`, `function_made` | B | the reader given read after an inner walk was entered from it (`KavaState.advance(reader)`), found by the lint's new `inner_walk` shape and fixed by reading first; the ownership flow taken apart before its gathered Dict grows. On `empty_functions` (n = 100, 200, 400, each pass cut off in turn under cachegrind) every pass through the cost check grows 1.98 to 2.00 a doubling; what is left is in the ownership pass, 44.1 M then 101.2 M instructions at n = 100 and 200 (2.29), and 36.2 M of its 44.1 M at n = 100 is the subset's own parse of the blanked text (`Parser.program_of`), and that parse grows 36.2 M then 85.6 M (2.36), so the remaining growth is there, in js/roc. The kernel stays KNOWN |

## The lint

`tools/consumed_read.shale` finds class B by its shape: a record read after a call that took it, where the callee's name says it returns an updated record (`with_`, `set_`, `push`, `add`, `append`, `insert`, `scan`, `step`). It also finds two shapes entry 11 found by hand: an outer value read after an inner walk was entered from it (`inner_walk`: `y = f(g(x), ...)`, g a state step such as `advance` or `scope_entered`, then a read `x.`), and a Dict's value got, grown and put back while the Dict still held it (`dict_regrow`: `d.get(k)`, an append, then `d.insert(k, ...)` with no let-go of `d.insert(k, [])` between). It is held at zero in the gate, with six plants, the old forms of entries 1, 2 and 11's typing and rules sites, the minimal shape and a two-line Dict shape, each caught on every run; a finding may be held, by its file, shape and line, with a reason, and a held entry that matches nothing fails.
