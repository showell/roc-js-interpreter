# A polygon font, on a canvas

The code here was written by AI coding agents (Claude), with human supervision.

KavaScript's polygon font, [kava/lib/font.kava](../../kava/lib/font.kava),
draws text as polygons the scenes' raster fills, so a broadcast graphic's
letters are drawn by KavaScript like the rest of the picture and come out
the same under node and compiled to wasm. It is a bold squared sans, the
kind a stadium's scoreboard uses: straight stems, 45° chamfers where a
letter would round, every stroke a fifth of the cap height. A slant gives
the italic of GOAL and REPLAY. The font's header has its glyphs, its grid
and its API.

`index.html` is a 960 by 540 still of the font: every glyph at 12, 20 and
36 pixels, a mock score bug (ROC 2–1 CPP, the clock and the added time),
GOAL with its outline and drop shadow, the replay stinger's word and badge,
a strap, and a score at 90 pixels. Its sizes and colours follow the corner
kick's broadcast graphics (canvas/corner/index.html).

- `font.js` and `demo.js` are kava's strip of the font and of `demo.kava`,
  the page's scripts, as `demo.program` lists them; `shale
  canvas/font/font_js.shale` writes them.
- `shale canvas/font/kava_check.shale` holds the two to kava's strip, and
  the font, the demo and `digest.kava` (`digest.program`) in kava's checked
  and strip modes to what `digest.mjs` prints from font.js and demo.js under
  node.
- A `.program` file is a program's manifest: one repository path a line, in
  order, read by the prelude's `program_pieces`.
- `node canvas/font/shots.mjs OUT_DIR` takes a still of the page, and one
  of its top left at four times the size.

Until kava has modules, a program puts the font's text in front of its
own, as kava/lib/math.kava is placed (kava/README.md, "A stopgap
library").
