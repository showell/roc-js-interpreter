# Eight Queens, on a canvas

Eight queens go on a chessboard so that none attacks another, and a
backtracking search finds every way to do it. The animation shows that search
move by move, all 92 solutions, and then loops. The loop runs about three
minutes (176 seconds).

The board fills from the bottom row up, one queen a row. A new queen drops onto
the first square in its row that no queen below it attacks. The row it is
choosing from shows why: an attacked square is shaded and crossed in red, a
safe one has a green dot, and the rows above are shaded where they are already
attacked. When a queen leaves the next row with no safe square, the board is
locked. That row flashes red with every square crossed, a red ray runs from
each square's nearest attacker, the queen that caused it trembles, and a STUCK
strap comes up. Then the search backs up. The most recent queen lifts and
slides along its row to its next safe square. If it has none, it rises off the
board and fades, and the queen below it tries the same.

## The pace

The search is told in five stretches:

| Stretch | From | What it does |
|---|---|---|
| The opening | 0 s | Speed 1, with a caption that says what each move does. The first stuck beat comes at 8.5 s. |
| The warm-up | 21 s | Speed 1 holds through the first stuck beat in row 8, the top row, at 19.5 s. Then the speed ramps smoothly over 8 seconds to 25 times the opening pace. |
| The victory lap | 40.4 s | The first solution. The queens glow and hop in a wave, confetti falls, and a strap reads "SOLUTION 1 OF 92". It lasts 6.5 s, longer than any other beat. |
| The restart | 46.9 s | Back to speed 1, so the search can be seen starting again. The top queen comes off, the next two follow, and the queen in row 5 advances. |
| The run | 52.3 s | The speed ramps over 24 seconds to 60 times the opening pace. From 16 times, at 67 s, the moves snap: no lifts, slides or fades, and no stuck beats. The queens zip around the board, and each of the other 91 solutions is a green flash of 0.4 s with its strap. |

After the 92nd solution comes a final beat, ALL 92, and the queens lift off
together before the loop starts again. A FAST FORWARD badge shows while the
search runs fast, and the caption fades out as it speeds up.

**The strip across the top** spells out the search's state, in the spirit of
the cells on cook-levin's Nibble and CubeFlip pages. It has one cell a row,
bottom row first, and each cell holds the column of that row's queen, 1 to 8,
or `_` for no queen. It grows as queens are placed. On an advance, the digit
changes in place as the queen sets down, and on a backtrack the cell empties.
The row being worked on is outlined in blue and the stuck row turns red with a
×. A solution turns every cell gold, or green in the snap. In the snap the
strip changes with every move, as the board does. A counter in the top left
gives the solutions found, the backtracks (each queen moved on or taken off)
and the speed.

**The picture** is a fixed 960 by 540, letterboxed in the window and scaled
by the browser, the same on index.html and wasm.html (queens.css): the
counters in the left column, the strip above the board, the board on the
left, the list of solutions to its right with the strap under it, clear of
the board. Every part over the picture is
sized in the stage's container units, so it scales with it.

**The list of solutions** stands to the board's right, and gains a line as each solution is found, in step with the counter. A
line is the solution's number and its 24 bits: each queen's column, 0 to 7,
in 3 bits, bottom row first. The first solution, 1 5 8 6 3 7 2 4, is columns
0 4 7 5 2 6 1 3, so its line is `#01 000 100 111 101 010 110 001 011`. The
bits are monospace and line up down the list, and each queen's 3 bits are
shaded in turn so the groups read apart. A header line above the list says
how to read it. The list scrolls to keep the newest line in view, and that
line flashes with the board: gold for the victory lap, green in the snap.

**The families.** The 92 solutions fall into 12 families. Within a family,
each solution is another one turned a quarter, a half or three quarters, or
mirrored across the middle or a diagonal. A solution's strap names its family:
"a new family, 5 of 12" for the first of one, or the earlier solution it
copies, such as "three quarter turns of #5". At a slower pace the page shows
it too. The earlier solution's queens appear as gold ghosts on their own
squares and turn, or flip over like a card, until each lands on one of the new
queens. The snap has no time for that, so it drops the ghost. With the
story's pace every solution after the first falls in the snap, so the ghost
shows only when the run's ramp is slowed (`run_seconds`).

The code was written by AI coding agents (Claude), with human supervision.

## Opening it

Open `index.html` in a browser. It needs `queens.js` and `driver.js` beside
it, and nothing else. Space or a click pauses, which is its only control: the
page has no hidden options or address parameters.

wasm.html's link under the counters, "Read the KavaScript", opens the
KavaScript its module is compiled from, read-only, with each function's cost
claim named above the text (`../campfire/source_view.js`; the text rides in
`queens_wasm_module.js`, which `queens_wasm_check.shale` writes). It pauses
the animation until it is closed.

Each KavaScript program here is put together from its manifest, one
repository path a line in order (the prelude's `program_pieces`):
`page.program` is wasm.html's module, whose files the source view lists, and
`digest.program` is the transcript `kava_check.shale` and `wasm_check.shale`
hold to queens.js.

- `node canvas/queens/check.mjs` runs the core under node and holds what the
  animation claims:
  - **The search.** It finds 92 distinct, valid solutions in standard order,
    and a brute-force count agrees. Each event takes the board on from the one
    before. Every queen lands safe, on the first safe square of its row or the
    next one after its last. A queen comes off only when it has no safe square
    left. A stuck beat or a solution comes before every backtrack, and a stuck
    row truly has no safe square.
  - **What the page shows of it.** The page shows every move and drops only
    stuck beats, in the snap. Before the snap a stuck beat shows before every
    backtrack and never takes less than 0.15 s.
  - **The pace, stretch by stretch.** The speed is 1 through row 8's first
    stuck beat. The ramp to the first solution is smooth, and that solution
    comes within 45 s. The victory lap is longer than every other beat. After
    it, the speed is 1 until the top queen has come off and the queen below
    has advanced. Then the speed rises to its cap and the snap runs to the
    end. In the snap no queen lifts, slides or fades, and each of the 91
    solutions is a green flash with no ghost.
  - **The families.** There are 12, and every family ghost lands on its
    solution's queens.
  - **The strip, the list and the counters.** The strip matches the board at
    more than 30,000 sampled times. At over 3,000 of them, the list holds one
    line for each solution the counter has counted. Each line is that
    solution as eight 3-bit groups. At a solution, the newest line is the
    board as the strip shows it, and it flashes. The counters only rise.
  - **The frames.** The polygons are well formed and in painter's order. The
    frame is deterministic, the loop comes round, and a frame costs well under
    16 ms of CPU.
- `node canvas/queens/shots.mjs OUT_DIR 20.3 30 42.6 51.5 90 101.18` saves
  stills of index.html and wasm.html from headless Chromium, through
  `tools/chromium.mjs`, each in a short wide window (1440 by 760, 1280 by
  600) and a normal one (1440 by 900). Those times show row 8's first
  stuck beat, the warm-up, the victory lap, the restart's advance, the snap
  and a green flash.

## The story at the top

The first lines of `queens.js` are `story()`, the knobs to edit by hand:

- `n`, the board's size.
- Each beat's length at the opening pace, and the floors the stuck and
  solution beats never go under.
- `pace`, the table of the five stretches: the warm-up's seconds and top
  speed, the bound on the first solution, the victory lap's length, the run's
  seconds and cap, the speed at which the snap starts, and the length of a
  flash.
- How fast the solution beats shrink outside the snap.
- The stuck queen's tremble, how high a queen lifts to move, and the speed at
  which the caption fades.
- The colours. The queens are the Roc logo's purple, 0x612BDE.

## How it is built

`queens.js` is the pure core, built the way the campfire's and the corner
kick's are. It has no DOM, no `Math.random` and no `Map`, and its output
depends only on t. It keeps to the subset KavaScript is built on (js/README.md,
"The subset"): `let` and `const` only, no `this`, no regular expressions, no
`==`, and only the Math functions the subset has. It is meant to be ported to
KavaScript and compiled to wasm.

**The plan.** `search(n, limit)` is the real backtracking search, written to
record what happens on the board: place, stuck, advance, remove and solution,
each with the board before and after. `plan()` runs it once and stops at the
92nd solution. It also works out the families with `families()`. Then it
gives each event a start, a length, a speed and whether it snaps, stretch by
stretch, between an intro beat and the final beat. It leaves out the stuck
beats in the snap. `event_at(t)` finds the event under t by binary search,
along with how far through it t is.

**The board at t.** `board_at(t)` gives each queen's row, column (between two
while it slides), lift, alpha and scale, plus the columns the strip shows. In
the snap, the board is the event's result from its first instant.
`frame(t, width, height)` draws the board, the marks on the row being decided,
the stuck row and its rays, the queens with a shadow under a lifted one, the
glow, the victory lap's hop and confetti, and the family ghost. It returns the
polygons in the campfire's record shape, sorted by layer. `hud(t)` gives the
counters, the caption and the strap, `strip(t)` gives the strip's cells, and
`ledger(t)` gives the list's lines and its flash. `layout()` places the board
and the list's panel for the screen's shape.
The page prints these in DOM elements, so the text is crisp. `driver.js` paints
the polygons and writes the board's edge letters with the canvas's own text.

**The queen** is a crown silhouette: five points, each with a ball on top, a
band and a base, all flat polygons over a slightly larger dark outline.

## What was simplified

- **The search's tail after the 92nd solution is cut.** The real search runs on
  past it, backs out of a few more dead ends and ends with an empty board. The
  loop ends on the 92nd solution instead.
- **An attacked square is skipped, never tried.** A new queen drops straight
  onto the first safe square, and a sliding queen passes over the crossed ones.
  The crosses show which squares were skipped.
- **The board is flat.** It is a 2D board with no perspective, and nothing
  casts a shadow except a lifted queen.
