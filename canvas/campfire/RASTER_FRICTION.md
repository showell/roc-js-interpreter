# Porting raster.js to typed KavaScript: the friction log

The code here was written by AI coding agents (Claude), with human supervision.

`raster.kava` (now `kava/lib/raster.kava`) is `raster.js` (the scanline fill into an RGBA buffer) in
typed KavaScript, the first typed drawing kernel. `raster_kava_check.shale`
compiles `campfire.kava` and its libraries followed by
`raster.kava` (`raster_report.program` lists them), so the frames' polygons come from the typed port's own
`frame(t, w, h)`, and holds checked and strip modes to
`raster_kava_oracle.mjs`, which prints the same report from `raster.js`
over `campfire.js`'s frames. All ten hashes match: raster_check.mjs's five
hand-worked cases (eight buffers, the additive case at one to four layers)
and two frames at 320x180 (t=0, 3,107 polygons, `37115919`; t=33.3, 3,080
polygons, `c5e100c1`). No guard or trap fires in the checked run.

Every function returns a value, and none changes anything it didn't make
except the `Pixels` it is handed, which it hands back. `edge_push` takes
its array `own` and hands it back, and `edge_setup` and `row_crossings`
return fresh arrays where raster.js filled scratch arrays it was handed.

## 1. Refusals: 1 in the port, 3 more in probes

| Refusal | Its fix text | Did following it work? |
|---|---|---|
| ``kava: `own` hands over a variable it can then poison, and `edges` is a `const` `` at `made = edge_push(own edges, ...)`, where `edges` is an `own let` | none given | **A compiler finding.** `edges` was an `own let` in `edge_setup`; the `const` the message means is `fill_polygon`'s own local `edges`, in another function. The ownership pass finds whether a name is `const` by the name alone, across the program, not by scope. A probe shows it: a top-level `const e` makes another function's `own let e` refuse the same way. Renaming the local to `made` worked. |
| `` `xs[i]` has no known type (it is an item read, which may be `undefined`) `` (probe) | loop `for (const item of xs)`, counting the index beside it | For the sequential reads, yes (section 2). Not for the insertion sort's `xs[at - 1]`, which walks backwards, nor for reading a pixel's 4 bytes in place. |
| `` `at` on a i32[] isn't among the methods the type rules know: use `push`, `pop`, `includes`, `indexOf`, `join`, `slice` or `filter`, or a loop `` (probe) | use `slice` | Yes: a slice of one item, walked by `for...of`, is the `at_i32`/`at_i64` helper. |
| `` `e` has no known type (it is an array written with no type) `` for `own let e = []` (probe) | annotate where `e` comes from | Yes: `own let made: Sub[] = []`. |

## 2. Index reads: 29 sites in raster.js, 14 kept in the port

| How the port reads instead | Sites | Where |
|---|---|---|
| a `for...of` with a counter, keeping state | 15 | `edge_setup`'s `pts[2i]`, `pts[2i+1]`, `pts[2j]`, `pts[2j+1]` (keeps the point before and the first); `edge_column`'s 4 and `row_crossings`'s 3 reads of `edges[k+n]` (a field counter 0..4 over the flat edges); `fill_polygon`'s `edges[5e+1]`, `edges[5e+3]`; the winding loop's `xs[c]`, `xs[c+1]` (keeps the crossing before) |
| a direct read, `xs[at - 1]`, trapping outside the array (it was the `at_i64` / `at_i32` helpers, a one-item `slice` walked by `for...of`, until scalar index reads landed) | 6 | the insertion sort's `xs[at-1]` (twice) and `ws[at-1]`; `fill_polygon`'s `edges[1]`, `edges[3]`; the winding loop's `ws[c]` |
| a direct read of the buffer, `px.px[i + ch]`, in a loop over the 4 channels (it was a 4-byte `slice`) | 8 | `blend_over`'s and `blend_add`'s `pixels[i..i+3]` |

The field-counter walk over edges is the least clear part of the port:
raster.js's `edges[k + 3]` became a five-way `if` on `field`, which direct
reads could now undo.

## 3. Conversions: 9, by kind

| Kind | Count | Where |
|---|---|---|
| number to i32 | 4 | `toI32(p.r)`, `p.g`, `p.b` (whole numbers carried as `number` by `frame`'s Poly), and the alpha byte after `Math.round(p.a * 255)` |
| number to i64 | 1 | `to_sub`'s `Math.round(v * 16)` |
| i64 to i32 | 2 | the winding (±1), which rides in the i64 edges array, back to i32; `toI32(h % 256)` in the hash |
| i32 to i64 | 2 | the hash's xor of the low byte (`toI64(low)`, `toI64(low ^ d)`) |

Also: `to_sub` writes `16` as a number literal beside `RASTER_SUB: i64 =
16`, since an i64 constant can't multiply a number, and `RASTER_FAR` is a
`number` for the comparison before the conversion. raster.js's 8 `(... /
255) | 0` became `divTrunc(..., 255)`; with the blends folded into one
formula per rule (below), that is 2 sites.

**The types chosen:** subpixel coordinates, edge fields, rows, columns and
buffer indices are all `Sub = i64`, since the crossing's products reach
2^50 and mixing an i32 index with them would need a conversion at each
use; bytes are `Byte = i32` (there is no u8). The edges array holds the
winding too, so it is i64 there.

## 4. Functions that return nothing: 0

The report is a `string[]` that `report()` returns, printed by a top-level
loop.

## 5. What made the kernel slower or less clear than raster.js

- **Checked mode guards an array parameter by walking every item, at every
  call.** An `i32[]` buffer of 320x180x4 = 230,400 bytes would be walked at
  each `span_fill` call (one a span, every covered row of every polygon),
  and raster.js's per-pixel
  `blend_over(pixels, i, ...)` at every pixel. So the buffer is a `Pixels`
  class holding the array (a class is guarded by `instanceof` alone), and
  the blends are written inside `span_fill`'s pixel loop instead of in
  `blend_over` and `blend_add`. The same pull as campfire.kava's
  `painter_sort`: the type rules push toward small typed helpers, and the
  deep guards make each call cost its arguments' size.
- **The over and additive blends became one formula each across the four
  channels**, the source chosen by a ternary on the channel. The alpha
  channel's source is 255, so its additive term `(255 * A + 127) div 255`
  is A, which is what raster.js adds.
- **Fresh arrays where raster.js reuses scratch:** `edge_setup` makes two
  arrays a polygon (the subpixel points and the edges), `row_crossings` two
  a row (the arrays are small: a handful of crossings, five numbers an
  edge).
- **No wrapping multiply or u32 for the hash.** FNV-1a's `Math.imul(h ^ b,
  16777619) >>> 0` became i64 arithmetic: the xor done on the low byte
  alone, and the multiply split as 2^24 + 403 so no product passes 2^53.
  The hex digits are written out by hand.
- **No way to include another file.** The frames' polygons come from
  campfire.kava by concatenating the two sources, so a refusal's line
  number counts campfire.kava's 1,369 lines first. **The program goes to
  kava as one argv string**, and the two files are 115,302 bytes together
  against Linux's 131,072-byte limit on one argument (MAX_ARG_STRLEN): about
  15 KB of headroom before the check can't run at all.
- **The buffer is an i32[], not a Uint8ClampedArray,** so the driver's
  ImageData can't be handed in as raster.js's can.

## 6. Times

CPU time under node, as `raster_kava_check.shale` measures it (the box was
busy, so wall times were 5 to 25 times these): the oracle (campfire.js's
two frames and raster.js) 0.42 s; the port in strip mode 0.53 s; checked
mode 4.3 s. A profile of the checked run puts most of it in the guards
(`every` callbacks and `$kava_is_record`) and campfire.kava's frame code
(`emit_polygon`, `painter_sort`); the kernel's own functions (`span_fill`,
`fill_polygon`, `raster`, `fnv1a`, `raster_black`) take about 4% of the
samples by themselves.

**Where a 960x600 frame's raster work goes** (t=0, 3,080 polygons): 1.30M
pixels blended, 2.26 times the screen, against 37.5k rows, 164k edge tests
and 75k crossings. So the fill is the pixels, not the edges. 904k of those
pixels (70%) are an opaque over, 368k a translucent over and 31k additive.
An opaque over is (s * 255 + 127) div 255, which is s, so `span_fill`
writes those spans' one pixel and reads none. The strip JS's raster went
from 36.4 ms to 21.1 ms (best of 7 under node), with every hash unchanged.
123 polygons lie off the screen; their rows are already skipped. The next
cut is the covered work: pixels an opaque face paints over later.
