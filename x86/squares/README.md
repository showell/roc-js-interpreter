# The squares challenge

The code here was written by AI coding agents (Claude), with human supervision.

A map is a grid of trees (`#`) and open ground (`.`). How many squares does it hold?

**The rule, as read here:** a square is axis-aligned, its four corners all trees, its side any length of at least 1. Only the corners matter; the cells between them can be anything. Tilted squares don't count: in the example that holds 5 (a 3 by 3 lattice of trees two apart), the four midpoints of the outer square's sides form a diamond whose corners are all trees, and it isn't counted. All ten of the puzzle's example maps give their stated counts under this reading (1, 1, 1, 1, 2, 2, 2, 2, 5 and 30), and they are `squares.roc`'s expects.

**The algorithm,** the plainest one, the same in both solutions: for each row r and each pair of trees in it at columns c1 < c2, let d = c2 - c1; when row r + d exists and has trees at c1 and c2, count one. Each square is counted exactly once, from its top side. There is no real puzzle input yet, so the challenge runs on generated maps.

## The two solutions

- **`squares.roc`**, in Roc: the map as rows of `Bool`, read from its text. Each argument is a map, its rows apart by newlines, and it prints one count a line. Its ten expects hold the examples to their stated counts. From the repository's root, with the pinned Roc (`roc-version`, the prelude's `pinned_roc`):

      roc test x86/squares/squares.roc    # the ten examples
      roc check x86/squares/squares.roc

- **`squares.kava`**, in typed KavaScript: the map flattened to one `boolean[]`, row by row, with its width, since an item read of an array of arrays is refused (kava/LANGUAGE.md, section 2.6). Its `MAPS` line holds the ten examples, and it prints one count a line:

      shale kava/kava.shale file=x86/squares/squares.kava mode=strip out=build:squares/squares.js
      shale kava/cost.shale file=x86/squares/squares.kava    # its cost claim, measured

## The cost claim

    function squares(cells: boolean[], width: i64): i64 cost quadratic(cells.length + width)

The static check accepts it, and so does `kava/cost.shale`, on a generator of 7 rows of n / 8 columns, every cell a tree (the densest map), at n = 1024 to 8192: counts 58,681, 232,057, 922,873 and 3,680,761, ratios 3.95, 3.98 and 3.99 a doubling, where quadratic allows 4.17.

**What it says, and what it can't.** The work is about rows × width², which is exactly cells.length × width: each tree walks the rest of its row. A kava claim has one size, a sum, and a class that is a degree in it (kava/LANGUAGE.md, section 2.11), so the natural claim, a product of two sizes, can't be written: "a product of sizes is refused under any class", and `cubic` is refused until enforced. Passing the height as a size of its own doesn't help: the loops over rows, c1 and c2 nest three deep, degree 3, past quadratic. So the KavaScript walks the cells in one loop and each tree's row in a second, and the claim names both sizes in one sum, and cells.length × width ≤ (cells.length + width)² makes it a true upper bound. It is tight for a map of few rows (width near n, the generator's case), and loose for a square map, where n is about width² and the claim allows width⁴ for work of width³. It isn't loosened to pass: `linear` would be refused, and kava refuses a claim looser than the cheapest class it proves.

The code has one reshape for the check. A first draft held the map's height, `divTrunc(cells.length, width)`, in a local and tested `below < height`; the check refused it ("the loop walks `cells.length`, tied to `height`, which its body hands on"). The bottom corners are now tested against `cells.length` itself, the same test for a rectangular map.

## The same answers

    shale x86/squares/same_answers.shale

It builds `squares.roc`'s release executable (the prelude's `built_roc`) and strips `squares.kava`, then runs each once over 34 maps: the ten examples, read from `squares.kava`'s `MAPS` line, and two seeded maps (a Park-Miller generator, as the races') at each of 8 by 8, 31 by 17, 60 by 90 and 200 by 200, at 30%, 40% and 50% trees. Roc gets each map as an argument; node runs a copy of the stripped program under the build mount whose `MAPS` line holds the same maps, as x86/bank.shale changes its race's `TRANSFERS` line. It prints a line a group with Roc's counts, and fails at the first map whose counts differ; a wrong count planted in the KavaScript fails it. Its last line, on 2026-12-03:

    PASS: 34 maps, squares.roc and squares.kava gave the same count on each

## No cliffs

    shale x86/squares/scaling.shale

It asks whether either program grows faster than its algorithm. A step is one scan of a cell to a tree's right in its row, the inner loops' work, counted from the maps. The script counts each program's instructions with valgrind's cachegrind and the Roc program's allocations with roc-alloc-trace, with a run on the one map "." taken out. On 2026-12-03, at 40% trees, with Roc's release build:

| a map | steps | Roc instructions (a step) | Roc allocs, reallocs | node instructions (a step) |
|---|---|---|---|---|
| 10 by 10 (1000 maps) | 180 | 21,219 (117.8) | 12, 0 | 79,215 (439.9) |
| 100 by 100 (10 maps) | 197,930 | 4,750,037 (24.0) | 103, 1 | 11,922,611 (60.2) |
| 200 by 200 (3 maps) | 1,599,551 | 32,197,412 (20.1) | 203, 2 | 67,647,936 (42.3) |

From 10 by 10 to 100 by 100 the steps grow 1099x and Roc's instructions 224x. The cost a step falls as the map grows, because the parse and the per-map work spread over more steps; a cliff would make it rise. Allocations grow with the rows, not the cells: one a row, since each list starts at its size (the rows at the count of lines, a row at the width of the row before it), and never a copy. Before that, each row grew from empty: 207 allocations and 106 reallocations a 100 by 100 map, 607 and 407 a 200 by 200 one, all on the row's `append` (roc-alloc-trace's `where`: `list_reserve_for_append`), for about the same instructions. node's instructions include its JIT and collector, so they show direction only; its cost a step falls too.

## The race

    shale x86/squares.shale                # 400 maps
    shale x86/squares.shale size=small     # 20 maps, for tuning
    shale x86/squares.shale runs=3         # a warm-up round, three rounds, the medians

Each contestant counts the squares in 400 seeded maps, 200 by 200 at 40% trees, made in the program, and prints their total; the race is each one's wall time, start to exit, pinned to core 1 (x86/executables.shale's `pinned_run`), under the box's heavy lock, as the other races run (x86/RACES.md, x86/LADDER.md). The contestants:

- **compiled**: the race's KavaScript compiled by js-x86;
- **wasm**: the same KavaScript compiled by js-to-wasm, run by node's WebAssembly through wasm/host.mjs;
- **node**: the same KavaScript stripped, run by node;
- **roc**: `squares.roc race 400 200 40 20261203`, Roc's release build (`--opt=speed`).

**What differs in their work, up front:**

- **No map is read or parsed.** Every contestant makes its maps from the same Park-Miller draws, one map from each seed, so the parse is out of the race. The race's KavaScript is `squares.kava` with its RACE_MAPS line set and the examples' parse cut out, since js-to-wasm refuses `charAt` and `charCodeAt`; the race never calls it.
- **The sizes:** Roc reads its four numbers from its arguments, so its compiler knows nothing of the race; the KavaScript holds them as `const` lines, which js-x86 and js-to-wasm see when they compile.
- **The process:** one start each. node and wasm start node itself, and wasm also has V8 compile its module (Liftoff, then TurboFan); node's JIT warms up inside the timed run. js-x86's executable and Roc's start bare.
- **The map's shape:** Roc keeps rows, a `List(List(Bool))`, and reads a cell with two `List.get`s; the KavaScript keeps one flat `boolean[]` and indexes it. Both scan the same cells, each tree the rest of its row.
- **The checks:** the compiled and wasm builds trap an `i64` overflow and a read outside the array, as Roc's `get` checks its bounds; node's stripped program checks neither.
- **Memory:** the wasm module's peak is 374 MiB against node's 91 MiB, js-x86's 8.8 MiB and Roc's 0.3 MiB, since it keeps the 400 maps' cells (not looked into).

**The first verdict,** 2026-12-03, 15:21 to 15:24, this branch at 4c6e167 with x86/squares.shale, load 0.29 to 1.07, a warm-up round discarded, the median of three, node v22.23.2, Roc 0.1.0_RC1, js-x86 and js-to-wasm dev builds:

| contestant | wall | CPU | peak |
|---|---|---|---|
| compiled (js-x86) | 20.21 s | 20.18 s | 8.8 MiB |
| wasm (js-to-wasm, V8) | 14.24 s | 14.22 s | 374.4 MiB |
| node | 7.46 s | 7.45 s | 91.4 MiB |
| roc | 3.72 s | 3.69 s | 0.3 MiB |

On wall time, Roc is 5.44x faster than the compiled program, 3.83x faster than wasm and 2.01x faster than node; node is 2.71x faster than the compiled program. Every run printed `400 maps of 200 by 200 at 40% trees: 27103218 squares`, and the box held: steal at most 0.5%, others on core 1 at most 2.0%.

It has no rung sizes or compile-time budget in x86/ladder.shale yet, and no row in x86/RACES.md.
