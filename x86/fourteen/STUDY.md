# The fourteen race: where the compiled program's instructions go (2026-11-28)

The code here was written by AI coding agents (Claude), with human supervision.

**A dated study, kept as a record.** Its numbers and its reads of the machine code are of the commit it names, and it is not kept current; the races' latest verdicts are x86/RACES.md's.

fourteen runs at 1.42 times node's time and 1.69 times Roc's on a quiet box at 227ba1d (x86/RACES.md). This study counts where its instructions go on master ada637c, ranks the five largest costs, and proposes a general compiler change for each, not a reshape of fourteen.js. It follows x86/satrace/STUDY.md at tag parked/sat-race's method: the counter, the optimization remarks and llvm-mca. No compiler code changed. Two of the costs are cut out as kernels (x86/kernels/walk.js and threaded.js) so they can be studied alone.

## The runs

Every number here comes from one of these runs, from the lane's tree (js-x86 dev build f69b234d14a5716b), with fourteen at 300 rounds: 4,915,200 points and 29,491,200 lines run.

| run | command | what it gave |
|---|---|---|
| A | `shale x86/cost.shale counted=1 races=fourteen remarks=1 loop=1 top=30` | the counts, the remarks (there are none), and the hottest loop read by llvm-mca |
| B | `shale x86/study.shale race=fourteen fs=1,2` | each function's instructions by place, by kind and by fourteen.js line, and a listing a line an instruction |
| C | `shale x86/cost.shale counted=1 loop=1 remarks=1 races=x86/kernels/walk.js`, and the same for threaded.js | the two kernels' hot loops |

`x86/study.shale` (then `x86/satstudy.shale`) takes `race=fourteen` since this study, with fourteen's regions by fourteen.js line. It reads what run A left under the build mount, as it did for SAT.

Run A counts 1,906,117,976 instructions, 1,906,085,067 of them in the program's code, and 851,753,620 predicted cycles. That is 387.8 instructions and 173 predicted cycles a point. `f` (function 1, with `step` inlined into it) runs 1,787,868,000 of them (93.8%), and `main` (function 2) 118,217,028 (6.2%). The runtime runs 32,909, all of it at the start and the end.

## What the older notes say, and what still holds

README.md and STEP_STUDY.md are from 2026-11-26, before five changes that matter here: the 32-bit divide, `step` inlined, Integer parameters, arrays of whole numbers, and FrameValues' stack forwarding (SAT's fix 1, which took fourteen from 1,984,761,189 instructions to 1,906,117,976).

- **STEP_STUDY's recommendations 1 and 2 are done and hold.** Each line's division is one `div ecx`, and `step`'s own code never runs (function 0 runs no instruction).
- **Recommendation 3 still holds, and it is the largest cost below.** `run` is still a double, for the reason its parked attempt found (tag `parked/x86-intrun`): the ranges can't relate `op === 2` to `run === 0`.
- **Recommendation 4 holds in part.** The walk's index is still a double in the frame and `places` is still untagged every line. The dead store of `% 4`'s divisor is gone. The division's operands still go through two frame places.
- **Recommendation 5 holds in part.** `main`'s call of `f` stores two spare registers and loads back three. `f` saves all four itself.
- **The per-point counts are stale.** STEP_STUDY's "about 650 instructions and 6 `idiv r64` a point" is now 387.8 instructions and 6 `div r32`.
- **README's "What is left" is stale in two of its three parts.** The op's arithmetic is no longer the largest part: it is 10 instructions a line, with no call and no conversion. The call of `step` is gone. The frame between instructions still holds (cost 2).

cost.shale's attribution problem (a function that starts at `code_<n>_value` is counted in the function before it) doesn't touch fourteen: every function here has its `code_<n>` label. One smaller effect does: `f`'s prologue carries `step`'s last place label, `code_0_43`, and its 63,897,600 instructions are `f`'s.

## Where f's instructions go

From run B. The prologue (`code_0_43`, 13 instructions a call) is counted apart.

| fourteen.js lines | what | instructions | share of f |
|---|---|---|---|
| 41 | the walk's step, `for (const place of places)` (place 18) | 540,672,000 | 30.2% |
| 41 | `Math.floor(program / place) % 4` | 294,912,000 | 16.5% |
| 26 | `run > 3` | 185,980,800 | 10.4% |
| 30 | `op === 3`, `run % 2` | 173,967,600 | 9.7% |
| 29 | `op === 2`, `run - 1` | 109,549,200 | 6.1% |
| 42 | `run === ACCEPTED`, the return | 98,304,000 | 5.5% |
| 27 | `op === 1 && run === 0` | 97,095,600 | 5.4% |
| 28 | `op === 2 && run === 0` | 92,059,200 | 5.1% |
| 31, 41 | `return run`, `run = step(...)`, the jump back | 67,532,400 | 3.8% |
| 38-41 | the entry: `input`, `program`, `run`, the walk's start | 63,897,600 | 3.6% |
| 37 | the prologue (labelled `code_0_43`) | 63,897,600 | 3.6% |

By kind: frame loads and stores 420.1M (23.5%), jumps 213.1M (11.9%), converts 113.6M (6.4%), untags 68.8M (3.8%). There are 385.1M double operations (21.5%) and 68.8M frame-to-frame copies (3.8%). There is no call in f, no tag test, and no field read.

`main` runs 24 instructions a point: the call of `f` 13 (two pushes, two saves, the call, three restores, the `add rsp`), the test of its boolean 3, `bits < POINTS` 4, `bits++` 2, and `count + 1` as a double, 6 for each of the 1,678,800 points where f is 1.

**The hottest loop** (run A, llvm-mca for Cascade Lake) is f's walk: 108 static instructions, 41 on the hot path, 45.39 instructions of its own code a line. The hot path's block reciprocal throughput is 12.7 cycles, bound by Port 5 (14.99), where the moves between general and xmm registers and the converts go. Its one-pass latency is 136 cycles with every load after every store, and 90 with none. The spread is the frame: the walk's index is stored as a double and loaded back each line, and `op` is stored and loaded back at each test.

**There are no remarks.** Only the bounds checks make remarks today, and a `for ... of` reads its item outside IndexLowering's `access_remarks`, so the walk's item read, the program's only item read, says nothing of its tests.

## The top five

The counts below are what each cost runs in run A and what the change would take out, worked from the listing. They overlap a little, where one move belongs to two of them, and that is said where it happens.

### 1. `run` is a double in step's inlined body: about 388M

**Where:** `step`'s tests and arithmetic, fourteen.js lines 26 to 30, places 30 to 71 of f, 658,652,400 instructions in all (34.6% of the run), 173.7M of them double operations. `run` is a double in `r9` (f's slot), copied to `rbx` (step's parameter) and `r10` (a stack place).

- `run > 3` (place 30 to 33) is 6 instructions a line (`mov rbx,r10`, `movabs r11` of 3.0, two `movq`, `ucomisd`, `jbe`), where an `Integer` takes a `cmp` and a jump: 117,964,800 more.
- Each `run === 0` (places 41 to 43 and 51 to 53) is 5 or 6 (`mov r11,0`, two `movq`, `ucomisd`, `jne`, `jp`), where it would be 2: 44,272,800 more.
- `op === 2` is tested twice, at line 28 and again at line 29 (place 57 to 59, 5 instructions, 17,100,000 times). Every way that reaches the second test already knows its answer: 85,500,000.
- `run - 1` (places 61 to 63) is `subsd` with its moves and constant, 6 instructions for 1: 17,178,000 more.
- `run % 2` (places 69 to 71) is a double's remainder: the whole-number test, the signed magic multiply, the convert back and -0's sign, 26 instructions where an `and` and a move would do: 122,745,600 more.

**The cause** is the one the parked attempt found. On the way where `op === 2 && run === 0` fails, `run` may still be 0 as far as the ranges know, since that way joins the way where `op === 2` failed. So `run - 1` may be -1, the loop's head widens `run` down past every threshold to -2^53, and `run - 1` there leaves ±2^53, so `run` is a `Number`.

**The change: thread a jump whose test an earlier test on the same way decides.** In Lowering's jump walk, beside `threaded_skips`: a `JumpIfFalse` of `slot === k` (an `Integer` slot, a constant `k`), reached by a jump along whose way the slot's range is `[k, k]`, or doesn't hold `k`, is that jump's target's decided side, and the jump goes there directly. Here the jump from `run === 0` failing has `op` in `[2, 2]` (narrowed when `op === 2` held), so it goes straight to `return run - 1`, and the jump from `op === 2` failing goes straight to `op === 3`'s test. With the failing `===` narrowing from the parked tag (a range that has `k` as an end drops it), `run` on the way into `run - 1` is `[1, 3]` and `run - 1` is `[0, 2]`. With the parked tag's result slot as well, step's returns meet as a slot, and `run` settles at `[0, 5]`. **What makes it sound:** the threaded jump skips only a test that reads a slot nothing writes between the two tests, and whose answer the range on that way proves for every value it holds. A range the walk can't prove leaves the jump where it is.

**Kernel:** x86/kernels/threaded.js, the decr line alone (`if (op === 2 && r === 0) r = 3; else if (op === 2) r = r - 1;`). Its loop runs 36.42 instructions a trip, rthroughput 6.0 (Port 0, 9.41). `r` is a double there (`movq xmm1,r9`, `addsd`), `op` is stored to `[rbp-0x28]` and loaded back, and `op === 2` is tested twice on 45,833,334 of the 50,000,000 trips.

### 2. Frame and register copies around each line: about 333M

**Where:** f's loop body, lines 26 to 41. Registers renames f's four busiest places, and the inlined body takes them: `r9` is f's `run`, `rbx` is step's `run` parameter, and `r10` and `r11` are stack places. So `program`, `places`, the walk's index and `op` stay in the frame.

- `Math.floor(program / place) % 4` (places 19 to 29) is 10 instructions a line, and 6 of them are frame moves: the item stored to `[rbp-0x40]`, copied to `[rbp-0x98]`, `program` loaded from `[rbp-0x20]`, the divisor loaded back, and `op` stored to `[rbp-0x60]`. That is 176,947,200. The rest is `xor`, `div ecx`, `and` and a move.
- `op` is loaded back from `[rbp-0x60]` at each test (places 37, 47 and 57): 56,336,400.
- `run` is moved between its three names on every line: `mov r10,r9` (place 20) and `mov r9,r10` (place 74), 58,982,400; and `mov r10,rbx` on each way into a test or a result (places 41, 51, 61, 69 and 73), 27,328,800. `mov r10,rax` at place 65 is 13,664,400 more. `mov rbx,r10` at place 30 is counted in cost 1.

**The change, in two parts:**

- **An inlined parameter that its body never writes is the argument's slot.** Inlining sets each argument into a slot of its own, appended to the caller's frame. When the argument is a load of a caller's slot, and the body never writes the parameter, the body can read the caller's slot instead: nothing else runs between the set and the body's end, so the two hold the same value throughout. `run` would then be one place, `r9`, and `rbx` would be free for `op` or `program`. **What makes it sound:** the inlined body is the only code between the argument's set and the result, and it doesn't write the parameter, so the caller's slot still holds the argument at every read.
- **Registers by live range, not by place.** Today each of the four spare registers holds one place for the whole function. Places whose live ranges don't overlap could share one, as the bytecode's short-lived stack places (`r10` and `r11` here) could. That is a larger change to Registers' rule. The first part comes first, since it frees a register with no new analysis.

### 3. The `for ... of` walk: about 295M

**Where:** line 41, `for (const place of places)`, place 18: 540,672,000 instructions, 17 a line and 8 for the walk's last test. Of each line's 17:

- `places` is loaded from the frame and untagged, 3 instructions each time: 103,219,200.
- The walk's index is a double in the frame: a `movsd` load and a `cvttsd2si` each time, a `cvtsi2sd` and a `movsd` store each step, where an `Integer` in a register is one `add`: 127,795,200.
- The length and the items' address are loaded again each line: 63,897,600.
- The item is a double, made an `Integer` by `movq` and `cvttsd2si` (cost 5).

The index's store and load are a chain from one line to the next through memory: llvm-mca's latency for the hot path is 136 cycles with every load after every store, against 90 with none.

**The cause:** IndexLowering steps a `for ... of` in line with its own hidden index, which isn't one of the counter slots that the integer kind narrows. LoopInvariants keeps a loop as it is whenever the program has a `for ... of` anywhere (x86/README.md, "Loop invariants"), so the record, the length and the items' address are reloaded every line. And the item read makes no remark.

**The change: lower a `for ... of` over a known array as the counted loop it is.** The walk is `for (let i = 0; i < a.length; i++) { const x = a[i]; ... }` with a hidden `i`, and node's walk reads the length anew at each step, as that loop does. If the lowering gave the hidden index a slot of the function, an `Integer` counter from 0 compared with the array's `length`, each rule that holds for that loop would hold here too: `integer_jump_items` narrows it, `fall_through_checks` proves the read in range, LoopInvariants keeps the record, the length and the items' address, and IndexLowering's `access_remarks` speaks for the read. LoopInvariants' `for ... of` exclusion would then cover only walks of Maps, Sets and iterators. **What makes it sound:** the indexed loop is the walk's meaning for an array, and every rule above is already sound for that loop. A push or a call inside the walk is handled as it is in the indexed loop: LoopInvariants keeps nothing across it, and its `refresh_items` reloads after an append.

**Kernel:** x86/kernels/walk.js, sum_array's loop written as a `for ... of`, over the same array. Its loop runs 22.99 instructions a trip, rthroughput 4.3 (Port 0, 5.98), and latency 45 cycles with every load after every store against 22 with none. sum_array's indexed loop runs 17 a trip at rthroughput 2.8 (x86/kernels/README.md). The two should run the same code once the walk is a counted loop.

### 4. The call of f and its boolean: about 251M

**Where:** line 53, `if (f(bits, places)) count = count + 1`, and f's entry and return, 304,742,400 instructions in all (16.0% of the run), 62 a point:

- f's prologue (`code_0_43`), 13: the frame, four saves of the spare registers, the stack check, and the two arguments copied from `[rbp+0x10]` and `[rbp+0x18]` into the frame;
- f's entry (places 0 to 17), 13: `input` and `program` computed through the frame, and `run` made a double;
- f's return (places 77 to 80), 20: `run === ACCEPTED` made a boolean (`ucomisd`, `sete`, `setnp`, two `movzx`, `and`, the tag added: 13), then four restores, `mov rsp,rbp`, `pop rbp` and `ret`;
- main's call (places 27 to 31), 13: two pushes, two saves, the call, three restores and the `add rsp`;
- main's test of the boolean (place 32), 3.

If f were inlined into main's loop, the prologue, the epilogue, the call, the argument copies and the boolean would go, and `run === ACCEPTED` would fuse with main's `if` (Lowering's `fused_jump`): about 51 instructions a point.

**The change: inline bottom-up, so a function that is a leaf once its own callees are inlined counts as a leaf.** After `step` goes in line, f calls nothing, and main calls it at one site inside a loop. Inlining.roc takes leaves only, judged on the program as written, so f, which calls `step` in the source, is never a candidate. Running Inlining over the call graph from the leaves up, and judging each function after its callees are in line, admits f. f would then be 85 instructions, over `most_leaf_instructions` (64), so the budget needs one more rule: a function with exactly one direct call site in the program, called inside a loop, may take the caller's whole remaining share (at most `most_growth_instructions`, 256), since its body is copied once. V8 does inline f into main (STEP_STUDY.md, section 3). The fused `===` with main's `if` needs the inlined return to meet as a slot, the parked tag's result slot again. **What makes it sound:** each inlining is today's, a leaf's body walked with its site's argument kinds, and bottom-up order only changes which functions are leaves when Inlining looks. No cascade is open-ended, since each function is judged once, after its callees.

A smaller step on the way: a caller that knows its callee saves the spare registers itself needn't store and reload them around the call (STEP_STUDY's recommendation 5, gap 4). That is 5 instructions a point here, 24,576,000.

No kernel: x86/kernels/call.js already holds an inlined leaf in a loop, and this cost is a matter of what Inlining admits, which a kernel of its own wouldn't isolate better than fourteen does.

### 5. Items of an array of whole numbers are doubles: about 59M

**Where:** line 41, the walk's item (place 18's last two instructions): `movq xmm0,rax` and `cvttsd2si rax,xmm0`, 2 instructions on each of 29,491,200 lines, 58,982,400. An `Integers` array holds its items as doubles, so the runtime and printing are the same as for an array of numbers, and each read is made an `Integer` by one convert (x86/README.md, "An integer kind", step 4). Both instructions go to Port 5, the hot path's bound, so their cost in cycles is larger than their count.

**The change:** hold an `Integers` array's items as 64-bit integers, as SPECIALIZATION.md's parked `x86-intarrays` began. The runtime's item read and print would take the kind into account, and a write of anything but an `Integer` in range would convert the array first, as a write lowers a kind today. **What makes it sound:** an `Integer` is exactly a double in range, so the conversion either way is exact, and the array's kind is already checked at every write that could break it. This is the largest of the five changes for the smallest count, so it comes last.

## What comes next

Outside the top five:

- **`count` is a double in main** (`count + 1` by `addsd`, 6 instructions a hit, 10,072,800 in all). `count` is compared with `WANT` and added to `total`, so it is widened past every threshold. A threshold taken from an equality's constant would not bound it either, since `count` only climbs; this is small.
- **Constants compared through a register**, `mov r11,0x2; mov rax,r10; cmp rax,r11` at place 57 to 59, and `mov rcx,0x2; cmp rax,rcx` in threaded.js. Gap 7's peephole: `cmp` with an immediate.

The order to try them in: cost 3's counted walk first, since it reuses rules that are already sound and its kernel shows the target (walk.js should match sum_array.js). Then cost 1's threading, from the parked tag, with threaded.js as its kernel. Cost 2's first part is small and independent. Cost 4 waits for cost 1's result slot.
