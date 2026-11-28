# The SAT race: where the compiled solver loses (2026-11-28)

The code here was written by AI coding agents (Claude), with human supervision.

SAT is the worst race: compiled against node 1.61, and against rocsat 2.24, on a quiet box at 227ba1d (x86/RACES.md). This study finds where the instructions go in its three hottest functions, `propagate`, `push_watch` and `lit_redundant`, using the counter, the optimization remarks and llvm-mca. It ranks the costs and proposes a general compiler change for each of the top five. No compiler code changed.

## The runs

Every number here comes from one of these runs, at master 8e4b59f, from the lane's tree (js-x86 dev build 2e154192f488f45b) and the SAT race's small workload:

| run | command | what it gave |
|---|---|---|
| A | `shale x86/cost.shale counted=1 races=sat remarks=1` | the counts: 2,651,666,236 instructions, 2,425,516,545 of them in the program's code; every remark with `saved × count` |
| B | `shale x86/cost.shale counted=1 races=sat loop=1` | the same counts again, and the hottest loop read by llvm-mca |
| C | `shale x86/satstudy.shale` (and `fs=19,20,21,22,23,24`, `fs=14,15`, `routines=1`, `labels=code_2`) | each function's instructions by place, by kind and by sat.js line, its calls, and a listing a line an instruction |

`x86/satstudy.shale` is new with this study. It compiles nothing and runs no race: it reads the executable, its copy with the data turned into `nop`s, and the `x86.counts` that run A or B left under the build mount, and joins them with js-x86's `labels` and `countmap`. Each instruction gets its place, its function and how often it ran. It sorts the instructions into kinds:

- a call, and the four spare registers saved before it and reloaded after it;
- another load or store in the frame;
- an untag (`shl`/`shr` by 16);
- a tag test (`shr` by 48, `cmp` with `0xfff.`);
- a convert (`cvt..`);
- a jump, and everything else.

It also counts three things across each function: the field reads (the places with a `_field_slow` label), the frame-to-frame copies (`mov rax,[rbp-a]` followed by `mov [rbp-b],rax`), and the double operations (the converts, `addsd`, `mulsd`, `ucomisd`, `movq` between the two kinds of register, and the constants 1.0 and 2.0).

Runs A and B counted the same 2,651,666,236 instructions, so the counter is deterministic here, as COST.md says.

## First, a correction: "function 21" is four functions

The counter credits each instruction to the last `code_<n>` label before it. Three functions that read their arguments as values start at `code_<n>_value` and have no `code_<n>` label: `bump_all` (22), `pick` (23) and `backtrack` (24). So the counter's `code_21`, 349,622,309 instructions (13.2%), is four functions (run C):

| function | instructions | share of the run |
|---|---|---|
| lit_redundant (21) | 92,866,760 | 3.5% |
| bump_all (22) | 68,006,235 | 2.6% |
| pick (23) | 48,397,147 | 1.8% |
| backtrack (24) | 140,352,167 | 5.3% |

They add up to 349,622,309 exactly. TRIAGE.md's "11.1% in `lit_redundant` (code 21)" was attributed by the same labels, so it included the other three as well. `backtrack` costs more than `lit_redundant`. Functions 26 and 27 had the same problem. cost.shale now takes `code_<n>_value` as a function's start, so its function table splits them as above.

The same rule put each function's prologue under the last place label of the function before it, so push_watch's 17-instruction prologue showed as `code_12_10`. cost.shale now starts a place at each of a function's entries, so the prologue shows as `code_13`.

Two of the brief's guesses don't hold:

- **lit_redundant isn't recursive.** sat.js's `lit_redundant` keeps an explicit stack (`st.stack`), as MiniSat's does. It is called 45,537 times, all from `minimize`, and it is never inlined: Inlining takes only leaf functions, and it has two loops. The call itself is cheap: the prologue is 17 instructions a call (774,129 in all). Each call runs 2,039 instructions, and most of them go to the loop entries and the reads of `st` (below).
- **push_watch does use the in-line push.** The growth loops in push_watch are versioned, so `pool` is an `Int32Items` slot there, and 1,296,912 pushes went through the in-line fast path (places 13_55, 13_97, 13_138). Only 65 calls reached `runtime_push`. The pushes are 25% of the function. The other 75% is the fixed path: reading `st`'s fields and the generic item reads and writes of arrays that have no kind.

## Where each function's instructions go

From run C.

**propagate** (1,264,323,444 instructions; 8,007 calls, 702,693 trips of the outer loop, 4,094,456 heads of the inner loop):

| sat.js lines | what | instructions | share |
|---|---|---|---|
| 285-288 | `blocker`, `c`, `value[blocker]` | 227,248,121 | 18.0% |
| 306-309 | `end`, the `k` loop | 178,974,391 | 14.2% |
| 271-283 | outer head: `p`, `p ^ 1`, `base`, `nw`, `pool` | 146,296,263 | 11.6% |
| 289-291 | keep the watch | 138,724,560 | 11.0% |
| 293-301 | `l0`, `l1`, the swap, `first`'s test | 104,783,510 | 8.3% |
| 310-314 | a new watch, the call to push_watch | 103,267,350 | 8.2% |
| 329-334 | the assignment | 92,688,372 | 7.3% |
| 284 | the inner loop's guard (place 65) | 86,431,239 | 6.8% |
| 316-319 | unit or conflict | 71,174,826 | 5.6% |
| 340 | the inner loop's exit, `st.wlen[p] = j` | 58,323,519 | 4.6% |
| 284 | the inner loop's head, `i < nw` | 28,661,192 | 2.3% |
| the rest | | 27,750,101 | 2.2% |

By kind: frame loads and stores 377.4M (29.9%), jumps 165.7M (13.1%), untags 92.8M (7.3%), converts 66.9M (5.3%), tag tests 36.8M (2.9%). There are 122.9M frame-to-frame copies (9.7%) and 220.8M double operations (17.5%). The outer loop costs 414 instructions a trip before the inner loop does any work: its head (208), the inner loop's guard (123) and its exit (83).

**push_watch** (417,051,632; 938,698 calls: 674,950 from propagate, 191,012 from rebuild_watches, 72,736 from learn), 444 instructions a call:

| sat.js lines | what | instructions | share |
|---|---|---|---|
| 217-220 | `j`, `pool[j]`, `pool[j + 1]`, `st.wlen[lit]` | 174,597,828 | 41.9% |
| 198-202 | `st.pool`, `st.wofs`, `st.wlen[lit]`, `st.wcap[lit]` | 121,279,490 | 29.1% |
| 203-216 | growth (93,724 times, 10% of calls) | 105,216,448 | 25.2% |
| | the prologue (the place `code_13`) | 15,957,866 | 3.8% |

Field reads are 81.4M (19.5%), and double operations 72.2M (17.3%). `Math.max` is a call to `runtime_math_max`, 187,448 times.

**lit_redundant** (92,866,760; 45,537 calls, 142,480 trips of the outer loop, 248,575 of the inner):

| sat.js lines | what | instructions | share |
|---|---|---|---|
| 497-512 | the inner loop | 37,767,854 | 40.7% |
| 491-496 | outer loop: `p`, `c`, `end` | 27,594,616 | 29.7% |
| 497 | the inner loop's guard (place 70) | 10,686,000 | 11.5% |
| 481-490 | entry: five field reads, `truncate`, `push` | 7,968,975 | 8.6% |
| 514-517 | the clearing and the return | 6,365,426 | 6.9% |
| 497 | the inner loop's exit | 1,709,760 | 1.8% |

The inner loop runs 1.7 trips for each entry, at 152 instructions a trip, so its guard and exit (87 instructions) add about a third to what each entry's trips cost. Each trip of the outer loop makes two calls to `runtime_word_of` (284,960 in all), for `>>` and `&` on values of no kind: `p >> 1` at line 494 is one of them.

**The hottest loop** (run B, llvm-mca for Cascade Lake): propagate's inner loop, 303 static instructions, 74 of them on the hot path. Its own code runs 96.38 instructions for each of its 4,094,456 heads. The hot path's block reciprocal throughput is 12.8 cycles (Port1, 13.99), its latency 99 cycles with every load after every store and 42 with none. The spread between 42 and 99 is the frame traffic: values go to the frame and are loaded straight back.

## 1. Every missed remark, ranked

From run A. Only the bounds checks make remarks today. Each row is one remark's `saved × count`, sorted:

| place | sat.js | check | why missed | saved | count | instructions |
|---|---|---|---|---|---|---|
| 16_76 | 285:27 | in-range | receiver-not-numbers | 3 | 3,391,763 | 10,175,289 |
| 16_86 | 286:21 | in-range | receiver-not-numbers | 3 | 3,391,763 | 10,175,289 |
| 16_95 | 288:16 | in-range | receiver-not-numbers | 3 | 3,391,763 | 10,175,289 |
| 16_219 | 308:40 | in-range | receiver-not-numbers | 3 | 3,220,662 | 9,661,986 |
| 16_220 | 308:34 | in-range | receiver-not-numbers | 3 | 3,220,662 | 9,661,986 |
| 13_182 | 218:3 | whole | index-not-number | 9 | 938,698 | 8,448,282 |
| 13_189 | 219:3 | whole | index-not-number | 9 | 938,698 | 8,448,282 |
| 16_106 | 289:9 | whole | receiver-not-numbers | 4 | 1,778,520 | 7,114,080 |
| 16_117 | 290:9 | whole | receiver-not-numbers | 4 | 1,778,520 | 7,114,080 |
| 16_380 | 333:15 | whole | index-not-number | 9 | 753,564 | 6,782,076 |
| 16_32 | 272:20 | whole | index-not-number | 9 | 702,693 | 6,324,237 |
| 16_51 | 279:25 | whole | index-not-number | 9 | 702,693 | 6,324,237 |
| 16_56 | 280:23 | whole | index-not-number | 9 | 702,693 | 6,324,237 |
| 16_715 | 340:5 | whole | index-not-number | 9 | 702,693 | 6,324,237 |
| 16_106 | 289:9 | in-range | receiver-not-numbers | 3 | 1,778,520 | 5,335,560 |
| 16_117 | 290:9 | in-range | receiver-not-numbers | 3 | 1,778,520 | 5,335,560 |
| 13_9, 13_14, 13_173, 13_182, 13_189, 13_197 | 200-220 | array-tag | receiver-not-array | 5 | 938,698 | 4,693,490 each |

By function and check, missed (applied in brackets):

| function | array-tag | whole | in-range | all missed |
|---|---|---|---|---|
| propagate | 14,053,860 (173,792,015) | 54,250,064 (113,848,316) | 112,707,525 | 181,011,449 |
| push_watch | 29,171,110 (6,484,560) | 20,756,596 (17,154,920) | 21,393,402 | 71,321,108 |
| lit_redundant | 2,137,200 (6,110,290) | 1,852,240 (5,458,152) | 4,948,494 | 8,937,934 |
| backtrack | 12,830,715 | 14,765,177 | 7,706,172 | 35,302,064 |

In the three functions the missed remarks cost 261.3M instructions, 10.8% of the program's code. They come in two kinds:

- **The array-tag and whole-number checks (122.2M) can go.** Each is missed because the receiver or the index has no kind: an array read out of `st`'s fields (`receiver-not-array`), or an index made from a value read out of an array of no kind (`index-not-number`). That is cost 3 below.
- **The range checks (139.0M) mostly can't.** `base + 2 * i < pool.length` and `c + 2 < arena.length` hold because of how the solver lays out its data, not because of anything a loop's condition proves. Even with the receiver's kind known (`receiver-not-numbers` would go away), the proof is missing. These are the price of a checked item access, and no general pass of ours would remove them.

## 2. The costs the remarks can't see

Read from run C's listings, by dynamic count. The gaps are x86/kernels/README.md's.

| cost | where | instructions | gap |
|---|---|---|---|
| frame-to-frame copies: the bytecode stack's places and the loop versions' slots go through the frame | propagate 122.9M, push_watch 22.3M, lit_redundant 11.6M | 156.8M | 2 and 7 |
| field reads of `st`, each with FieldSlots' guard (17 instructions) | push_watch 81.4M (5 a call), propagate 60.8M, lit_redundant 4.1M | 146.3M | 3 (field guards), 1's third case |
| the inner loop's guard and exit at every trip of the outer loop | propagate 104.7M (places 65 and 710), lit_redundant 12.4M (70 and 217) | 117.1M | 3 |
| `j` a double in propagate (`pool[base + 2 * j]`, `j = j + 1`) | double operations in lines 289-291, 302-304 and 316-319 | 110.8M | 1 |
| the call to push_watch from propagate: arguments, saves, the six arrays' kinds tested again after it, `st.pool` read again, the callee's prologue and epilogue | places 250-261 (104 a call, 674,950 calls) and the callee's 25 | about 87M | 4 |
| `runtime_word_of` for `^`, `>>` and `&` on a value of no kind | 3,082,549 calls in all, 10 instructions each in the runtime and about 10 at the site; propagate 702,693, lit_redundant 284,960, backtrack 1,512,550 | about 62M program-wide | 1's third case, 4 |
| `truncate`'s pops, one call each | `runtime_pop` 1,682,869 calls, 26.9M in the runtime | 26.9M and the sites | 4 |

These overlap in places. The loop guard's copies (30 copies, about 42M of its 117.1M) are among the frame copies too, and the push_watch call's re-read of `st.pool` (11.5M) is among the field reads.

## 3. The top five, and what would remove each

### 1. Frame-to-frame copies: 156.8M

**Where:** everywhere in the three functions. Take `pool[base + 2 * i]` at sat.js 285 (places 16_71 to 16_76, 3,391,763 times). `base` is copied from its slot to the bytecode stack's place `[rbp-0x210]`, and `2 * i` is computed and stored to `[rbp-0x218]`. Both are loaded back for the `add`: 8 instructions of moves for an `add` of two values that sit in registers or slots already. propagate has 178.9M instructions that touch its four stack places (`[rbp-0x210]` to `[rbp-0x228]`).

**The change:** forward the bytecode stack's places within a straight run, in FrameValues. When a stack place is written and then read once before the next label, with no call or side exit in between, the reader takes the writer's source: a slot, a register or a constant. The place is never stored. It is copy propagation over a temporary nobody else names. **What makes it sound:** a stack place is the bytecode's own temporary. No variable or other function can name it, and a side exit or a label carries it over in the frame, so forwarding stops at either. This is gap 7's "stack places stored and loaded back", and SAT shows it is the biggest single cost, not a peephole one.

### 2. Field reads of `st` with a guard each time: 146.3M

**Where:** push_watch lines 198-201 and 220 (`st.pool`, `st.wofs`, `st.wlen`, `st.wcap`, and `st.wlen` again), five reads a call at 17 instructions each, 938,698 calls. propagate lines 279-281, 314 and 340 (`st.wofs`, `st.wlen`, `st.pool` for each `p`, `st.pool` after each push_watch, `st.wlen` again). lit_redundant lines 481-486. Each read tests that `st` is an object, untags it, loads its count and entries, compares the key at the slot, and only then loads the value: 17 instructions, nearly all of them guard.

**The change:** guard a parameter object's shape once per function entry, in FieldSlots, with LoopInvariants' field guards as the model. LoopInvariants already keeps a `const` object's guard across a loop with no call. Extend it to the whole function for a parameter the function never reassigns, and test the guard again only after a call whose callee may reshape. A callee may reshape unless an effect summary in KnownFunctions proves it can't: no property write to a key outside the guarded shape, no `delete`, and no call that may reshape, checked transitively. push_watch writes no property at all, only items of arrays, so it can't reshape `st`, and propagate's own writes (`st.trail_len`, `st.qhead`, `st.propagations`) are to keys the guarded shape has. **What makes it sound:** FieldSlots writes a key the shape already has in place, so the shape is unchanged. A shape changes only when a key is added or deleted, and the summary rules out both before the guard is trusted.

### 3. Arrays read from fields have no kind: 122.2M in missed remarks

**Where:** push_watch lines 200-201 and 217-220: `pool[j] = blocker` and `pool[j + 1] = cref`, 31 instructions each, 938,698 times. The array is tested to be an array (5 instructions), the index to be a number (5) and whole (6), and the value stored is tested to be a whole 32-bit number so that the Int32 kind holds (6). That leaves 9 for the untag, the range check and the store. propagate lines 272, 279, 280 and 340 (`trail[qhead]`, `st.wofs[p]`, `st.wlen[p]`, `st.wlen[p] = j`), 25 instructions each per outer trip. backtrack line 629 (`trail[k]`) and its heap arrays, 35.3M more.

**The change:** in Versioning, version a function's body as well as its loops. When a function reads or writes items of arrays held in `const` slots (push_watch's `pool` and `wofs`), it gets a guard at its entry and a fast copy whose arrays are `Int32Items` and whose numbers read from them are `Integer`s, as a versioned loop's are. The side exits are the existing ones: a read past the end, a write of a value that isn't a whole 32-bit number, a call that may lower a kind. For `st.wlen[lit]` and `st.wcap[lit]`, read through a field each time, the same guard needs the field's value held in a slot. That comes once cost 2's guard makes the field read cheap and its result stable between reshapes. **What makes it sound:** it is the loop versioning that is already sound, with the function's entry as the loop's head. Each fact the fast copy trusts is tested at the entry and again wherever an instruction could break it, and a failed test leaves for the generic copy mid-instruction.

### 4. The inner loop's guard at every trip of the outer loop: 117.1M

**Where:** propagate line 284, `while (i < nw)`, place 16_65: 123 instructions, 702,693 times, with 4.8 trips of the inner loop for each entry. The guard makes `base`, `nw` and `i` whole numbers, tests the Int32 header of six arrays, and copies 17 slots into the fast copy's own slots. The exit (place 16_710, 26 instructions) copies 13 back. lit_redundant line 497 is the same, 75 and 12 instructions, 142,480 times, for 1.7 trips each. Of the six arrays the guard tests, the arena, `value`, `level`, `reason` and `trail` are `const` locals the outer loop never writes; only `pool` is reassigned. The loop's body declares eight `const`s (`blocker`, `c`, `l0`, `l1`, `first`, `end`, `k`, `lk`), each dead at the head and after the exit. Which of the copied slots are theirs is in the listing, not yet matched to names.

**The change, in Versioning and in Lowering's guard and exits:** two parts.

- **Copy only what is live:** copy into the fast copy only the slots live at the loop's head, and back only those live after the exit. **What makes it sound:** a slot that is dead at the head is written before it is read in both copies, so its value can't matter.
- **Let versions nest:** version the outer loop on its arrays and its counters (`qhead`, `trail_len`), which "a loop never contains another versioned one" rules out today. Inside the outer fast copy, the inner loop's guard then tests only what its own facts need (`base` and `nw` as whole numbers), skipping each test whose fact the walk already holds. **What makes it sound:** the outer fast copy keeps its facts by the same side exits (`fast_after` tests the guarded arrays again after each call or store that may lower a kind), so a fact held at the inner loop's head holds there on every way in.

The outer head's own costs would fall with it: `qhead < trail_len` (place 16_28, 15 instructions with two tag tests) and `trail[qhead]` (16_32, 25) become `Integer` and `Int32Items` code.

### 5. `j` is a double in propagate: 110.8M

**Where:** sat.js lines 289-291, 302-304 and 316-319: `pool[base + 2 * j] = blocker; pool[base + 2 * j + 1] = c; j = j + 1`. In the inner loop's fast copy `i` is an `Integer` (`add r10,0x1`), but `j` stays a double (`r9`, multiplied by 2.0 with `mulsd`). So `base + 2 * j` is two converts and an `addsd`, and the index is checked to be whole again (`cvttsd2si`, `cvtsi2sd`, `ucomisd`, `jp`, `jne`) before each write. Each write costs 31 instructions where a read by `i` (`pool[base + 2 * i]`, place 16_76) costs 19. The three regions run 228.9M instructions, 110.8M of them double operations. Some of those converts are the item stores themselves, since an Int32 array holds its items as doubles (SPECIALIZATION.md's parked x86-intarrays).

**The change:** a relational bound in Lowering's loop-head widening. `j` starts at 0 before the loop, nothing but `j = j + 1` writes it, and every way from the head to the back edge adds 1 to `i` exactly once and to `j` at most once, so `j ≤ i` at every head. With `i` an `Integer` bounded by `nw` (whole, 32-bit, from the guard), `j` is an `Integer` of the same range, not a double widened to ±2^53. This is gap 1 in a new shape: not a counter compared with a length, but a second counter that follows the first. **What makes it sound:** the bound is checked from the loop's own bytecode before it is used. Each path's increments are counted, and any other write to `j`, or a path that adds more than 1, refuses the bound and leaves `j` as it is today.

## What comes next

Next in line, outside the top five:

- **The call to push_watch** (about 87M). Six array headers are tested again after each call (36 instructions), because the callee may lower a kind. Two levers would cut it. An effect summary would say push_watch stores only whole numbers into Int32 arrays, so no header needs testing again. Or saving only the live spare registers around a call, which gap 4 names: here both the caller and the callee save the same four.
- **`runtime_word_of`** (about 62M across the program). A value's ToInt32 could be done in line: test the tag for a number, then `cvttsd2si` and a check that it round-trips, calling the runtime only for what fails. This is OperatorLowering's `word_items`, whose `Number` case already does it for a double.
- **`truncate`'s pops** (26.9M in `runtime_pop`). A loop of `pop` that ends at a known length could be one store of the length. That is a pattern for ArrayMethods, or a reason to compile a write of `length`.

The order to try them in: cost 4's "copy only what is live" is the smallest change, with no new facts needed. If all eight of the body's `const`s are among the copies each way, it saves about 22M (eight copies of two instructions, in and out, at 702,693 entries). Then cost 1's forwarding, then costs 2 and 3 together, since cost 3 leans on cost 2.

## Fix 1, as built (branch x86-stackfwd)

FrameValues now loads a place from its value's home. A load that no register can stand in for reads the place that the value number was first loaded from, as long as that place still holds the number. A slot copied to a stack place is read from the slot, and the stack place's store goes with the other dead stores. The rule follows the numbering, so labels and side exits limit it as they already did. A value that a register computed has no home. Counted against master bebc506 (`shale x86/cost.shale counted=1`, then `shale x86/satstudy.shale`):

| race | instructions before | after | predicted cycles before | after |
|---|---|---|---|---|
| fib 100,000 | 7,476,399,719 | 7,027,520,381 | 2,512,978,774 | 2,333,241,288 |
| bank 2,000,000 | 2,760,715,560 | 2,746,608,638 | 770,937,703 | 758,832,787 |
| fourteen 300 | 1,984,761,189 | 1,906,117,976 | 895,990,433 | 851,753,620 |
| big daddy 300 | 3,248,008,886 | 3,248,008,886 | 985,708,938 | 985,708,938 |
| SAT small | 2,651,666,236 | 2,530,243,303 | 799,400,171 | 741,409,997 |

Big daddy has a `try`, so FrameValues leaves it alone. The frame-to-frame copies fall from 122.9M to 63.3M in propagate, from 22.3M to 5.6M in push_watch, and from 11.6M to 7.2M in the four functions counted as `code_21`. Most of what remains is a copy whose store only a side exit reads. Place 16_217 is one: `[rbp-0x210]` is stored for the range check's exit, 3,220,662 times. Taking those out would mean moving the store onto the exit's own path.

## Tried and parked: StackCopies (tag parked/x86-stack)

Before fix 1, a lane (cfe3fff, 2026-11-25, not merged) took out a variable's copy onto the stack with a pass of its own, StackCopies.roc: a forward dataflow over each function that met at every jump's label, so a load from a stack place that copied a slot became a load from the slot, and a frame store that every way overwrote before a read was dropped. Its 10 expects and the x86 tier passed. fib's `addInto` first loop went from 314 to 297 instructions (130 to 113 at rbp), but the 1-second fib race's median of 5 alternated runs moved within the noise. It was never finished: tools/lints.shale failed on its 714 new lines. Fix 1 above does the same job inside FrameValues, by the value numbering, with no new pass, so this one was superseded. What it has that fix 1 lacks is the meeting at labels: a copy forwarded across a jump. That is worth a retry only if a count shows copies across labels among what remains. A retry branches from the tag.
