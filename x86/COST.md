# The cost tier

The races are timed on a shared 2-core VM, and the timings move with its load.
This tier measures what doesn't move: what the bytes are, and what a model of
the box's CPU says those bytes cost. It is a measurement, not a gate, so
The default gates don't run it.

The SAT race was retired on 2026-11-28 (tag parked/sat-race); its rows below
are history.

## What the box has

The tier can only use what is installed on the box. On 2026-11-27 that was:

| tool | on the box | works | what it would give |
|---|---|---|---|
| valgrind (cachegrind, callgrind) | yes, 3.22.0 since 2026-11-29 (none on 2026-11-27) | yes | an exact dynamic count of any contestant, simulated cache misses: benchmark_races/LADDER.md, "Rung 1's counts" |
| `perf` 6.8.12 | yes | no counters | `perf stat` refuses: `perf_event_paranoid` is 4. The VM's CPU flags have no `arch_perfmon`, so KVM exposes no PMU, and root would get no cycles or instructions either |
| llvm-mca (LLVM 18, `llvm-mca-18`) | yes | yes | a static model of a block: micro-ops, port pressure, throughput, one pass's latency |
| uiCA | no | no | the same kind of model, more exact for Intel |
| qemu-user (insn plugin), DynamoRIO, Intel SDE, Pin | no | no | an exact dynamic count |
| gdb, rr | no | no | single-stepping (too slow for these races anyway) |
| bpftrace | yes | needs root | nothing for user-space instruction counts |
| objdump | yes | yes | the disassembly (profile.shale already uses it) |

The CPU is a DigitalOcean "DO-Premium-Intel": family 6, model 85, stepping 7,
which is Cascade Lake. llvm-mca calls it `cascadelake`.

**There is no exact dynamic count on this box from outside.** The tier uses
llvm-mca for static block costs, and the executable counts itself ("The
counter", below). LLVM stays out of the compiler:
llvm-mca only reads our disassembly.

## What x86/cost.shale measures

| part | for | what | deterministic because |
|---|---|---|---|
| the bytes | each race at its small size (collector.shale's sizes: fib N = 100,000, bank 2,000,000, nibble and city 300 rounds), each driver | the executable's size, its static instruction count, and whether its bytes match the first driver's | the compiler is deterministic |
| the places | a bytecode range of one function of one race, given per driver (`places=`) | the fast path of each bytecode instruction in the range, read by llvm-mca: instructions, micro-ops, block throughput, one pass's latency (two ways) | the same bytes give the same model |

A place's **fast path** runs from its label to its first `jmp` or to the next
label (its own `_slow` or `_read_exit`, or the next place's). The fast paths
are joined in bytecode order, which assumes every conditional branch falls
through. That is the shape of a guarded fast copy, but a loop's own `if`s are
not modelled.

| column | meaning |
|---|---|
| `rthroughput` | llvm-mca's block reciprocal throughput: the cycles one pass needs when passes overlap freely, set by the busiest port |
| `latency` | one pass's cycles from the first dispatch to the last retire, with every load waiting on every store before it (`-noalias=false`). This is a ceiling: a frame slot stored and loaded back pays its trip, and so does every other frame load |
| `free` | the same with no load waiting on a store (`-noalias=true`). This is a floor |

The real CPU forwards a store to a load of the same address and lets other
loads pass, so its cost lies between `latency` and `free`. llvm-mca
simulates no caches.

### How to run it

From the repository's root:

```
shale x86/cost.shale                                # every race, this tree's js-x86: the bytes
shale x86/cost.shale races=nibble show=1 --args-stdin <<'ARGS'
drivers=master:/path/master-js-x86,lane:/path/lane-js-x86
places=master:code_1_19-29,lane:code_1_19-29
ARGS
shale x86/cost.shale twice=1 ...                    # runs the tier twice and fails unless the tables match
```

`show=1` writes each fast path, with llvm-mca's timeline, to a `.mca.txt` file
beside the executable and prints its path. A versioned loop renumbers a
function's bytecode, so each driver gets its own range: in the SAT race,
lane 3's `code_16_<n+1>` was master's `code_16_<n>` from about 65 on. To find
the hot places, use profile.shale's samples or the counter below. The tier
compiles each race twice per driver (the executable, then its labels).

**Deterministic:** the `twice=1` run below printed `twice: the second pass's
tables are the first's, byte for byte`.

## History

The tier's first tables (master c480c4b against specialization's lane 3), what they said about lane 3, and lane 4 as built (FrameValues and the frame's register use, whose rules are in x86/roc/FrameValues.roc's header) are this file as of commit 312a622 (`git show 312a622:x86/COST.md`).

## The counter: an exact dynamic count
The box can't count a run's instructions from outside it, so the executable
counts its own: `js-x86 "<program>" counted` (x86/roc/Counter.roc), a mode of
the compiler beside `labels`, writes a separate executable. The race's build is
never the counted one: on master 06a4131 and on this branch the five races
compile to the same bytes (the "same bytes" column, both drivers).

| piece | as built |
|---|---|
| the mode | `js-x86 "<program>" counted` puts a counter at the start of each block of the whole code, the runtime's included: the entry, each run of labels before code (a run is one counter; data's labels are passed by), and the instruction after each conditional jump, its fall through. `js-x86 "<program>" countmap` prints each counter's offset in the uncounted code, and each piece of data's |
| a counter | `inc qword ptr [0x20000000 + 8*k]`, one instruction, `k` the block's index in the map. The counts are a fixed mapping, as the profiler's are at 0x10000000 |
| flags | `inc` writes the flags, so each block's start is walked forward, jumps followed, to the first instruction that reads or sets them. Set first: the counter is the `inc` alone. A label nothing names is a place, not a way in, and where its flags are live it is passed by. A way in where they are live keeps them: `pushfq`, `inc`, `popfq`. The design refused these. A small loop has 17 of 1,131 blocks, and the races 21 to 220 of 1,377 to 8,649 (below). Each is a fall through on a chain of jumps after one compare (`ucomisd`, `jp`, `jne`; `cmp`, `jb`, `ja`), or a label such a chain's first jump lands on. Refusing them would refuse every program; keeping the flags counts them exactly. The `pushfq` writes the 8 bytes below `rsp`, where no code here keeps anything (the profiler's signal lands there too) |
| exactness | cost.shale stops unless every `j..` and `call` to a known target is a block's start, every instruction after a `j..` or a `ret` starts one, and every start begins an instruction. objdump reads a copy of the executable whose data is `nop`s, since it otherwise runs out of step at the code after data |
| the output | the start maps `x86.counts` (8 bytes per counter) shared, so the file holds the counts at any end: an exit, a stop, a throw nothing catches. Nothing else of the runtime changes |
| what cost.shale adds | `counted=1`: each block's count times its static instructions is the exact dynamic count per place, per function, in the program's code (`code_*`), in the runtime, and in all. An instruction's function is the last function label before it: `code_<n>`, the entry of a direct call, or `code_<n>_value`, the entry of a call through a value, which comes first (a function called only through values has no `code_<n>`). Its place is the last place label before it: a bytecode instruction's `code_<n>_<i>`, a runtime routine, or one of the function's entries and its `code_<n>_start`, so a function's prologue is a place of its own. One llvm-mca run reads every block that ran as a code region. Each block's count times that region's block reciprocal throughput, summed, is `predicted_cycles`. That model lets instructions overlap inside a block but not across blocks, and has no caches |
| the proof | `proof=1`, one of the default gates: a loop of 10, 20 and 30 trips (`s = s + i`). Its head runs trips + 1 times, its body trips times, and the program's code runs one trip's static instructions more per trip (15 today: 190, 340 and 490). Two planted faults turned it red: no counter after a conditional jump (the exactness check stopped it) and the counters' addresses halved (the head ran 0 times). It also holds two functions called only through a value, by `apply`, to their own counts: each starts at `code_<n>_value` alone, runs instructions of its own, and runs twice as many at 20 calls as at 10 |
| deterministic | `twice=1` runs everything twice and compares each `x86.counts` byte for byte (below) |
| what it can't give | cache misses. A cache simulator would need each load's address: the counted mode could log the hot loads' addresses for an offline simulation, a later step if the misses turn out to be the question |
| cost | the counted executable runs 3 to 10 times as long: fib's 3.9 billion blocks are 3.9 billion memory increments. The whole of `counted=1 twice=1` over the five races took about 7.5 minutes |

### The counts: the five races at their small sizes (master 06a4131)

```
shale x86/cost.shale counted=1 twice=1
```

The lane's driver writes master 06a4131's bytes for all five races (the
"same bytes" column, `drivers=master:...,lane:...`), so these are master's
counts. `blocks` is the number of counters, and `kept` how many of them keep
the flags.

| race | blocks | kept | instructions run | in the program's code | in the runtime | predicted cycles |
|---|---|---|---|---|---|---|
| fib 100,000 | 1,488 | 21 | 9,565,156,484 | 9,563,968,025 | 1,188,459 | 3,348,644,657 |
| bank 2,000,000 | 1,943 | 37 | 2,796,465,425 | 2,071,898,105 | 724,567,320 | 782,206,512 |
| nibble 300 | 1,377 | 31 | 2,099,668,243 | 2,099,666,405 | 1,838 | 945,880,196 |
| big daddy 300 | 4,032 | 57 | 6,917,983,458 | 689,041,464 | 6,228,941,994 | 2,008,241,218 |
| SAT small | 8,649 | 220 | 5,185,320,472 | 3,446,531,235 | 1,738,789,237 | 1,562,486,639 |

**Deterministic:** the `twice=1` run printed `twice: the second pass's tables
are the first's, byte for byte` and `twice: and each of the 5 x86.counts files
is the first's, byte for byte`. Neither a hash over heap addresses nor a
collection a timer schedules moved a count.

**What the counts say at a glance.** Big daddy ran 90% of its instructions in
the runtime: `runtime_collection_find_next` alone is 26%, and the text compare
and the collector's sweep come next. SAT small runs a third of its instructions
in the runtime, mostly the collections' search (`runtime_collection_find_*`,
26%). Its watch loop in propagate (function 16, `code_16`) runs 42%. Fib and
nibble are their own code. `<race>-1.places.txt`, beside each executable,
lists every place. The predicted cycles are a model. Each block's
`rthroughput` lets its own passes overlap and no two blocks overlap, and
there is no cache, so the model is for comparing two builds of one race, not
a clock.

## Counting another compiler's executable: `stepped=` (exact, slow)

js-x86's counter works only on js-x86's own executables. For another compiler's (a kernel's Roc twin), x86/stepcount.c runs the program under ptrace one instruction at a time (`PTRACE_SINGLESTEP`) and counts each address it stops at. Each stop is an instruction about to run, and each runs, so the count is exact apart from the kernel's own work. Address randomization is off in the child, so two runs count the same addresses.

```
shale x86/cost.shale stepped=<exe> argv=<size>,<size> name=<kernel>-small
```

`stepped=` builds stepcount (gcc), runs the program under it inside the heavy lock, and symbolizes each address with llvm-addr2line. It prints the instructions by the function they were compiled into (for Roc, a numbered `roc__proc_*`: Roc's code has no line tables, only the C's does), by innermost inlined function and by source line. It writes `<name>.stepped.json` beside the counts, and stops unless the addresses' counts add up to the steps.

**It is slow: about 88,000 instructions a second on this VM** (measured on the retired SAT race's Roc solver, 6,579,704 instructions in 74.7 s, against 1 ms alone). Each step is a debug trap, two system calls and a register read. Keep a run to a few tens of millions of instructions: count a kernel at two small sizes and take the difference, so the setup cancels and the result is exact per unit of work.
