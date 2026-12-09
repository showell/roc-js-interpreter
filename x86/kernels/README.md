# Tiny kernels: js-x86's loops against Roc's

The code here was written by AI coding agents (Claude), with human supervision.

Each kernel here is a small loop written twice (all but four, which have no twin: "Kernels with no Roc twin", below): a JS file that js-x86 compiles, and a Roc twin beside it that Roc's release build (`--opt=speed`, LLVM) compiles. The Roc uses `var` and `while`, so the two loops have the same shape. Each kernel's sizes keep its hot loop dominant, and each prints one checksum. `shale x86/kernels.shale` holds js-x86's executable, node and the Roc twin to the same line. The point is to read the two compilers' hot loops instruction by instruction, so the next compiler work can be aimed at what LLVM does and we don't.

## Running them

```
shale x86/kernels.shale                      # the checksums, all three
shale x86/kernels.shale time=1               # and one timing each, niced
shale x86/cost.shale counted=1 loop=1 --args-stdin <<'ARGS'
races=x86/kernels/sum_array.js,x86/kernels/dot.js
ARGS
shale x86/cost.shale native=<Roc's executable>                  # its jumps back
shale x86/cost.shale native=<Roc's executable> range=14c0-14e1  # one loop, read by llvm-mca
```

- **Remarks:** each kernel's optimization remarks (x86/README.md, "Optimization remarks") are its `<kernel>.remarks`, held by `shale x86/remarks.shale`, which the ladder's rung 1 runs (benchmark_races/LADDER.md).
- **Our side:** `cost.shale counted=1 loop=1` runs the counted executable (x86/COST.md, "The counter") and finds its hottest loop: the jump back whose target ran the most times. The **hot path** is the loop's instructions whose block ran at least half as often as the loop's head.
- **Roc's side:** `native=` lists the jumps back in the Roc executable's own `roc__` function, and `range=` reads one loop with llvm-mca; valgrind counts Roc's dynamic instructions (benchmark_races/LADDER.md, "Rung 1's counts").

## The kernels

sum_array (an integer array summed), dot (two arrays of doubles), fibonacci_remainder (Fibonacci modulo a prime), call (a small function in a loop), call_loop (the same with a loop in its callee), fields (two fields of one object), push (pushes onto a new array), map_get (lookups in a Map), concat and append_read (a string built, then read; `append_read.kava` is the same with `own let s`), walk and threaded (two of the Nibble machine race's costs: a `for ... of`, and its decrement line), method and text_keys (two of the bank race's: `Random.next`, and `accounts[names[...]]`), select (a well-predicted integer `?:` of 7 and 3, which js-x86 makes with a `cmov`: the cost of a select where a branch would have predicted well). Each file's header says what it stresses.

## Kernels with no Roc twin: the SAT kernels' stand-ins, and a facts check

The SAT race is retired (2026-11-28; its race, its study and its four kernels, sat_watch, sat_push, sat_redundant and sat_backtrack, are kept at the tag `parked/sat-race`). Its kernels were sat.js's functions line for line, and what they exercised in the compiler is kept here by three short programs with plain names. Each reads its arrays out of an object's fields, as sat.js read them out of `st`, and each prints a checksum. **They have no Roc twins:** a twin written today would be sat.js's shapes again, and the Roc worth racing against is better code of its own (Rocco's math, for one), still to come. So `x86/kernels.shale` holds them to node alone (its `NODE_ONLY`), and `x86/remarks.shale` holds their remarks and facts.

- **list_moves** (for sat_watch and sat_push) keeps lists of pairs in one pool, each found by its start, length and room. `append` moves a full list to the pool's end at twice the room, in three loops of pushes; each is a versioned loop whose guard checks its `Int32` arrays and whose side exit leaves its slots dead, the same guards and exits sat_push's `push_watch` had (they were the same function in sat_watch). `scan` is a loop inside a loop: the inner loop is versioned on its arrays and its exit copies live slots back, its search loop is planned inside the fast copy, `st` is shape-guarded at its fields, and the call of `append` in it is declined (`callee-not-leaf`). The list a pair moves to is `k ^ (1 + ((b >> 1) & 31) + ...)` of a pool item, a value of no kind, so `>>` and `^` make it a word in line. sat_push and sat_watch exercised the same `push_watch`, so one kernel keeps both.
- **stack_walk** (for sat_redundant) is a walk with an explicit stack over a graph in one flat array: the stack emptied by pops (`truncate`) and pushed onto as the walk goes, an inner loop over a node's edges inside the loop over the stack, `entry >> 1` and a mask's `&` on items of no kind, a small leaf inlined in the loop (`bit`), and three `for ... of` walks in `main`, two of them counted and planned with `st.seen` kept as a field.
- **heap_reset** (for sat_backtrack, with sat_watch's backwards undo) is a binary heap of doubles' scores: `take` sifts down, and `reset` walks a log backwards, saving `entry & 1`, clearing `state[entry >> 1]` and sifting an item that is out of the heap back up. Both loops are versioned and planned; `main`'s loop is versioned with live copies at its exit, and `st` is shape-guarded there.
- **versioned_tags** holds no cost but a fact: a loop Versioning places twice (an array held in an object, read in the loop) carries a tag object from pass to pass, so every literal of it is merged. In the bytecode the walk never reaches the fast copy (its guard is a plain jump to the generic copy), so `x86/remarks.shale` holds its facts, whose fast-copy sites must take their generic twins' outcome (x86/roc/Facts.roc's `allocations`), not a vacuous `local`.

## The codegen gaps still open

1. **Doubles live in general registers and the frame, not in `xmm` registers.** One `addsd` is two `movq`s in and one out. A first try is parked at tag `parked/x86-xmm`: it lost predicted cycles because copies between registers go to port 5, mixed-use places crossed between register kinds, and Moves' joins stop at labels; its test, x86/tests/xmm-places.kava, is on master.
2. **A runtime call costs saves and layers.** The four spare registers are stored before every call and reloaded after, live or not, and the routines nest three or four deep. **Fix:** an append fast path in line, saving only the places live after a call, and flatter push and collection routines.
3. **`s = s + x` in a loop copies the whole string each time,** unless the string is declared `own let` in KavaScript. **Fix:** a buffer with room for a string a local alone holds, found by an escape check.
4. **Peephole losses:** a constant compared through a register, chains of moves, stack places stored and loaded back at once, and `1.0` made for every `i++` of a double. **Fix:** Moves' joins extended to immediates, and FrameValues' forwarding over the stack's places within a straight run.

LLVM also unrolls loops, reduces strength and composes recurrences; each gap above costs more per trip than those would save. Values proved whole kept as doubles, loop-invariant work run every trip, and a Map's `get` through the generic dispatch were gaps here and are fixed (x86/README.md: "An integer kind", "Loop invariants", "Maps, Sets and iterators").
