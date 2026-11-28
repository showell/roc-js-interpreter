# The benchmark ladder

The code here was written by AI coding agents (Claude), with human supervision.

Every race is measured on the same three rungs, in every lane. A lane climbs only as high as its claim needs, and most claims stop at the first rung. `x86/ladder.shale race=<race> rung=<1|2|3>` runs a rung (`race=all` runs every race), over the races' own scripts.

| rung | name | what it answers | box | who runs it | time |
|---|---|---|---|---|---|
| 1 | self | does this change make the compiled program do less work than master's? | any load | any lane | under a minute a race |
| 2 | warm | is the compiled program faster than node, once node is warm? | light load | the orchestrator, when a lane asks | a few minutes a race |
| 3 | verdict | what number goes in RACES.md? | quiet box | the orchestrator, after a batch of merges | under half an hour for all four |

## Rung 1: self

The compiled program against its past self: master's js-x86, built from the shared build cache, and the lane's js-x86 each compile the race at its counted size, and `x86/cost.shale counted=1 skip_same=1` counts what each executable runs. Master's js-x86 is built from a worktree of the main checkout's master commit, made under the build mount for the build and removed after it. The rung reports one line a race: master's instructions and the lane's, in all, in the program's code and in the runtime, the predicted cycles, the change as a percent, and the three functions that moved most. The counts are exact, so the box's load doesn't move them, and one run is enough. When the two executables are the same bytes, the rung says so and stops.

A lane's report quotes that line. It is what "faster" means in a lane report until rung 2 has run. The counter models no cache and no branch predictor, so a change that trades instructions for memory traffic goes on to rung 2.

## Rung 2: warm

The compiled program against node at a middle size, chosen per race so that node's warm-up is a small part of node's time: the smallest size at which node's time per unit of work (a round, a transfer, a limb) is within 5% of its time per unit at full size. A race where that size is too large takes 10% and says so. `x86/ladder.shale rung=2 calibrate=1` measures the size: node at full size, then at 0.5%, 1%, 2%, 5% and 10% of it. Each race's size is in the script's RUNG2 table, the measurement behind it in the race's README, and both are measured again when node changes.

The rung runs master's executable, the lane's and node in turn, never at once, alternated, with medians of five, so the box's drift lands on all three alike. It reports the lane against master and the lane against node. Roc's port is left to rung 3, since its build has no warm-up and changes only when the port does. Lanes ask for rung 2 and the orchestrator runs it, one at a time.

## Rung 3: verdict

RACES.md's method: full size, the median of three, a quiet box with its load recorded, all three contestants, each timed from outside from start to exit. The rung writes its RACES.md section as a draft, with the commit, the time window and the load, and the orchestrator commits it. It runs after a batch of merges that rung 1 says adds up to something.

## Each race's rungs

| race | rung 1 | rung 2 | rung 3 | what rung 1 also reports |
|---|---|---|---|---|
| fib | F(100,000) | to be measured | F(740,000) | the `addInto` loop's instructions a limb (`loop=1`) |
| bank | 2,000,000 transfers | to be measured | 110,000,000 transfers | the runtime's share, where the Map's hashing is |
| fourteen | 300 rounds | to be measured | 21,000 rounds | the per-function split (`x86/study.shale race=fourteen`) |
| big daddy | 300 rounds | to be measured | 15,000 rounds | collections, pages and allocations (`x86/collector.shale`) |
| rocco | 300 rounds | to be measured | 20,000 rounds | the per-function split (cost.shale's `.count.json`) |

The script reports fib's loop and big daddy's `heapstat` lines. TODO: the per-function split for fourteen, since x86/study.shale reads only the first driver's executable, with this tree's labels.

The kernels of x86/kernels/ sit below rung 1: a lane that cuts a hot spot out measures its kernel first, then the race's rung 1.

## Tried and parked: the SAT race (tag parked/sat-race)

The SAT race was rocsat's CDCL solver, written in Roc, carried line for line into the JavaScript subset as x86/satrace/sat.js and raced three ways: js-x86's executable, node, and rocsat itself, driven by a twin harness of ours around rocsat's vendored modules. It stood on all three rungs, with the small workload at rung 1, the medium workload at rung 2 and the race workload at rung 3, and its last verdict was 1.78 times node's time (x86/RACES.md, which keeps its rows as history).

Steve retired it on 2026-11-28: it had too much baggage. Its contestants never did quite the same work. The first rocsat contestant started a process and parsed a DIMACS file for each solve, which the others didn't do. The twin that replaced it was built by rocsat's own pinned Roc, a compiler three months older than the one the other races use, and its own instance builder had a copy cliff. Keeping the race fair cost a vendored folder, exclusions in the lint and check gates, and a harness of its own.

It taught us a lot. A whole race is best read by a study first, and then its hot spots cut out as kernels and worked on alone, as the four SAT kernels were. Fixes found through it serve every race: stack forwarding, shape guards, live copies at guards, and `runtime_word_of` put in line. It gave us the exact counter for other compilers' executables, x86/stepcount.c (`x86/cost.shale stepped=`). It also taught us to name every asymmetry between a race's contestants up front, before a number is read. A retry branches from the tag.
