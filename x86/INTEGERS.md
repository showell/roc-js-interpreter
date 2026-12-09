# kava's i32 and i64 as js-x86 integer kinds

The code here was written by AI coding agents (Claude), with human
supervision.

This is the design for making KavaScript's integer types (`i32`, `i64`)
js-x86 `Integer`s, so typed code stops paying the double trap and its glue.
It is step 2 of the squares plan (step 1, Boolean item reads, took typed
squares from 161.4 to 136.0 instructions a step; Roc's own build is 23.3).
The design had two adversarial reviews; where a finding shaped a rule, the
rule says so ("the review found"). Like every doc here it orients and
drifts: the code and the tiers are what is true.

**Status.** Slice 1 (the shared facts, §9) is built. The -0 choice (§1) is
**decided: (B)** (Steve, 2026-12-05: "go with B"), and slice 0, which
carries it out in all three backends, is built. The rules below marked
"under (A)" are the fallback that wasn't taken; slices 2 to 6 follow (B).
Slice 2 is built: integer slots, their twins in a versioned loop's fast
copy (Versioning's `twins`), typed copies into them, Integer parameters
(Lowering's `integer_parameter`, read by callee and caller), `+ - *` in
int64 with `jo` (TypedLowering's `trapped_integer`), and trapped answers
kept as Integers. An integer slot is never demoted: Lowering's
`code_items` stops the compiler if one would be. An Integer parameter is
no integer slot: which codes escape is known only pass by pass, after the
slots are fixed, so a store into one isn't truncated, and one the walk
demotes is a double from its entry, as before. Caller and callee agree on
Integer parameters because kava refuses an untyped argument to a typed
parameter: x86 has no guard at that edge (LANGUAGE.md 2.4), and
`arguments_truncated` would truncate a value of any other kind's bits. A
function with a typed integer parameter that some call passes the wrong
count of arguments is counted as escaped (`miscounted_callee`), so it
takes no Integer parameter. Typed squares went from 125.6 to 107.7
instructions a step (callgrind, 5 maps of 200 by 200).

Slice 3 is built, in three steps (typed squares measured the same way
after each):
- **Division.** `%` of two Integers whose answer `integer_arithmetic`
  can't bound (a dividend that may be negative, a divisor that may be 0)
  is a 64-bit `idiv` after kava's zero test (TypedLowering's
  `trapped_remainder`), and so are `divTrunc` and `divFloor` of two
  Integers (`integer_quotient_items`), the floor taking 1 from a quotient
  whose remainder isn't 0 and differs in sign from the divisor. The range
  test follows a quotient only where the dividend's size may pass the
  type's (an i32's -2^31 by -1). A conversion's call keeps its Integer
  arguments (Lowering's `integers_kept`); before, it made them doubles, so
  no conversion ever saw an Integer. A quotient with a double operand is
  still done in doubles, and its answer is the Integer its test truncated.
  kava/tests/integer-divisions.kava (every sign pair, both edges) and
  trap-floor-past.kava hold it. Squares: 107.7 to 99.7 a step (its `row`
  and `left`, by `divTrunc(i, width)` and `i % width`).
- **Conversions.** A value kava proves an i32 or an i64 that the walk
  holds as a double's bits (a call's result, an item read, a walked item,
  a captured variable's read, a typed Map's `get`) is made the Integer it
  is by one `cvttsd2si` (Lowering's `proved_after`; kava's `Whole` now
  reaches the lowering as `Integer` of its range), and one the walk
  already holds as an Integer has its range cut to the type's. A number
  literal passed to a conversion is pushed as an Integer, as a direct
  call's is (`integer_argument`). kava/tests/integer-reads.kava holds it.
  Squares doesn't move (99.7): its hot loop reads only booleans.
- **Slice 2's follow-ups.** `s += x` of an integer slot and an Integer
  (`AppendLocal`) is done in int64 (Lowering's `appended_integer`,
  TypedLowering's `appended_integer_items`); with a double it is still
  done in doubles, the slot made one and its truncation stored back
  (TypedLowering's `restored`). `-=` and `*=` compile to a load, the
  operator and a store, so slice 2's `trapped_integer` already did them
  in int64. An Integer parameter's range is its type's met with what its
  calls pass (`parameter_kind`), so a constant every call passes is seen
  again (item_kinds.kava's `3`, sum_i32.kava's 5000000).
  kava/tests/integer-compound.kava and trap-append-long.kava hold it.
  Squares: 789,537,293 to 787,937,263 instructions, 99.5 a step (its
  hot loop has no `+=`; where the 1.6 million went wasn't traced).

Slice 5 is under way. Its first step: an item read of an array kava
traps the bounds of tests them once. Where the receiver is known an array
(`Array(Boxed)`) and the index an `Integer` or a double, the in-line
read's own tests are the trap's, so its slow way is the trap's throw
(TypedLowering's `read_throw`) and kava's `bounds_items` is left
out; the length it tests is the one the read loads, a loop's kept length
included (LoopInvariants). And Versioning no longer guards an array whose
item reads kava proves no numbers (`is_unnumbered`: a `boolean[]` never
says Int32), which only ever ran the generic copy, whose side exits'
targets are meetings that made each read's `Integer` index a double.
kava/tests/trap-index-edges, -negative, -shrunk and -called hold the
edges (0, the last, a push, a pop, a call's index, -1, the length).
An array of numbers (`Numbers`, `Integers`) is read the same way, and a
store into a known array runs kava's test (at most the length) on its
cold way, ahead of the append, with none in front
(`store_test`); kava/tests/trap-index-numbers-* and
trap-store-numbers-* hold those edges. A `Value` receiver and a versioned
loop's `Int32Items` copy keep kava's test in front.
Squares: 787,937,383 to 487,564,462 instructions, 99.5 to 61.6 a step.

Slice 5's second step moves two range tests out of the hot path, each an
allow-list of one shape (TypedLowering's `index_sums_of`; js-to-wasm's
`index_sum_trap` and `invariant_products` are the same rules):
- **The index sum.** A `+` or `-` of two `Integer`s read at once as an
  item of an array known (`Array(Boxed)`), kava trapping both, no jump
  landing on the read, has no range test of its own: the read's unsigned
  test against the length passes only an index below 2^32, so the exact
  int64 sum was in range. The read's cold way tests the sum's range first,
  with its message, then throws its own (`moved_tests`).
- **The hoisted product.** `a * b` of two slots a loop LoopInvariants
  plans never writes, an i64 product that can't pass int64, is made once
  before the loop's head by one `imul` with no test (LoopInvariants'
  `products`), so a loop with no pass, or a pass that skips the `*`,
  traps nowhere. Its test stays at the `*` on the loaded product, unless
  the product is next `+ c` into such an index sum with c at least
  2^32 + 1 - 2^53 (`is_moved`): a product past 2^53 then makes an index
  outside every length, and the read's cold way tests the product first,
  then the sum. Tests: kava/tests/index-sums, hoisted-products and the
  trap-index-sum-*, trap-index-difference-below and trap-hoisted-product*
  programs. The kept product is a raw int64 in a frame slot past the
  frame's, which the collector's conservative scan may take for a pointer
  (keeping a block alive, never changing one): as an integer slot is.
Squares: 487,564,446 to 353,320,691 instructions, 61.6 to 44.6 a step.

Slice 5's third step moves a chain's range tests to the length compare
that ends it (TypedLowering's `compared_chain` and `chain_moved`, found by
`index_sums_of` as `compared`), one shape: a `*`, `+` or `-`, then one or
more `+ a` of a slot, each `const` set and read back at most once between,
then `r.length` and `<` into a `JumpIfFalse`, kava's i64 trap at each
operator, no jump landing inside, no set slot one the chain adds or takes
the length of. It moves where every added slot is an `Integer`, their
largest sizes A summed with 2^32 at most 2^53 - 1, `r` a known array,
every set slot an integer slot, no `try`, and no versioned loop's place in
the chain. The compare's in-line jump is unsigned: a sum below the length
lies in [0, 2^32), so the exact sum is that sum (another is 2^64 away, past
int64 and A), every partial sum lies within ±(2^32 + A), and no test could
have fired. Any other sum (a wrap, or a negative) takes the slow way: each
partial sum rebuilt from the sum by taking off the slots added after it
(exact mod 2^64, as the chain writes none of them), tested in checked
mode's order, each with its message, then the signed compare. A product
that may pass int64 keeps its `jo` in line. Its decision reads only facts
the same at every instruction of the chain, so either every test moves
or none does. Tests: kava/tests/corner-chain, corner-kept (the shapes and
facts it refuses) and the trap-corner-* programs.
**i64 items and loop indices (lane i64-items, 2026-12-07).** An `i64[]`
is stored as boxed values (ItemLayouts' `laid_out_items` is `boolean`
alone), so each item is a double's bits: a read takes one `cvttsd2si` and
a store one `cvtsi2sd`, and only a `Words64` layout (the typed-array
design) removes them; that is a decision, not built. What was a round
trip is gone in one place: a loop whose one call is a conversion kava
reserves (`divTrunc`, `toI64`) is now planned (LoopInvariants'
`is_conversion_call`), so a walk around one is counted and its place is
an `Integer` counter, where the in-line walk step kept it in a frame slot
as a double (`cvttsd2si` and `cvtsi2sd` a step). nibble's
`for (const place of places)` is one: rung 1, 300 rounds, 1,803,857,878
to 1,405,534,678 instructions (-22.1%). kava/tests/conversion-walks.kava
(its facts held by x86/remarks.shale: the two walks planned, the near
misses not) and trap-walk-conversion.kava hold it. A program's own
`divTrunc`, no conversion, can't reach a plan: kava refuses a program that
declares one of its conversions' names (kava/tests/refused/type-reserved-name.kava).

Then the inlined callee's parameters: Inlining.roc reports the slots each
inlined body's parameters took (`LoweringBasics.InlinedParameter`, carried
on `Proved`'s `inlined_parameters`), and one whose parameter kava proves an
`i32` or an `i64` is an integer slot of the caller (Lowering's
`inlined_integers`), so nibble's inlined `step` keeps `run` an Integer:
its compares, `run - 1` and `run % 2` in int64, where they were doubles.
A conversion's name (`MissingName`) no longer makes the stack's Integers
doubles (`integers_kept`), so `run`, waiting under `divTrunc(...)`, stays
one. nibble at rung 1: 1,803,857,878 to 1,035,685,078 instructions
(-42.6%, both steps); its hot loop's one conversion left is the item
read's. kava/tests/inlined-integers.kava (facts held) and
trap-inlined-integer.kava hold it; fib's bytes don't move.

## 0. What is there already

- **js-x86 already has the representation.** `LoweringBasics.Kind`'s
  `Integer({ low, high })` is an untagged two's-complement int64 in a frame
  slot or stack place. Its bounds are within ±2^53, and it is never -0, NaN
  or an infinity (x86/README.md, "An integer kind").
  - Registers renames Integer places like any others.
  - Arithmetic, orderings, `===`, item reads at an Integer index and the
    bitwise operators take an Integer. Every other consumer converts it
    (`values_made`, `integers_met_state`).
  - Clashing slots are demoted, loop heads widen with thresholds, and
    orderings narrow.
  - Direct calls may pass Integer bits (`integer_arguments`).
  - A program with a `try` makes no Integer (`context.trying`).
- **What is missing is a way for typed code to make an Integer.** kava's
  facts reach js-x86 as `KavaProved.Kind`, whose `Whole` kind js-x86 reads
  as `Number` today, and Lowering's rule is "a proved kind only narrows a
  value". A typed `width: i64` is a double, so every typed operation pays
  TypedLowering's double trap (7 instructions) plus the double glue around
  it.
- **Squares' hot loop** has 5.6 i64 traps a step, all on doubles:
  - `side = right - left` is 15 instructions.
  - `row * width + right` is 27.
  - `right++` is 13.
  - Each `cells[...]` read checks twice that its index is whole.
- **js-to-wasm already does typed i64** (wasm/roc/Lower.roc), the prior
  art:
  - Typed locals and parameters are wasm `i64`s (IntegerSlots.roc's
    predicate, `integer_signatures`).
  - `+`, `-` and comparisons are done in `i64`, with the range trap.
  - `*` and `%` of a whole answer are done in `i64` (slice 0 removed
    `integer_product`, which kept a `*` a double's wherever its -0 might
    be seen).
  - A counter's step needs no trap where its loop test bounds it
    (`bounded_steps`).
  - A sum used at once as an index moves its trap into the read's bounds
    test (`index_sum_trap`).
  - Division and remainder give 0 for -0 (slice 0;
    `integer_division_instructions`).

## 1. -0: decided, (B)

**Steve chose (B)** on 2026-12-05. Slice 0 is built: checked mode's
helpers, an i64's unary `-` given a trap, the literal's refusal
(`refused/type-negative-zero-*.kava`), wasm's divisions, remainders and
products in `i64`, x86's TypedLowering storing a double answer back from
its truncation, and the baselines that moved (integer-checked,
integer-edges and integer-floor in wasm, held to `<name>.checked.out`;
kava/tests/integer-zero.kava, new, in x86/kava.shale's `CHECKED`). No
other program of the corpus printed a typed -0: every `.checked.out`
held through it. kava/LANGUAGE.md, section 2.1, "No -0", has the rule.
The rest of this section is the choice as it was put.

Node gives -0 for an integer-typed `0 * -1`, `-4 % 2`, `-x` with `x` 0,
`divTrunc(-1, 2)`, `divTrunc(0, -3)`, `divFloor(0, -3)`, `-2^31 % -1`,
`toI64(-0)`, and the literal `-0`. `console.log` prints `-0`, and so does
`Math.min(0, x)`; `1 / toNumber(x)` gives -Infinity. All three backends
(checked mode, wasm, js-x86) keep this today:
kava/tests/wasm/integer-checked.kava prints -0 seven times, and
wasm/programs.shale holds that output. An int64 can't hold -0.

**(A) Keep node's -0.** kava's meaning doesn't change, and no test's
output changes. x86 makes an Integer only where -0 can't arise:
- `+` and `-` of two Integers never make -0, since neither operand is -0.
- `*` makes -0 only where one factor may be 0 and the other negative
  (wasm's `integer_product` rule).
- `divTrunc`, `divFloor` and `%` make -0 only where the dividend may be 0
  or negative against a divisor of the other sign, checked against the
  ranges.
- A typed slot is an Integer only where every write to it is one of those
  answers, a `.length`, a literal other than -0, or an Integer argument.
  Anything else stays a double, as today.

Its cost for squares: `row = divTrunc(i, width)` is -0 when `i` is 0 and
`width` negative, so `row` stays a double, and so do `row * width + right`
and the whole corner block. Only the loop test, `side`, `right++` and
`left` become Integers: about 30 instructions a step saved, not about 66
(§8). To win back `row`, a slot analysis would have to prove every use of
`row` blind to -0 (wasm's `integer_product`, grown from one instruction to
a slot's every use), a large analysis for a corner no program here uses.

**(B) kava's integer types hold no -0, in all three backends.** An `i32`
or `i64` is a whole number; an operation whose JavaScript answer is -0
gives 0. Slice 0 moves the three together:
- **Checked mode.** The helpers normalize where -0 can arise: `$kava_i64`,
  `$kava_i32`, `$kava_rem_*`, the four division helpers, `$kava_to_i32`
  and `$kava_to_i64` return `v + 0`. Unary `-` on an integer gets a helper
  call if kava doesn't place one there today.
- **The literal.** The review found that checked mode writes `let x: i64 =
  -0` and an array item `-0` with no helper, so an x86 Integer would print
  0 where checked mode prints -0. kava refuses `-0` written where an
  integer type is expected: "an i64 has no -0: write 0" (new
  `refused/type-integer-negative-zero.kava`, with a let, an array item, an
  argument and a return, plus refused tests for `Math.min(x, -0)` and
  `c ? -0 : x` with `x` an integer, which checked mode wraps in no helper).
  The rule lives in kava's literal typing (KavaTypingReads), where a
  literal takes its type from its context, so it covers every integer
  context. Refusing beats rewriting: a program that wrote `-0` there
  meant something JavaScript keeps, and a rewrite would touch strip
  mode's output too.
- **wasm.** `integer_division_instructions` and
  `integer_remainder_instructions` stop keeping the sign; its i64 locals
  already drop -0 when one is stored.
- **x86.** TypedLowering's `truncated` sign-keeping in `conversion_items`
  goes.
- **Tests and outputs that change:**
  - integer-checked.kava's seven -0 lines become 0, and its expected
    output is held to its checked build, not to node.
  - wasm/programs.shale's held output for it moves with it.
  - integer-ops.kava and integer-product.kava keep their `number`-typed
    `z`, so they don't change.
  - Every typed program that prints -0 joins x86/kava.shale's `CHECKED`.
    The rest of the corpus prints no -0 from an integer type; slice 0
    proves this by running every `.checked.out` before and after.
  - LANGUAGE.md 2.1 and 2.4 say it. Strip mode under node still prints
    -0. That is the same kind of difference strip mode already has at a
    trap: strip mode matches kava's meaning only where no trap fires and
    no -0 arises.

**The lean is (B).** It saves about twice as much on squares as (A), with
no -0 analysis to maintain. It matches Roc, which this race measures
against, and it costs one wasm test's baseline, a few checked helpers and
one refusal. (A) is the safe fallback: under (A), each rule marked "(B)"
below gives a double in place of an Integer.

## 2. Representation

**A value kava proves `i32` or `i64` is an `Integer`**, with a range at
most its type's, in the places below. It lives where any Integer lives:
an 8-byte frame slot or stack place, which Registers may rename. Nothing
else changes:
- no new kind;
- the boundaries are the existing Integer ones (array and record stores,
  returns, `console.log`, concatenation, cells, calls through values,
  meetings with a `Value`, arithmetic with a `Number`), converted by
  `cvtsi2sd`, exact.

**The ranges have one home** (slice 1). `KavaTypes.integer_range :
[Whole32, Whole64] -> { low : I64, high : I64 }` gives an `i32`'s range
and an `i64`'s (a safe integer's, ±(2^53 - 1)). kava's facts carry it:
`KavaProved.Kind`'s `Whole({ low, high })` and `KavaProved.LoweredTrap`'s
`range` are filled from it, and the backends read the range there
(`LoweringBasics.Trap`'s `range`, `LoweringBasics.Proved`'s `integers`).
`KavaProved.traps` is also the one home of turning kava's traps into the
backends' (JsToX86 and JsToWasm each had a copy), and TypedLowering's
`range_of` and wasm's `whole_integer_range` are gone.
The ranges come in on the facts, as every other kava fact does. Since
slice B0 of the typed-array design, x86's package names kava's: the
lowering reads kava's types where kava defines them (LoweringBasics'
`KavaKind` is `KavaProved.Kind` and its `Operation` is `KavaTypingProved.Site`;
ItemLayouts reads `KavaProved.Item`), so no copy of them drifts. The
facts themselves still come in through JsToX86.

**Where an Integer comes from in typed code**, each fact made once:

1. **An integer slot.** One shared predicate, x86/roc/IntegerSlots.roc,
   which wasm reaches as it reaches LoweringBasics (slice 1, moved out of
   wasm/roc/Lower.roc):
   - `whole_locals_of`: the slots whose declaration kava proves an
     integer, with its range.
   - `integer_locals`: those that aren't parameters and are plain.
   - `is_plain_integer`: a slot that is in the frame, holds no box and is
     no `for ... of`'s array or place (`IterNext`'s slot and slot + 1).

   IntegerSlots takes its inputs as plain sets: the declaration places
   kava proves an integer, with their ranges (`LoweringBasics.Proved`'s
   `integers`), and the boxed slots. It imports no kava module (the
   second review's finding: the predicate needs none of kava's types).
   Other x86 modules now read kava's types for one home (slice B0 of the
   typed-array design), which reverses that review's wider call that no
   lowering module import kava.

   Each backend hands in its own set of boxed slots: x86 its `cells`, wasm
   the slots its `SlotUse` doesn't call `Plain`. The rule itself is
   written once. The review found why the boxes matter:
   `Bytecode.Declaration` records `SetBoxed` slots too, and a typed `let`
   that a closure captures is a frame slot holding a cell's address, so
   truncating a store there would write raw int64 bits into a cell (5
   would read back as 2.5e-323).

   The two sets, as slice 1 read them (from the code, not a probe):
   - x86's `cells` (KnownFunctions' `celled_slots`) are the slots a closure
     made in the code captures and the code's own captured boxes, less
     those holding a function known before the program runs. A variable
     the compiler boxes because its scope holds a closure, but that no
     closure captures, is no cell: its `SetBoxed` stores to the frame
     (Lowering's `slot_written`), so it may be an integer slot.
   - wasm's non-`Plain` slots are a function declaration's box (`Known`),
     the program's top-level constants that functions read (`Constant`),
     a class's boxes and a code's captured boxes. wasm refuses a closure
     over a variable that changes, and keeps an uncaptured box as a local.
   - They agree on every slot an integer type can name: a captured one is
     boxed in both, an uncaptured one plain in both. The rest of wasm's
     set (function, class and table boxes) never holds an integer.

   An integer slot has these rules (slice 2):
   - **Stores.** The store of a double into it truncates first
     (`cvttsd2si`, exact, since kava proved the value whole and in range).
     Under (B), a double -0 becomes 0 there.
   - **No demotion.** It never meets a non-Integer and never demotes.
   - **The ceiling.** A loop head widens it no further than its type's
     range. For an `i32` this keeps `i * i` exact without a `jo`.
2. **A typed parameter of a code that takes Integer parameters** (§4):
   `parameter_kind` gives `Integer(the type's range)`, fixed from the
   first pass.
3. **A trapped operation's answer.** After its trap's test, the answer is
   the integer that the test computed. Under (A), this holds only where
   -0 can't arise (§1); otherwise the answer stays a double.
4. **A value with no trap that kava proves an integer.** This covers a
   call's result, an item read of `i64[]`, a walked item and a cell read.
   `proved_after` makes it an Integer with one `cvttsd2si` (slice 3). This
   is the one place where a proved kind changes a value's representation;
   LoweringBasics' "only narrows a value" rule gets that exception
   written in. Under (A), it happens only where the value can't be -0, so
   in practice not for these.

**A program with a `try` makes no typed Integer, anywhere.** The review
found that the design first made typed slots Integers unconditionally,
though an untyped function in a typed program may hold a `try`.
`context.trying` is program-wide (Lowering.roc sets it once, from
`program.codes.any(... EnterTry ...)`), and every rule above checks it
first:
- No integer slots.
- `parameter_kind` gives today's kind.
- `integer_arguments` passes no Integer to a typed parameter.
- Trapped answers stay doubles.

Callers and callees read the same flag, so they always agree. This
matches the existing rule for untyped Integers: Registers keeps nothing
in registers there, and a handler may read the frame where no jump shows
it. A typed program with a `try` runs at today's speed, and its remarks
say `Missed(Trying)`.

## 3. Trap semantics

The review found this section sound. The trap texts and places don't
move. Each test uses kava's trap record at the operation's place, and
TypedLowering emits it, the one home of trap code.

- **`+` and `-` of two i64s.** The exact sum's size is at most 2^54 - 2,
  so no int64 overflow is possible and no `jo` is needed. Rounding is
  monotone and 2^53 is a double, so the double test traps exactly when
  the exact sum's size is past 2^53 - 1, the same verdict as the int64
  test.
- **`*` of two i64s.** `imul; jo trap; range test`. OF means the
  product's size is at least 2^63, which the double test traps too.
  Otherwise the product is exact. Without the `jo`, `2^32 * 2^32` wraps
  to 0.
- **i32.** Sums are within ±2^32 and products within 2^62, so there is
  never a `jo`. The test is `movsxd`, `cmp`, `jne`. Mixed i32 and i64 is
  i64, and the i32 is already within the range.
- **Unary `-`.** For i64 there is no test (the range is symmetric); for
  i32, `-(-2^31)` traps. Under (A), `-x` is an Integer only where `x`
  can't be 0. Under (B), it is one wherever kava traps it too, its answer
  0 where doubles give -0 (Lowering's `negated_integer`); an untrapped
  `-x` that may be 0, JavaScript's, stays a double.
- **Narrow where ranges prove it** (decided 2026-12-07, superseding
  "always 64-bit" below): past the zero test, a dividend proven in
  [0, 2^32 - 1] by a divisor proven in [1, 2^32 - 1] is a 32-bit unsigned
  `div` (TypedLowering's `fits_div32`, `nonzero_divisor`), which can't fault
  there; a dividend proven at least 0 by a constant power of two up to
  2^31 takes its remainder with an `and` (OperatorLowering's
  `integer_remainder_items`, which `integer_arithmetic` already gave such a
  `%`); and a quotient of a dividend and a divisor both proven at least 0 is
  proven at least 0, so its `% 4` is an `and 3` (nibble's port). Each
  division gets a remark, applied or missed with the range that refused
  it (Remarks.roc's "DIVISIONS"). Anything else is the 64-bit
  `idiv` or the magic multiply below. kava/tests/integer-narrow-divisions.kava
  holds both sides of each boundary.
- **`divTrunc` and `divFloor`.** The zero test comes first, with its own
  message. Then `cqo; idiv r64`, 64-bit for i32 too, where the ranges
  don't prove the narrow `div` above: never a signed `idiv r32`. The review found that in 32 bits
  `-2^31 % -1` and `-2^31 / -1` raise SIGFPE; in 64 bits they can't,
  since a dividend is never -2^63. For |a| < 2^53 the double quotient
  rounds to the same side of every whole number as the exact one, so the
  truncations agree. A floor is the truncation less 1 when the remainder
  isn't 0 and the signs differ. The range test is needed only for i32's
  `-2^31 / -1`.
- **`%`.** The zero test, then `idiv r64`. The dividend's sign is kept,
  as in JavaScript. The ranges are `integer_remainder`'s, with the
  divisor's 0 ruled out by the test before it. Under (A), the answer is
  an Integer only where the dividend can't be negative.
- **Mixed answers** (one operand still a double): the operation runs on
  doubles as today, and the test's truncation becomes the Integer (under
  (B)).
- **The range test** is 4 instructions with RIP-relative constants
  (slice 4).

## 4. Entry and exit

**The codes that take Integer parameters** are exactly those that meet
all three:
1. `typed_parameters_of` gives the code kinds: a `MakeClosure` of a
   `(Plain, Ordinary)` definition whose signature's names are its
   parameters.
2. It isn't in `escaped_codes`, which `parameter_kind` already checks
   first.
3. `context.trying` is false.

Methods, constructors, arrows and any code with patterned parameters have
no typed parameters today, so they keep their parameters as they are,
and the value entry converts nothing (the review found the first design
describing a method's value-entry conversion that nothing needs). Their
bodies' integer slots still become Integers (a typed `let` in a method is
an integer slot). kava refuses a typed function as a value, so condition
2 never removes a code kava accepted; if it ever did, `parameter_kind`
would say `Value` and both sides would agree.

- **The direct entry takes Integer bits** for those parameters.
  `integer_arguments` passes every argument to such a parameter as an
  Integer: one already an Integer as it is, any other made one by
  `cvttsd2si` at the call (under (A), only an Integer argument, the rest
  a double into a parameter that is then no Integer, settled as
  parameters settle today). Callee and caller both read `parameter_kind`.
- **Exits.** A return converts to a double, as today. A typed caller
  makes the result an Integer again (slice 3). Slice 6 settles Integer
  results the way parameters are settled.
- **Captured parameters.** A captured typed parameter is in `cells`, so
  it is boxed, and `entry_doubles` makes it a double at the entry, as
  today.
- **Versioning.** Its guards test only `Value` and `Number` slots, so they
  never read an Integer as a double. The fast copy renames each slot the
  loop writes to a twin slot past the frame, and the review found that
  the twin is where correctness is decided:
  - **The twin takes its own slot's typed fact.** The slots that are
    integer slots are extended over `fast.copies` and the guard's
    `copied` (twin to original), so an integer slot's twin is an integer
    slot: it never demotes and gets the same ceiling.
  - **No copy writes a double's bits into an Integer slot.**
    `exit_copies`, `exit_items` and the side exits today make an Integer
    a double. For a copy into an integer slot or its twin, the rule
    becomes "made the kind of the slot it is copied into", in both
    directions: Integer to Integer is a move, Integer to double is
    `cvtsi2sd`, and double to Integer is `cvttsd2si`. The last case can't
    arise once twins are typed; it is written anyway, so the copy never
    depends on that. Every other copy keeps today's rule (Integer to
    double unless the generic copy waits with an Integer): an untyped
    slot's kind isn't fixed, and truncating an untyped double (0.5, -0,
    NaN) would change untyped programs' bytes.
  - New test: a typed counter inside a loop that Versioning versions on a
    `Value` number, under `guardsflip`. Without typed twins it prints
    4617315517961601024 (5.0's bits) or similar.

## 5. Narrowing and loop ranges

x86's ranges subsume wasm's `bounded_steps`; no syntactic matcher is
added.

| fact | where it is established | what proves it |
|---|---|---|
| `xs.length` in [0, 2^32] | the `.length` read's kind (existing) | the 32-bit length |
| `i` in `for (let i: i64 = 0; i < n; i++)` at most n.high - 1 inside | the fused ordering narrows the slot on the way that stays (existing) | the test |
| that `i++` needs no test | `range_items` gives nothing for an Integer within the type (existing) | i ≤ 2^53 - 2 |
| an integer slot never leaves its type | the ceiling (§2) | every write is trapped |
| `right < width` makes `right++` test-free | the ordering's narrowing, with `width` now an Integer | the test |
| `side = right - left` needs no test | interval arithmetic (existing) | right in [1, 2^53 - 2], left in [0, 2^32 - 1] |
| `left = i % width` in [0, 2^32 - 1] | `integer_remainder`, dividend at least 0 (existing), divisor's 0 ruled out by the zero test before it (new) | the ranges |
| an item read's index below the length | IndexLowering's straight-run proof, recorded by kava's bounds test (slice 5) | that `cmp` |

**The index sum (slice 5).** `index_sum_trap`'s shape test moves out of
wasm/roc/Lower.roc into IntegerSlots.roc, beside the slot predicate, and
both backends read it. The sum's range test moves into the read's
bounds test, and its cold path tests the sum's range first, with its own
message. A product before the sum moves too where the later operands'
ranges show that an index in range means the product was in range. The
`jo` stays. The cold path tests the operations in source order.

## 6. The other passes

- **Registers:** no change.
- **Inlining:** a typed `let` in an inlined callee lives in a slot the
  inlining adds to the caller's frame, which has no declaration of its
  own. It is not an integer slot, so it loses the ceiling and stays a
  double where it isn't proved an Integer otherwise. That is slower but
  still correct. Carrying the fact into inlined slots is a follow-up.
  An inlined callee's typed parameter is carried (lane i64-items,
  Lowering's `inlined_integers`); its typed `let`s are not yet. Unlike
  `integer_parameter`, it asks neither `escaped_codes` nor
  `integer_arguments`: it trusts kava alone, which is sound only while
  kava lets a typed function be called by its name alone (it refuses a
  typed function as a value), so a function type would re-open it.
- **LoopInvariants:** no rule changes. `bounds_items` reads a kept
  array's length and items through `hoisted_receiver` (slice 5). The
  check is that the trap's jump to a stop isn't counted as a call.
- **Forwarding and FrameValues:** the trap becomes a cold stub that
  ColdPaths moves past the function's end. ColdPaths gets one new rule:
  a slow way that ends in a jump to a stop gets no `jmp done`. The two
  trap routines go into FrameValues' `stops` (slice 4). Since there is no
  value-entry conversion, the two-entry frame rule doesn't change.
- **Versioning:** twins and copies, as in §4.
- **CountedWalks:** no change. The hidden slots are excluded by
  `is_plain_integer`; the walked item is made an Integer by its
  binding's proved kind (slice 3).
- **Remarks:** each kava trap gets one of `Applied(Removed)`,
  `Applied(Integers)`, `Missed(OperandDouble)`, `Missed(Trying)`, and,
  under (A), `Missed(NegativeZero)`. Slice 5 adds `Applied(Moved)`.
  Squares' remark file pins them.

## 7. Tests

**Outputs that must not change:**
- the x86/kava.shale corpus, each held to its `.checked.out` or
  `.strip.out` (under (B), the -0 baselines move as §1 lists, and only
  those);
- squares' `check_squares_same_answers.shale` and its race line;
- `sum_i32.kava`;
- every untyped program (the corpus, fib, bank, nibble, the kernels'
  `.js`), byte for byte, which shows nothing outside kava's facts moved;
- wasm's modules, byte for byte, through the move to IntegerSlots.roc.

**kava/tests/integer-kinds.kava**, in x86/kava.shale's `CHECKED` (every
program not in `CHECKED` is held to `.strip.out`, so any program with a
-0 line must be there), with one trap program for each trap:
- **i64 sums:** `2^53 - 1` (no trap); `(2^53 - 1) + 1`;
  `-(2^53 - 1) - 1`; a chain rounded in doubles, `(2^53 - 2) + 1 + 1`;
  `2^52 + 2^52`.
- **i64 products:** `94906265 * 94906265` (no trap);
  `94906267 * 94906267`; `4294967296 * 4294967296` (`jo`);
  `(2^53 - 1) * (2^53 - 1)`; compound `*=`.
- **i32:** `2147483647 + 1`; `-2147483648 - 1`; `46340 * 46340` (no
  trap); `46341 * 46341`; `-(-2147483648)`; `divTrunc(-2^31, -1)`;
  `divFloor(-2^31, -1)`; `(-2^31) % -1` (no trap; prints 0 under (B),
  -0 under (A)).
- **Division and remainder:** `divTrunc` and `divFloor` at large sizes
  and every sign pair; `%` of every sign pair; `-(2^53 - 1) % -1`;
  compound `%=`; zero divisors.
- **-0:** `0 * -1`, `-4 % 2`, `x = -x` with `x` 0, `divTrunc(-1, 2)`,
  `toI64(-0)`, `Math.min(0, x)` and `Math.max(x, 0)` with `x` from those,
  each printed bare. Under (B), 0 in checked mode, wasm and x86 alike;
  under (A), -0 in all three. Under (B), the literal's refusal is a
  refused test (§1).
- **Boundaries:** a typed function called from untyped code with a
  double argument; an i64 returned to an untyped caller and printed;
  stored into an untyped array; a typed `let` in a scope a closure
  captures, written and read on both sides; `for ... of` over `i64[]`
  with a typed binding; a typed counter in a loop versioned on a `Value`
  number, under `guardsflip`; a constructor, an arrow and a method, each
  with an i64 parameter (no Integer parameters, same output).
- **A program with a `try`:** typed i64 functions beside an untyped
  function holding a `try`. Same output; the remarks say
  `Missed(Trying)`.
- **Loop ranges:** the `i < xs.length` and `right < width` shapes, whose
  remarks say `Removed`.

**Refusals:** none new from js-x86. Under (B), kava refuses the `-0`
literal.

**Plants that go red:**
1. Drop the `jo`: `4294967296 * 4294967296` prints 0.
2. Bound 2^53 for 2^53 - 1: `(2^53 - 1) + 1` doesn't trap.
3. Drop the zero test: SIGFPE in place of the message.
4. Use 32-bit `idiv` for i32: `(-2^31) % -1` raises SIGFPE.
5. Turn the i32 ceiling off: the i32 product's remark changes.
6. Copy raw bits from a twin to a typed slot, or leave the twin untyped:
   the versioned test prints 4617315517961601024 or similar.
7. Ignore `cells` in the predicate: the captured-scope `let` prints
   5e-323-style garbage (`written_slot` already crashes on an Integer
   reaching a cell).
8. Ignore `trying` for typed slots: the try program's remarks change.
   (The first design's plant for slot reuse is gone: the compiler never
   reuses a slot, so it couldn't be built.)
9. Under (B), drop one checked helper's `+ 0`: checked mode and x86
   disagree on its -0 line.

## 8. Measurement

Per inner step of squares, against 161.4 before Boolean item reads
(weights 1.0, 0.4, 0.27), under (B):

| change | before | after | a step |
|---|---|---|---|
| `right < width` | 6 | 2 | -4 |
| `side` | 15 | 3 | -12 |
| `row * width` | 15 | 8 | -7 |
| `+ right` | 12 | 5 | -7 |
| the read's checks that its index is whole | 26 | 16 | -10 |
| `right++` | 13 | 2 | -11 |
| the corner block | ~60 | ~30 | -12 |
| the third read | ~26 | ~16 | -3 |

That is about 66 fewer with slices 1 and 2, about 70 a step from 136.0
now that Boolean item reads have landed. Slices 3 to 5 bring it to 50 to
60. Under (A), `row` and its products stay doubles: only the loop test,
`side`, `right++` and part of the read are saved, about 30, so about 105.
The uncertainty is about ±15. Roc is 23.3.

fib, bank and nibble don't move: they are JavaScript with no kava facts,
the same bytes. `sum_i32.kava` gets its new count.

## 9. The staged plan

0. **The -0 decision** (built, under (B)). Under (B): checked helpers, wasm's division and
   remainder, the literal's refusal, the baselines that move. Under (A):
   nothing.
1. **Shared facts** (built). IntegerSlots.roc (`whole_locals_of`,
   `integer_locals`, `is_plain_integer`) and the ranges in KavaTypes on
   the facts, with wasm's modules byte identical and x86's output
   unchanged. No behaviour changes.
2. **Typed Integers in x86.** Integer slots (stores, ceiling, typed
   twins), Integer parameters for the named codes, `+ - *` (`jo`), unary
   `-`, steps and orderings in int64, trapped answers, Versioning's
   copies, `trying` off. Measurable alone.
3. **Division and conversions.** `idiv r64` for `divTrunc`, `divFloor`
   and `%`; conversions; `proved_after`'s conversion.
4. **The trap's shape:** cold stubs, `stops`, RIP-relative constants.
5. **Reads:** the bounds proof, the kept length, `index_sum_trap` moved
   into IntegerSlots.roc and sunk.
6. **Integer results** for typed returns.

Each slice is one lane, run through the gate, `counts=1` and
`scaling=1`, with the squares listing read again after it.

## 10. Risks

**Decided:** (B) for -0 (§1), built as slice 0: about twice the squares
gain, three backends simplified together, and Roc's meaning. It cost
three wasm baselines, a few checked helpers, an i64 negation's trap and
one refusal.

**Settled by the reviews** (leans taken, not questions):
- refuse the `-0` literal;
- typed Integers off in a program with a `try`;
- no Integer parameters for methods, constructors or arrows;
- the shared facts moved to one home.

The race's input (js-x86 on typed kava, beside its strip row against
node) belongs to the squares plan, not to this design.

**Risks:**
- Eager conversion in `proved_after` costs an extra `cvttsd2si` and
  `cvtsi2sd` pair on an item copied straight back into an array.
- x86's `cells` and wasm's non-Plain slots differ on boxes that hold no
  integer (§2); a new kind of box would need its own reading of both.
- The scaling tier's walk counts may move: typed parameters settle
  sooner, but integer slots meet Integers at every head.
