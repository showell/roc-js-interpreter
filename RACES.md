# The races against Roc

The code here was written by AI coding agents (Claude), with human supervision.

Each race is one program written twice, in typed KavaScript (Kava for short, kava/LANGUAGE.md) and in Roc, doing the same work in the same way. Our compilers build the Kava side: js-x86 for x86-64 and js-to-wasm for WebAssembly. Roc's release build (LLVM, `--opt=speed`, and `--target=wasm32` for wasm) builds the Roc side. Roc is the only opponent. node is no contestant: it runs each race once, untimed, and every contestant's output must match what it printed (the oracle).

The Kava contestants are in `benchmark_kava_programs/`. Each race has a folder with a README that says what it runs and how: x86/race (fib), x86/nibble, x86/squares, x86/city, x86/bank, x86/rocco and x86/textrace.

## Where the races stand

The latest verdict for each race and target, taken by the method below. "Faster" and "slower" compare the Kava contestant's wall time with Roc's.

| race | x86 | wasm | Kava contestant |
|---|---|---|---|
| fib, F(740,000) | **32% faster**: 37.78 s against 55.17 s (2026-12-08; see the note on Roc's spread below) | 1.41x slower: 134.78 s against 95.49 s (2026-12-08) | fibonacci_bignum.kava |
| squares, 400 maps | even, 2% slower inside the spread: 5.42 s against 5.33 s (2026-12-08) | **46% faster**: 6.18 s against 11.39 s (2026-12-08; see the note on `__multi3` below) | squares_solution.kava with squares_race.kava |
| nibble, 21,000 rounds | 7% slower: 22.13 s against 20.73 s (2026-12-08) | 2.90x slower: 80.16 s against 27.67 s (2026-12-08) | nibble_machine.kava |
| city, 15,000 days | **4% faster**: 27.06 s against 28.18 s (2026-12-07; to be rerun, see below) | not compiled yet (wasm/README.md, "City's road to wasm") | city.kava |
| bank, rocco, text | no Kava contestant yet (QUEUE.md says what each port waits on) | | |

**What is next.** QUEUE.md lists the work and its estimates. On wasm, js-to-wasm still makes f64 round trips in integer code: fib's carry select and multiply, and nibble's quotient (nibble's counted walk index became an integer on 2026-12-08, after its last timed verdict). City needs Maps and Sets in js-to-wasm, designed in wasm/MAPS.md. On x86, nibble's remaining gap.

## Fairness and noise

- **Squares on wasm:** Roc's overflow-checked U64 multiply compiles, on wasm32, to a call of compiler-rt's 128-bit multiply (`__multi3`), which a cold audit measured at about 27% of Roc's work a map; Kava's checked multiply is inline. wasm32 has no 64x64→128 multiply, and taking Roc's check out would leave it checking less than Kava, so it stays. Part of the wasm lead is Roc's own code generation.
- **City:** until 2026-12-08 the Kava contestant did `has`, then `get`, then `set` on its Maps in six places where city's Roc did one lookup (Kava must: `get` of a missing key traps). That cost the Kava side, so the 4% win was not inflated, but the work was not equal. City's Roc now does the same lookups (x86/city/README.md, item 9), and the x86 verdict is to be rerun.
- **Fib on x86:** Roc's three rounds spread from 48.24 s to 63.59 s, where its earlier verdicts were about 48.7 s. Against Roc's fastest round, the Kava contestant is still 22% faster. Another lane was building on the box's other core during this run.

## The method

Every verdict on this page was taken the same way (x86/LADDER.md, "Rung 3: verdict"):

- Each contestant is pinned to core 1 and timed from outside, start to exit. An x86 contestant is an executable; a wasm contestant is a module that node runs through wasm/host.mjs, the same host for both sides.
- A warm-up round is discarded, then three rounds run, the contestants taking turns within each round.
- Each run reads core 1's health before and after itself: the hypervisor's steal at most 3%, other processes' share of core 1 at most 5%, and a load average at most 3.00. A run past a bound is tried again up to twice, then the timing stops (`pinned_run` in x86/executables.shale).
- The verdict is the median of the three rounds' wall times, and every run's output must match the oracle's. When the gap between the two medians is no wider than the runs' spread, the row says so (x86/timing_rules.shale).

## How the standings moved

One line a verdict, newest first. Each run's own section, with its box, its commit and what changed before it, is in this file as of commit 5a0dd86d (`git show 5a0dd86d:x86/RACES.md`).

| date | race and target | against Roc | what changed before it |
|---|---|---|---|
| 12-08 | nibble on wasm | 2.90x slower | js-to-wasm: integer constant divisors and inlined integer parameters; `i64[]` stored as 64-bit words |
| 12-08 | fib on wasm | 1.41x slower | the same |
| 12-08 | squares on wasm | 46% faster | js-to-wasm: one division for `divTrunc` and `%` of the same operands |
| 12-08 | fib on wasm | 1.58x slower | its first wasm race |
| 12-08 | nibble on wasm | 4.30x slower | its first wasm race |
| 12-08 | squares on x86 and wasm | even (2% slower); 41% faster | Webs: js-x86's register allocator rewritten as one algorithm (x86/roc/Webs.roc) |
| 12-08 | nibble on x86 | 7% slower | Webs |
| 12-08 | nibble on x86 | 12% slower | ranged words: an `i64[]` stored as 64-bit words that carry their range, so divides stay narrow (x86/ARRAY_LAYOUTS.md §4a) |
| 12-08 | fib on x86 | **32% faster** | Words64: an `i64[]` stored as plain 64-bit words, not boxed doubles (x86/ARRAY_LAYOUTS.md) |
| 12-07 | squares on x86 and wasm | 12% slower (noisy); 44% faster | no compiler change named; Roc's wasm platform became one shared by every race that day |
| 12-07 | nibble on x86 | 14% slower | integer walks, integer slots through inlined callees |
| 12-07 | city on x86 | **4% faster** | its first race, the first Kava win |
| 12-07 | nibble on x86 | 71% slower | inlining past `divTrunc`, narrowed divides |
| 12-07 | fib, nibble, squares on x86 | 1% slower, 2.89x slower, 11% slower | the branch-free integer select |
| 12-07 | fib, nibble, squares on x86 | 2.55x, 2.94x, 11% slower | the first verdict with Kava contestants for fib and nibble |

Before 2026-12-07, every race but squares raced its plain JavaScript, compiled by js-x86, and node raced too. Those rows measured the back end, not the standings: on 2026-12-06 the compiled time over Roc's was fib 0.59, bank 0.67, nibble 1.23, rocco 23.45 and text 18.06, and squares' Kava contestant was 9% slower than Roc on x86 and 36% faster on wasm. They are in the same commit's sections, and the runs before 2026-11-28 in `git show 312a622:x86/RACES.md`. The SAT race was retired on 2026-11-28 (tag parked/sat-race).

## What is not here

- **Instruction counts.** x86/LADDER.md's rung 1 counts the instructions a race's executable runs, master's js-x86 against a lane's, and its counts mode counts every contestant, Roc's too, under valgrind. x86/COST.md holds the cost tier's predictions. Counts read the same on any box; this page holds only timings.
- **Build times.** x86/buildrace times js-x86's compiles against `roc build`.
