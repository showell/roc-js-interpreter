# Eight Queens, on a canvas

Eight queens go on a chessboard so that none attacks another, and a
backtracking search finds every way to do it. The animation shows that search
move by move, all 92 solutions, and then loops. The loop runs about 5 minutes
and 47 seconds.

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

At a solution the eight queens glow and a strap counts it, "SOLUTION 7 OF 92".
The search then carries on from there, as backtracking does: the top queen
comes off and the queen below it moves on. After the 92nd solution comes a
final beat, ALL 92, and the queens lift off together before the loop starts
again.

The first stuck beat comes at 8.5 seconds. The search runs at its opening pace
through the first four dead ends, about 30 seconds, with a caption that says
what each move does. Then it speeds up on a smooth ramp to 50 times the
opening pace, which it reaches at about 94 seconds. A FAST FORWARD badge comes
up as it speeds up, and the caption fades out. The first solution comes at 96
seconds. At full speed a move takes a few hundredths of a second, but a stuck
beat never takes less than 0.15 seconds, so each dead end stays a visible red
flash. The first solution's beat lasts 3.6 seconds. Each one after it is a
little shorter, down to 0.75 seconds.

**The strip across the top** spells out the search's state, in the spirit of
the cells on cook-levin's Nibble and CubeFlip pages. It has one cell a row,
bottom row first, and each cell holds the column of that row's queen, 1 to 8,
or `_` for no queen. It grows as queens are placed. On an advance, the digit
changes in place as the queen sets down, and on a backtrack the cell empties.
The row being worked on is outlined in blue, the stuck row turns red with a
×, and a solution turns every cell gold. A counter in the top left gives the
solutions found, the backtracks (each queen moved on or taken off) and the
speed.

**The families.** The 92 solutions fall into 12 families. Within a family,
each solution is another one turned a quarter, a half or three quarters, or
mirrored across the middle or a diagonal. The first solution of a family gets
the strap "a new family, 5 of 12". A later one names the earlier solution it
copies, for example "the diagonal mirror of #2". Over that solution's beat, the
earlier solution's queens appear as gold ghosts on their own squares and turn,
or flip over like a card, until each lands on one of the new queens.

The code was written by AI coding agents (Claude), with human supervision.

## Opening it

Open `index.html` in a browser. It needs `queens.js` and `driver.js` beside
it, and nothing else. Space or a click pauses, which is its only control: the
page has no hidden options or address parameters.

- `node canvas/queens/check.mjs` runs the core under node and holds what the
  animation claims. The search finds 92 distinct, valid solutions in standard
  order, and a brute-force count agrees. Each event takes the board on from
  the one before. Every queen lands safe, on the first safe square of its row
  or the next one after its last. A queen comes off only when it has no safe
  square left. A stuck beat or a solution comes before every backtrack, and a
  stuck row truly has no safe square. The pace holds, then ramps without a
  jump to its cap. The stuck and solution beats keep their floors. The 12
  families are checked, and every family ghost lands on the queens. The strip
  matches the board at more than 35,000 sampled times. The counters only
  rise. The polygons are well formed and in painter's order. The frame is
  deterministic, the loop comes round, and a frame costs well under 16 ms of
  CPU.
- `node canvas/queens/shots.mjs OUT_DIR 5.6 9.3 10.9 97.5 109.6 201.55` saves
  stills from headless Chromium, through `tools/chromium.mjs`. Those times
  show a placement, the first stuck beat, the first backtrack's slide, the
  first solution, the first family ghost and a stuck beat at full speed.

## The story at the top

The first lines of `queens.js` are `story()`, the knobs to edit by hand:

- `n`, the board's size.
- Each beat's length at the opening pace, and the floors the stuck and
  solution beats never go under.
- The pace: how many dead ends at the opening pace, the length of the ramp in
  events, and its cap.
- How fast the solution beats shrink.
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
92nd solution. It also works out the families with `families()` and gives each
event a start, a length and a speed, between an intro beat and the final beat.
`event_at(t)` finds the event under t by binary search, along with how far
through it t is.

**The board at t.** `board_at(t)` gives each queen's row, column (between two
while it slides), lift, alpha and scale, plus the columns the strip shows.
`frame(t, width, height)` draws the board, the marks on the row being decided,
the stuck row and its rays, the queens with a shadow under a lifted one, the
glow, and the family ghost. It returns the polygons in the campfire's record
shape, sorted by layer. `hud(t)` gives the counters, the caption and the strap,
and `strip(t)` gives the strip's cells. The page prints both in DOM elements,
so the text is crisp. `driver.js` paints the polygons and writes the board's
edge letters with the canvas's own text.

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
