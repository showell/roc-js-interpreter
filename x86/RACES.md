# The races against Roc

The code here was written by AI coding agents (Claude), with human supervision.

Each race is one program written twice, in typed Kava and in Roc, doing the same work in the same way. The Kava side is compiled by our compilers, js-x86 for x86-64 and js-to-wasm for WebAssembly; the Roc side is built by Roc's release build (LLVM, `--opt=speed`, and `--target=wasm32` for wasm). Roc is the only opponent. node runs each race once, untimed, as the oracle every contestant's output is held to.

The Kava contestants are in `benchmark_kava_programs/`. Each race's README says what it runs, how its two sides are kept equal, and every difference the languages force: x86/race (fib), x86/nibble, x86/squares, x86/city, x86/bank, x86/rocco and x86/textrace.

## Where the races stand

The latest verdict for each race and target, each the median of three on a quiet box (the method is below). "Faster" and "slower" are the Kava contestant against Roc's, on wall time.

| race | x86 | wasm | Kava contestant |
|---|---|---|---|
| fib, F(740,000) | **32% faster**: 37.78 s against 55.17 s (2026-12-08) | 1.41x slower: 134.78 s against 95.49 s (2026-12-08) | fibonacci_bignum.kava |
| squares, 400 maps | even, 2% slower inside the spread: 5.42 s against 5.33 s (2026-12-08) | **46% faster**: 6.18 s against 11.39 s (2026-12-08; see the disclosure below) | squares_solution.kava with squares_race.kava |
| nibble, 21,000 rounds | 7% slower: 22.13 s against 20.73 s (2026-12-08) | 2.90x slower: 80.16 s against 27.67 s (2026-12-08) | nibble_machine.kava |
| city, 15,000 days | **4% faster**: 27.06 s against 28.18 s (2026-12-07; to be rerun, see below) | not compiled yet (wasm/README.md, "City's road to wasm") | city.kava |
| bank, rocco, text | no Kava contestant yet (QUEUE.md says what each port waits on) | | |

**What is next.** QUEUE.md ranks the work: on wasm, the f64 round trips js-to-wasm still makes in integer code (fib's carry, nibble's quotient), then Maps and Sets (wasm/MAPS.md) for city; on x86, nibble's remaining gap.

## Fairness, disclosed

- **Squares on wasm:** Roc's overflow-checked U64 multiply compiles, on wasm32, to a call of compiler-rt's 128-bit multiply (`__multi3`), which a cold audit measured at about 27% of Roc's work a map; Kava's checked multiply is inline. wasm32 has no 64x64→128 multiply, and taking Roc's check out would leave it checking less than Kava, so it stays, and part of the wasm lead is Roc's own code generation.
- **City:** until 2026-12-08 the Kava contestant did `has`, then `get`, then `set` on its Maps where city's Roc did one lookup, in six places (Kava must: `get` of a missing key traps). That cost the Kava side, so the 4% win was not inflated, but the work was not equal. City's Roc now does the same lookups (x86/city/README.md, item 9), and the x86 verdict is to be rerun.

## The method

Every verdict on this page was taken the same way:
- each contestant's executable (or wasm module, under one node and one host, wasm/host.mjs) runs on core 1 alone, timed from outside, start to exit;
- a warm-up round is discarded, then three rounds run, the contestants taking turns within each round;
- the box's health is held for every run (steal, others' share of core 1, load), and a run is retried when it isn't quiet (x86/timing_rules.shale);
- the verdict is the median of the three rounds' wall times, and every run's output is held to the oracle's.

A row's "three rounds" are each round's Kava time over Roc's. When they spread wide, the row says so.

## How the standings moved

One line a verdict, newest first. Each run's own section, with its box, its commit and what changed before it, is this file as of commit 5a0dd86d (`git show 5a0dd86d:x86/RACES.md`).

| date | race and target | against Roc | what changed before it |
|---|---|---|---|
| 12-08 | nibble on wasm | 2.90x slower | integer constant divisors and inlined parameters; `i64[]` as words on wasm |
| 12-08 | fib on wasm | 1.41x slower | the same |
| 12-08 | squares on wasm | 46% faster | one division for `divTrunc` and `%` |
| 12-08 | fib on wasm | 1.58x slower | its first wasm race |
| 12-08 | nibble on wasm | 4.30x slower | its first wasm race |
| 12-08 | squares on x86 | even (2% slower) | Webs, register allocation as one algorithm |
| 12-08 | nibble on x86 | 7% slower | Webs |
| 12-08 | nibble on x86 | 12% slower | ranged words (x86/ARRAY_LAYOUTS.md §4a) |
| 12-08 | fib on x86 | **32% faster** | Words64, `i64[]` as plain 64-bit words |
| 12-07 | squares on wasm | 44% faster | its first race against Roc's wasm |
| 12-07 | nibble on x86 | 14% slower | integer walks, integer slots through inlined callees |
| 12-07 | city on x86 | **4% faster** | its first race, the first Kava win |
| 12-07 | nibble on x86 | 71% slower | inlining past `divTrunc`, narrowed divides |
| 12-07 | fib on x86 | 1% slower | the branch-free integer select |
| 12-07 | fib, nibble, squares on x86 | 2.55x, 2.94x, 11% slower | the first verdict with Kava contestants |

Before 2026-12-07 the contestants were the races' plain JavaScript, compiled by js-x86, and node also raced; those rows (fib 0.59 of Roc, bank 0.67, nibble 1.23, rocco 23.45, text 18.06, on 2026-12-06) measured the back end, not the standings. They are in the same commit's sections, and the runs before 2026-11-28 in `git show 312a622:x86/RACES.md`. The SAT race was retired on 2026-11-28 (tag parked/sat-race).

## What is not here

- **Instruction counts.** x86/LADDER.md's rung 1 counts instructions with valgrind, master against a lane, and x86/COST.md holds the cost tier's predictions. Both read the same on any box; this page holds only timings.
- **Build times.** x86/buildrace times js-x86's compiles against `roc build`.
