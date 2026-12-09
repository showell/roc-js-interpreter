# The fib race

The code here was written by AI coding agents (Claude), with human supervision.

`fib_race.js` computes F(N), the Nth Fibonacci number, and prints it: a fixed amount of work, the same for each contestant. N is a constant near the top of the file, 740,000 as written, chosen so that the compiled program takes about a minute on our box. Its numbers are arrays of base-10^7 limbs, added in place. A step costs time in proportion to the number's length, so the work grows as N squared. On the way it holds its own arithmetic to F(100), computed once offline with node's BigInt and written into the program as a string. It prints F(100) (and whether it matched), F(1000)'s last 12 digits, F(N)'s digit count and its first and last 20 digits, and last the whole of F(N) in decimal. `verify.js N` prints the same lines from BigInt's F(N).

The race is between the program compiled by js-x86 and `fibonacci_bignum.roc`, a line-for-line port to Roc with U64 limbs, built by Roc's release build (LLVM, `--opt=speed`, from the shared cache) and given N on its command line, so that nothing of the race is known when Roc compiles it. From the repository's root:

    shale benchmark_races/run_fib_race.shale                     # F(740000), about a minute compiled
    shale benchmark_races/run_fib_race.shale size=small          # F(100000), about a second compiled, for tuning
    shale benchmark_races/run_fib_race.shale n=200000            # any N of at least 1000
    shale benchmark_races/run_fib_race.shale size=small runs=5   # five runs of each in turn, and the medians

The compiled contestant is `benchmark_kava_programs/fibonacci_bignum.kava` (named `fib_race.kava`, beside fib_race.js, until 2026-12-07) since 2026-12-06 (below), and N is each contestant's argument; before, `n=` (or `size=small`) wrote a copy of `fib_race.js` with its `const N` line changed and js-x86 compiled the copy. The script builds js-x86 on the dev backend, writes the executable, builds the Roc port's release executable, then runs the compiled program and the Roc port in turn, niced and never at the same time, each timed from outside by its wall clock, start to exit: the time includes starting, building and printing the whole number, and exiting. Each contestant's whole output is checked: for F(740000), its sha256 must be the one stored in `benchmark_races/run_fib_race.shale` (BigInt's output, made once with verify.js, so the full race needs no 6-second BigInt run); for any other N, it must be verify.js's output exactly. Each contestant gets one line, its wall time and whether its output matched; Roc's line adds the ratio of the compiled time to Roc's (under 1 is the compiled program ahead). node left the benchmarks on 2026-12-06 (RACES.md): it is no contestant, and node rows and ratios below that date are history. verify.js still runs under node, untimed, as the oracle. With `runs=k`, a last line gives the medians and their ratios. The default gates don't run it, since its numbers are timings. The script is `benchmark_races/run_fib_race.shale`, beside `x86/bench.shale`, because a Shale library can be named only from beside a script's own file or below it.

**The races' rules.** Each race uses the ordinary algorithm for its problem, the same in the JavaScript the compiler compiles and in its Roc port. A race may be shaped for js-x86 within those rules (state in a function's own variables rather than captured top-level ones, a select instead of an `if`), and the shaping is said in the program's comments. The latest verdicts are RACES.md's.

## Against Roc: what LLVM does per limb

The third contestant is `fibonacci_bignum.roc`, the race in Roc line for line, its limbs `U64`s, built by Roc's release build (LLVM, `--opt=speed`). This section is a snapshot from 2026-11-26, kept for its comparison of the two loops; the book's "The fib race" and RACES.md have today's numbers. Both executables' `addInto` first loops were read with `objdump` (Roc's is stripped; its loop is the one comparing with `0x989680`, 10^7) and every instruction of one limb's usual way counted: both items in range, the list unique. Roc's loop has two usual ways, as its carry decides (below), so it has two counts.

| one limb of the first loop | Roc (LLVM) | js-x86, master c990f68 | js-x86, this branch |
|---|---|---|---|
| instructions | 46 (carry 1), 51 (carry 0) | 76 | 71 |
| memory operands | 13, 14 | 22 | 24 |
| of them at `rbp` | 9 | 14 | 16 |
| moves between general and xmm registers (`movq`) | 0 | 16 | 12 |
| conversions (`cvttsd2si`) | 0 | 3 | 2 |
| constants made (`movabs`) | 0 | 4 | 4 |
| a pointer unboxed (`shl` and `shr`) | 0 | 6 | 6 |
| branches | 9, 11 | 4 | 4 |
| kept in registers across the loop | `i`, `a`'s length, `a`'s address (stored to the frame too), 10^7 (`r8`) | `i` | `i`, `carry` |
| carried round through memory | the carry (a byte at `[rbp-0xc0]`) | `carry` | nothing |

What each does per limb:

- **Roc:** `cmp`/`jae` and a `cmp` with `b`'s length in the frame/`je` (the two range tests); two loads and two `add`s, each followed by `jb` (U64's arithmetic is checked: an overflow crashes); `cmp r15, 10^7`, `setae`, a `cmovae` of 10^7 or 0 and `sub` with a third `jb`; then, before the store, a test of the list's capacity word and a load of its reference count (`[rax-8]`) compared with 1, every limb (`List.set`'s test that the list is unique, as far as the code shows); the store; and `inc`, `cmp`, `je` for the loop. The carry is kept as a byte stored to the frame and loaded back with `movzx` the next time round, and a `test`/`jne` on it chooses between two ways to the loop's end: a branch the limbs' values decide, as js-x86's `if` was before fix 15 (a guess, not measured: it mispredicts on the race's limbs as that one did, though both of its ways are short).
- **js-x86 (master):** the loop's test (`aLength` loaded from the frame, two `movq`s, `ucomisd`); for each of `a[i]` and `b[i]`: the array's value unboxed (`shl`, `shr`), its length loaded and compared, its items' address loaded, `i` made an integer (`movq`, `cvttsd2si`); two `addsd`s; the select of fix 15 (`movabs` of 10^7 and 1.0, `ucomisd`, `cmovae`); `carry * BASE` and `s -` through the frame's stack places; the write's unboxing and items' address again; `i + 1` as `movabs` of 1.0, two `movq`s and `addsd`. `carry` is stored to the frame and loaded the next time round.

**What is representation, not compiler.** Roc's limbs are integers in general registers, and js-x86's are doubles in NaN-boxed values that live in general registers too, so most of the difference is the representation: every `movq` (an `addsd` or `ucomisd` takes xmm registers), every `cvttsd2si` (an index must be an integer), the unboxing of an array's value, the counter's step as `addsd` of a 1.0 made each time, and the loop's test as `ucomisd`. That is about 25 of master's 76. Roc pays for its representation too: three overflow tests a limb, and a uniqueness test before each `set`, which JavaScript's mutable arrays never need. What is fair to compare as compiler work: what is kept in registers across the loop (LLVM keeps 10^7, the lengths, `i` and an address there; js-x86 kept only `i`), what is made again each time round (js-x86's 10^7 and 1.0), and copies and conversions made twice. js-x86 has 4 spare registers for the frame's places (Registers); LLVM's loop uses ten general registers.

### What is left, ranked by what it would save a limb

1. **An integer counter.** *Done* (x86/README.md, "An integer kind"): `i` and `aLength` are integers, the loop's test a `cmp`, the step `add r9, 1`.
2. **Constants kept for the loop**: 10^7 is made twice a limb and 1.0 twice (`movabs` and a `movq` each). LLVM keeps 10^7 in `r8`. With no spare register left, a constant read from the read-only segment (`movsd xmm1, [rip+...]`) would save one instruction each, about 4.
3. **A jump that only stops the program reads nothing**: the range tests jump to a stop, which Moves must assume reads every register, so the copies before it stay (`mov rax, r9`, `mov rbx, rax`, `movq xmm0, rbx` where one `movq` would do) and so does a dead store to a stack place. About 3 to 4.
4. **An array's unboxed items' address reused**: `a` is unboxed and its items' address loaded twice a limb, for the read and the write (fix 10's note: it needs a register no slow way spoils). About 4.
## The KavaScript contestant (2026-12-06)

`fibonacci_bignum.kava` (in `benchmark_kava_programs/`) is fib_race.js in typed KavaScript, and it is the race's compiled contestant, compiled by js-x86's kava mode (`js-x86 kava`). fib_race.js stays as a gate program, held to node by x86/programs.shale. The port keeps fib_race.js's algorithm, limbs, loops and output, and adds types. A limb, a length, a count and a place are `i64`s, as fibonacci_bignum.roc's are U64s, and a number is an `i64[]`, as Roc's is a `List(U64)`. The carry is an `i64` too, where Roc's is a U64, so each `+` traps on overflow as Roc's crashes on one.

What changed from fib_race.js: **N is its argument,** `fib_race N`, as fibonacci_bignum.roc's is, so no compiler knows it before the run. With none, the run is the full size, `const N`. `race` takes N as a parameter, since js-x86 keeps a top-level variable a function reads in a cell of unknown kind. kava refused nothing else.

Its output is fib_race.js's under node, byte for byte, and so are the compiled executable's and the Roc twin's, at F(1,000) and F(100,000): in strip mode at both sizes, and in checked, counted and test modes at F(1,000) (at F(100,000) checked mode's run under node, with a trap test at every operation, passed five minutes on a loaded box and was stopped).

## The wasm contestants (2026-12-07)

As benchmark_races/run_squares_race.shale races them, `contestants=` names those that race, a comma list of `compiled`, `roc`, `roc-wasm` and `kava-wasm` (`compiled` and `roc` unless given, the pair benchmark_races/run_benchmark_ladder.shale reads). `roc-wasm` is `fibonacci_bignum_wasm.roc`, built by Roc's release build for wasm32 (`--opt=speed --target=wasm32`) on the Roc wasm races' platform, `benchmark_roc_programs/wasm_platform/`; `kava-wasm` is `fibonacci_bignum.kava` compiled by js-to-wasm. Both are WASI commands run by `node --no-liftoff wasm/host.mjs <module> N` (benchmark_races/wasm_contestants.shale builds both), and each one's output is held to verify.js's as the others' are. Both run under node's `--no-liftoff` (benchmark_races/wasm_contestants.shale's `wasm_argv`), so V8 optimizes every function before it runs: LLVM inlines Roc's hot loop into a function called once, and V8 tiers a wasm function up only at its next call, so under default tiering Roc's hot loop stays in V8's baseline compiler while Kava's is optimized. The race itself is `FibonacciBignum.roc`, a module both Roc apps import: `fibonacci_bignum.roc` reads N from its command line and echoes the lines, `fibonacci_bignum_wasm.roc` gets N from the host and answers the same lines as bytes. The native executable's machine code is the same since the split, instruction for instruction (only offsets into its read-only data moved).

    shale benchmark_races/run_fib_race.shale size=small contestants=compiled,roc,roc-wasm,kava-wasm runs=3

## History

Fixes 1 to 19, each with its rule, its test and what it measured, and the race's older self-paced form, are this file as of commit 312a622 (`git show 312a622:benchmark_races/fib/README.md`). Each fix's rule lives in the header of the module it names.
