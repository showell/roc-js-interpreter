# Porting campfire.js to typed KavaScript: the friction log

The code here was written by AI coding agents (Claude), with human supervision.

`campfire.kava` is `campfire.js` (1,288 lines, 124 functions) ported to
fully typed KavaScript, by running kava's checker and following its
refusals. It is the first real-sized program in the strict style.
`kava_check.shale` holds it, in checked and strip modes, to the digest
`digest.mjs` computes of `campfire.js` under node (six frames, the polygon
count and checksums of every coordinate, colour and the painter's order),
and the two match exactly.

All 124 functions are ported, plus 7 new helpers (131 in all). Every
parameter is typed, and 121 functions declare a result type. The other 10
return nothing and can't say so (below). Nothing is left untyped. Most
refusals were anticipated from the type rules and written around before
the first run, so the checker refused the first full draft only once (an
untyped array literal walked by `for...of`). Every construct of
`campfire.js` that would have been refused was then checked on its own, in
a probe program, and the refusals below are quoted from those runs.

## 1. Functions that return nothing: 10 (no `: void`)

`clip_edge`, `emit_polygon`, `emit_draw`, `emit_particle`, `emit_sky`,
`emit_stars`, `emit_ground`, `emit_road`, `digest` and `main`. Eight of
them are campfire.js's own (each pushes into an `out` it's handed). Two
more of campfire.js's void functions became value-returning to avoid flat
lists: `mesh_push_sphere_point` became `mesh_sphere_point` (it returns a
point), and `rotate_into` became `rotated`. A function with no result type
is accepted, but nothing says it returns nothing, so a caller could use its
`undefined`. Writing `: void` was refused then, as a class the program
didn't declare, placed at line 0, column 0. It is a function's result
type now (kava/LANGUAGE.md), and `void` as a value's type is refused at
its real place, as in `let x: void = undefined;`:

    kava: type: `void` is only a function's result, written `): void`; a value has a type: name it (line 1, column 5)

## 2. Index reads: 81 in campfire.js, none left in the port

| Kind | Reads | Where | What would admit them |
|---|---|---|---|
| an array of records or arrays, by a plain loop counter `i < xs.length` | 10 | `join` (2), `draws_placed`, `room_grown`, `mesh_faces`'s `faces[f]`, `emit_draw`'s `faces[f]`, `firewood[w][0]` and `[1]`, `frame`'s `draws[d]` and `particles[p]` | the loop-counter proof (not built: `faces[f]` under `for (let f: i64 = 0; f < faces.length; f++)` is still refused) |
| a number[] at an affine index of a counter (`3*i+2`, `(i+1) % n`, `i+1`) | 47 | `clip_near` (10), `emit_polygon` (8), `mesh_faces`'s `pts` (3), `emit_draw`'s `local` (3), `newell_normal` (12), `GROUND_RINGS[ring]` and `[ring+1]` (2), `sky_colour_at`'s `a[k]` and `b[k]` (9) | range proofs over counter arithmetic; even `xs[i]` under a proved `i < xs.length` is unknown today |
| an array of arrays at a computed index | 3 | `MESHES[draw.shape]`, `SKY_KEYS[i]`, `SKY_KEYS[i + 1]` | a Result-returning get, or a proof that the enum is in range |
| a number[] at a constant index of a fixed-length literal | 15 | `middle[0..2]` and `normal[0..2]` in `emit_draw` (12), `c[0..2]` in `emit_sky` (3) | a tuple type, or just records (which the port uses) |
| an array of records at merge cursors | 6 | `painter_sort`'s `from[i]` and `from[j]` | range proofs on `while` cursors, or a Result get |

The refusals, from the probes:

    kava: type: `faces[f]`: an item read of a { pts: number[] }[] isn't proved yet: it may be `undefined`, and untyped code could change it: loop with `for...of` (line 3, column 71)
    kava: type: `xs[(3 * i) + 2]` has no known type (it is an item read, which may be `undefined`), and `az` is number: read the items with `for (const item of ...)`, which gives each its item type (line 1, column 63)

What the port does instead, each a shape change from campfire.js:

- **Flat `[x, y, z, ...]` lists became lists of `{ x, y, z }` points.**
  This covers the meshes, a polygon's world and view points, and the clip's
  output. Every walk is a `for...of`. The edge walks over (i, i + 1 mod n),
  in `clip_near` and `newell_normal`, keep the previous point and close on
  the first, in campfire.js's order, so every sum is added in the same
  order and the digest matches to the bit. Only the screen polygon's `pts`
  stays a flat number[], because it is only pushed to.
- **`MESHES[shape]` became `mesh_of(shape)`,** an `if` chain over four
  constants.
- **`SKY_KEYS` became records,** found by `sky_key(k)`, a `for...of` walk
  with a counter (the wasm ports' walk-helper pattern).
- **`firewood` became records,** walked with `for...of`.
- **`GROUND_RINGS` is walked in pairs** by a `for...of` that keeps the
  ring before.
- **`painter_sort` changed algorithm.** A merge sort reads `from[i]`. The
  port counts each polygon's stable rank against every other polygon and
  writes it there by index (index writes are allowed). That is O(n^2)
  where campfire.js is O(n log n), on about 3,100 polygons a frame. It gives
  the same order because the bottom-up merge sort is stable, so its order
  is the stable order of `poly_before`. (In wasm the count took over half
  of a frame, so it is now a bottom-up merge sort of the polygons' numbers,
  by their layer and depth copied out into scalar arrays read by index, and
  each polygon written at its place: O(n log n) again, the order the same.)
  **A performance finding:** the
  first version called `poly_before(q, p)` in the n^2 loop, and checked
  mode's guard on a record parameter walks the record's `pts` array at
  every call, so the checked run took 112 s against 2 s stripped. With the
  comparison written out in the loop, it takes 9 s. Checked mode's
  per-call guards are deep (they walk arrays), and the type rules push
  code toward small typed helpers, so the two pull against each other.

## 3. Record types written out (no type aliases): 19 shapes, 437 written

These are the times the template the port was written from names each
type. The port's text holds more, because every nested type is expanded:
`{ x: number, y: number, z: number }` appears **498 times** in
`campfire.kava`, `{ r, g, b }` 235 times and the quaternion 88 times. The
port is 105 KB against campfire.js's 56 KB, and most of the difference is
types.

| Type | Written | | Type | Written |
|---|---|---|---|---|
| V3 `{x,y,z}` | 192 | | Hold | 9 |
| Draw (7 fields, 5 nested) | 68 | | Emitter (17 fields, 7 nested) | 9 |
| RGB | 49 | | Face | 8 |
| Q (quaternion) | 20 | | Pose (6 fields, 4 levels) | 8 |
| Poly | 15 | | Particle | 7 |
| Build | 11 | | Light, Place | 6 each |
| Cam | 10 | | Window | 4 |
| Fire | 9 | | Bend, Stoke | 3 each |

The port was written from a template with `#V3`-style names, expanded by a
script. Without that, writing it by hand would have been impractical.
Type aliases are the largest single win for programs like this one.

## 4. Integer operations with no typed form: 9 sites, all in the PRNG

- **`Math.imul`, 5 calls** (2 in `mix32`, 3 in `particle_random`). Its
  result is unknown, and an i32 `*` traps past its range, where `imul`
  wraps (an i32 product past range is accepted statically and traps at
  run time). The port's `imul` multiplies 16-bit halves in numbers, each
  product exact below 2^53, and wraps. The refusal suggests `toI32(...)`,
  which doesn't apply, since the problem is the unknown result:
  `Math.imul(a, b)` has no known type (it is `Math` on a value that isn't a
  number).
- **`x | 0`, 1 site**, plus `Math.imul(j, ...)`'s implicit ToInt32 of a
  number `j`. `wrap` is ToInt32 written out (as in `bitwise.kava`). The
  planned `wrapI32` would replace it.
- **`x >>> 0`, 1 site**, kept as `toNumber(h >>> 0)`, since `>>>` gives
  an i64. **`x >>> 16` and `x >>> 15`, 3 sites**, each needs `toI32(...)`
  to XOR back into the i32.
- **Constants past 2^31** (`0x846ca68b` and 3 others) need `wrap(...)` at
  their declaration.
- **No integer floor division.** Nothing here needed `divFloor`: every
  floor in campfire.js is of numbers.

## 5. Everything else

- **Mixed-type arithmetic with a loop counter, avoided by typing the
  counter `number`.** A counter `s: i32` in `6.2831853 * s / 9` is
  refused (`multiplies number and i32: convert one (toNumber(s))`), and
  17 loops feed their counter into number math. The port types those
  counters `number` (`for (let s: number = 0; ...)`) rather than writing
  `toNumber` at each use. Only `particles_at`'s emitter `kind` is i32.
- **`.length` is i64,** so `Math.min(SKY_KEYS.length - 2, Math.floor(at))`
  is refused, with a misleading message ("`Math` on a value that isn't a
  number"). The port writes `toNumber(xs.length)` 3 times.
- **`null` to "no particle".** `particle_at`'s null is refused (`null` fits
  no type), so it returns a `Particle` with `live: false`, a shared
  `NO_PARTICLE`. An optional type or a Result would say this directly.
- **`var` isn't in the subset.** All 385 `var`s became typed `let`
  or `const`. `new Array(n)` has no known type, so `view` and `world` are
  `[]` and pushed to.
- **An untyped array literal walked by `for...of`** (`for (const t of [0,
  0.75, ...])`) gives unknown items. It was the one refusal of the first
  full draft, and naming the array `const times: number[]` fixed it.
- **Sorting with a callback** (`ps.sort((a, b) => ...)`) is refused,
  since it hands typed records to untyped code. **`xs.take(i)`** (kava's
  own method) is refused by the type rules: "`take` on a { d: number }[]
  isn't among the methods the type rules know". So the ownership rules'
  way out of a refused read is closed to typed arrays.
- **try/catch is accepted** in a typed function today (a probe: `try {
  return x; } catch (e) { return 0; }`). The brief said it is refused.
  campfire.js has none, so nothing here depends on it, but the rule and
  the decision disagree.
- **Closures, reassigned captures, Maps:** campfire.js has none, so none
  of those rules bit.
