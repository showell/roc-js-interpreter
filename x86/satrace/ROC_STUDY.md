# The SAT race against rocsat: what can be counted (2026-11-28, INCOMPLETE)

The code here was written by AI coding agents (Claude), with human supervision.

The question was whether rocsat (Roc, LLVM, `--opt=speed`) beats compiled sat.js by 2.14x because of costs we can name and fix, or because Roc's static types leave out work that JS can't. That needs rocsat's instructions counted by function, beside ours. This study got as far as a counter for rocsat. It counted one instance and then stopped, for two reasons: the counter is too slow for the whole workload, and the box's heavy lock was busy with the race timings for more than the 20 minutes the lane was allowed to wait. The split into classes is not measured here. What follows is the counter, the one count, the plan that would finish the job, and every difference between the two programs.

## The counter: x86/stepcount.c and `cost.shale stepped=`

js-x86's counter (x86/COST.md, "The counter") works only on js-x86's own executables, and the box has no other way to count (no valgrind, no qemu, no PMU in the VM). So this lane adds one:

- **x86/stepcount.c** runs a program under ptrace, one instruction at a time (`PTRACE_SINGLESTEP`), and counts each address it stops at. Every stop is an instruction about to run, and every one of them runs, so the count is exact apart from the kernel's own work. Address randomization is off in the child, so two runs count the same addresses.
- **`shale x86/cost.shale stepped=<exe> argv=<args joined by ,> name=<name>`** builds stepcount, runs the program under it inside the heavy lock, and symbolizes the counts with llvm-addr2line. It prints the instructions by the function they were compiled into, by the innermost inlined function and by source line, and writes `<name>.stepped.json`. The steps are checked to add up to the total. The rocsat run itself was made with a heredoc before `stepped=` existed. `stepped=` was never run to its end: the lock went to other lanes first.

**It is slow:** 88,000 instructions a second on this VM. Each step is a debug trap, two system calls and a register read. The KVM guest makes the trap expensive.

| run | instructions | time under stepcount | time alone (CPU) |
|---|---|---|---|
| `rocsat solve hole5.cnf` (exit 20, UNSAT, its stats line matched) | 6,579,704 | 74.7 s | 1 ms |

**rocsat's code has no line tables.** The binary is static and not stripped, but only musl's C has debug info. Roc's own functions are `roc__proc_1de20` to `roc__proc_1df04` (79 of them), named by number, with LLVM's inlining already done. "By function" for rocsat therefore means by `roc__proc_*`, matched to Propagate, Analyze and the rest by reading their code. For example, `roc__proc_1de44` (2,866 instructions, calling only `roc_alloc` and a decref) has the shape of propagate with push_watch inlined. That is a guess, not checked. Our side's functions don't match one to one, because LLVM inlines push_watch, abstract_level and Core.put into their callers.

## What a full count would take

rocsat's CPU time for each instance of the small workload, best of three, scaled by hole5's 6.58M instructions a millisecond, gives a rough instruction count:

| instance | `parse` CPU | `solve` CPU | about, in instructions | stepped |
|---|---|---|---|---|
| hole5 | 0 ms | 1 ms | 6.6M (counted) | 75 s |
| hole7 | 0 ms | 66 ms | 430M | about 80 min |
| plus11-5 | 2 ms | 19 ms | 125M | about 24 min |
| plus11-6 | 2 ms | 19 ms | 125M | about 24 min |
| plus47-9 | 4 ms | 118 ms | 780M | about 2.5 h |

That is about 1.5 billion instructions and 4.5 hours of stepping, all of it inside the heavy lock. That doesn't fit beside the race timings. Three ways to get there:

1. **Step only the smaller instances.** hole5 and plus11-5 (about 25 minutes in all) would give per-function counts on one instance of each family. Then count the same two instances on our side: `sat_hole5.js` in the lane's build folder is sat.js with `WORKLOAD = "hole5"`, and a `plus11-5` one is the same edit. This is the cheapest exact answer, and it is what this lane was about to run.
2. **Step a block at a time.** `PTRACE_SINGLEBLOCK` (the CPU's branch trap) stops only at taken branches, about 5 to 10 times fewer stops. stepcount would then fill in the straight-line instructions between two stops from a table of the disassembly. It isn't known whether KVM passes the branch trap through to the guest. Test that first.
3. **Count the Roc twins of the four kernels instead** (part 2 of the brief, not done). Each twin takes its sizes as arguments, so it can be run at 1/35 to 1/70 of its size, twice. The difference between the two runs, divided by the extra work, is exact per decision, per round or per conflict, and the setup cancels out. That is eight stepped runs of a few million instructions each, about 10 minutes, and the same two sizes counted on our side with `cost.shale counted=1`.

## What our side's numbers already say (not recounted)

The brief asked for our side to be recounted on current master. That was the second half of the batch the lock never reached (`batch.shale part=ours`, in the lane's build folder). The rows below come from STUDY.md at master 8e4b59f, before fix 1. They are the best estimate there is of how our side's costs fall into the brief's classes. They are **not** a split of the gap: the gap needs rocsat's side.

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

## Files

- x86/stepcount.c: the counter.
- x86/cost.shale: `stepped=`.
- In the lane's build folder (`build:roc-js-interpreter/x86/sat-rocstudy/roc/`): rocsat-a3c2348 and the five `.cnf` files, copied from x86-satfast's; hole5.steps, the one count; `sat_harness.js`, `sat_hole5.js` and `sat_hole5_harness.js`; and `batch.shale`, the unrun batch (`part=rocsat` steps hole5's version, parse and solve; `part=ours` counts our side and runs satstudy).
