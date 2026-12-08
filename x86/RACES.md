# The races' latest verdicts

The code here was written by AI coding agents (Claude), with human supervision.

**node left the benchmarks on 2026-12-06** (Steve's call): Roc is the opponent, so a section after that date has no node column, ratio or timing. node stays in the gates as the oracle, and a race whose outputs are held to node's runs it once, untimed. The node columns below are history.

The SAT race was retired on 2026-11-28 (tag parked/sat-race; x86/LADDER.md, "Tried and parked"), so a section after that date has no SAT row. The SAT rows below are history, the record of what was measured.

Each race has its own README, which says what it runs and how (x86/race for fib, x86/bank, x86/nibble, x86/bigdaddy, x86/rocco, x86/textrace and x86/buildrace). Every race's Roc contestant lives in benchmark_roc_programs/ since 2026-12-08, named for its race (fibonacci_bignum.roc, nibble_machine.roc, squares_race.roc and their `_wasm` twins, city.roc, bank_race.roc, rocco.roc, textrace.roc), with the wasm platform at benchmark_roc_programs/wasm_platform/; the sections below keep the paths and names of their day. This page keeps only the latest verdicts, side by side, with when and how each was taken, so a later run has something to be read against.

**The method, for every row below:** the median of three runs, on a quiet box (a shared 2-core VM), each run timed from outside the program, from its start to its exit. Times are wall times. The box's load is its load average while the runs went.

## 2026-12-08, 11:47 to 12:10, master 5f311f98, load 1.0 to 1.3, a quiet box

Nibble then fib on wasm (`contestants=roc-wasm,kava-wasm runs=3`), after js-to-wasm's two gap fixes (QUEUE, "wasm"): integer constant divisors and inlined integer parameters, one decision shared with js-x86 (x86/roc/ConstantDivisor.roc, IntegerSlots.inlined_wholes); then `i64[]` as words where LaidOut keeps them (the same LaidOut decision as js-x86, ItemLayouts.uses_of) and unguarded item reads in line. Every output matched; the same method; nothing else ran.

| race | KavaScript | Roc | against Roc | the three rounds |
|---|---|---|---|---|
| nibble on wasm (kava-wasm, roc-wasm) | 80.16 s | 27.67 s | 2.90x slower | 2.99, 3.00, 2.77 |
| fib on wasm (kava-wasm, roc-wasm) | 134.78 s | 95.49 s | 1.41x slower | 1.50, 1.31, 1.35 |

From 4.30x and 1.58x at 08:55 and 09:06. Nibble's next gap is the counted walk's index, still a double in js-to-wasm; fib's is the carry's f64 select (QUEUE).

## 2026-12-08, 09:06 to 09:24, master 9ed39eff, load 0.7 to 1.1, a quiet box

Fib's first race on wasm (`x86/race.shale runs=3 contestants=roc-wasm,kava-wasm`): fibonacci_bignum.kava compiled by js-to-wasm against fibonacci_race_wasm.roc on the Roc wasm races' platform. F(740000), every output matched (sha256); the same method; nothing else ran.

| race | KavaScript | Roc | against Roc | the three rounds |
|---|---|---|---|---|
| fib on wasm (kava-wasm, roc-wasm) | 160.78 s | 101.79 s | 1.58x slower | 1.62, 1.57, 1.54 |

On x86 the same KavaScript is 32% faster than Roc; js-to-wasm has none of js-x86's Words64 layout or integer work yet (QUEUE).

## 2026-12-08, 08:55 to 09:06, master 9ed39eff, load 0.9 to 1.2, a quiet box

Nibble's first race on wasm (`x86/nibble.shale runs=3 contestants=roc-wasm,kava-wasm`): nibble_machine.kava compiled by js-to-wasm against nibble_wasm.roc on the Roc wasm races' platform, both under one node and host. Every output matched; the same method; nothing else ran.

| race | KavaScript | Roc | against Roc | the three rounds |
|---|---|---|---|---|
| nibble on wasm (kava-wasm, roc-wasm) | 123.29 s | 28.66 s | 4.30x slower | 4.38, 3.98, 4.31 |

The first race the KavaScript loses on wasm, and by far. Nibble's x86 gains (integer walks, inlining past `divTrunc`, narrowed divides, ranged words) were js-x86's alone; js-to-wasm has none of them yet (QUEUE).

## 2026-12-08, 08:54 to 08:56, master 9ed39eff, load 1.2

Squares on wasm alone (`x86/squares.shale runs=3 contestants=roc-wasm,kava-wasm`), after js-to-wasm computes `divTrunc` and `%` of the same operands with one division (wasm/roc/LowerDivisions.roc; count_squares had a div_s and a rem_s, now the div_s alone). Every output matched; the same method; nothing else ran.

| race | KavaScript | Roc | against Roc | the three rounds |
|---|---|---|---|---|
| squares on wasm (kava-wasm, roc-wasm) | 6.18 s | 11.39 s | 46% faster | 0.59, 0.63, 0.54 |

Within the spread of the 07:56 run (0.59, 0.56, 0.64): the one division less is not visible at this size.

## 2026-12-08, 07:56 to 08:02, master 037addf9, load 0.9 to 1.3, a quiet box

After Webs, the register allocation as one algorithm (x86/roc/Webs.roc: values split by their reaching stores, weighed, made to interfere, colored into the four spare registers and rsi and rdi where the lowering doesn't use them, every rule checked when the code is compiled), and FrameValues' value-numbering rules. Squares (`x86/squares.shale runs=3`, all five contestants) then nibble (`x86/nibble.shale runs=3`), every output matched. Same method: pinned, health bounds held, a warm-up discarded, the median of 3. Nothing else ran.

| race | KavaScript | Roc | against Roc | the three rounds |
|---|---|---|---|---|
| squares on x86 (kava-x86, roc) | 5.42 s | 5.33 s | 2% slower | 0.98, 1.06, 0.97 |
| squares on wasm (kava-wasm, roc-wasm) | 6.44 s | 10.91 s | 41% faster | 0.59, 0.56, 0.64 |
| nibble, 21,000 rounds | 22.13 s | 20.73 s | 7% slower | 1.14, 1.10, 1.01 |

Squares on x86 is even within the rounds' spread (two of three went to the KavaScript); its executable runs 3.4% fewer instructions than before Webs. Nibble is 7% slower, from 12% that morning (Roc's own median moved from 18.13 to 20.73 s between the two runs, so read the ratio, not the seconds). The `__multi3` disclosure of the 2026-12-07 squares row stands for the wasm pair.

## 2026-12-08, 04:03 to 04:06, master 30a32955, load 1.5 to 2.6

Nibble alone, after ranged words (x86/ARRAY_LAYOUTS.md §4a: `places` walked as an `i64[]` of words carrying its 1 to 1024 range, so its divides stay narrow; −5.7% instructions at rung 1). Same method: pinned, health bounds held (others on core 1 at most 1.3%), a warm-up discarded, the median of 3. The squares lane was building on the other core.

| race | KavaScript | Roc | against Roc | the three rounds |
|---|---|---|---|---|
| nibble, 21,000 rounds | 20.31 s | 18.13 s | 12% slower | 1.18, 0.94, 1.13 |

From 14% slower the evening before; one round (0.94) was a Roc round slowed by the box. The register work on lane register-pool-3 (nibble −4.2% instructions more, not merged) is next.

## 2026-12-08, 03:56 to 04:02, master 30a32955, load 1.2 to 2.0

Fib alone, after Words64 (x86/ARRAY_LAYOUTS.md: a typed `i64[]` stored as plain 64-bit words, W0 to W1c, and the batch with value sinking): fib's `addInto` went from 54 to 46 instructions a limb, −14.8% at rung 1. `x86/race.shale runs=3`, F(740000), every output matched (sha256). Same method: pinned, health bounds held (steal at most 1.4%, others on core 1 at most 1.6%), a warm-up discarded, the median of 3. The squares lane was building on the other core.

| race | KavaScript | Roc | against Roc | the three rounds |
|---|---|---|---|---|
| fib, F(740000) | 37.78 s | 55.17 s | 32% faster | 0.72, 0.60, 0.68 |

Roc's rounds spread from 48.24 to 63.59 s (its earlier verdicts: about 48.7 s); against Roc's fastest round the KavaScript is still 22% faster. From 1% slower at the 2026-12-07 verdict.

## 2026-12-07, 23:28 to 23:31, master 2b45606c, load 2.0 to 2.2

Squares, all five contestants (`x86/squares.shale runs=3`), 400 maps of 200 by 200 at 40% trees, every run's output matched. The wasm pair runs under one node (v22.23.2) and one host, on the Roc wasm races' platform (x86/roc_wasm_race_platform/, moved there today). Same method: pinned, health bounds held (one kava-x86 try refused and retried; steal at most 2.9% in one kava-x86 run), a warm-up discarded, the median of 3. Two agents' builds were running on the other core: the x86 pair's spread is wide, so its ratio is a guide until a quiet-box run.

| race | KavaScript | Roc | against Roc | the three rounds |
|---|---|---|---|---|
| squares on wasm (kava-wasm, roc-wasm) | 5.89 s | 10.58 s | 44% faster | 0.55, 0.61, 0.58 |
| squares on x86 (kava-x86, roc) | 5.82 s | 5.19 s | 12% slower (noisy) | 1.02, 1.38, 1.10 |

A forced difference on wasm, disclosed: Roc's overflow-checked U64 multiply compiles, on wasm32, to a call of compiler-rt's 128-bit multiply (`__multi3`), which a cold audit measured at about 27% of roc-wasm's work a map; Kava's checked multiply is inline. wasm32 has no 64×64→128 multiply, and taking Roc's check out would leave it checking less than Kava, so it stays. js-to-wasm pays one extra division a tree (QUEUE).

## 2026-12-07, 20:57 to 21:00, master 8dcb592b, load 1.00 to 1.01

Nibble alone, after the i64-items lane: a loop whose only calls are kava's conversions is planned, so its walk over `places` is counted, and an inlined callee's typed integer parameters are integer slots in the caller, so `run` stays an integer through the inlined `step` (c41bccde, 6a3f982a, 72cf410d; the port ran 42.6% fewer instructions, 1.80 G to 1.04 G at 300 rounds, counted). Same method: pinned, health bounds held (steal at most 0.3%, others on core 1 at most 0.3%), a warm-up discarded, the median of 3.

| race | KavaScript | Roc | against Roc | the three rounds |
|---|---|---|---|---|
| nibble, 21,000 rounds | 21.23 s | 18.57 s | 14% slower | 1.11, 1.19, 1.21 |

From 71% slower that afternoon. The one conversion left in the loop is the `places` item read, a boxed double's `cvttsd2si`, which the Words64 layout would remove (QUEUE.md).

## 2026-12-07, 15:50 to 15:56, master 97d592cc, load 0.96 to 1.00

City's first race (big daddy's race until today, renamed when its KavaScript port made it its own program): `x86/city/city.kava`, fully typed, compiled by js-x86's kava mode, against `x86/city/city.roc`'s release build (`x86/city.shale runs=3`), 15,000 days of a city of size 10, every run's output held to node's (city.js, untimed). Same method: pinned, health bounds held (steal at most 0.1%, others on core 1 none), a warm-up discarded, the median of 3.

| race | KavaScript | Roc | against Roc | the three rounds | peak, KavaScript / Roc |
|---|---|---|---|---|---|
| city, 15,000 days | 27.06 s | 28.18 s | 4% faster | 0.93, 0.87, 0.99 | 8.8 / 1.4 MiB |

The first race a KavaScript contestant has won against Roc. Its port, made by following kava's refusals, is logged in `x86/city/README.md`, "Porting by refusal".

## 2026-12-07, 13:02 to 13:05, master 78068e90, load 0.92 to 1.30

Nibble alone, after the inliner saw past `divTrunc` and typed divisions narrowed where ranges prove it (c8dc9e4c and after; the port ran 38% fewer instructions, 2.91 G to 1.80 G at 300 rounds, counted). Same method: pinned, health bounds held (steal at most 0.7%, others on core 1 at most 0.4%), a warm-up discarded, the median of 3.

| race | KavaScript | Roc | against Roc | the three rounds |
|---|---|---|---|---|
| nibble, 21,000 rounds | 31.09 s | 18.21 s | 71% slower | 1.72, 1.66, 1.58 |

From 52.90 s at 10:39 to 31.09 s, 1.70x faster.

## 2026-12-07, 10:39 to 10:51, master 9a72991, load 0.95 to 1.16

The same three races, after the branch-free integer select merged (972dfef and after: `s >= BASE ? 1 : 0` and the like compile to a compare and `setcc`, or a `cmov` into an integer slot; fib's port ran 26.5% fewer instructions, 10.98 G to 8.07 G at N = 100,000, counted). Same method as the section below: pinned to core 1, health bounds held (steal at most 0.4%, others on core 1 at most 0.9%), a warm-up round discarded, the median of 3.

| race | KavaScript | Roc | against Roc | the three rounds | peak, KavaScript / Roc |
|---|---|---|---|---|---|
| fib F(740,000) | 49.13 s | 48.69 s | 1% slower | 1.01, 1.02, 0.93 | 3.3 / 1.1 MiB |
| nibble, 21,000 rounds | 52.90 s | 18.31 s | 2.89x slower | 2.85, 2.97, 2.99 | 0.3 / 0.3 MiB |
| squares, 400 maps | 5.53 s | 4.99 s | 11% slower | | 8.0 / 0.3 MiB |

Fib's port went from 124.08 s to 49.13 s, 2.53x faster, on 26.5% fewer instructions: the carry's branch, which the data makes unpredictable, was most of its time. Nibble and squares hold no integer select on their hot paths, and their rows match the morning's within the box's noise. Nibble's remaining causes (the inliner past `divTrunc`, i64 items and indices held as doubles) are next in QUEUE.md.

## 2026-12-07, 07:43 to 08:00, master c2d03af, load 0.52 to 1.15

The first verdict with KavaScript contestants in fib and nibble: `fib_race.kava` and `nibble.kava`, each compiled by js-x86's kava mode, against the same Roc ports as before. Squares raced its KavaScript contestant (`race.program` by js-x86's kava mode) against Roc alone (`x86/squares.shale contestants=roc,kava-x86 runs=3`); fib and nibble ran `x86/race.shale runs=3` and `x86/nibble.shale runs=3`. Bank, text, rocco and big daddy have no KavaScript contestant yet, so they didn't race (QUEUE.md says what each port waits on). The compiled executables came from the dev build of js-x86 at c2d03af, which holds the bounds-check, argv-constants and nibble fixes merged the same night.

Every run was pinned to core 1 and held to the box's health bounds (steal at most 1.7% in one Roc nibble run, 0.2% or less elsewhere; the other processes' share of core 1 at most 0.1%). Each race ran a warm-up round, discarded, then three rounds, the contestants in turn. Wall time is the median of 3; CPU time was within 0.11 s of wall time in every row.

| race | KavaScript | Roc | against Roc | the three rounds | peak, KavaScript / Roc |
|---|---|---|---|---|---|
| squares, 400 maps | 5.45 s | 4.91 s | 11% slower | 1.12, 1.11, 1.10 | 8.0 / 0.3 MiB |
| fib F(740,000) | 124.08 s | 48.73 s | 2.55x slower | 2.54, 2.60, 2.36 | 3.1 / 1.1 MiB |
| nibble, 21,000 rounds | 51.71 s | 17.59 s | 2.94x slower | 2.94, 2.93, 2.52 | 0.3 / 0.3 MiB |

Against 2026-12-06: squares' KavaScript contestant ran 5.45 s against 5.78 s, and Roc 4.91 s against 5.30 s, so the ratio moved from 9% slower to 11% slower on a day both sides ran faster. Fib's and nibble's KavaScript contestants are far behind their plain-JavaScript predecessors on the same races (fib 28.43 s, nibble 21.66 s on 12-06): typed i64 code costs more than untyped code today. The ranked causes (the ±2^53 range test after each i64 `+ - *`, a branch for fib's carry, `divTrunc` hiding a callee from the inliner, i64 items and indices held as doubles) are in QUEUE.md; closing them is the main line of work.

## 2026-12-06, 11:44 to 12:08, master d8b70e0, load 1.00 to 1.16

The first full verdict since 2026-11-29: every race at its full size (`x86/ladder.shale` rung 3, `runs=2`), then the squares race (`x86/squares.shale runs=3`). It follows a week of x86 work, among it registers ranked by loop, byte booleans, rotated loops and the sinking of frame stores (the log has the rest). It was the last run with node as a contestant; node left the benchmarks later that day (above), so its columns are left out here. The compiled executables came from the dev build of js-x86 at d8b70e0.

Every run was pinned to core 1 and held to the box's health bounds (steal at most 0.4%, the other processes' share of core 1 at most 0.3%; no run retried). Each race ran a warm-up round, discarded, then its rounds, the contestants in turn within each. Wall time is from outside, start to exit, the median of 2 (squares: of 3). CPU time was within 0.01 s of wall time in every row.

| race | compiled | Roc | compiled/Roc | CPU spread, compiled / Roc | peak, compiled / Roc |
|---|---|---|---|---|---|
| fib F(740,000) | 28.43 s | 47.99 s | 0.59 | 1.9% / 0.1% | 3.1 / 1.1 MiB |
| bank, 110,000,000 transfers | 16.93 s | 25.26 s | 0.67 | 12.5% / 0.8% | 8.4 / 0.3 MiB |
| nibble, 21,000 rounds | 21.66 s | 17.58 s | 1.23 | 0.4% / 0.9% | 0.3 / 0.3 MiB |
| big daddy, 15,000 rounds | 31.02 s | not raced (its Roc contestant came later that day) | | 13.5% | 8.6 MiB |
| rocco, 60,000 rounds | 26.26 s | 1.12 s | 23.45 | 2.9% / 15.2% | 8.5 / 0.3 MiB |
| text, 3,000 rounds | 44.62 s | 2.47 s | 18.06 | 0.7% / 6.1% | 8.5 / 0.3 MiB |

The squares race, 400 maps of 200 by 200 at 40% trees, every contestant printing `27103218 squares`:

| contestant | wall | peak | against |
|---|---|---|---|
| roc | 5.30 s | 0.3 MiB | |
| kava-x86 | 5.78 s | 8.0 MiB | kava-x86/roc 1.09 (the three rounds: 1.26, 0.99, 1.17) |
| js-x86 | 12.44 s | 8.9 MiB | js-x86/roc 2.35 |
| roc-wasm | 9.53 s | 51.4 MiB | roc-wasm/roc 1.80 |
| kava-wasm | 6.13 s | 50.5 MiB | kava-wasm/roc-wasm 0.64 |

Against the sections below: fib and bank are ahead of Roc; nibble is within a quarter of it; rocco moved from 24.56 to 23.45 and text from 18.24 to 18.06, so those two had not moved. Bank's and big daddy's compiled spreads (12.5% and 13.5% over two runs) are wide enough that their next rows should take three runs.

## 2026-11-29, 01:35 to 01:38, master b30ab0c, load 1.23 to 2.01

The first verdict of the text race (x86/textrace/: text layout over a font table and a corpus, three ways). The compiled executables came from the dev build of js-x86 at b30ab0c.

Every run was pinned to core 1 (`taskset -c 1`), so node's compiler and collector threads shared the program's one core, as everything in our executable does; wall time is from outside, start to exit, CPU time is the kernel's user plus system time for the run, and peak is the run's maximum resident memory (`/usr/bin/time`'s `%M`), each the median of three.

Wall time:

| race | compiled | node | Roc | compiled/node | compiled/Roc |
|---|---|---|---|---|---|
| text, 3,000 rounds | 43.78 s | 9.91 s | 2.40 s | 4.42 | 18.24 |

CPU time (user + sys):

| race | compiled | node | Roc | compiled/node | compiled/Roc |
|---|---|---|---|---|---|
| text, 3,000 rounds | 43.03 s | 9.88 s | 2.39 s | 4.36 | 18.00 |

Peak memory (RSS):

| race | compiled | node | Roc |
|---|---|---|---|
| text, 3,000 rounds | 8.5 MiB | 61.3 MiB | 0.3 MiB |

There is no earlier text row to read this against. A warning about noise: the rung-2 calibration at 01:10 (load about 2.9, four lanes busy) timed node's full-size run three times at 38.0 s, 23.0 s and 11.7 s, against 9.88 s of CPU here. The rung-2 row at size 300 (01:30, load 1.0 to 1.2) gave compiled/node 3.50 on CPU, medians of five. Escape facts at this time (lane escape-facts) found 458 of textrace's 492 allocation sites stored into the heap and 1.7M allocations returned, so allocation is the first place to look (not yet measured as time).


## 2026-11-29, 00:50 to 00:53, master 491d674, load 1.66 to 2.06

The Rocco race after x86-literals, which builds an object literal of known keys in its final shape instead of key by key. The compiled executables came from the dev build of js-x86 at 491d674.

Every run was pinned to core 1 (`taskset -c 1`), so node's compiler and collector threads shared the program's one core, as everything in our executable does; wall time is from outside, start to exit, CPU time is the kernel's user plus system time for the run, and peak is the run's maximum resident memory (`/usr/bin/time`'s `%M`), each the median of three.

Wall time:

| race | compiled | node | Roc | compiled/node | compiled/Roc |
|---|---|---|---|---|---|
| rocco, 60,000 rounds | 30.21 s | 9.44 s | 1.23 s | 3.20 | 24.56 |

CPU time (user + sys):

| race | compiled | node | Roc | compiled/node | compiled/Roc |
|---|---|---|---|---|---|
| rocco, 60,000 rounds | 27.85 s | 8.69 s | 1.14 s | 3.20 | 24.43 |

Peak memory (RSS):

| race | compiled | node | Roc |
|---|---|---|---|
| rocco, 60,000 rounds | 8.5 MiB | 81.8 MiB | 0.3 MiB |

Against the first Rocco row below: compiled 52.72 s to 30.21 s (-43%), compiled/node 5.79 to 3.20, compiled/Roc 46.65 to 24.56. The load was higher here (1.66 to 2.06, other lanes running on core 0), and node's and Roc's own times rose 4% and 9%, so CPU time is the steadier reading: compiled 52.16 s to 27.85 s.


## 2026-11-29, 00:05 to 00:08, master eaf2063, load 0.85 to 1.08

The first verdict of the Rocco race (x86/rocco/: Rocco's vec3, quat and pose math in doubles, three ways), and the first under the pinned method. The compiled executables came from the dev build of js-x86 at eaf2063.

Every run was pinned to core 1 (`taskset -c 1`), so node's compiler and collector threads shared the program's one core, as everything in our executable does; wall time is from outside, start to exit, CPU time is the kernel's user plus system time for the run, and peak is the run's maximum resident memory (`/usr/bin/time`'s `%M`), each the median of three.

Wall time:

| race | compiled | node | Roc | compiled/node | compiled/Roc |
|---|---|---|---|---|---|
| rocco, 60,000 rounds | 52.72 s | 9.11 s | 1.13 s | 5.79 | 46.65 |

CPU time (user + sys):

| race | compiled | node | Roc | compiled/node | compiled/Roc |
|---|---|---|---|---|---|
| rocco, 60,000 rounds | 52.16 s | 9.11 s | 1.12 s | 5.73 | 46.57 |

Peak memory (RSS):

| race | compiled | node | Roc |
|---|---|---|---|
| rocco, 60,000 rounds | 8.5 MiB | 81.8 MiB | 0.3 MiB |

There is no earlier Rocco row. Most of the gap is building small object literals key by key through the general property write (about 41% of the compiled program's instructions, x86/rocco/README.md); Roc's records never touch the heap. Rows above this one are pinned; rows below are not, so the two methods don't compare exactly.


## 2026-11-28, about 23:50, master 05997f2: nibble on wasm, the first wasm row

`shale wasm/bench.shale programs=nibble rounds=21000 runs=3 warmups=1`. The method differs from the x86 rows: one node process runs our wasm module and node's JIT on the same JavaScript alternately, timed by CPU, the median of 3 after 1 warm-up, with wasm tiered by V8 (Liftoff, then TurboFan). The two outputs are held equal, and the race's own PASS line is required. The box held the whole heavy lock for the run.

| race | our wasm on V8 | node's JIT | wasm/node |
|---|---|---|---|
| nibble, 21,000 rounds | 89.36 s | 28.52 s | 3.13 |

This is the first wasm build that runs a race: every number is still an `f64` and every array access is generic, and the integer kinds from the facts aren't read yet. For scale, the x86 row below has our executable at 26.63 s against node's 22.22 s, but that is wall time from outside the program, not this method's CPU time, so the two rows don't compare exactly. Node's first run here took 23.31 s and its median 28.52 s.

## 2026-11-28, 20:45 to 21:03, master 693a095, load 0.15 to 1.30

The other four races, one after another right after SAT's row below (x86/ladder.shale rung=3 for each). This run follows SAT fixes 1 and 2, counted `for ... of` walks after inlining with Math calls kept pure (nibble), and a string's hash kept with it (bank). The compiled executables came from the dev build of js-x86 at 693a095, whose compiled code is 7a3a4d7's.

| race | compiled | node | Roc | compiled/node | compiled/Roc |
|---|---|---|---|---|---|
| fib F(740000) | 30.86 s | 75.66 s | 49.21 s | 0.41 | 0.63 |
| bank, 110M transfers | 18.83 s | 13.40 s | 25.63 s | 1.41 | 0.73 |
| nibble, 21,000 rounds | 26.63 s | 22.22 s | 18.95 s | 1.20 | 1.41 |
| big daddy, 15,000 rounds | 34.35 s | 25.72 s | not raced | 1.34 | not raced |

Against 227ba1d's rows, compiled/node moved: fib 0.44 to 0.41, bank 1.51 to 1.41, nibble 1.42 to 1.20, big daddy 1.37 to 1.34. compiled/Roc moved: fib 0.64 to 0.63, bank 0.83 to 0.73, nibble 1.69 to 1.41. For fib and bank, node's and Roc's own times held within 5%, so their ratios are the compiled side moving. For nibble and big daddy, the yardsticks ran 5% to 7% slower than before (nibble's node 21.11 s to 22.22 s and Roc 17.81 s to 18.95 s, big daddy's node 24.11 s to 25.72 s), so part of their gain is the box, and the compiled times themselves fell 11% (nibble) and rose 4% (big daddy).

## 2026-11-28, 20:38 to 20:43, master 7a3a4d7, load 0.73 to 1.05

SAT alone, in its quiet window (x86/ladder.shale race=sat rung=3). This run follows SAT fix 1 (stack forwarding in FrameValues), fix 2 (shape guards), counted `for ... of` walks, and a string's hash kept with it. The compiled executables came from the dev build of js-x86 at 7a3a4d7.

| race | compiled | node | Roc | compiled/node | compiled/Roc |
|---|---|---|---|---|---|
| SAT (race workload) | 48.70 s | 27.36 s | 22.75 s (rocsat) | 1.78 | 2.14 |

Against the row below, compiled/node rose from 1.61 to 1.78, while compiled/Roc fell from 2.24 to 2.14. The compiled time fell 5% (51.37 s to 48.70 s), but node's fell 14% (31.91 s to 27.36 s) on a quieter box, and rocsat's hardly moved (22.96 s to 22.75 s). node runs its compiler and collector on threads beside the program, so on two cores it plausibly gains the most when the load drops (a guess, not measured). Here the steadier yardstick is rocsat, a single-threaded native build, against which the compiled race gained about 5%.

## 2026-11-28, 16:19 to 16:42, master 227ba1d, load 1.0 to 1.5

This run follows the lazy sweep, the map.get and push fast paths, the loop-invariant pass, integer kinds through `.length` and widening with thresholds, bounds-check elimination, and dead stores dropped before stops. The compiled executables came from the dev build of js-x86 at 227ba1d.

| race | compiled | node | Roc | compiled/node | compiled/Roc |
|---|---|---|---|---|---|
| fib F(740000) | 33.07 s | 75.84 s | 51.59 s | 0.44 | 0.64 |
| bank, 110M transfers | 21.32 s | 14.08 s | 25.58 s | 1.51 | 0.83 |
| nibble, 21,000 rounds | 30.04 s | 21.11 s | 17.81 s | 1.42 | 1.69 |
| SAT (race workload) | 51.37 s | 31.91 s | 22.96 s (rocsat) | 1.61 | 2.24 |
| big daddy, 15,000 rounds | 33.10 s | 24.11 s | not raced | 1.37 | not raced |

Against the rows below, the compiled/node ratios moved: fib 0.63 to 0.44, bank 1.69 to 1.51, SAT 1.95 to 1.61, and big daddy 1.56 to 1.37. Nibble held at 1.42 (1.40 on 2026-11-26). fib and bank now beat Roc's LLVM build.

## Older runs

The runs before 227ba1d (2026-11-26 to 2026-11-28) are this file as of commit 312a622 (`git show 312a622:x86/RACES.md`).

## What is not here

- **The cost tier and the counter are not timings.** `x86/cost.shale` reads llvm-mca's prediction of the bytes, and js-x86's `counted` mode counts the instructions run; both read the same on any box, and x86/COST.md holds their tables.
- **Later commits:** the 2026-11-28 section times lane 4's FrameValues, the hashed Map and Set, cheaper allocation and big daddy at 15,000 rounds. Commits after e5babdd have not been timed.
