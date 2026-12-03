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
| 10 by 10 (1000 maps) | 180 | 22,692 (126.0) | 14, 3 | 84,734 (470.6) |
| 100 by 100 (10 maps) | 197,930 | 4,733,957 (23.9) | 207, 106 | 12,322,292 (62.3) |
| 200 by 200 (3 maps) | 1,599,551 | 32,126,340 (20.1) | 607, 407 | 71,692,695 (44.8) |

From 10 by 10 to 100 by 100 the steps grow 1099x and Roc's instructions 209x. The cost a step falls as the map grows, because the parse and the per-map work spread over more steps; a cliff would make it rise. Allocations grow with the rows, not the cells: roc-alloc-trace's `where` puts them all on the row's `append` while the map is read (`list_reserve_for_append`), one a row up to about 100 cells and a growth or two past that, never a copy. node's instructions include its JIT and collector, so they show direction only; its cost a step falls too.

It isn't a race yet: there is no js-x86 contestant, no timing and no rung size.
