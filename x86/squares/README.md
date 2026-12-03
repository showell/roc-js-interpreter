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

Roc against wasm. Each contestant counts the squares in 400 seeded maps, 200 by 200 at 40% trees, made in the program, and prints their total, which must be the same; the race is each one's wall time, start to exit, pinned to core 1 (x86/executables.shale's `pinned_run`), under the box's heavy lock, as the other races run (x86/RACES.md, x86/LADDER.md). The contestants:

- **wasm**: the race's KavaScript compiled by js-to-wasm, run by node's WebAssembly through wasm/host.mjs;
- **roc**: `squares.roc race 400 200 40 20261203`, Roc's release build (`--opt=speed`).

**The two programs side by side.** The race compares the compilers, so the two programs are written to do the same work, line for line where the languages allow. Each difference found, and what became of it:

| | difference | now |
|---|---|---|
| 1 | Roc kept rows, a `List(List(Bool))`, read with two `List.get`s a cell; the KavaScript one flat `boolean[]` | **fixed**: Roc's map is one flat `List(Bool)` too, indexed `row * width + column`, and `squares` is the KavaScript's line for line: the loop over cells, `row = i // width`, `left = i % width`, the loop over `side` from 1 with its `break` at the row's end, the right corner's test, then `bottom_right < len and bottom_left and bottom_right` in the same short-circuit order |
| 2 | a read outside the array: wasm traps, Roc's `get` gave `False` | **fixed**: Roc's `cell` crashes on a place off the map, as wasm's read traps |
| 3 | the loops' bounds: the KavaScript read `cells.length` and computed `size * size` at every trip's test, Roc's ranges once | **fixed**: the KavaScript holds each in a `const` before its loop, as Roc's range does |
| 4 | the generator | **the same**: the same Park-Miller draw, `draw * 48271 % 2147483647`, then `draw % 100 < density`, one draw a cell in row order, a map from seed + k for k from 0 |
| 5 | the output | **the same**: one line, `400 maps of 200 by 200 at 40% trees: <total> squares`, the total summed in the same order |
| 6 | the integer types: Roc's are `U64`, the KavaScript's `i64` | **forced**: a Roc list is indexed by `U64` alone, and KavaScript has no unsigned type; no value of the race leaves 0 to 2^47, so neither type's overflow trap can fire |
| 7 | the sizes: Roc reads its four numbers from its arguments; the KavaScript holds them as `const` lines js-to-wasm sees | **forced**: js-to-wasm's module takes no arguments (its host passes none), and Roc runs at compile time any call whose arguments are all known then, so a Roc race of constants would be counted while compiling: a probe with the four numbers written in `main!` was still in `roc build --opt=speed` after 7 minutes (stopped there), where the program that reads them builds in 1.6 s |
| 8 | the generated map's list: Roc starts it at its size (`List.with_capacity`), the KavaScript's `[]` grows by doubling | **kept**: KavaScript has no way to say a capacity, and this repository's Roc starts an accumulator at its size; the cost is one growth a doubling, linear in the cells, beside the race's rows × width² |
| 9 | a cell's size: Roc's `Bool` is a byte; wasm's `boolean[]` item is 8 bytes | **forced**: js-to-wasm's representation |
| 10 | the process: wasm starts node and has V8 compile its module (Liftoff, then TurboFan); Roc's executable starts bare | **forced**: how each runs |
| 11 | memory: wasm has no collector and frees nothing, so its peak holds every map; Roc frees each map | **forced**: js-to-wasm's runtime |

The examples' path differs too (Roc reads a map from an argument, the KavaScript from its MAPS line), but the race never takes it: the race's KavaScript has it cut out, since js-to-wasm refuses `charAt` and `charCodeAt`.

**The verdict,** 2026-12-03, 16:28 to 16:29, after the programs were made alike (this branch at 3b40ba7), load 0.93 to 0.98, a warm-up round discarded, the median of three, node v22.23.2, Roc 0.1.0_RC1, js-to-wasm's dev build:

| contestant | wall | CPU | peak |
|---|---|---|---|
| wasm (js-to-wasm, V8) | 10.72 s | 10.71 s | 374.5 MiB |
| roc | 5.54 s | 5.42 s | 0.3 MiB |

On wall time, Roc is 1.94x faster than wasm. Every run printed `400 maps of 200 by 200 at 40% trees: 27103218 squares`. Before the programs were made alike, at master 4adc73e, it was wasm 11.37 s and Roc 3.93 s, Roc 2.89x faster: Roc's own time rose 41% with the flat layout (a division and a remainder a tree, and every read checked), and wasm's fell 6%, within the box's drift.

It has no rung sizes or compile-time budget in x86/ladder.shale yet, and no row in x86/RACES.md.
