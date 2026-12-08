# The benchmark ladder

The code here was written by AI coding agents (Claude), with human supervision.

Every race is measured on the same three rungs, in every lane. A lane climbs only as high as its claim needs, and most claims stop at the first rung. `benchmark_races/run_benchmark_ladder.shale race=<race> rung=<1|2|3>` runs a rung (`race=all` runs every race), over the races' own scripts.

| rung | name | what it answers | box | who runs it | time |
|---|---|---|---|---|---|
| 1 | self | does this change make the compiled program do less work than master's? | any load | any lane | under a minute a race |
| 2 | warm | at a middle size, did the lane move against master, and where do both stand against Roc? | light load | the orchestrator, when a lane asks | a few minutes a race |
| 3 | verdict | what number goes in RACES.md? | quiet box | the orchestrator, after a batch of merges | under half an hour for all four |

## Rung 1: self

The compiled program against its past self: master's js-x86, built from the shared build cache, and the lane's js-x86 each compile the race at its counted size, and `x86/cost.shale counted=1 skip_same=1` counts what each executable runs. Master's js-x86 is built from a worktree of the main checkout's master commit, made under the build mount for the build and removed after it. The rung reports one line a race: master's instructions and the lane's, in all, in the program's code and in the runtime, the predicted cycles, the change as a percent, and the three functions that moved most. The counts are exact, so the box's load doesn't move them, and one run is enough. When the two executables are the same bytes, the rung says so and counts nothing.

Each race's line also gives the executables' sizes in bytes, master's and the lane's, which are reported and not held, and the lane's js-x86 compiling the race once, timed. That compile's CPU time is held to the race's compile-time budget (below), so a compile-time jump shows at rung 1: a race over its budget fails the rung once every race's line is out.

Then the rung runs `x86/remarks.shale` once: each kernel's optimization remarks and facts held to their goldens (x86/README.md, "Optimization remarks"). A kernel is smaller than a race, so an optimization a change lost shows there even when no race's count moved; a golden that differs fails the rung. These goldens are the ladder's, not the default gates': a lost optimization is a race's finding, not a bug.

A lane's report quotes that line. It is what "faster" means in a lane report until rung 2 has run. The counter models no cache and no branch predictor, so a change that trades instructions for memory traffic goes on to rung 2.

## Rung 1's counts: every contestant counted by valgrind

`benchmark_races/run_benchmark_ladder.shale race=<race> rung=1 counts=1` counts each contestant's instructions the same way: this tree's compiled executable and the Roc contestant each run whole under `valgrind --tool=cachegrind --cache-sim=yes`, niced and unpinned, and the rung reads valgrind's summary (`--log-file`, so the program's output stays its own and is held to node's, the oracle's, from one untimed, uncounted node run; node is no contestant since 2026-12-06). It is a mode of rung 1, not a rung of its own, because it is rung 1's kind of number: exact, so the box's load moves only its wall time, and it takes one slot of the heavy lock, as rung 1 does. Its question is rung 2's, though, the compiled program against the other contestants, so it counts at the race's rung-2 size; a race with no rung-2 size yet is counted at its rung-1 size, and its line says so. `size=` counts at another, `cache=0` leaves the cache simulation out.

Cachegrind, not callgrind: the totals are what the rung wants, and cachegrind gives them with a cache simulation in one summary; callgrind's call graph is slower and has nothing to attach to in our executable, which has no symbols. Each run is held to COUNT_TIMEOUT_MS, five minutes. The line for a race:

    valgrind valgrind-3.22.0, cachegrind, --cache-sim=yes
    fib 100000 (its rung-1 size: it has no rung-2 size yet), each contestant's whole run counted
      compiled: 7,027,698,110 instructions; D1 misses 0.7% of ...; ... of CPU under valgrind (... wall)
      roc: 7,624,841,324 instructions; ...
      on instructions: compiled/roc 0.92
      contestants: Roc 0.1.0_RC1 (roc-version), ...

The counts of 2026-11-29, 02:06 to 02:44, valgrind 3.22.0's cachegrind with `--cache-sim=yes`, this tree at the commit before these counts, Roc 0.1.0_RC1, at a load of 1.6 to 5.6 (other lanes ran; the counts don't move with it). No race has a rung-2 size but text's, so these are at rung-1 sizes. Instructions are each contestant's whole run, startup included. node was counted too then; its columns are gone, since node left the benchmarks on 2026-12-06 (RACES.md).

| race, size | compiled | Roc | compiled/Roc |
|---|---|---|---|
| fib F(100,000) | 7,027,698,110 | 7,624,841,324 | 0.92 |
| bank, 2,000,000 transfers | 2,469,842,512 | 3,216,987,491 | 0.77 |
| nibble, 300 rounds | 1,785,194,284 | 463,449,005 | 3.85 |
| rocco, 40 rounds | 115,180,757 | 2,948,867 | 39.06 |
| big daddy, 300 rounds | not counted | no Roc contestant | |
| text, 20 rounds (its rung-1 size; 300 not reached) | 1,699,362,722 | 120,533,550 | 14.10 |

D1 miss rates (cachegrind's simulated first-level data cache), compiled / Roc: fib 0.7% / 0.8%; bank 2.6% / 0.5%; nibble 0.0% / 0.0%; rocco 3.3% / 3.2%. The last-level data miss rates are all 0.0% but rocco's (1.5% / 0.2%).

Rocco's Roc row is 2.9 M instructions for 40 rounds, 39 times fewer than ours, and its output matched node's. It holds up: counted again on 2026-11-29 (the same `--opt=speed` build, 63 nodes and 1,000 points), Roc runs 449,690 instructions for 1 round, 2,948,873 for 40 and 26,016,768 for 400, so about 64,000 a round (64 per point turned and moved) on a start of about 386,000, exactly linear in rounds. At the race's 60,000 rounds that is about 3.85 G instructions in its 1.23 s, near one instruction a cycle, so the count fits Roc's wall time. The 39x here is above the 24.6x of wall time, most likely because our compiled program runs more instructions per cycle (its 30.21 s for 60,000 rounds would be near 5.8 G instructions a second if its 40-round rate held, which hasn't been counted); Roc's count is not short. Big daddy was not counted: the node run counted before it (then a contestant) ran past 9 minutes of wall under valgrind, and its compiled executable and text's 300 rounds were not reached. Text was counted at 20 rounds instead (03:35 to 03:42), labelled in its row; its D1 miss rates are 2.6% / 0.0%.

**Under valgrind**, in CPU time: ours took 1.4 to 15 s (fib's 7.0 G instructions in 31 s of wall on a quieter box) and Roc's up to 27 s; nothing took more than 30 s of CPU. A niced run's wall time was 3 to 10 times its CPU time on the loaded box, which is why each run is held to COUNT_CPU_MS of CPU (5 minutes) and only to 30 minutes of wall. That CPU bound is weaker than it looks: `run`'s `cpu_ms` for a valgrind run reads low against its wall time even on a quiet box (25 s of CPU in 246 s of wall at a load near 2.8, a JIT's run, counted then), so a run's CPU under valgrind is not yet measured well; the 30-minute wall timeout is the bound that holds.

**Against cost.shale's own counter**, at the same sizes (`x86/cost.shale counted=1`, the same executables, byte for byte):

| race | cost.shale | cachegrind | cachegrind more by |
|---|---|---|---|
| fib | 7,027,533,925 | 7,027,698,110 | 164,185 (0.002%) |
| bank | 2,469,491,086 | 2,469,842,512 | 351,426 (0.014%) |
| nibble | 1,778,322,820 | 1,785,194,284 | 6,871,464 (0.39%) |
| rocco | 115,165,163 | 115,180,757 | 15,594 (0.014%) |

valgrind counts every iteration of a `rep movsb` as an instruction, and cost.shale counts the instruction once, as the counter's blocks see it. For rocco, callgrind's per-address counts (`--dump-instr=yes`) put 10,346 instructions at the executable's `rep movs` addresses for 44 executions of them (the Ir of the instruction after each); folding each back to one gives 115,165,160, three from cost.shale's count. Callgrind's own total, 115,175,462, is 5,295 under cachegrind's, which we have not traced. nibble's larger gap was not traced either; its runtime copies more bytes with `rep movsb`, which would fit. text's cost.shale count wasn't taken: its counted compile ran past the driver's 120 s limit on the loaded box.

## Rung 2: warm

Rung 2 asks whether the lane moved against master at a middle size, where the box's noise is smaller than a change worth having, and where both stand against Roc there. (It asked whether the compiled program beat node once node was warm, until node left the benchmarks on 2026-12-06; RACES.md.) The middle size is chosen per race so that start-up is a small part of the run: the smallest size at which this tree's compiled program's time per unit of work (a round, a transfer, a limb) is within 5% of its time per unit at full size. A race where that size is too large takes 10% and says so. `benchmark_races/run_benchmark_ladder.shale rung=2 calibrate=1` measures the size: the compiled program at full size, then at 0.5%, 1%, 2%, 5% and 10% of it, each output held to node's, the oracle's, run once untimed. Each race's size is in the script's RUNG2 table, the measurement behind it in the race's README; text's 300 was calibrated on node, before 2026-12-06. `calibrate=1 hold=1` writes the size it chose into RUNG2 itself; the README is still by hand.

node runs the race once first, untimed, the oracle every output is held to. Then the rung runs master's executable, the lane's and the race's Roc contestant (city has none) in turn, never at once: a warm-up round of one run each, discarded ("Repeats and spread", below), then five rounds (`runs=`, RUNG2_RUNS), interleaved (master lane roc master lane roc ...), so the box's drift lands on all alike. Every run is pinned to core 1, as rung 3's are (below), and its box's health is held ("The box's health", below). It reports the warm-up's times, each contestant's CPU time, median, min and spread, the lane against master and against Roc and master against Roc on the CPU medians, the wall medians, the worst of the box's health over the runs with the retries the guard made, and the race's manifest:

    fib 100000, 5 rounds of master, lane, roc, interleaved, each pinned to core 1, after a warm-up round; every output node's, the oracle's, run once untimed
      warm-up, discarded: master ... (cpu ..., peak ...); warm-up, discarded: lane ...; warm-up, discarded: roc ...
      CPU, median (min, spread): master ..., lane ..., roc ...
      on CPU medians: lane/master 1.00 (inside the spread: gap 0.3%, spread 2.1%), lane/roc ..., master/roc ...
      wall, median: ...
      box: steal at most ..., others on core 1 at most ..., load ... to ..., over 15 runs; no run retried
      contestants: Roc 0.1.0_RC1 (roc-version), ...

A ratio whose gap is no wider than the wider of the two spreads says so: the runs don't tell those two apart. Lanes ask for rung 2 and the orchestrator runs it, one at a time.

## Rung 3: verdict

RACES.md's method: full size, a warm-up round discarded, then three rounds (`runs=`, RUNG3_RUNS, at least 2), each round every contestant in turn (the compiled program and Roc's port; node only as the untimed oracle where a race holds outputs to it), a quiet box held run by run, each timed from outside from start to exit. The rung prints an estimate of its wall time before it starts (ROUND_S, a round of each race, from RACES.md's latest rows) and what it took at the end. It writes its RACES.md section as a draft, with the commit, the time window and the load, and the orchestrator commits it. The draft's CPU table gives each contestant's median, min and spread, read from the race script's per-run lines and held to its medians line; its ratios are on the medians, marked `(inside the spread)` where the gap is no wider than the spread. A fourth table gives each race's manifest and the worst of its runs' health.

Every run is pinned to core 1 by Shale's `run` with `cpus = {1}` (until 2026-11-29, `taskset -c 1`): the compiled executable and Roc's build alike. Every thread a contestant starts inherits the pin, so a contestant can't borrow the other core.

Each contestant's run also reports its CPU time and its peak memory beside its wall time, the medians of each kept apart. CPU time is the kernel's user plus system time for the run, every thread of it included (Shale's `run` gives it as `cpu_ms`, from the child's rusage); peak memory is its maximum resident set, which `/usr/bin/time`'s `%M` reads from the same rusage. The two wrappers add about 3 ms of CPU and 7 ms of wall time a run. The peak is the guard against a contestant that wins by never freeing, as a bump allocator with no collector would. The draft gives three tables, wall time, CPU time and peak memory, and its method sentence says so. The runs go through benchmark_races/pinned_runs_and_box_health.shale's `pinned_run`, which every race script uses. It runs after a batch of merges that rung 1 says adds up to something.

## The box's health

The pin keeps a contestant on core 1, but nothing keeps the box's other processes off it (that needs root: `isolcpus` or a cpuset, which we don't have), and the hypervisor can take core 1's time for another guest. So benchmark_races/pinned_runs_and_box_health.shale's `pinned_run` reads /proc/stat and /proc/loadavg just before and after each run and gives the run's health: **steal**, core 1's steal ticks over its ticks in the run; **others on core 1**, core 1's busy ticks less the contestant's own CPU time (all of it is core 1's, since it is pinned), past a grace of 3 ticks of sampling noise, over its ticks; and the 1-minute **load**, before and after. A timing (rung 2's runs, and a race script's at `runs=` above 1, which rung 3 runs) is guarded: it prints a `box:` line a run, and a run past a bound is tried again, at most twice (HEALTH_RETRIES), each after 10 s (HEALTH_RETRY_WAIT_MS), since a disturbance on core 1 is often a moment's. A refused try prints a `box refused, try 1 of 3: ...` line, never a `box:` line, and the kept run's `box:` line ends `kept after 1 refused`; rung 2's `box:` line names the retries (`1 retry (lane round 3 1)`) and rung 3's draft counts them in its table of the box. A run refused on its third try stops with the numbers. A refused run beats a doubtful row.

| bound | value | why |
|---|---|---|
| steal | 3.0% | over the most seen (1.8%, one 2.8 s run); the box's steal since boot is 0.15% |
| others on core 1 | 5.0% | quiet runs read 0.0% to 1.1%; a disturbed one 10.2%, its wall time up 11% |
| load | 3.00 | a backstop: it lags a minute and counts our contestant; readings 1.03 to 2.18 |

The readings, 2026-11-29 01:34 to 01:36, each a pinned `dd` of about 2 s of CPU:

| where | others on core 1 | steal | load |
|---|---|---|---|
| the whole lock, 5 runs | 1.1%, 0.0%, 0.0%, 0.0%, 10.2% | 1.8%, 0.0% in four | 1.83 to 1.64 |
| one slot, beside another lane, 4 runs | 0.5%, 0.0%, 0.0%, 0.0% | 0.5%, 0.0% in three | 1.04 to 1.03 |
| two unpinned busy `dd`s beside it | 93.2% (29.8 s of wall for 2.0 s of CPU) | 0.0% | 1.64 to 2.18 |
| core 1 with no contestant, 5 s each, beside the other lanes | 42.5%, 95.0%, 33.5%, 10.1% | 0.0% | 1.16 to 1.04 |

The last row is why the bound is needed: core 1 is not ours. The scheduler moved the others to core 0 once our contestant ran in all but one quiet run, and nothing makes it. CPU time held steady through every disturbance (about 2.0 s), so CPU time stays the steadier measure, and the others' share is what says a wall time, or a cache shared with a neighbour, may have moved. What we can't measure: what the others did to core 1's caches, and the hypervisor's own work beyond its steal ticks.

## Repeats and spread

Each contestant runs N times, rung 2's five and rung 3's three unless `runs=` says otherwise, interleaved across contestants. Before them each contestant runs once as a warm-up, unguarded and discarded, its line `warm-up, discarded: compiled 1.23 s (cpu ...)`, which no reading of the per-run lines takes for a run: the ladder-clean lane saw a first, cold round (files and caches cold) inflate a spread to 36.9%. Its CPU time is reported as the median with the min and the spread, (max - min) / median, and every ratio is on medians. benchmark_races/timing_rules.shale holds the order, the spread, the gap (|a - b| over the smaller) and the mark, and benchmark_races/test_timing_rules.shale holds them to numbers worked by hand.

## A tradeoff names the race that exposes it

A change that costs something somewhere, such as more instructions on one path, a check on writes, or memory, names the race that would show that cost, or adds a small one, and its lane reports that race's numbers. A known weakness is something to fix, not a settled cost: KavaScript is ours, and needn't copy JavaScript's limits where its own rules allow better. Improving how we do objects, lists and strings is a fair fight, as long as each race stays a typical program written as ordinary code.

## The contestants' manifest

benchmark_races/run_benchmark_ladder.shale's MANIFESTS names each race's contestants: the Roc of roc-version, the race's .roc contestant (built by that Roc's release build through the prelude's `built_roc`), the wasm engine where one races (none here; wasm/bench.shale is wasm's own), the process starts of a run of each contestant (one each; `run` starts `/usr/bin/time` on core 1, which starts it, the same for all), and the layer timed: the compiled program at run time, not js-x86 at compile time. Before rung 2 or 3 times anything (and in a `plan=1`), the ladder checks it: the pinned Roc's own `roc version` and the race script's `const ROC_RACE` and its `built_roc(WHO, ROC_RACE, ...)`. A mismatch stops the rung naming both sides, so a Roc contestant built by another Roc (the SAT race's twin was built by rocsat's own pin, months older) can't be raced unnoticed. node is no contestant, so its version is not in MANIFESTS. A tool that moves moves in MANIFESTS in the commit that says so. Rung 3's draft prints each race's manifest.

## Each race's rungs

| race | rung 1 | rung 2 | rung 3 | what rung 1 also reports |
|---|---|---|---|---|
| fib | F(100,000) | to be measured | F(740,000) | the `addInto` loop's instructions a limb (`loop=1`) |
| bank | 2,000,000 transfers | to be measured | 110,000,000 transfers | the runtime's share, where the Map's hashing is |
| nibble | 300 rounds | to be measured | 21,000 rounds | the per-function split (`x86/study.shale race=nibble`) |
| city | 300 rounds | to be measured | 15,000 rounds | collections, pages and allocations (`x86/collector.shale`) |
| rocco | 40 rounds | to be measured | 60,000 rounds | the per-function split (cost.shale's `.count.json`) |
| text | 20 rounds | 300 rounds (calibrated 2026-11-29) | 3,000 rounds | the per-function split (cost.shale's `.count.json`) |

The script reports fib's loop and city's `heapstat` lines.

**The contestants are KavaScript** (2026-12-06): a race's compiled contestant is its program in typed KavaScript, a `.kava` in `benchmark_kava_programs/`, compiled by js-x86's kava mode, since the language we are building is KavaScript and the plain JavaScript is only where we keep its semantics. So far fib, nibble and city (2026-12-07) are wired, their contestants in `benchmark_kava_programs/` (`fibonacci_bignum.kava`, `nibble_machine.kava`, `city.kava`, moved there 2026-12-07): RACES names the `.kava`, each takes its size as an argument (`args`), as its Roc twin does, so no contestant is compiled knowing the size, and node, the oracle, runs the port's strip mode. Their plain `.js` stay gate programs, held to node by x86/programs.shale, and are no contestant. Rocco, text and bank still race their `.js`: their ports wait on what kava refuses or js-x86 doesn't compile yet (each race's README says what). Rung 1 still compares master's js-x86 with the lane's, both compiling the `.kava`; RACES.md's rows before this date timed the `.js`, so a row after it starts a new series.

TODO: the per-function split for nibble, since x86/study.shale reads only the first driver's executable, with this tree's labels.

## Compile-time budgets

A budget here guards one race's compile at one size. How the compiler's cost grows with a program is kava/compile_scaling.shale's (kava/README.md, "The compiler's own cost"): kava's passes counted by valgrind on kernels grown from n to 8n, each doubling held to a bound. js-x86 reads a `.kava` program through the same reader and lexer, so what it finds there is js-x86's front end too.

Each race's budget is about 1.5 times the CPU time of the lane's dev js-x86 compiling the race at its rung-1 size, measured on 2026-11-28 at 23:50, three compiles each under one slot of the heavy lock, at a load of 1.55 to 1.80 (other lanes held the other slot). The budgets live in benchmark_races/run_benchmark_ladder.shale's RACES, as `compile_budget_ms`. A budget moves only once the growth is understood, with its new measurement here.

| race | CPU of three compiles | median | budget |
|---|---|---|---|
| fib | 449, 403, 405 ms | 405 ms | 600 ms |
| bank | 927, 999, 992 ms | 992 ms | 1,500 ms |
| nibble | 428, 373, 444 ms | 428 ms | 650 ms |
| big daddy | 7,555, 8,324, 7,638 ms | 7,638 ms | 11,500 ms |
| rocco | 5,216, 5,031, 5,132 ms | 5,132 ms | 7,700 ms |
| text | 8,555, 8,107, 7,251 ms | 8,107 ms | 12,000 ms |

rocco's three were measured later, on 2026-11-29 at 00:02, on the rocco-race lane after its merge of master, under one slot, at a load of 0.24 to 0.41.

The text race's were measured on 2026-11-29 at 00:16, under one slot at a load of 1.35. Its compile is the slowest of any race but big daddy's for a 390-line program; about 3 s of it is the font's kerning-pairs literal (benchmark_races/text/README.md).

A new race comes with its own measured budget; without one, rung 1 stops naming it.

The kernels of x86/kernels/ sit below rung 1: a lane that cuts a hot spot out measures its kernel first, then the race's rung 1.

## Tried and parked: the SAT race (tag parked/sat-race)

The SAT race was rocsat's CDCL solver, written in Roc, carried line for line into the JavaScript subset as x86/satrace/sat.js and raced three ways: js-x86's executable, node, and rocsat itself, driven by a twin harness of ours around rocsat's vendored modules. It stood on all three rungs, with the small workload at rung 1, the medium workload at rung 2 and the race workload at rung 3, and its last verdict was 1.78 times node's time (RACES.md, which keeps its rows as history).

Steve retired it on 2026-11-28: it had too much baggage. Its contestants never did quite the same work. The first rocsat contestant started a process and parsed a DIMACS file for each solve, which the others didn't do. The twin that replaced it was built by rocsat's own pinned Roc, a compiler three months older than the one the other races use, and its own instance builder had a copy cliff. Keeping the race fair cost a vendored folder, exclusions in the lint and check gates, and a harness of its own.

It taught us a lot. A whole race is best read by a study first, and then its hot spots cut out as kernels and worked on alone, as the four SAT kernels were. Fixes found through it serve every race: stack forwarding, shape guards, live copies at guards, and `runtime_word_of` put in line. It gave us the exact counter for other compilers' executables, x86/stepcount.c (`x86/cost.shale stepped=`). It also taught us to name every asymmetry between a race's contestants up front, before a number is read. A retry branches from the tag.
