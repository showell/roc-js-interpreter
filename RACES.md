# The races against Roc

The code here was written by AI coding agents (Claude), with human supervision.

Each race is one program written twice, in typed KavaScript (Kava for short, kava/LANGUAGE.md) and in Roc, doing the same work in the same way. Our compilers build the Kava side: js-x86 for x86-64 and js-to-wasm for WebAssembly. Roc's release build (LLVM, `--opt=speed`, and `--target=wasm32` for wasm) builds the Roc side. Roc is the only opponent. node is no contestant: it runs each race once, untimed, and every contestant's output must match what it printed (the oracle).

The Kava contestants are in `benchmark_kava_programs/`. Each race has a folder with a README that says what it runs and how: benchmark_races/fib, nibble, squares, city, bank, rocco and text, each a subfolder of benchmark_races/ beside the race's script (benchmark_races/README.md).

## Where the races stand

The latest verdict for each race and target, taken by the method below. "Faster" and "slower" compare the Kava contestant's wall time with Roc's.

| race | x86 | wasm | Kava contestant |
|---|---|---|---|
| fib, F(740,000) | **32% faster**: 37.78 s against 55.17 s (2026-12-08; see the note on Roc's spread below) | **13% faster**: 57.57 s against 66.24 s (2026-12-08) | fibonacci_bignum.kava |
| squares, 400 maps | even, 2% slower inside the spread: 5.42 s against 5.33 s (2026-12-08) | **11% faster**, inside the spread: 7.91 s against 8.86 s (2026-12-08; see the note on `__multi3` below) | squares_solution.kava with squares_race.kava |
| nibble, 21,000 rounds | 7% slower: 22.13 s against 20.73 s (2026-12-08) | 2.27x slower: 44.70 s against 19.70 s (2026-12-08) | nibble_machine.kava |
| city, 15,000 days | **8% faster**: 29.76 s against 32.17 s (2026-12-08, its Roc mirrored, see below) | not compiled yet (wasm/README.md, "City's road to wasm") | city.kava |
| bank, rocco, text | no Kava contestant yet (QUEUE.md says what each port waits on) | | |

**What is next.** QUEUE.md lists the work and its estimates. Nibble is the race we lose on both targets. Its wasm gap needs integer ranges in js-to-wasm, which wait on a refactor of js-x86's lowering into decisions and emission (decided 2026-12-08), so the range analysis can be shared. City needs Maps and Sets in js-to-wasm, designed in wasm/MAPS.md.

## Fairness and noise

- **Wasm tiering:** every wasm race runs both contestants under node `--no-liftoff` (`wasm_argv`, benchmark_races/wasm_contestants.shale), and the wasm rows above were retaken that way on 2026-12-08. Before, under node's default tiering, LLVM inlined Roc's hot loop into a function that runs once, and V8 optimizes a wasm function only at its next call, so Roc's hot loop stayed in V8's baseline compiler (Liftoff) while the Kava contestant's was optimized. The log's earlier wasm rows were timed that way and flattered the Kava side. Without Liftoff, V8 compiles the whole module before it runs: about 1.1 s a run for city's 1.29 MB Roc module, and much less for the other races' modules of 8 to 25 KB.
- **Squares on wasm:** Roc's overflow-checked U64 multiply compiles, on wasm32, to a call of compiler-rt's 128-bit multiply (`__multi3`), which a cold audit measured at about 27% of Roc's work a map; Kava's checked multiply is inline. wasm32 has no 64x64→128 multiply, and taking Roc's check out would leave it checking less than Kava, so it stays. Part of the wasm lead is Roc's own code generation.
- **City:** until 2026-12-08 the Kava contestant did `has`, then `get`, then `set` on its Maps in six places where city's Roc did one lookup (Kava must: `get` of a missing key traps). City's Roc now does the same lookups, and a fair-fight audit mirrored the rest of the two programs (benchmark_races/city/README.md, items 9 and 10). The 2026-12-08 verdict is the first on the mirrored programs. Both contestants ran about 10% slower than on 2026-12-07; how much of that is the mirroring and how much the box is not known.
- **Fib on x86:** Roc's three rounds spread from 48.24 s to 63.59 s, where its earlier verdicts were about 48.7 s. Against Roc's fastest round, the Kava contestant is still 22% faster. Another lane was building on the box's other core during this run.

## The method

Every verdict on this page was taken the same way (benchmark_races/LADDER.md, "Rung 3: verdict"):

- Each contestant is pinned to core 1 and timed from outside, start to exit. An x86 contestant is an executable; a wasm contestant is a module that node runs through wasm/host.mjs, the same host for both sides.
- A warm-up round is discarded, then three rounds run, the contestants taking turns within each round.
- Each run reads core 1's health before and after itself: the hypervisor's steal at most 3%, other processes' share of core 1 at most 5%, and a load average at most 3.00. A run past a bound is tried again up to twice, then the timing stops (`pinned_run` in x86/executables.shale).
- The verdict is the median of the three rounds' wall times, and every run's output must match the oracle's. When the gap between the two medians is no wider than the runs' spread, the row says so (benchmark_races/timing_rules.shale).

## The verdict log

The log races our compiler against itself. Every verdict run adds its rows at the bottom, oldest first, each with the same columns. "Speed change" compares the Kava contestant's time with its own previous row for that race and target, and "what changed" names the commits between the two rows that touched the compiler. Roc's time and the comparison with it come last: Roc is the target, not the measure of a change.

The log starts on 2026-12-08, with the standings above as its baseline. Earlier verdicts, recorded less systematically, are in git: `git show 5a0dd86d:x86/RACES.md`.

| date | race | target | master | Kava | speed change | what changed | Roc | against Roc |
|---|---|---|---|---|---|---|---|---|
| 12-07 | city | x86 | 97d592cc | 27.06 s | | baseline; lookups unequal (see Fairness) | 28.18 s | 4% faster |
| 12-08 | fib | x86 | 30a32955 | 37.78 s | | baseline; load 1.2 to 2.0, another lane building | 55.17 s | 32% faster |
| 12-08 | squares | x86 | 037addf9 | 5.42 s | | baseline | 5.33 s | even, 2% slower |
| 12-08 | nibble | x86 | 037addf9 | 22.13 s | | baseline | 20.73 s | 7% slower |
| 12-08 | squares | wasm | 9ed39eff | 6.18 s | | baseline | 11.39 s | 46% faster |
| 12-08 | nibble | wasm | 5f311f98 | 80.16 s | | baseline | 27.67 s | 2.90x slower |
| 12-08 | fib | wasm | 5f311f98 | 134.78 s | | baseline | 95.49 s | 1.41x slower |
| 12-08 | city | x86 | d2c8655b | 29.76 s | 10% slower | none in the compiler; city.kava mirrored to its Roc (fair-fight, 8c067670), and the box | 32.17 s | 8% faster |
| 12-08 | squares | wasm | d2c8655b | 7.91 s | not comparable: `--no-liftoff` from here on | wasm-carry (1c22bc8c) | 8.86 s | 11% faster, inside the spread |
| 12-08 | nibble | wasm | d2c8655b | 44.70 s | not comparable: `--no-liftoff` from here on | the walk index (merged 12-08); wasm-carry (1c22bc8c) | 19.70 s | 2.27x slower |
| 12-08 | fib | wasm | d2c8655b | 57.57 s | not comparable: `--no-liftoff` from here on | wasm-carry (1c22bc8c): the carry select and multiply | 66.24 s | 13% faster |

## What is not here

- **Instruction counts.** benchmark_races/LADDER.md's rung 1 counts the instructions a race's executable runs, master's js-x86 against a lane's, and its counts mode counts every contestant, Roc's too, under valgrind. x86/COST.md holds the cost tier's predictions. Counts read the same on any box; this page holds only timings.
- **Build times.** benchmark_races/run_build_race.shale times js-x86's compiles against `roc build`.
