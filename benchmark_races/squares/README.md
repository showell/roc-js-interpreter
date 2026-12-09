# The squares challenge

The code here was written by AI coding agents (Claude), with human supervision.

A map is a grid of trees (`#`) and open ground (`.`). How many squares does it hold?

**The rule, as read here:** a square is axis-aligned, its four corners all trees, its side any length of at least 1. Only the corners matter; the cells between them can be anything. Tilted squares don't count: in the example that holds 5 (a 3 by 3 lattice of trees two apart), the four midpoints of the outer square's sides form a diamond whose corners are all trees, and it isn't counted. All ten of the puzzle's example maps give their stated counts under this reading (1, 1, 1, 1, 2, 2, 2, 2, 5 and 30), and they are the examples programs' expects, in Roc and in KavaScript.

**The algorithm,** the plainest one, the same in both solutions: for each row r and each pair of trees in it at columns c1 < c2, let d = c2 - c1; when row r + d exists and has trees at c1 and c2, count one. Each square is counted exactly once, from its top side. There is no real puzzle input yet, so the challenge runs on generated maps.

## The files

The two languages' files pair up one for one, snake_case throughout. The race's two KavaScript pieces, the solution and the race, live in `benchmark_kava_programs/` (since 2026-12-07) with the other races' Kava contestants; the examples program and the `.program` files that put each program together stay here:

| | Roc | KavaScript |
|---|---|---|
| the solution: `count_squares`, a map's cells and its width in, its count out, with two small expects | `SquaresSolution.roc`, a module (`tree_at`, its read of a cell, crashes off the map) | `squares_solution.kava`, with its cost claim and its `size` generator |
| the examples: `cells_of`, `width_of`, `squares_in`, their expects and the ten examples' | `squares_examples.roc`, an app importing SquaresSolution: each argument a map, one count a line | `examples.kava`, put together after squares_solution.kava by `examples.program`: each argument a map, one count a line |
| the race: `seeded_cells`, `race_line` and their expects | `SquaresRace.roc`, a module importing SquaresSolution, which two apps share: `squares_race.roc`, whose `race_number` reads `MAPS SIZE DENSITY SEED` from its arguments, and `squares_race_wasm.roc`, on the Roc wasm races' platform (`benchmark_roc_programs/wasm_platform/`), whose host reads them from the module's WASI arguments | `squares_race.kava`, put together after squares_solution.kava by `race.program`, which reads `MAPS SIZE DENSITY SEED` from `process.argv` |

In both, the map is one flat list of booleans, row by row, with its width, since KavaScript refuses an item read of an array of arrays (kava/LANGUAGE.md, section 2.6). A `.program` file lists the files a KavaScript program is put together from, in order (the prelude's `program_pieces`). Both examples programs read their maps from their arguments (examples.kava's `MAPS` is `process.argv.slice(2)`), so check_squares_same_answers.shale and benchmark_races/measure_squares_scaling.shale hand every program the same maps the same way.

With the pinned Roc (`roc-version`, the prelude's `pinned_roc`), from benchmark_roc_programs/:

    roc test SquaresSolution.roc    # the solution's expects
    roc test squares_examples.roc   # the ten examples, and the solution's
    roc test SquaresRace.roc        # the race's, and the solution's
    roc test squares_race.roc       # the same, through the executable's app

and for the KavaScript, from the repository's root:

    shale kava/kava.shale file=benchmark_kava_programs/squares_solution.kava mode=test out=build:squares/squares.test.js
    shale kava/kava.shale program=benchmark_races/squares/examples.program mode=test out=build:squares/examples.test.js
    shale kava/kava.shale program=benchmark_races/squares/race.program mode=test out=build:squares/race.test.js
    shale kava/cost.shale file=benchmark_kava_programs/squares_solution.kava    # its cost claim, measured

Test mode writes the checked build with each expect kept in place; node runs it, and it exits 1 when an expect failed, naming the file and line the expect is on. The race's build reads its four numbers as the race does, so node runs it with them: `node race.test.js 0 200 40 20261203` counts no map, and with none it stops at the missing argument's read, as squares_race.roc does.

## The cost claim

    function count_squares(cells: boolean[], width: i64): i64 cost quadratic(cells.length + width)

The static check accepts it, and so does `kava/cost.shale`, on a generator of 7 rows of n / 8 columns, every cell a tree (the densest map), at n = 1024 to 8192: counts 57,792, 230,272, 919,296 and 3,673,600, ratios 3.98, 3.99 and 4.00 a doubling, where quadratic allows 4.17.

**What it says, and what it can't.** The work is about rows × width², which is exactly cells.length × width: each tree walks the rest of its row. A kava claim has one size, a sum, and a class that is a degree in it (kava/LANGUAGE.md, section 2.11), so the natural claim, a product of two sizes, can't be written: "a product of sizes is refused under any class", and `cubic` is refused until enforced. Passing the height as a size of its own doesn't help: the loops over rows, c1 and c2 nest three deep, degree 3, past quadratic. So the KavaScript walks the cells in one loop and each tree's row in a second, and the claim names both sizes in one sum, and cells.length × width ≤ (cells.length + width)² makes it a true upper bound. It is tight for a map of few rows (width near n, the generator's case), and loose for a square map, where n is about width² and the claim allows width⁴ for work of width³. It isn't loosened to pass: `linear` would be refused, and kava refuses a claim looser than the cheapest class it proves.

The code has one reshape for the check. A first draft held the map's height, `divTrunc(cells.length, width)`, in a local and tested `below < height`; the check refused it ("the loop walks `cells.length`, tied to `height`, which its body hands on"). The bottom corners are now tested against `cells.length` itself, the same test for a rectangular map.

## The same answers

    shale benchmark_races/squares/check_squares_same_answers.shale

It builds `squares_examples.roc`'s release executable (the prelude's `built_roc`) and strips `examples.program`, then runs each once over 24 seeded maps: two (a Park-Miller generator, as the races') at each of 8 by 8, 31 by 17, 60 by 90 and 200 by 200, at 30%, 40% and 50% trees. The ten examples aren't among them: each program's expects hold those to the puzzle's counts. Each map is an argument, to Roc's executable and to node running the stripped program alike. It prints a line a group with Roc's counts, and fails at the first map whose counts differ; a wrong count planted in the KavaScript fails it. Its last line, on 2026-12-04:

    PASS: 24 maps, squares_examples.roc and examples.program gave the same count on each

## No cliffs

    shale benchmark_races/measure_squares_scaling.shale

It asks whether either compiled examples program grows faster than its algorithm: `roc`, squares_examples.roc's release executable, and `kava-x86`, examples.program's KavaScript compiled by js-x86's kava mode, built as benchmark_races/run_squares_race.shale builds its kava-x86 contestant. A step is one scan of a cell to a tree's right in its row, the inner loops' work, counted from the maps. Both contestants get each set's maps as arguments, and the script counts each one's instructions with valgrind's cachegrind, with a run on the one map "." taken out. node runs the stripped examples.program once a set with the same arguments, untimed and uncounted, as the oracle both contestants' counts are held to; it is no contestant (it left the benchmarks on 2026-12-06, RACES.md).

The allocation counts differ by contestant. Roc's allocations and reallocations come from roc-alloc-trace, which sets breakpoints on roc_alloc and roc_realloc. kava-x86's allocations and collections come from its runtime's own `heapstat` mode, in a separate run (x86/COLLECTOR.md). kava-x86 has no reallocations to count: its runtime grows an array with a fresh allocation, which `heapstat` counts as one, and its executable has no symbols for roc-alloc-trace to break on.

The verdict: for each contestant, a step's instructions at each set must be at most 110% of the next smaller set's. The counts are exact, so the 10% is room for the maps' shapes, not noise. The last line is PASS, or FAIL naming each rise, with a nonzero exit. On 2026-12-06, at 40% trees, Roc's release build and js-x86's dev build:

| a map | steps | roc instructions (a step) | kava-x86 instructions (a step) | roc allocs, reallocs | kava-x86 allocs, collections |
|---|---|---|---|---|---|
| 10 by 10 (1000 maps) | 180 | 21,782 (121.0) | 33,878 (188.2) | 3, 1 | 6.25, 0 |
| 100 by 100 (10 maps) | 197,930 | 5,935,554 (30.0) | 10,156,944 (51.3) | 8.7, 9 | 13.9, 0 |
| 200 by 200 (3 maps) | 1,599,551 | 41,490,878 (25.9) | 72,347,324 (45.2) | 10, 12 | 15.67, 0 |

From 10 by 10 to 200 by 200 the steps grow 8883x, Roc's instructions 1905x and kava-x86's 2136x. The cost a step falls as the map grows, for both, because the parse and the per-map work spread over more steps; a cliff would make it rise. Roc's allocations are a map's few lists, each grown by doubling (a reallocation a doubling), so they grow with the log of the cells, never a copy. kava-x86's grow the same way, a fresh block a doubling, and no map is big enough to start a collection. (The earlier Roc list of rows cost 103 allocations a 100 by 100 map, one a row, and 207 before its rows started at their size.) A planted limit of 87% failed kava-x86 alone, whose step went from 51.32 to 45.23 instructions (88.1%) where Roc's went from 29.99 to 25.94 (86.5%).

## The race

    shale benchmark_races/run_squares_race.shale                # 400 maps
    shale benchmark_races/run_squares_race.shale size=small     # 20 maps, for tuning
    shale benchmark_races/run_squares_race.shale runs=3         # a warm-up round, three rounds, the medians
    shale benchmark_races/run_squares_race.shale contestants=roc,js-x86 maps=3000 runs=3   # the ELF race alone

`contestants=` names those that race, a comma list of `roc-wasm`, `kava-wasm`, `roc`, `kava-x86` and `js-x86` (all five unless given), and only theirs are built. Wasm against wasm under one node, then ELF against ELF: Roc's executable and js-x86's two, of the KavaScript and of its stripped JavaScript. Each contestant counts the squares in 400 seeded maps, 200 by 200 at 40% trees, made in the program, and prints their total, which must be the same; the race is each one's wall time, start to exit, pinned to core 1 at nice 0 (benchmark_races/pinned_runs_and_box_health.shale's `pinned_run`), under the box's heavy lock, as the other races run (RACES.md, benchmark_races/LADDER.md). Every contestant reads the same four arguments, `400 200 40 20261203` (MAPS SIZE DENSITY SEED), after its program, so nothing of the race is known when any compiler compiles it. The contestants:

- **roc-wasm**: `squares_race_wasm.roc` built by Roc's release build for wasm32 (`--opt=speed --target=wasm32`), run as `node --no-liftoff wasm/host.mjs squares-race-wasm 400 200 40 20261203`;
- **kava-wasm**: `race.program`'s text compiled by js-to-wasm, run as `node --no-liftoff wasm/host.mjs squares-race.wasm 400 200 40 20261203`;
- **roc**: `squares_race.roc`'s executable run as `squares-race 400 200 40 20261203`, Roc's release build (`--opt=speed`);
- **kava-x86**: `race.program`'s KavaScript compiled by js-x86's kava mode (`js-x86 kava file=squares_race.kava`, as x86/INTEGERS.md measures typed squares), which reads its types, to an executable, run as `squares-race-kava-x86 400 200 40 20261203`; the row each typed-array slice moves;
- **js-x86**: `race.program`'s plain JavaScript (kava/kava.shale's strip mode, which takes out every type) compiled by js-x86 to an executable, run as `squares-race-js-x86 400 200 40 20261203`.

The headline is roc-wasm against kava-wasm: the same node, the same host, the same flags, so the back end that turns each module into machine code is the same, V8's (Liftoff, then TurboFan), and the race measures the wasm each compiler writes. The second pair is roc against js-x86: both compilers write a static x86-64 executable ahead of time, with no V8 between, so the race measures the machine code each writes. js-x86 reads no type: its input is plain JavaScript. node hosts both wasm contestants and is no contestant itself (it left the benchmarks on 2026-12-06, RACES.md). kava-x86 is the same compiler on the typed program, so kava-x86 against js-x86 is what reading the types buys (or costs) today.

**The setup, contestant by contestant:**

| contestant | front end | what it writes | who writes the machine code |
|---|---|---|---|
| roc-wasm | Roc 0.1.0_RC1 | LLVM IR, optimized at O3 and compiled by LLVM for wasm32, linked by wasm-ld with `benchmark_roc_programs/wasm_platform/host.c` and Roc's wasm compiler-rt, then cleaned by Binaryen (dead code, instruction peepholes, no inlining: RC1's `wasm_speed_passes`) | V8, at run time |
| kava-wasm | js-to-wasm (`wasm/roc/JsToWasm.roc`, its dev build) | the wasm module directly, its runtime (the allocator, printing, `process.argv` from WASI's `args_get`, `Number` of a string) generated in the module | V8, at run time |
| roc | Roc 0.1.0_RC1 | LLVM IR, optimized at O3, linked with Roc's default platform | LLVM, ahead of time |
| kava-x86 | js-x86's kava mode (`x86/roc/JsToX86.roc`, its dev build), on race.program's KavaScript, every kava check kept (as kava-wasm's) | as js-x86's, below, with kava's facts read: `i64`s are integers in int64, each `+ - *` followed by the ±2^53 range test | js-x86, ahead of time |
| js-x86 | js-x86 (`x86/roc/JsToX86.roc`, its dev build; its executables are its release build's, byte for byte), on kava's strip-mode JavaScript | a static ELF directly (one segment, no sections or symbols), its runtime (the start, a paged allocator with a mark-sweep collector, buffered output, `process.argv` from the arguments the kernel hands the start, `Number` of a string) generated in it; every value a NaN-boxed double unless proved an integer | js-x86, ahead of time |

**Roc's wasm platform moved** on 2026-12-07 from `x86/squares/wasm_platform/` to `x86/roc_wasm_race_platform/` (since 2026-12-08 `benchmark_roc_programs/wasm_platform/`), which every race's roc-wasm contestant shares; it now takes the race's numbers as a list (`squares_race_wasm.roc` checks there are four).

**Roc's wasm host** is `benchmark_roc_programs/wasm_platform/host.c`, the host every race's roc-wasm contestant shares, about 190 lines of C, compiled by clang (`--target=wasm32-unknown-unknown -O2 -mbulk-memory`) each run, in milliseconds, to the object the platform links (as js/build.shale compiles js/wasm's host; the object is not committed). Its key in the shared build cache (the prelude's `built_roc`) holds that object's bytes, so a change to host.c is a new build and anything else reuses the last. The module is a WASI command, as js-to-wasm's modules are: `_start` reads the race's numbers from its WASI arguments into a list the Roc made (`squares_race_wasm.roc` checks there are four), calls the Roc once with it and writes the line with `fd_write`. So both wasm contestants are run by wasm/host.mjs one way: node's WASI, `wasi.start`, and node's `--no-turbo-fast-api-calls`, which host.mjs sets for every module because node 22's fast `fd_write` can read memory gone stale once it has grown past about 32 MiB, and both modules' memory grows. Its allocator is a free list per power of two, a copy of js/wasm/platform/host.c's. Both run under node's `--no-liftoff` (benchmark_races/wasm_contestants.shale's `wasm_argv`), so V8 optimizes every function before it runs: LLVM inlines Roc's hot loop into a function called once, and V8 tiers a wasm function up only at its next call, so under default tiering Roc's hot loop stays in V8's baseline compiler while Kava's is optimized.

**The two programs side by side.** The race compares the compilers, so the two programs are written to do the same work, line for line where the languages allow. Each difference found, and what became of it:

| | difference | now |
|---|---|---|
| 1 | Roc kept rows, a `List(List(Bool))`, read with two `List.get`s a cell; the KavaScript one flat `boolean[]` | **fixed**: Roc's map is one flat `List(Bool)` too, indexed `row * width + column`, and `count_squares` is the KavaScript's line for line: the loop over cells, `row = i // width`, `left = i % width`, the loop over `right` from `left + 1` to `width` with `side = right - left`, the right corner's test, then `bottom_right < len and bottom_left and bottom_right` in the same short-circuit order |
| 2 | a read outside the array: wasm traps, Roc's `get` gave `False` | **fixed**: Roc's `tree_at` crashes on a place off the map, as wasm's read traps |
| 3 | the loops' bounds: the KavaScript read `cells.length` and computed `size * size` at every trip's test, Roc's ranges once | **fixed**: the KavaScript holds each in a `const` before its loop, as Roc's range does |
| 4 | the generator | **the same**: the same Park-Miller draw, `draw * 48271 % 2147483647`, then `draw % 100 < density`, one draw a cell in row order, a map from seed + k for k from 0 |
| 5 | the output | **the same**: one line, `400 maps of 200 by 200 at 40% trees: <total> squares`, the total summed in the same order |
| 6 | the integer types: Roc's are `U64`, the KavaScript's `i64` | **forced**: a Roc list is indexed by `U64` alone, and KavaScript has no unsigned type; no value of the race leaves 0 to 2^47, so neither type's overflow trap can fire. **The seed's sign** (found 2026-12-09): Roc's `U64` seed can't be negative, so its two remainders of the draw, `% 2147483647` and `% 100`, are unsigned; the KavaScript's `i64` seed could be, so js-x86 took both as signed (the magic multiply's sign fix, 3 instructions a remainder, so 6 a cell). The KavaScript now states what the `U64` states: its reading tests each number at least 0 (row 20), and `seeded_cells` and `race_line` say `requires 0 <= seed`, which kava proves. **A gap, js-x86's to close**: it still lowers both remainders as signed (its remarks: `narrow-divide missed:dividend-signed`), since it reads no `requires`, and the reading's test doesn't narrow the numbers it passes to `race_line`; count_squares' `i % width` is signed by its divisor the same way (`missed:divisor-signed`) |
| 7 | the sizes: squares_race.roc read its four numbers from its arguments; squares_race.kava held them as `RACE_` consts, which benchmark_races/run_squares_race.shale set | **the same**: squares_race.kava reads them from `process.argv`, which js-x86 and js-to-wasm now compile (x86/README.md; wasm/roc/Arguments.roc), so nothing of the race is known when any compiler compiles it (Roc runs at compile time any call whose arguments are all known then: a probe with the four numbers written in `main!` was still in `roc build --opt=speed` after 7 minutes). squares_race.roc hands them to `race_line` in a record, Roc's style for four values that travel together; KavaScript has no record parameter here, so it hands four |
| 8 | the generated map's list: Roc started it at its size (`List.with_capacity`), the KavaScript's `[]` grows by doubling | **same**: Roc's starts empty and grows too; KavaScript has no way to reserve, and a later wasm lane presizes arrays whose trip count is known |
| 9 | a cell's size: Roc's `Bool` is a byte; wasm's and kava-x86's `boolean[]` item was 8 bytes | **the same**: js-to-wasm stores a `boolean[]`'s items one byte each (wasm/roc/Arrays.roc's `byte_item_routine` and `byte_store_routine`, an `I32Store8` an item), and so does kava-x86 (x86/roc/RawArrays.roc, laid out by x86/roc/LaidOut.roc, which keeps squares_race.kava's maps as bytes: a map is 40 KB, not 320 KB); js-x86, which compiles the stripped JavaScript, still stores 8-byte NaN-boxed items (row 18) |
| 10 | the process: wasm starts node and has V8 compile its module (Liftoff, then TurboFan); Roc's executable starts bare | **forced**: how each runs |
| 11 | memory: wasm had no free, so its peak held every map; Roc frees each map | **the same in effect**: wasm has no collector, but js-to-wasm hands each pass's heap back at the end of a loop's pass it proves may (wasm/roc/PassReset.roc, placed by wasm/roc/Lower.roc), and `race_line`'s loop over maps is such a loop, so each map is made over the last one's blocks; its peak is node's own, the same at 1, 10 and 400 maps |
| 12 | the two Roc contestants: squares_race.roc and squares_race_wasm.roc | **the same**: both call `SquaresRace.race_line`, so every line of the race is shared; they differ only in their entry, where the numbers come from (the command line, or WASI arguments read by host.c) and how the line is written (`echo!`, or the line's bytes handed to host.c, which writes them) |
| 13 | the wasm hosts: kava-wasm's runtime is js-to-wasm's own, in the module; roc-wasm's is host.c, linked in | **forced**: each compiler ships its runtime its own way. Both are WASI commands run by wasm/host.mjs, both read nothing but WASI, both free what they are done with and reuse it, and each prints its one line with one `fd_write` |
| 14 | the allocators: js-to-wasm's size-classed free lists; host.c's free list per power of two, each block's class in a 16-byte header | **forced**: an allocator is the runtime's. Each frees a map once it is counted |
| 15 | the sizes: roc-wasm read its four numbers from WASI arguments at run time; kava-wasm held them as `RACE_` consts | **the same**: both read them from WASI arguments at run time, kava-wasm through `process.argv` (wasm/roc/Arguments.roc, `args_sizes_get` and `args_get`) |
| 16 | the sizes: roc read its four numbers from its arguments; js-x86's executable held them as the stripped program's `RACE_` consts | **the same**: both read them from their arguments at run time, js-x86's through `process.argv`, made from the arguments the kernel hands its start |
| 17 | the input: roc and kava-wasm compile the typed program; js-x86 compiles its strip-mode JavaScript, every type taken out | **chosen**: js-x86 races node, so it proves what it uses from the JavaScript alone (x86/README.md, "An integer kind") |
| 18 | a value: Roc's `U64` and a one-byte `Bool`; js-x86's NaN-boxed doubles, a `boolean[]` item 8 bytes (`true` is 0xFFF9000000000003), the array's header kind `Values` | **a gap, js-x86's to close**: a number is an integer in a register only where js-x86 proves it, and an array that only ever holds booleans isn't specialized yet |
| 19 | memory: Roc frees each map once it is counted; js-x86's collector reclaims the maps once the heap has grown past twice what was live, and at least 8 MiB | **a gap, js-x86's to close**: its runtime's choice, which shows in peak memory and collection time |
| 20 | reading a number: Roc's `U64.from_str` of each argument; the KavaScript's `toI32(Number(process.argv[k])) \| 0` | **the same**: both read a whole number from its text. `toI32` traps on a fraction, NaN or a number past an i32 where kava checks (the checked build, kava-wasm), as Roc's read crashes on what isn't a number, and a missing argument's read traps as Roc's crashes; `\| 0` is plain JavaScript's ToInt32, from which js-x86 proves the four numbers integers with nothing but the JavaScript, as Roc's type says they are. The JavaScript node and js-x86 run has no `toI32` (strip mode writes it as its argument), so a wrong argument there reads 0, and the race's check that each line names the maps asked for fails it. A negative number is no `U64`, so Roc's read crashes on it; typed KavaScript can't throw or exit, so the KavaScript tests each number at least 0 and prints Roc's usage line instead, counting nothing, and the race's check fails that too: **forced**, by the language, and only on an argument the race never gives |

kava-x86, against each other contestant (it is the same text as kava-wasm's and roc's, so rows 1 to 9 hold for it as for them):

| | difference | now |
|---|---|---|
| 21 | against js-x86: the same compiler, build, runtime and arguments; kava-x86 reads the typed program, js-x86 the stripped one | **chosen**: the pair measures the types. kava-x86 keeps kava's checks, as kava-wasm does: `toI32`'s trap on each argument, the ±2^53 range test after each `i64` `+ - *` (Roc's `U64` traps with one `jo`), and kava's in-range test before each item read, beside the lowering's own |
| 22 | against kava-wasm: the same text and file name (`squares_race.kava`, its traps' messages); an ELF ahead of time against a module V8 compiles | **forced**: the backends. Its `boolean[]` items are 8-byte NaN-boxed values (kava-wasm's are bytes), and its collector reclaims maps where kava-wasm's pass reset reuses them, rows 18 and 19's gaps, js-x86's to close (the typed-array plan's slice B1) |
| 23 | against roc: as js-x86's, rows 18 and 19 | **a gap, js-x86's to close** |
| 24 | against node: node ran the stripped JavaScript, with no check | **gone**: node left the benchmarks on 2026-12-06 (RACES.md) |

The examples' path differs too (each map is an argument there, the race's maps are made in the program), but the race never takes it: the race is squares_race.roc and race.program, which hold none of the examples' code, so js-to-wasm, which refuses `charAt` and `charCodeAt`, never meets it.

**The fixed costs**, what a run pays whatever its maps: node's start, V8's compile of the module, the host's setup, Roc's process start. One round each at 1 and at 10 maps (`maps=1`, `maps=10`), 2026-12-04 at 18:11, unguarded, load about 1.5, so a size, not a timing:

| contestant | 1 map | 10 maps | a map (the slope) | fixed (1 map less a map) | fixed at 400 maps |
|---|---|---|---|---|---|
| roc-wasm | 0.11 s | 0.43 s | 36 ms | 75 ms | 0.5% |
| kava-wasm | 0.13 s | 0.31 s | 20 ms | 110 ms | 1.4% |
| roc | 0.02 s | 0.17 s | 17 ms | 3 ms | under 0.1% |

The two wasm contestants pay the same node start through the same host. Their fixed costs differ by about 35 ms, under 0.5% of either's 400-map run; the difference is V8's compile of a 7 KB module against a 21 KB one and each runtime's setup, not yet measured apart. kava-wasm's fixed cost at 400 maps is over the 1% the fair-fights rule allows, by its own module's compile and setup; the timed race on a quiet box should size it again before the headline is read.

**The verdict before roc-wasm,** two contestants, 2026-12-03, 16:30 to 16:32, with the programs alike and Roc's generated map grown from `[]` as the KavaScript's is, load 0.77 to 0.99, a warm-up round discarded, the median of three, node v22.23.2, Roc 0.1.0_RC1, js-to-wasm's dev build:

| contestant | wall | CPU | peak |
|---|---|---|---|
| wasm (js-to-wasm, V8) | 10.88 s | 10.77 s | 374.5 MiB |
| roc | 5.96 s | 5.96 s | 0.3 MiB |

On wall time, Roc is 1.83x faster than wasm. Every run printed `400 maps of 200 by 200 at 40% trees: 27103218 squares`. Before the programs were made alike, at master 4adc73e, it was wasm 11.37 s and Roc 3.93 s, Roc 2.89x faster; the flat layout (a division and a remainder a tree, every read checked) and the grown list took Roc's time up 52%.

**kava-x86's first row**, 2026-12-06 at 00:36, at its small size (`size=small runs=3`: 20 maps), master 558574e's js-x86 dev build, a warm-up round discarded, the median of three, every run within the health bounds (some retried), load 1.39 to 1.62:

| contestant | wall | CPU | peak | wall / roc |
|---|---|---|---|---|
| roc-wasm | 0.55 s | 0.53 s | 51.4 MiB | 2.14x slower |
| kava-wasm | 0.34 s | 0.34 s | 50.4 MiB | 31% slower |
| roc | 0.26 s | 0.25 s | 0.3 MiB | (itself) |
| kava-x86 | 0.72 s | 0.68 s | 8.6 MiB | 2.81x slower |
| js-x86 | 0.65 s | 0.63 s | 8.6 MiB | 2.54x slower |

Every run printed `20 maps of 200 by 200 at 40% trees: 1357485 squares`. At 20 maps each run's fixed cost is a larger share than at 400 (the fixed costs above), so this row is for reading slices against one another, not for the headline. By callgrind on 5 maps (7,915,443 steps, as x86/INTEGERS.md counts them), kava-x86 runs 787,937,603 instructions, 99.5 a step, and js-x86 714,057,467, 90.2 a step: today the types cost about 9 a step, since each typed read makes its integer index a double, tests it whole twice and reloads the array twice, and each `i64` `+ *` pays the range test, while the untyped loop pays a call per truthiness test instead.

It has no rung sizes or compile-time budget in benchmark_races/run_benchmark_ladder.shale yet, and no row in RACES.md.
