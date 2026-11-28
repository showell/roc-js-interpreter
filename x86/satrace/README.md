# The SAT race

The code here was written by AI coding agents (Claude), with human supervision.

`sat.js` is rocsat's CDCL solver (Matthieu Pizenberg's [github.com/mpizenberg/rocsat](https://github.com/mpizenberg/rocsat), `src/`, vendored unmodified in [rocsat/](rocsat/README.md)) transliterated into the JavaScript subset, so the race runs one algorithm three ways: compiled by js-x86, under node, and as rocsat itself, Roc on LLVM. rocsat's contestant is `twin/SatTwin.roc`, a driver of ours around rocsat's own solver modules, which it uses unchanged ("The Roc twin", below). The fib, bank, fourteen and big-daddy races are arithmetic, method calls and breadth; this one is a real program's hot loops: unit propagation over a flat clause arena, conflict analysis, a heap, and bit fields in every clause header.

## What was transliterated

rocsat's one-shot solve path, function for function, with rocsat's names (Core, Propagate, Analyze, Branch, Reduce, Simplify and Solver each a section of `sat.js`): literals as `2 * var + sign`; the flat arena of `[header, meta, lits...]`, the header's size, learnt and deleted bits and the meta word's LBD and use age; pooled watch lists with blockers, a block moved to the pool's end at twice its room when full; the trail and its levels; EVSIDS with its heap (ties to the lower variable) and full phase saving; Luby restarts with a unit of 1,000 conflicts; first-UIP analysis with MiniSat's recursive minimisation and the exact LBD; reduction every 2,000 conflicts by worse LBD, then size, then age; arena compaction past one sixth dead words; root simplification.

**Left out:** DRAT proofs, assumptions and incremental solving, and the brute checker.

**Deliberate differences, each in a comment where it is:**

- rocsat threads its lists through its functions and gets them back in tuples, because Roc copies a list that a record shares (its Core.roc header). Here the arrays are shared by reference in one state object, and a function writes its scalars into it.
- **No list is built afresh where it can be reused.** Analysis keeps its working lists in the state and empties them for each conflict (MiniSat's own `analyze_stack` and `analyze_toclear`); simplification and compaction move the live clauses down the arena in place; a watch rebuild empties the pool and zeroes the block tables. Each makes the lists rocsat makes, so the search is the same, every count included. The reason is the executables' heap: there is no collector yet (x86/README.md, milestone 5), and with fresh lists the executable ran out of its 2 GiB on `plus49151-28` alone. With the lists reused, the whole race workload ends with 447 MB in blocks (`heapstat`).
- `absent` (a heap position) is -1 and `undef_lit` -2, where rocsat's are `0xFFFFFFFF`; neither is ever a position or a literal.
- `truncate(a, n)` pops to cut an array, since js-x86 refuses a write of an array's `length` (`refused: the property \`length\` of an array written`). It is the one change made for the compiler, and it is a plain rewrite.

## The instances

The subset reads no files, so the program makes its instances:

- **`holeN`**, rocsat's `hole` family (SATLIB's, hole6 to hole10 in rocsat's corpus, hole3 and hole4 in its tests/edge): N + 1 pigeons in N holes, written as tests/edge/hole4.cnf is. Known UNSAT. rocsat's bench corpus itself isn't fetched on the box, so these stand for it.
- **`plusW-K`**, cook-levin's Nibble++ search: is there a K-line program that decides language W? `sat.js` holds sat.c's gates (constants folded, a gate made twice reused) and plus_sat.c's step, gate for gate, so its clauses are `plus_sat search W K`'s, byte for byte, which x86/satrace.shale checks when cook-levin's `out/tcc/plus_sat` is built. The census gives the answers: 49151 (`is_not_14`) needs 28 lines, so 27 is UNSAT and 28 SAT; 191 needs 14, 47 needs 10 and 11 needs 6.

Each instance prints its verdict and its conflict, decision and propagation counts, and a SAT model is checked against the instance's clauses.

| workload | instances | node |
|---|---|---|
| `race` (as written) | hole8, plus191-13, plus191-14, plus49151-27, plus49151-28 | about 41 s of CPU |
| `medium` (x86/ladder.shale's rung 2) | hole7, plus47-9, plus191-13, plus191-14 | not timed yet |
| `small` (x86/programs.shale) | hole5, hole7, plus11-5, plus11-6, plus47-9 | about 1 s |
| `tiny` (js-vm) | hole4, plus11-5, plus11-6 | under 1 s |

`ROUNDS` solves each instance that many times; the race needs no repeats to pass 20 s under node.

## Correctness

node and js-x86's executable print the same lines on the small and race workloads, and js-vm prints them on the tiny one. Those lines are rocsat's: on each instance of the small and race workloads (x86/satrace.shale checks it every run) the verdicts and the conflict, decision and propagation counts are rocsat's own (its `c conflicts=...` line), exactly, through restarts, reductions, compactions and simplifications (plus49151-27: 45,778 conflicts, 70,956 decisions, 69,763,851 propagations, 23 restarts, 22 reductions and 7 compactions in rocsat's count). js-vm was run on `tiny` only: its dev build took 119 s of CPU there (the release build wasn't in the cache).

## Running it

From the repository's root:

    shale x86/satrace.shale                   # the race workload: node about 40 s of CPU
    shale x86/satrace.shale workload=small    # about 1 s under node
    shale x86/satrace.shale runs=3            # three runs of each in turn, and the medians
    shale x86/satrace.shale rounds=2          # each instance solved twice by every contestant

The script builds js-x86 on the dev backend and writes the executable, and builds the twin's release executable (below) under the build mount, once for each rocsat commit and twin source. Before the race it holds the instances to each other: node's "dimacs" mode and the twin's must print the same text, and each Nibble++ instance must be plus_sat's where cook-levin's plus_sat is built. The three run niced, one after another, under the box's heavy lock, and the load average is printed before and after. The compiled program's whole output and the twin's must be node's. x86/programs.shale holds the small workload's executable to node in the gate.

`shale x86/satslices.shale` races the four SAT kernels of x86/kernels/ (sat_watch, sat_push, sat_redundant and sat_backtrack) the same three ways, their Roc twins built by the release build, with the whole solve through this script beside them, always all five together: `plan=1` says what it would run, `runs=1` is a quick check (the whole at the small workload), and unset it takes medians of 3.

## The Roc twin

`twin/SatTwin.roc` is rocsat's contestant. It drives the 13 solver modules vendored, unmodified, in [rocsat/](rocsat/README.md), from rocsat's commit a3c2348; that README says what is there, under what licence, and how to refresh it. When the twin is built, it and those modules are copied into one folder under the build mount, since Roc finds a module only beside the app that imports it, and `roc build --opt=speed` builds it with the Roc rocsat's `roc-version` pins (nightly-2026-08-18-e9be50a, unpacked from build:roc-pin-dl/roc.tar.gz when its folder is missing) on rocsat's platform, basic-cli 0.22.0. So the solver is rocsat's, compiled as rocsat compiles it, and only the driver is ours. This pin's `--opt=speed` leaves out inline `expect`s (rocsat's upstream/08-docs-expect-opt-speed), and the twin's release build holds no expect message or expect-only helper, so the solver's invariant checks cost the race nothing. The driver makes the instances by sat.js's generators, with the same parameters and in the same order, then solves each ROUNDS times in one process through rocsat's public facade, `Rocsat.from_cnf` and `Rocsat.solve` with no assumptions: the path rocsat's own `solve` command takes after it has parsed its file. It prints sat.js's lines, the counts from rocsat's own `Core.Stats`. `SatTwin <workload> <rounds>` races; `SatTwin <workload> dimacs` prints the instances as sat.js's "dimacs" mode does.

rocsat's old contestant, its own executable run once an instance and round on a DIMACS file node wrote, is gone: it started a process for every solve and parsed a file each time, work the other two never do.

## What still differs between the contestants

Every contestant is one process a run that makes the same instances in memory and solves each ROUNDS times. What is left:

| difference | size |
|---|---|
| **Warm-up.** node compiles its hot functions as it runs, inside its time; js-x86's executable and the twin are compiled ahead of time. | not measured here; x86/LADDER.md's rung 2 measures node's warm-up on the medium workload |
| **Process start.** One start each: node's own start (its runtime and the script's parse) is far the largest. | not measured |
| **The workload's size is known when the JS is compiled, not when the Roc is.** The two JS contestants run a copy of sat.js with its `WORKLOAD` and `ROUNDS` constants written in; the twin reads them from its arguments, since Roc runs at compile time any call whose arguments are all known then. | not measured |
| **The gate table.** sat.js finds a gate again in a `Map`; the twin in a `Dict`, updated as a value. | not measured |
| **Lists reused or rebuilt.** sat.js reuses its working lists in place ("Deliberate differences", above); rocsat threads its lists through its calls, as Roc copies a list a record shares. That is part of each contestant's own way of running one algorithm, not extra work. | part of the race |
| **The facade.** The twin's `Rocsat.solve` decodes its empty list of assumptions and takes the state to its root level before it solves; sat.js calls its solve directly. | a few calls an instance; not measured |
| **The model check.** sat.js checks a SAT model against the literals' values; the twin builds rocsat's model (`Solver.model`, a list a variable) and checks it with `Model.satisfies`. Both inside the time, once an instance and round. | not measured |
| **Later rounds held to the first.** The twin compares each later round's line with the first round's (a string compare an instance), so no round's work is unused and LLVM can't drop it; sat.js makes the line and drops it. | a string compare an instance and round |
| **Printing.** The same lines from each: node's `console.log`, the executable's runtime, basic-cli's `Stdout.line!`. | a few lines a run |
| **Memory.** node's collector, the executable's own collector, Roc's reference counts: each manages memory its own way. | part of the race |
| **The compilers.** The twin is built by rocsat's pinned nightly on basic-cli; the kernels' Roc twins (x86/kernels.shale, x86/satslices.shale) by this repository's pinned Roc on its default platform. | not measured |

The checks outside the times (node's DIMACS text, the twin's, plus_sat's) run before the race and don't count.

**Open (2026-11-28): the twin's own instance building is far too slow to race yet.** `SatTwin small dimacs`, which only makes the instances, takes 9.1 s, and `SatTwin race dimacs` 131 s, against node's 0.6 s for the whole small solve; the twin's small solve takes 4.5 to 6.3 s. Some list or Dict in the generator is still copied on every update. A probe that only builds instances took 140 ms for plus47-3 (2,893 clauses), 1,354 ms for plus47-6 (9,400) and 3,954 ms for plus47-9 (15,907), 6.1 s for the small workload and 141 s for the race's, while `hole` costs nothing. Taking the circuit apart before the gate lookup didn't change that. Until the copy is found, the twin's times measure our driver, not rocsat.

## The race (PRELIMINARY)

One run of each, 2026-11-27, master 5b85772 plus this lane, niced, on the shared 2-core box with other lanes compiling (load average 2.17 before, 2.58 after). These are wall times of a busy box; run it again on a quiet one before reading much into them.

| contestant | race workload | / rocsat |
|---|---|---|
| js-x86's executable (163,180 bytes) | 95.24 s | 2.64 |
| node v22.23.2 | 52.75 s | 1.46 |
| rocsat, Roc's release build (LLVM) | 36.12 s | 1.00 |

compiled/node is 1.81. On the small workload (load 2.39) the executable took 1.88 s, node 1.33 s and rocsat 0.55 s, where node's start and rocsat's five process starts weigh.

What the executable does with the solver's code hasn't been read yet. `st`'s fields are a plain object's, read through the runtime's hashed lookup, and every array read from one is a `Value`, so each index in propagation's inner loop tests a tag; that is the first place to look.
