# Typed arrays' item layouts in js-x86

The code here was written by AI coding agents (Claude), with human
supervision.

This is the design for laying a typed KavaScript array's items out by
their type, not as boxed values: a `boolean[]` as bytes (slice B1, built)
and an `i64[]` as plain 64-bit integers (`Words64`, the W slices, planned).
Like every doc here it orients and drifts: the code and the tiers are what
is true.

**Status.** B1 and B2 are built (`boolean[]` as bytes, its read and jump
fused). W0, the refactor that makes a layout one entry, is built (groups
A to C), and W1a with groups D and E: `i64[]` as words, fib's `addInto`
at rung 1 from 54 to 46 instructions a trip (8,072 M to 6,878 M, -14.8%).
An item access of a raw array keeps the run's in-range proofs as an array
of numbers' does (IndexLowering's `checked_after` and `access_of`), which
the words needed to pay. W1b (`for ... of`, nibble), W2 (printing and
`join`) and W3 (the rest) follow. The decisions below are Steve's
(2026-12-07): D1 to D10 at their leans, and D11, W0 first. kava refuses
`try`, function types and a `Set`'s spread into a typed array, so
`ProgramHasTry` and two of §2's holes are out of a program's reach today.

## 1. The layouts and their one home

x86/roc/ItemLayouts.roc is the one home of layouts, for js-x86 and
js-to-wasm alike. An item type (`KavaProved.Item`, kava's word) has the
layout it is meant to take (`layout_of`); it is stored in that layout only
once it is on `laid_out_items`, the allow-list of types whose every maker,
reader, writer and walker knows it (`stored_layout`). Every layout keeps
the same record: its length, its capacity in items and its items' address,
then room for its first items.

| kava type | Layout | An item | Record (HeapKinds) | Outgrown items | Status |
|---|---|---|---|---|---|
| `boolean[]` | `Bytes` | one byte, 0 or 1 | `BooleanBytes` (16) | `RawItems` (17), untraced | built (B1) |
| `i64[]` | `Words64` | an int64 within ±(2^53 - 1) | `I64Words` (18, D6) | `RawItems` (D4) | planned (W1a) |
| `i32[]` | `Words32` | an int32 | `I32Words` (19) | `RawItems` | later |
| any other | `Boxed` | a boxed value | `Array` and its speculative kinds | `Items` | as it was |

**The tag (D1).** A raw array, bytes or words, carries `Boxing.raw_array_tag`
(0xFFFF): all seven tags are in use, and typed code never tests the tag,
since the layout is part of `LoweringBasics.Kind` (`Array(layout)`) and two
layouts meet as `Value`. The one run-time reader that must tell bytes from
words is `Inspect.runtime_inspect`'s raw arm, which reads the record's
header kind and stops on a kind it doesn't know. Every other tag dispatch
stops on 0xFFFF (quality_assurance/check_x86_tag_tests_send_unnamed_tags_to_a_stop.shale holds them).

**The collector.** A raw record traces only its items' address (`Trace`'s
one pointer, `values: NoValues`); outgrown items are `RawItems`, never
scanned, so no item is ever read as a root. A negative `Integer` on the
stack may keep a block alive, as every `Integer` may: nothing moves. The
heap walk checks each item below the length: a byte is 0 or 1, a word
within ±(2^53 - 1) (D5).

**The traps.** An i64's range traps stay on the arithmetic (x86/INTEGERS.md,
§3). A word store needs none and a word read needs none and no conversion:
every stored value is an `Integer` kava proved an i64, or a double kava
proved one, stored by `cvttsd2si`.

## 2. The fallback: decided before the lowering (A7)

This section carries the typed-array design's A7, which x86/roc/LaidOut.roc
cites.

**The rule.** Whether a program keeps a layout is decided per layout (D2),
from kava's facts, before any lowering, never by a lowering's refusal, so
the lowering doesn't retry. A type gets its layout only when every node that
makes, reads, writes, walks, passes or prints a value of it is on that
layout's allow-list (LaidOut's `is_allowed`). Otherwise that one type keeps
`Boxed`, byte for byte as before, and the program's `layout` remark names
the node. The layout is an optimization; falling back is not a claim that
x86 never refuses (X86Limits and `JSON` show it does). LaidOut.roc's header
has the walk: the sources (a literal, or a direct call of program code), the
allowed readers, the direct-call rule, and a code whose walk doesn't settle
(a `try`: Escapes makes `EnterTry` unknown, D7's `ProgramHasTry`).

**One walk for every layout (D2).** Each source site is tagged with its
layout and each code is walked once (`Escapes.sources_of`); each reached
place is judged by the layouts of the sources it may hold.

**The allow-lists.** Bytes (B1): moves, a read or write at an index,
`length`, `push` of one item, `join`, `console.log`, and passing to a code
whose parameter is typed so. Words64: B1's, without `log` and `join` until
W2, with `IterStart` from W1b.

**Holes the W1a fixes close, for every layout.**
1. `call_miss` trusts a call whose callee is not carrying; such a call
   whose answer is proved the layout's array, to a callee that is no known
   returner, misses.
2. `proved_given` has no `IterNext` arm, though `proved_after` applies
   `for ... of` bindings; it gains one, a source made elsewhere.
3. A spread literal is `NewArray` and `AppendSpread`, which `proved_given`
   doesn't name; it gains an arm, made elsewhere until W3.
4. **Typed parameters have one home (D10):** LaidOut reads Lowering's
   `typed_parameters_of` (`(Plain, Ordinary)`, names matching), so a rest
   parameter, which a call with no rest arguments passes a boxed array, is
   never typed.

## 3. The lowering's sites, grouped

A layout touches about 20 sites of the lowering and the runtime. W0 groups
them by the question each asks, so a new layout is an entry, not an edit
at each site. Sites are named by function, not line.

| Group | Question | Sites | Answered by |
|---|---|---|---|
| A (10) | is this a known array's record? | IndexLowering's `access_of` (read and write), `is_length_known`, the length's hoisted and tested arms, `item_address_items` and `fates_of`; LoopInvariants' `is_array_kind`; Lowering's `takes_integer_index`; TypedLowering's `is_known_array` | the pattern `Array(_)` (W0) |
| B (6) | what code makes, reads, stores, grows or copies an item? | Lowering's `raw_made`, `raw_read`, `raw_written` (dispatched ahead of every other arm of `plain_instruction_items`); IndexLowering's `raw_read_items` and `item_write_items`; BuiltinLowering's `raw_push_items` and `join`'s copy | `RawArrays.of_kind(kind)` and `lowering_of(layout)` (`RawLowering`); places by ItemLayouts' `shift`; the runtime's routines by one generator each over `raw_layouts` (W0) |
| C (2) | which methods a raw array takes | BuiltinLowering's `raw_method_items`; Lowering's method lookup (`takes_raw_method`) | `RawLowering`'s `methods` (W0) |
| none (1) | a byte tested where it lies | Lowering's fused `GetIndex` and `JumpIfFalse`; `raw_read_items`' `JumpIfZero`, which stops on any layout but `Bytes` | bytes only: a boolean's question |
| D (7) | the runtime's raw kinds | HeapBlockCheck's `items_checked_kinds_items` (the bytes' check) and its `LengthAndCapacityBytes` arm; HeapChecks' `LengthAndCapacityBytes`; HeapKinds' `BooleanBytes` entry and its `allowed_kinds`; Inspect's raw arm; RawArrays' `made` allocation | `HeapKinds.raw_records` (W1a) |
| E (5) | LaidOut's "the layout's array" | LaidOut's `decision_of`, `has_bytes`, `first_miss`, `call_miss`, `typed_parameters` | the rule's layout parameter (W1a) |
| F (3) | walks | Lowering's `is_walked_array`, `IterStart` and `IterNext` arms | W1b, through `RawLowering`'s `valued` |

Sites that mean boxed items stay `Array(Boxed)` on purpose: the element
kind's upkeep (IndexLowering's `record`), Versioning 481, Lowering 3727,
`is_walked_array`.

## 4. The slices

Each: x86/kava.shale's corpus and transcripts, the new tests under
`gcalways`, `shale quality_assurance/run_default_gates.shale`, and rung 1 (`benchmark_races/run_benchmark_ladder.shale race=fib`,
`race=nibble`). Each kept test sits beside a near miss that falls back.

| Slice | What | Held by | Moves |
|---|---|---|---|
| **W0** | groups A to C with `Bytes` the one entry; ByteArrays.roc becomes RawArrays.roc, its routines one generator each | every executable and remarks golden byte-identical to master's | nothing |
| **W1a** | `Whole64` on `laid_out_items`; groups D and E; `Words64`'s entries in `raw_layouts` (push without join), `raw_records` and HeapKinds; the heap walk's word check; Inspect's per-kind compare; the fixes of §2; a wasm expect that wasm reads no `proved.kinds` (D8) | words-i64, words-swap; near misses: printed, field, a call through a variable, spreads, a zero-argument rest call, a captured parameter, a `try` | fib's `addInto` about 54 to 45-46 fast-path instructions a limb (read from a listing) |
| **W1b** | `IterStart` on Words64's list; the walk sites | words-for-of; `bytes-booleans.kava`'s `sizes` becomes words; near miss: a walk over an `i64[][]` | nibble about 2 instructions a line (unverified after the i64-items lane's inlining) |
| **W2** | printing and `join` of words | words-printed; near miss: an `i64[][]` printed | none |
| **W3** | `pop`, `===`, then twins in their site's layout | one kept test and a near miss each | none |

**js-to-wasm (D8).** wasm stores an `i64[]` as doubles (its field
`Number`, a NumbersArray) and reads no ItemLayouts; its `item_shift`,
`record_code` and `routine_of` are a second home for the boolean layout. A
follow-up lane makes it read ItemLayouts.

## 4a. Ranged words: an `i64[]`'s items with a range (built, W1c)

**Why.** Walking nibble's `places` as words cost 46.6% at rung 1 (W1b's
first build): a word read is an `Integer` of the whole i64 range, where the
boxed array's items carried 1 to 1024, which narrows `divTrunc(program,
place) % 4` to a 32-bit divide and a mask. kava carries no interval for an
array's items (KavaProved's `Array(Whole64)`; KavaContracts' intervals are
of variables), so the range comes from js-x86.

**One home: the INTEGER ARRAYS rule** (Lowering's header). It already makes
a literal of whole-number literals `Integers` of their hull, holds every
write and push to it (`integer_items_widened`), refuses two ranges meeting,
and on a refusal lowers again with the weaker rule (`program_items`). Ranged
words reuse that rule, its hull and its retries: no second range analysis.

**The kind.** `Integers` gains its items' layout: `Integers({ low, high,
laid : [Boxed, Words64] })`. An `i64[]` literal kept as words is
`Integers({ ..hull, laid: Words64 })` under the IntegerItems rule and
`Array(Words64)` under a weaker one. Each reader of `Integers` (the
`holds_numbers` arms, `item_integer`) asks `laid`; a words one reads through
`RawArrays.lowering_of(Words64)`, its item cut to the hull
(`LoweringBasics.integer_within_type`). What falls back is the rule's own
(a store or push outside the hull, a parameter at another range): the array
stays words, its range the type's. LaidOut, before any range, is unchanged.

**Slice.** `laid` and its readers, and words' `walks` on. Tests: a walked
literal whose division narrows, a push past the hull (full range), a
parameter at two ranges. Held by nibble at rung 1 at or below master's
count, fib unchanged, and the identity run.

**As built (W1c).** nibble at rung 1: 1,035.7 M to 976.7 M instructions
(-5.7%); fib one instruction fewer. The fallback's grain is the program:
one words literal leaving its hull (fib's `[0]`, written with its limbs)
refuses IntegerItems for the whole program, which is lowered again under
`number-items`, so its untyped literals lose their ranges too (the
item_kinds kernel's `[4]`, `int[4..4]` before, a `number` now). A per-array
retry, giving up the range of the one array that left its hull, is the
finer grain; it is not built.

## 5. The decisions (Steve, 2026-12-07)

| | Decision | Taken |
|---|---|---|
| D1 | the mark | share 0xFFFF; the header kind tells the layouts apart |
| D2 | the fallback's grain | per layout, one walk with sites tagged by layout |
| D3 | the routines' home | ByteArrays.roc generalized into RawArrays.roc |
| D4 | outgrown words | `RawItems`, reused |
| D5 | the heap walk | each item below the length checked by its layout's rule |
| D6 | `I64Words`' code | 18 |
| D7 | a `try` | already a fallback; named `ProgramHasTry` |
| D8 | wasm | keeps doubles; an expect; a follow-up lane |
| D9 | the first slices | W1a for fib, then W1b, then W2 |
| D10 | typed parameters | one home, Lowering's `typed_parameters_of` |
| D11 | the order | W0, a byte-identical refactor, before W1a |
