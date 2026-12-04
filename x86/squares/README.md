# The squares challenge

The code here was written by AI coding agents (Claude), with human supervision.

A map is a grid of trees (`#`) and open ground (`.`). How many squares does it hold?

**The rule, as read here:** a square is axis-aligned, its four corners all trees, its side any length of at least 1. Only the corners matter; the cells between them can be anything. Tilted squares don't count: in the example that holds 5 (a 3 by 3 lattice of trees two apart), the four midpoints of the outer square's sides form a diamond whose corners are all trees, and it isn't counted. All ten of the puzzle's example maps give their stated counts under this reading (1, 1, 1, 1, 2, 2, 2, 2, 5 and 30), and they are the examples programs' expects, in Roc and in KavaScript.

**The algorithm,** the plainest one, the same in both solutions: for each row r and each pair of trees in it at columns c1 < c2, let d = c2 - c1; when row r + d exists and has trees at c1 and c2, count one. Each square is counted exactly once, from its top side. There is no real puzzle input yet, so the challenge runs on generated maps.

## The files

The two languages' files pair up one for one, with the same names, snake_case throughout:

| | Roc | KavaScript |
|---|---|---|
| the solution: `count_squares`, a map's cells and its width in, its count out, with two small expects | `Squares.roc`, a module (`tree_at`, its read of a cell, crashes off the map) | `squares.kava`, with its cost claim and its `size` generator |
| the examples: `cells_of`, `width_of`, `squares_in`, their expects and the ten examples' | `examples.roc`, an app importing Squares: each argument a map, one count a line | `examples.kava`, put together after squares.kava by `examples.program`: each map of `MAPS` (empty as written), one count a line |
| the race: `seeded_cells`, `race_line` and their expects | `race.roc`, an app importing Squares; `race_number` reads `MAPS SIZE DENSITY SEED` from its arguments | `race.kava`, put together after squares.kava by `race.program`; the four `RACE_` consts (`RACE_MAPS` is 0 as written) |

In both, the map is one flat list of booleans, row by row, with its width, since KavaScript refuses an item read of an array of arrays (kava/LANGUAGE.md, section 2.6). A `.program` file lists the files a KavaScript program is put together from, in order (the prelude's `program_pieces`). `MAPS` is filled by same_answers.shale and scaling.shale, each in a copy of the stripped program under the build mount.

With the pinned Roc (`roc-version`, the prelude's `pinned_roc`), from x86/squares/:

    roc test Squares.roc     # the solution's expects
    roc test examples.roc    # the ten examples, and the solution's
    roc test race.roc        # the race's, and the solution's

and for the KavaScript, from the repository's root:

    shale kava/kava.shale file=x86/squares/squares.kava mode=test out=build:squares/squares.test.js
    shale kava/kava.shale program=x86/squares/examples.program mode=test out=build:squares/examples.test.js
    shale kava/kava.shale program=x86/squares/race.program mode=test out=build:squares/race.test.js
    shale kava/cost.shale file=x86/squares/squares.kava    # its cost claim, measured

Test mode writes the checked build with each expect kept in place; node runs it, and it exits 1 when an expect failed, naming the file and line the expect is on.

## The cost claim

    function count_squares(cells: boolean[], width: i64): i64 cost quadratic(cells.length + width)

The static check accepts it, and so does `kava/cost.shale`, on a generator of 7 rows of n / 8 columns, every cell a tree (the densest map), at n = 1024 to 8192: counts 58,681, 232,057, 922,873 and 3,680,761, ratios 3.95, 3.98 and 3.99 a doubling, where quadratic allows 4.17.

**What it says, and what it can't.** The work is about rows × width², which is exactly cells.length × width: each tree walks the rest of its row. A kava claim has one size, a sum, and a class that is a degree in it (kava/LANGUAGE.md, section 2.11), so the natural claim, a product of two sizes, can't be written: "a product of sizes is refused under any class", and `cubic` is refused until enforced. Passing the height as a size of its own doesn't help: the loops over rows, c1 and c2 nest three deep, degree 3, past quadratic. So the KavaScript walks the cells in one loop and each tree's row in a second, and the claim names both sizes in one sum, and cells.length × width ≤ (cells.length + width)² makes it a true upper bound. It is tight for a map of few rows (width near n, the generator's case), and loose for a square map, where n is about width² and the claim allows width⁴ for work of width³. It isn't loosened to pass: `linear` would be refused, and kava refuses a claim looser than the cheapest class it proves.

The code has one reshape for the check. A first draft held the map's height, `divTrunc(cells.length, width)`, in a local and tested `below < height`; the check refused it ("the loop walks `cells.length`, tied to `height`, which its body hands on"). The bottom corners are now tested against `cells.length` itself, the same test for a rectangular map.

## The same answers

    shale x86/squares/same_answers.shale

It builds `examples.roc`'s release executable (the prelude's `built_roc`) and strips `examples.program`, then runs each once over 24 seeded maps: two (a Park-Miller generator, as the races') at each of 8 by 8, 31 by 17, 60 by 90 and 200 by 200, at 30%, 40% and 50% trees. The ten examples aren't among them: each program's expects hold those to the puzzle's counts. Roc gets each map as an argument; node runs a copy of the stripped program under the build mount whose `MAPS` line holds the same maps, as x86/bank.shale changes its race's `TRANSFERS` line. It prints a line a group with Roc's counts, and fails at the first map whose counts differ; a wrong count planted in the KavaScript fails it. Its last line, on 2026-12-04:

    PASS: 24 maps, examples.roc and examples.program gave the same count on each

## No cliffs

    shale x86/squares/scaling.shale

It asks whether either examples program grows faster than its algorithm. A step is one scan of a cell to a tree's right in its row, the inner loops' work, counted from the maps. The script counts each program's instructions with valgrind's cachegrind and the Roc program's allocations with roc-alloc-trace, with a run on the one map "." taken out. On 2026-12-03, at 40% trees, with Roc's release build:

| a map | steps | Roc instructions (a step) | Roc allocs, reallocs | node instructions (a step) |
|---|---|---|---|---|
| 10 by 10 (1000 maps) | 180 | 21,380 (118.7) | 3, 1 | 88,048 (489.0) |
| 100 by 100 (10 maps) | 197,930 | 5,956,761 (30.1) | 9, 9 | 12,732,334 (64.3) |
| 200 by 200 (3 maps) | 1,599,551 | 41,901,340 (26.2) | 10, 12 | 70,918,325 (44.3) |

These are the flat layout's (the two programs side by side, below), measured on 2026-12-03 at 16:30, before the files were split as they are now; the split moved no work. From 10 by 10 to 100 by 100 the steps grow 1099x and Roc's instructions 279x. The cost a step falls as the map grows, because the parse and the per-map work spread over more steps; a cliff would make it rise. Roc's allocations are a map's few lists, each grown by doubling (a reallocation a doubling), so they grow with the log of the cells, never a copy. node's instructions include its JIT and collector, so they show direction only; its cost a step falls too. (The earlier list of rows cost 103 allocations a 100 by 100 map, one a row, and 207 before its rows started at their size.)

## The race

    shale x86/squares.shale                # 400 maps
    shale x86/squares.shale size=small     # 20 maps, for tuning
    shale x86/squares.shale runs=3         # a warm-up round, three rounds, the medians

Roc against wasm. Each contestant counts the squares in 400 seeded maps, 200 by 200 at 40% trees, made in the program, and prints their total, which must be the same; the race is each one's wall time, start to exit, pinned to core 1 (x86/executables.shale's `pinned_run`), under the box's heavy lock, as the other races run (x86/RACES.md, x86/LADDER.md). The contestants:

- **wasm**: `race.program`'s text, its `RACE_MAPS` set to 400, compiled by js-to-wasm, run by node's WebAssembly through wasm/host.mjs;
- **roc**: `race.roc`'s executable run as `squares-race 400 200 40 20261203`, Roc's release build (`--opt=speed`).

**The two programs side by side.** The race compares the compilers, so the two programs are written to do the same work, line for line where the languages allow. Each difference found, and what became of it:

| | difference | now |
|---|---|---|
| 1 | Roc kept rows, a `List(List(Bool))`, read with two `List.get`s a cell; the KavaScript one flat `boolean[]` | **fixed**: Roc's map is one flat `List(Bool)` too, indexed `row * width + column`, and `count_squares` is the KavaScript's line for line: the loop over cells, `row = i // width`, `left = i % width`, the walk along the row to its end, the right corner's test, then `bottom_right < len and bottom_left and bottom_right` in the same short-circuit order |
| 2 | a read outside the array: wasm traps, Roc's `get` gave `False` | **fixed**: Roc's `tree_at` crashes on a place off the map, as wasm's read traps |
| 3 | the loops' bounds: the KavaScript read `cells.length` and computed `size * size` at every trip's test, Roc's ranges once | **fixed**: the KavaScript holds each in a `const` before its loop, as Roc's range does |
| 4 | the generator | **the same**: the same Park-Miller draw, `draw * 48271 % 2147483647`, then `draw % 100 < density`, one draw a cell in row order, a map from seed + k for k from 0 |
| 5 | the output | **the same**: one line, `400 maps of 200 by 200 at 40% trees: <total> squares`, the total summed in the same order |
| 6 | the integer types: Roc's are `U64`, the KavaScript's `i64` | **forced**: a Roc list is indexed by `U64` alone, and KavaScript has no unsigned type; no value of the race leaves 0 to 2^47, so neither type's overflow trap can fire |
| 7 | the sizes: race.roc reads its four numbers from its arguments and hands them to `race_line` in a record; race.kava holds them as `RACE_` consts, which x86/squares.shale sets, and hands them to `race_line` as four arguments | **forced**: js-to-wasm's module takes no arguments (its host passes none), and Roc runs at compile time any call whose arguments are all known then, so a Roc race of constants would be counted while compiling: a probe with the four numbers written in `main!` was still in `roc build --opt=speed` after 7 minutes (stopped there), where the program that reads them builds in 1.6 s. The record is Roc's style for four values that travel together; KavaScript has no record parameter here |
| 8 | the generated map's list: Roc started it at its size (`List.with_capacity`), the KavaScript's `[]` grows by doubling | **same**: Roc's starts empty and grows too; KavaScript has no way to reserve, and a later wasm lane presizes arrays whose trip count is known |
| 9 | a cell's size: Roc's `Bool` is a byte; wasm's `boolean[]` item is 8 bytes | **forced**: js-to-wasm's representation |
| 10 | the process: wasm starts node and has V8 compile its module (Liftoff, then TurboFan); Roc's executable starts bare | **forced**: how each runs |
| 11 | memory: wasm has no collector and frees nothing, so its peak holds every map; Roc frees each map | **forced**: js-to-wasm's runtime |
| 12 | the walk along the row: Roc loops over `right` from `left + 1` to `width`, `side = right - left`; the KavaScript loops over `side` from 1 to `width` and breaks when `left + side` reaches `width` | **the same work** (the same trips, the same reads), spelled apart until kava's cost check can bound `i % width`; then the KavaScript loops over `right` too |

The examples' path differs too (examples.roc reads a map from an argument, examples.kava from its `MAPS` line), but the race never takes it: the race is race.roc and race.program, which hold none of the examples' code, so js-to-wasm, which refuses `charAt` and `charCodeAt`, never meets it.

**The verdict,** 2026-12-03, 16:30 to 16:32, with the programs alike and Roc's generated map grown from `[]` as the KavaScript's is, load 0.77 to 0.99, a warm-up round discarded, the median of three, node v22.23.2, Roc 0.1.0_RC1, js-to-wasm's dev build:

| contestant | wall | CPU | peak |
|---|---|---|---|
| wasm (js-to-wasm, V8) | 10.88 s | 10.77 s | 374.5 MiB |
| roc | 5.96 s | 5.96 s | 0.3 MiB |

On wall time, Roc is 1.83x faster than wasm. Every run printed `400 maps of 200 by 200 at 40% trees: 27103218 squares`. Before the programs were made alike, at master 4adc73e, it was wasm 11.37 s and Roc 3.93 s, Roc 2.89x faster; the flat layout (a division and a remainder a tree, every read checked) and the grown list took Roc's time up 52%.

It has no rung sizes or compile-time budget in x86/ladder.shale yet, and no row in x86/RACES.md.
