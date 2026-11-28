# The SAT race against rocsat: the four kernels counted on both sides (2026-11-28)

The code here was written by AI coding agents (Claude), with human supervision.

The question is whether rocsat (Roc, LLVM, `--opt=speed`) beats compiled sat.js by 2.14x because of costs we can name and fix, or because Roc's static types leave out work that JS can't. That needs rocsat's instructions counted beside ours. This study adds a counter for another compiler's executables and uses it on the four SAT kernels' Roc twins, at two sizes each, so that each side's instructions per unit of work are exact. The whole-solve comparison (hole5 and plus11-5 on both sides) is not done. "To resume", below, says how to do it.

## The counter: x86/stepcount.c and `cost.shale stepped=`

js-x86's counter (x86/COST.md, "The counter") works only on js-x86's own executables, and the box has no other way to count (no valgrind, no qemu, no PMU in the VM). So this lane adds one (x86/COST.md, "Counting another compiler's executable"):

- **x86/stepcount.c** runs a program under ptrace, one instruction at a time (`PTRACE_SINGLESTEP`), and counts each address it stops at. Every stop is an instruction about to run, and every one of them runs, so the count is exact apart from the kernel's own work. Address randomization is off in the child, so two runs count the same addresses.
- **`shale x86/cost.shale stepped=<exe> argv=<args joined by ,> name=<name>`** builds stepcount, runs the program under it inside the heavy lock, symbolizes the counts with llvm-addr2line (a position-independent executable by its offset from its load address), and prints the instructions by the function they were compiled into, by innermost inlined function and by source line. It writes `<name>.stepped.json`, and stops unless the addresses' counts add up to the steps.

**It is slow:** about 88,000 instructions a second on this VM (`rocsat solve hole5.cnf`: 6,579,704 instructions, 74.7 s stepped, 1 ms alone). Each step is a debug trap, two system calls and a register read.

**Roc's code has no line tables,** only the C's. Its functions are named by number (`roc__proc_1de44` in rocsat; `roc__p<hash>` in a kernel), with LLVM's inlining already done, so "by function" on Roc's side means by those symbols and by the builtins they call.

## The four kernels, per unit of work

Each kernel (x86/kernels/README.md, "The SAT kernels") ran at two sizes, `a` and `b`, which differ only in how many units of work they do: decisions (sat_watch), rounds of 24,000 pushes (sat_push), conflicts (sat_redundant) or rounds (sat_backtrack). The difference between the two runs, divided by the extra units, is each side's instructions per unit, with the setup cancelled out. Ours is js-x86 at master 01900c0 (the lane merged it), counted by `cost.shale counted=1` over the whole executable, the runtime's routines included. Roc's is each twin's release build, the one x86/kernels.shale builds, stepped.

| kernel | unit | sizes a, b | ours a, b | Roc a, b | ours per unit | Roc per unit | ours / Roc | time, ours / node / Roc (ms) | time, ours / Roc |
|---|---|---|---|---|---|---|---|---|---|
| sat_watch | a decision | 60, 120 | 4,778,282, 7,297,128 | 2,261,062, 4,456,258 | 41,981 | 36,587 | **1.15** | 1378 / 673 / 1894 | 0.73 |
| sat_push | a round | 1, 2 | 15,935,996, 31,650,267 | 5,477,990, 10,942,045 | 15,714,271 (655 a push) | 5,464,055 (228 a push) | **2.88** | 1360 / 1177 / 910 | 1.49 |
| sat_redundant | a conflict | 200, 400 | 9,729,278, 17,190,386 | 4,014,183, 7,093,665 | 37,306 | 15,397 | **2.42** | 1588 / 645 / 728 | 2.18 |
| sat_backtrack | a round | 200, 400 | 11,851,963, 21,198,977 | 2,896,721, 5,448,532 | 46,735 | 12,759 | **3.66** | 1317 / 360 / 526 | 2.50 |

The timings are sat-harness's, one run each, at full size. Both sides' checksums at the reduced sizes were not held to node's: each executable's own output was checked by its tool, but not against the other's. x86/kernels.shale holds them equal at full size.

**What the table says:**

- **On sat_push, sat_redundant and sat_backtrack, ours runs 2.4 to 3.7 times Roc's instructions,** and the time ratio (1.5 to 2.5) is a little smaller. Those three are where the instruction gap is, and it is the gap that STUDY.md's costs describe: arrays read from `st`'s fields have no kind, field guards, `runtime_word_of` for `>>` and `&`, and the call overhead. In ours, `runtime_word_of` and `runtime_remainder` are 11.9% of sat_backtrack_b (the remainder is the driver's `%`, outside backtrack), and `runtime_pop` with `runtime_word_of` is 3.6% of sat_redundant_b.
- **On sat_watch, the instructions are nearly even (1.15), yet Roc takes 1.37 times our time.** So Roc's watch loop runs fewer instructions a cycle than ours. The counts can't say why: the sat_watch and sat_push runs were stepped before the symbolizing of a position-independent executable was fixed, so their functions came out as `??`. Two things the other kernels show are candidates. **`List.set` is an out-of-line builtin call in these twins** (`dev_wrappers.roc_builtins_list_set`): it is 39.7% of sat_backtrack_b's Roc instructions and 18.6% of sat_redundant_b's, a call with a uniqueness test for every list write. **`roc_realloc` is 16.0% of sat_redundant_b's**: lit_redundant's stack is a new list each call, grown by appending. If sat_watch's writes go the same way (it writes the pool, the arena, `value`, `level`, `reason` and the trail), each write is a call where ours is an in-line store, and a call per write would explain a slower Roc on even instructions. Stepping sat_watch_b again with the fixed `stepped=` (about 3 minutes) would say how much of it is `roc_builtins_list_set`.
- **So "Roc is a faster language" is not what these kernels show.** Where Roc wins by most, it runs a third to a half of our instructions. Those are the costs typed arrays and typed fields remove (class (a) below, KavaScript's territory) together with call and frame costs (class (b)). Where the instructions are even, Roc loses on time, and its own code quality (an out-of-line call per list write) is the likely reason.

## What our side's numbers already say (not recounted)

Our side of the whole race was not recounted on current master (that is `batch.shale part=solves`, below). The rows below come from STUDY.md at master 8e4b59f, before fix 1. They are the best estimate there is of how our side's costs fall into the brief's classes. They are **not** a split of the gap: the gap needs rocsat's side.

| our cost (STUDY.md) | instructions | class |
|---|---|---|
| array-tag and whole-number checks on arrays read from `st`'s fields | 122.2M | (a) types: a typed `List(U32)` has neither |
| field reads of `st`, each with its shape guard | 146.3M | (a) types: Roc's lists are arguments, with no record lookup |
| `j` a double in propagate | 110.8M | (a) types: a `U64` counter is never a double |
| `runtime_word_of` for `^`, `>>` and `&` on values of no kind | about 62M | (a) types |
| frame-to-frame copies | 156.8M, about 95M after fix 1 | (b) code quality |
| the call to push_watch: saves, kinds tested again, prologue | about 87M | (b) code quality (LLVM inlines it) |
| the inner loop's guard and exit at each outer trip | 117.1M | (b), though it exists only because of (a): a typed loop needs no versioning |
| range checks that no general pass removes | 139.0M | neither: rocsat's `get ?? 0` and `set ?? list` check bounds too |
| `truncate`'s pops | 26.9M | (c) a harness difference: rocsat sets a list's length |

In the counts that were read, class (a) is at least 440M instructions and class (b) about 180M to 250M, out of 2.53B in our program's code. How that compares with rocsat's total, and so how much of the 2.14x each class explains, is still unmeasured.

**What instruction counts can't show:** memory. Every item of every sat.js array is an 8-byte double, while rocsat's arena and pool are `List(U32)` (4 bytes) and `value` is `List(U8)` (1 byte). Our arena and pool take twice the cache, and `value`, read for every blocker, takes eight times. COST.md's lane 3 found SAT's hot samples on the load after a cache miss. Part of the 2.14x in time may be this. Neither counter would see it, and it is a class of its own: (a) in spirit, since typed arrays of the right width are what KavaScript would give.

## Ranked fixes for class (b)

These come from STUDY.md's own ranking. They are not re-measured against rocsat.

1. Frame-to-frame copies (STUDY.md fix 1, built). What is left is copies whose store only a side exit reads.
2. The inner loop's guard, copying only live slots and letting versions nest (STUDY.md cost 4).
3. The call to push_watch: save only the live spare registers, and skip testing the array kinds again when the callee can't lower them (STUDY.md "what comes next"). Inlining push_watch, as LLVM does, would remove the whole call.
4. `truncate`'s pops as one store of the length (STUDY.md "what comes next").

## Every difference between what rocsat and sat.js do

1. **Where the instances come from.** sat.js builds them in its own process: `hole`, and `plus_search` with a `Map` of gates, then `internal()` into internal literals. rocsat reads a DIMACS file and parses it (`Dimacs.parse`, `Scanner`), then `Rocsat.from_cnf`. Neither should count as solving. `sat_harness.js` in the lane's build folder is sat.js with the solve taken out of `main`, so that `cost.shale counted=1` of it, minus the full run, is our solver alone. `rocsat parse <file>`, stepped, is rocsat's process start, read and parse. The Map is the only collection in sat.js, so the runtime's `runtime_collection_find_*` (26% of SAT small in COST.md's first count, before later fixes) is probably building the instances, not solving. That has to be checked against a recount.
2. **Processes.** rocsat runs five processes, one an instance, so it pays five process starts and five file reads. sat.js is one process.
3. **The model check.** sat.js runs `satisfies` in its own process, inside the time. satrace.shale checks rocsat's model with a separate `rocsat check`, outside the time. rocsat prints its SAT models' `v` lines, while sat.js prints one line an instance.
4. **The widths of the data:** 4-byte and 1-byte items against 8-byte doubles (above).
5. **Growing a watch block.** rocsat copies a block with `List.append_range_within`, one bulk copy. sat.js pushes one word at a time (`pool.push(pool[oldofs + i])`).
6. **How the state is passed.** rocsat threads every list through its functions as arguments and gets them back in tuples, so a write is `List.set` on a unique list (a uniqueness test, with `roc_builtins_list_set` as the cold path) and lists are reference-counted (`roc_llvm_rc_decref_*` calls). sat.js shares arrays in one `st` object and reads them through field accesses.
7. **lit_redundant's stack.** rocsat makes a new list for each call (`$stack = [candidate]`: an allocation and a free). sat.js reuses `st.stack`, emptied with `truncate` (pops).
8. **The analysis's working lists.** sat.js keeps them in the state and empties them for each conflict, as MiniSat does. rocsat builds fresh lists, which costs allocations.
9. **Simplification, compaction and the watch rebuild.** sat.js moves things in place and zeroes the tables. rocsat makes new lists.
10. **Sentinels.** `absent` and `undef_lit` are -1 and -2 in sat.js, and 0xFFFFFFFF in rocsat.
11. **Integer overflow.** Roc's `+` on `U64` checks for overflow and crashes if it happens (`jb` after the `add`, as in the kernels). sat.js has no such check, but has its whole-number and tag checks.
12. **`expect`s.** rocsat has `expect`s in hot code: propagate ends with `expect $confl != Core.none or no_pending_clause(...)`, which scans the whole arena, and `Core.put` holds `expect i < list.len()`. If `--opt=speed` kept them, rocsat would be doing more work than sat.js, not less. A stepped count of rocsat would show whether any of its code is `no_pending_clause`'s loop. hole5's count wasn't read that closely.
13. **`Math.max` and `Math.min`** are runtime calls in ours, and in line in Roc (`.max`).
14. **Bounds checks.** Both sides check every item access. Roc's `get ?? 0` and `set ?? list` are checked, and LLVM removes a check only where it can prove the index is in range.
15. The search is the same: the verdicts and the conflict, decision and propagation counts match on every instance (README.md, "Correctness").

## To resume: the whole-solve comparison

The next step is hole5 and plus11-5 on both sides, one instance of each family, for an exact whole-solve comparison by function. Everything it needs is in `build:roc-js-interpreter/x86/sat-rocstudy/roc/`:

| file | what |
|---|---|
| `rocsat-a3c2348` | rocsat's release build at build:rocsat a3c2348 (static, not position-independent), copied from x86-satfast's satrace folder |
| `hole5.cnf`, `hole7.cnf`, `plus11-5.cnf`, `plus11-6.cnf`, `plus47-9.cnf` | the small workload's instances, as satrace.shale writes them |
| `sat_hole5.js`, `sat_plus11_5.js` | sat.js with a workload of that one instance (`WORKLOAD = "hole5"` or `"plus11_5"`) |
| `sat_hole5_harness.js`, `sat_plus11_5_harness.js`, `sat_harness.js` | the same, and the small workload, with `main` building the instances and their internal literals but solving nothing: the full run minus this one is our solver alone |
| `k/sat_*_a.js`, `k/sat_*_b.js` | the kernels at this study's two sizes |
| `batch.shale` | the runs, in one heavy-lock hold: `part=kernels` (done, this study's table) and `part=solves` |

From the lane's root (any checkout with x86/stepcount.c and `stepped=`):

```
shale build:roc-js-interpreter/x86/sat-rocstudy/roc/batch.shale part=solves
```

That steps `rocsat version` (the process start), then `rocsat parse` and `rocsat solve` of hole5 and of plus11-5, so that solving is `solve` minus `parse` on each. Then it counts sat_hole5, sat_plus11_5, their harnesses and the small workload (`sat`, `sat_harness`) on our side, with `cost.shale counted=1`. Expected time, by the stepping rate and the CPU times above: hole5 about 2 minutes, plus11-5 about 25 minutes (125M instructions), the parses and the version about 3 minutes, our counted runs about 5 minutes. That is about 35 minutes in the lock. Our side's functions are `code_<n>` in sat.js's order of declaration (16 propagate, 13 push_watch, 21 lit_redundant, 24 backtrack; x86/satrace/STUDY.md), and `x86/satstudy.shale fs=16,13,21,22,23,24` splits them by kind after the `sat` count. Roc's are `roc__proc_*`, to be matched by reading them.

Before that, the cheap one: step `kernel-sat-watch 300 5 120 2 8` again with the fixed `stepped=` (about 3 minutes), to see how much of sat_watch's Roc instructions is `roc_builtins_list_set`.

## Files

- x86/stepcount.c: the counter.
- x86/cost.shale: `stepped=`.
- x86/COST.md, "Counting another compiler's executable": how to run it, and its speed.
- In `build:roc-js-interpreter/x86/sat-rocstudy/`: the inputs and the batch (above), and under `cost/` each run's `.steps` (the raw counts) and `.stepped.json`, and our side's `.places.txt` and `.count.json`.
