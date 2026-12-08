# The compiler's queue

The code here was written by AI coding agents (Claude), with human supervision.

This page is the one list of compiler work that is pending: what each item is, its state, and where its detail lives. It was written on 2026-12-07 and brought up to date after that night's batch merged (master c2d03af) and its verdict (RACES.md, 2026-12-07). Done work belongs in `git log`, so an item leaves this page in the commit that finishes it. Like every doc here it orients and drifts: the code and the tiers are what is true.

## The goal

**KavaScript contestants beat Roc on every x86 race, correctness is kept, and the wasm races don't regress.** Each race has a `.kava` contestant compiled by js-x86, racing a Roc release build, executable against executable, on a quiet box, and its verdict is recorded in RACES.md the hour it is measured. A race is won when its KavaScript contestant beats Roc in such a verdict; it then stays on as a regression guard.

**An item is done** when all four hold:

1. It is merged to master as part of a batch: the lanes that have reported are stacked, one gate set runs on the stack, and master fast-forwards.
2. It is measured on the KavaScript contestant it serves: first by instructions (benchmark_races/LADDER.md, rung 1), then in the next timed verdict.
3. The verdict is recorded in RACES.md.
4. Whatever it designed or decided is in the repo's docs, in the place those docs already use.

**States used below:** *not built*; *designed* (a design exists in a doc, nothing built); *on branch X* (built, not merged); *parked as X* (built in part and set aside, with the reason); *decision* (waits on the maintainer's call, options listed in the last section).

## Where the races stand

From RACES.md, x86 verdicts only: every wasm row is being retaken with both contestants under `--no-liftoff` (RACES.md, "Fairness and noise"). Bank, rocco and text are plain-JavaScript contestants from 2026-12-06 (master d8b70e0), history until their ports exist.

| race | KavaScript contestant | compiled/Roc at the last verdict | what the port needs |
|---|---|---|---|
| squares | `benchmark_kava_programs/squares_solution.kava` + `squares_race.kava` (benchmark_races/squares/race.program) | 2% slower, even within the spread (5.42 s against 5.33 s, 2026-12-08 after Webs) | nothing: speed only |
| fib | `benchmark_kava_programs/fibonacci_bignum.kava` | 32% faster (37.78 s against 55.17 s, 2026-12-08 after Words64; Roc's rounds spread 48.2 to 63.6 s) | nothing: speed only |
| nibble | `benchmark_kava_programs/nibble_machine.kava` | 7% slower (22.13 s against 20.73 s, 2026-12-08 after Webs; 71% slower on 12-07's afternoon) | nothing: speed only |
| bank | kava/tests/bank/map.kava (checks under kava, held to bank_race.js) | 0.67 (plain JS) | a typed class js-x86 compiles; `Map<string, Account>` in js-x86 (decided 2026-12-07: the port races with the Map, as Roc's Dict) |
| rocco | a draft, parked as `parked/rocco-kava-draft` | 23.45 (plain JS) | item loans, part B (kava/LOANS.md) |
| text | none | 18.06 (plain JS) | tagged unions; an item read of an array of arrays (the kerning table) |
| city | `benchmark_kava_programs/city.kava`, fully typed (2026-12-07) | 4% faster (27.06 s against 28.18 s, 2026-12-07, its first race); to be rerun, its Roc now mirrored (benchmark_races/city/README.md, items 9 and 10) | none |

## Contestants: giving each race a KavaScript port

- **rocco.** Needs item loans, `f(lent worlds[k])`. *Designed* in full (kava/LOANS.md). Part A, the new-value rule, is *on branch item-read* (f7cc741, 460d3cd, 55e5a81), with its two reviews' holes fixed; it was cut from 279a64f, so it needs a rebase over the kava reader's split (5601392 and after) and one more cold review before it merges. Part B (the loan itself) is *not built*; part C (no ownership words on numbers) is *not built*. Then the port: the types to use, its one disclosed risk and the frame's four steps are in benchmark_races/rocco/README.md, "A KavaScript port". A draft of the port is parked as `parked/rocco-kava-draft`.
- **text.** Needs tagged unions (kava/LANGUAGE.md section 3, "Tagged unions": decided, not built in any backend) and an item read of an array of arrays for the kerning table (refused today; LANGUAGE.md section 3, "Index reads of arrays and records"; part B's loans cover an array of arrays only as a `lent` argument, not a number read out of one), and types on destructured parameters (refused until enforced, section 2.16). *Order decided* 2026-12-07: item loans part B (rocco) first, then tagged unions (text, and city's full port); the kerning read gets its design with the tagged-unions lane.
- **bank.** Needs a typed class that js-x86 compiles (js-x86 refuses a class's declared field today: "a class's declared field isn't compiled yet") and `Map<string, Account>`. The port exists (kava/tests/bank/map.kava). *Decided* 2026-12-07: it races with the Map, the same shape as bank_race.roc's `Dict(Str, Account)`. js-x86's class fields and Map are *not built*.
- **city** (big daddy until 2026-12-07). Fully typed: `city.kava` was ported by refusal (benchmark_races/city/README.md, "Porting by refusal") and is the contestant; the closures became records and named functions, the exceptions, the `null`s and the timers are gone, and the census's printed object is formatted by hand until typed Kava's `print_line(s: string)` lands (a lane of its own). Its first race against Roc, 2026-12-07, was the first Kava win (RACES.md).

## Speed: making the contestants faster

Ranked by the estimated gain on a KavaScript contestant. The estimates are read from instruction listings, not measured, unless the line says so; the savings overlap, so they don't add. "A point" is nibble's unit (its Roc build runs 92.6 instructions a point, counted at master d8b70e0); "a limb" is fib's `addInto`.

**i64 lowering (fib, nibble, squares): the main line.** The 2026-12-07 verdict put fib's port 2.55x and nibble's 2.94x slower than Roc, where their plain JavaScript was 41% faster and 23% slower: typed i64 code costs more than untyped code today. Fib's and nibble's ports ran 2.4 to 2.5 times the instructions of their `.js` (callgrind, 2026-12-06, before the batch), and every extra instruction came from how i64 is lowered.

| item | serves | estimate | state |
|---|---|---|---|
| A branch-free select for an integer result (`s >= BASE ? 1 : 0`, fib's carry): the facts' fused list drops it for i64 | fib | likely fib's largest item in time; a data-dependent branch would explain time growing 4.6x where instructions grow 2.36x (inferred; the box has no counters) | not built |
| The inliner sees past `divTrunc` in a call's argument, and a site whose callee it can't find gets a remark | nibble | about 20% of nibble's port (measured by hand: `op` on its own line) | built (lane nibble-div): `step` inlined; a call of no arguments found too; with the item below, nibble 300 counted 2,912,438,285 to 1,803,857,885 instructions |
| i64[] items and loop indices kept as integers, not doubles | fib, nibble | 5 to 6 instructions a limb or a line | loop indices: built (lane i64-items): a loop calling a kava conversion is planned, so nibble's walk is counted and its place an Integer, nibble 300 counted 1,803,857,878 to 1,405,534,678 (x86/INTEGERS.md); fib's indices were Integers already. Then an inlined callee's typed parameters are integer slots (`inlined_integers`), so nibble's `run` stays an Integer through `step`: 1,035,685,078 (-42.6% in all). An inlined callee's typed `let`s are not carried yet. Items: blocked on a decision: an `i64[]` is boxed doubles, so a read converts once and a store once until a `Words64` layout (the typed-array design) |
| Proven ranges in `%` and `divTrunc` (`and 3`, a 32-bit `div`) | nibble | about 12 instructions a line, plus the 64-bit divide's latency | not built; DECIDED 2026-12-07: narrow divides where ranges prove them safe (a 32-bit `div`, `and` for `%` of a non-negative by a power of 2), each refused case with a remark; built (lane nibble-div): Lowering's `division_remarks`, x86/INTEGERS.md §3 |
| `divTrunc` by a constant power of two of a dividend at least 0 as a `shr` (today the magic multiply) | nibble (`divTrunc(bits, 4096)`) | about 4 instructions a point | not built |
| A signed 32-bit `idiv` where both ranges lie within the i32's and -2^31 by -1 is ruled out by them | none yet | not estimated | not built; wait for a contestant that divides signed values |
| Plain-JavaScript twins of kava/tests/inline-past-conversions.kava and integer-narrow-divisions.kava in x86/tests/ | x86/programs.shale | none: coverage | not built; INLINED and VERSIONED would move |
| Callees KnownFunctions doesn't know (remarked `callee-not-found`): programs with classes (x86/kernels/fields.js, method.js), heap_reset's `reset` and `take`, integer-select.kava's `stepped` | heap_reset, class programs | not estimated | not built |
| `callee-not-found` also lands on top-level calls outside any loop (`console.log(run(2))`), beside `call-not-in-loop` for others: noisy remarks goldens, output unaffected (nibble-div's review) | remarks only | none | not built |
| Typed divisions inside class methods get no `narrow-divide` remark (nibble-div's review, `C.m`) | remarks only | none | not built |
| The ±2^53 range test after each i64 `+ - *` | fib, squares | 24 of fib's 95.5 instructions a limb | decision |
| An i64 item's conversion fused with its load and store: `cvttsd2si r64, m64` on a read and `movsd m64, xmm` on a store, in place of a `movq` through a register; with the dead copies before fib's store (`movsd [rbp-0x90]`, `mov r8, r11`, `mov rdi, [rbp-0x50]`) | fib, nibble | 2 to 3 instructions a limb, 1 a line (read from the listings, not measured) | not built; a memory form of the conversions touches X86, InstructionTable, Moves and Registers |

**nibble's listing** (the gap against Roc at d8b70e0, 252.1 instructions a point against 92.6; ±25%). The copy chain at the division and the inlined step's result slot are merged (336a6e5, 24e90b5, ec670a3, in master c2d03af; nibble's `.js` at rung 1 went from 1,239 M to 1,108 M instructions against master's compiler, as ec670a3's message counts it). Neither is measured on the KavaScript port yet. What is left:

| item | estimate a point | state |
|---|---|---|
| Inline `f` into `main` (Inlining's leaf rule declines it, `callee-not-leaf`) | about 40 | not built |
| Register homes for `program`, `op`, the walk's items and length | about 28 | parked as branch `parked/loop-homes-wip`: the slice made nibble 3.6% worse (127.0 M to 131.6 M, cachegrind, 30 rounds), not diagnosed |
| Compare against an immediate, no copies (`mov rbx,2; mov rax,r11; cmp r11,rbx` to `cmp r11,2`) | about 18 | not built |
| A setcc and movzx rule for a compare whose answer is a boolean value | not estimated | not built |
| `places` items read as integers (no `cvttsd2si`) | 12 | the walk's place round trip is gone (lane i64-items); the item's one `cvttsd2si` waits for a `Words64` layout |
| `run === ACCEPTED` as an integer compare | about 8 | not built; inlining `f` subsumes it |
| Jump threading and tail duplication (`op === 2` tested again) | 4 to 6 | not built |
| `count` as an Integer | about 1.4 | not built |
| A never-changed literal array carried through the inlined `f`, unrolled, divisions by powers of 4 made shifts | 50 to 70 more, under Roc | not built; large; last |

The listing's estimate: with all but the last, about 100 to 110 instructions a point; with the last, about 40 to 60. In time, the loop-carried items (the run's trip through the frame, register homes) matter more than the call: the quiet-box time ratio was 1.23 where instructions were 2.74x, because Roc's 64-bit `div` sets its time.

**wasm (fib, nibble against roc-wasm).** Counted under `--no-liftoff`, nibble's module runs 443.9 instructions a point on master against roc-wasm's 102.6 (2026-12-08; 314.3 on the unmerged nibble-gap lane). Its next steps need integer ranges on the wasm side, which wait on the decide-then-emit refactor of js-x86's lowering (decided 2026-12-08): the range analysis is x86's lowering run without emitting, so it can't be shared until decisions and emission are apart.

| item | serves | estimate | state |
|---|---|---|---|
| CountedWalks' index an integer slot in wasm: nibble's counted walk over `places` keeps its index a double, so each item read tests it in f64 (`checked_read_instructions`) and converts it | nibble | about 4 conversions and 3 f64 compares a line (read from the listing, not measured) | built, merged 2026-12-08 |
| The quotient's f64 round trip: an integer `divTrunc` answers a double after an f64 range test (`integer_division_instructions`), truncated again for the `% 4` after it | nibble | 3 conversions and 2 f64 compares a line (read from the listing) | built (wasm-carry, merged 2026-12-08, 1c22bc8c) |
| wasm's `boolean[]` bytes under LaidOut's decision too: wasm lays every `boolean[]` out as bytes by its own fields, where `i64[]` words now follow `LaidOut.decision_of`; one home for every layout | none (one home) | none | not built |

**Allocation (rocco, text).** x86/ALLOCATION.md has the design and the measurements. Lanes A to C are merged.

| lane | what | estimate | state |
|---|---|---|---|
| D | Non-leaf inlining, callees first; the `Patterned(k)` arguments form first, so destructured callees are seen | up to about 9,000 of rocco's 9,490 allocations a round, about 19% of its instructions from allocation alone | designed (x86/ALLOCATION.md, "Lane D") |
| E | A collection floor of 2 MiB in place of 8 MiB | rocco's last-level write misses 3.4x fewer for 10.9% more instructions (counted); time unclear | needs a quiet-box timing after D |
| F | Merged sibling sites replaced as one set of slots (text's pen chain) | the pen chain is about 83% of text's allocations (inferred) | designed in outline |
| G | Frame slots for `passed-down` sites lane C refuses | about 5% of rocco's instructions, if D leaves them | designed in outline |

**Registers and frames (every race).**

- **Register homes per loop** (the slice above, parked), then the later slices of the registers design: calls inside a region, doubles in xmm homes (none exist; x86/kernels/README.md names the gap), the stack limit and heap end read from the runtime's state rather than held in r12 and r14 (measured on fib first), and liveness, so a dead home skips its loads and stores. *Not built.*
- **Extra registers a function at a time** (`rsi`, `rdi`, `r8` where the function names none): parked as branch `parked/extra-registers-wip`: nibble 7.2% worse (rung 1, 300 rounds), its code_1 paying a save and a restore, 2 instructions a call, over 35,043,000 calls for a place moved only at loop depth 1; the same root as the loop homes' slice: a fixed cost an entry that static loop-depth weights can't weigh against trips. Call frequency in the weights would unblock both.
- **Scattered register facts left after the one table** (InstructionTable's `operands_of` and `faults_of`, 2026-12-07): the stop lists have two homes (`RuntimeBuilders.stop_labels` and Moves' stop declarations), and Registers' header restates the forms' `implicit` rules in prose and in an expect. *Findings, not fixed.*
- **Webs' two losses against master** (branch register-pool-3, counted by x86/cost.shale, 2026-12-08): x86/kernels/fields.js 1,680 M to 1,780 M instructions (+6.0%, not yet analysed) and push.js 665 M to 685 M (+3.0%: the inner loop's copy of `r` to a stack place takes rbx, where in the frame FrameValues serves the load from r's slot and Moves folds it into `add rax, [rbp-0x10]`; the fix is a prepared fact, the loads FrameValues forwards or serves from another place, weighed as nothing; the rough copy rule of aaabac4a cost nibble 15%). *Not built.*
- **Twin coalescing in a versioned loop:** a fast copy's integer twins handed back as one move. Blocked: `Lowering.guard_items` converts slot by slot, and the exit copies hand back only written slots. *Designed, blocked.*

**Rocco beyond allocation.** Rocco's hand-inlined ceiling in plain JavaScript, every allocation gone and every call inlined, still runs 16.6 times Roc's instructions (counted, 2026-12-06): 47 M of its 48.8 M are program code, and where they go is not known. *Not analysed.* It decides how much D to G can win.

## Correctness

Every removed check moves weight onto a proof. These keep the fast code honest.

- **A build mode that puts every removed check back and fails loudly if one fires.** *Not designed.*
- **wasm's store tests its bounds twice** (wasm/roc/LowerHeap.roc, the store around lines 306 to 338), found by the bounds lane's review. *Not built.*
- **A front-end test for Int32Items' fast copies,** which keep kava's bounds test in front (64cae5a). *Not built.*
- **`is_known_array` in `is_moved` and `is_sum_moved`** (x86/roc/TypedLowering.roc) should become `is_in_line`, the allow-list 64cae5a made one home. *Not built.*
- **A crash in the allocation facts should fall back** to the program as it was, as a refused inlining does. *Not built.*
- **A refusal as a record** (`{code, at, why}`), so each code can fall back on its own rather than as text. *Not designed.*
- **Counted mode's TypeError names `Symbol(kava site n)`** where it should name the method. *Not built.*
- **Every refusal prints its kind** (kava's kinds: needs a fact, incomplete compiler, wrong code or claim), each message starting with it. *Decided* 2026-12-07: one sweep lane, a test holding each kind. *Not built.*
- **for-of freezes its array** (item loans' A4): `for (const p of xs) { xs[0] = v; ... }` is accepted today. Its own lane (decided 2026-12-07); it unlocks a loop's item as a loan root. *Designed* (kava/LOANS.md, "A4").
- **Bare reads of records of numbers need `lent` or a copy** (queens has 4 such reads). *Decided* 2026-12-07, a later lane; *not built*.
- **A class field of record type can't be declared,** and its message's suggested fix doesn't compile. A plain bug. *Not built.*
- **wasm copies the heap's kind codes by hand** (wasm/roc/Arrays.roc and Objects.roc write the numbers) rather than calling `HeapKinds.kind_code`, and Arrays.roc's comments predate BooleanBytes and RawItems. A second home that can drift. *Not built.*
- **wasm's `reserve` choice between Items and RawItems is untested,** and no running program reads a header back. *Reported by a review, not checked against today's expects.*
- **wasm keeps its own array-layout hints** (`Fields.apply_hints`, LowerSignatures) rather than reading kava's typed array-literal sites. *Not built.*
- **Two latent heap edges a review named:** a push that grows an array from capacity 0 (Runtime.roc's doubling, at least 4), and an allocation of exactly the mapped size stopping as "full of what is still reachable" (`ja` where `jae` is meant). *Reported, not checked in the code.*
- **Escapes' summaries are a fixed point over the whole program**, every code each round, not callees first by recursive group (CLAUDE.md's first smell). Correct, but its cost grows with the program; look at it before lane D leans on it. *Not built.*
- **A comparator may change the array it sorts:** `people.sort((a, b) => { people.push(...); ... })` and a nested `people.sort(...)` inside the comparator are accepted (the city review's a10, a11). The receiver should be on loan for the sort's length, as for-of's array will be. *Not built.*
- **A `switch` break inside `while (true)` is refused as reaching the end:** `while (true) { switch (x) { case 1: break; default: return 5; } }` never falls out of the loop, but the end-reaching rule refuses it (the city review's e19). An over-refusal. *Not built.*
- **A literal past 2^53 is printed rounded in its refusal:** `const big: i64 = 9007199254740993` is refused naming `9007199254740992` (the city review's c01); the refusal should quote the literal as written. *Not built.*

## Tooling and races

- **x86/one.shale ignores a test's `// arguments:` line** (its header says so): a test that reads argv runs with none. *Not built.*
- **kava's conversions end the run of constants.** A top-level `const rounds: i64 = process.argv.length > 2 ? toI32(Number(process.argv[2])) | 0 : toI32(300);` above the other consts ends js-x86's run: nibble's port at 300 rounds ran 4,468,721,734 instructions with the line above the consts against 2,912,438,401 below them (53% more, 172 M in the runtime; x86/cost.shale counted=1, 2026-12-07, master 6f30bdd). 24b509d's allow-list names `Number(...)`, `process.argv` and `?:` but not kava's `toI32`/`toI64`/`toNumber`. The ports put the line below the constants (8305d81), so the races don't pay it today. *Not built:* add the conversions to the allow-list, with a test of each beside a near miss.
- **kava's identity check as a committed tool** (wasm has wasm/identity.shale; kava's is uncommitted). *Not built.*
- **A committed `x86/grind_hot.shale`:** callgrind joined to objdump with js-x86's labels, which three gap analyses have now written for themselves; and a mode that prints the op or source line behind a `code_N_M` label. x86/profile.shale doesn't take squares or the kava races. *Not built.*
- **kava's cost check scans each claim in `length_held`** (kava/roc/KavaCostCheck.roc), a per-claim scan not yet in QUADRATIC.md's ledger. *Not measured.*
- **The gate's cost:** run guardsflip only where the compiler reports side exits (about 75 s a run, estimated by a review of the test strategy, not measured); and measure the cost tests' CPU, lowering `base` only where a test spends over 5 s. *Not built.*
- **The callees-first survey's open measures:** the sweeps' counts and typing's share of compile time, and whether the optimistic phase is monotone, which a Gauss-Seidel order would need. *Not measured.*
- **`Int32Array` as a heap kind's name** (x86/roc/HeapKinds.roc) collides with JavaScript's typed array. Low. *Not built.*
- **consumed_read's shape for a helper that returns `{reader, ...}` in a loop.** *Not built.*
- **`examples.program`'s path runs 45 instructions a step against Roc's 26.** *Not analysed.*
- **rocco and text read their sizes from the arguments,** as city's `args` list does; today their sizes are `const`s, which favours js-x86. *Not built.*
- **squares: a deeper analysis on a clean box** of the 11% left (5.45 s against 4.91 s on 2026-12-07; rounds 1.12, 1.11, 1.10). *Not run.*
- **rocco, part 2 of its gap analysis:** counts per frame step at 1 and 40 rounds per contestant, and Roc twins of the point loop and compose kernels (approved). Waits on the port.
- **queens as a race,** later. *Not designed.*

## Decisions waiting on the maintainer

| decision | options | the lean, where one was given |
|---|---|---|
| The ±2^53 range test after i64 `+ - *` | keep it; hoist it with loop facts (fib's BASE bounds its limbs); make i64 a true int64 that traps on overflow (`jo`, as Roc does), which changes kava's meaning | the maintainer's stance (2026-12-05): stay conservative and do what other languages do; change it only if it is a true blocker. It isn't one today: fib's port is within 1% of Roc with the test in place (2026-12-07) |
| wasm's `i32[]` at the page's boundary | cross it as an `Int32Array`; keep today's form | deferred (2026-12-07): no x86 race needs it, and the wasm races only must not regress; ask when a wasm page program needs it |
