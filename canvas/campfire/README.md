# The robot campfire, on a canvas

Three worker robots of a radio-tower company sit around a campfire at dusk,
their work truck parked behind them. The **drinker** stands with a beer:
it drinks, tells a story with the bottle wagging, then watches the
**laugher** laugh. The laugher sits on an empty cable reel and, at the
punch line, leans back with a hand to its belly and its grille glowing.
The **stoker** kneels by the fire and every 7.2 seconds winds its stick
back, drives it into the coals and levers the logs up. The fire answers
each stoke with a flare, a shower of sparks and shifted logs. The flames,
the hot core, the drifting sparks and the wood smoke are particles. The
firelight flickers on the crew and the ground. The camera drifts slowly
back and forth on the near side of the fire.

The scene is a port of Safari Walk's robot campfire (`game/Campfire.roc`,
`CampfireArt.roc`, `Camp.roc`, `CampCrew.roc`, `CampCrewArt.roc`,
`WorkRobot.roc`, `WorkRobotArt.roc` and `Room.roc`, in
[showell/safari-walk](https://github.com/showell/safari-walk)) and the parts
of the Rocco engine it uses: the linalg quaternions and the particle system
(`engine/particles.odin`). It is plain JavaScript that draws polygons on an
HTML canvas. It is a first version, not a pixel-for-pixel copy. The aim is
the same scene in typed KavaScript, compiled to wasm and drawing into a
pixel buffer. Until then, this is a realistic program to borrow constructs
from when writing small kernels.

The code was written by AI coding agents (Claude), with human supervision.

## Opening it

Open `index.html` in a browser. It needs `campfire.js` and `driver.js`
beside it, and nothing else. Space or a click pauses the scene, which is
its only control: the page has no hidden options or address parameters.

- `node canvas/campfire/check.mjs` runs the core under node and holds its
  invariants: the polygon count stays in range, every number is finite,
  the painter's order holds, the same t gives the same frame, the stoke
  throws its shower, and a frame takes under 25 ms of CPU (CPU time, not
  wall time, so a busy machine can't fail it).
- `shale canvas/campfire/kava_check.shale` holds `campfire.kava`, the
  core ported to fully typed KavaScript, in kava's checked and strip
  modes, to what `digest.mjs` prints of `campfire.js` under node. What the
  port ran into is in `FRICTION.md`. The primitives it shares with the
  corner kick are libraries in `kava/lib/`, one a concern: `vec.kava`,
  `ease.kava`, `hash.kava`, `rig.kava` (draws), `mesh.kava`, `view.kava`
  (the camera, the clip and the painter's sort) and `sky.kava`, with
  `digest.kava` for the checks alone. Each program's files, in order, are
  its manifest: `digest.program` for the checks' digest, `page.program`
  for `kava.html`'s module, `raster_report.program` and
  `raster_wasm.program` for the raster's checks. Every script that puts a
  program together reads its manifest (the prelude's `program_pieces`).
- `node canvas/campfire/shots.mjs OUT_DIR 0 12 40` saves stills from
  headless Chromium, through `tools/chromium.mjs`.

## How it is built

`campfire.js` is the pure core. It has no DOM, no `Math.random`, no `Map`
and no exceptions, and its output depends only on t. Calling
`frame(t, width, height)` returns the polygons to paint, already in
painter's order. Each is a plain record:
`{ pts: [x0, y0, ...], r, g, b, a, add, layer, depth }`. `driver.js` fills
them with `requestAnimationFrame`, using additive blending (`lighter`)
where `add` is 1.

Each function keeps its Roc name behind its module's prefix. For example,
`Room.piece` is `draw_piece`, `CampCrew.stoke` is `crew_stoke`,
`WorkRobot.bend` is `limb_bend` and `CampfireArt.flames` is
`campfire_art_flames`. Scene parts are `Draw` records (a primitive, its
place, size, turn, tint and glow), built in a figure's own frame and then
grown, turned and set down, as in the Roc.

## What was simplified

- **No day cycle and no story.** The light is a fixed dusk, and the walk,
  its chapters and the road's eye are gone. The drinker's nod to the
  walker is still in the code, but the camera never comes close enough to
  trigger it.
- **The renderer.** Rocco draws lit meshes with shadows, materials and
  bloom. Here each face gets one flat colour from a dusk sky light, the
  fire's point light (its falloff is ours) and a distance haze. The colour
  is tone-mapped to 0..255 in the core. Materials (roughness, metal) are
  ignored, and nothing casts a shadow.
- **Painter's order instead of a depth buffer.** Faces are sorted by their
  mean depth, so a few faces overlap wrongly where parts interpenetrate. The
  ground, the road and the hearth's ash disc are painted as layers beneath
  everything else.
- **Stateless particles.** Rocco keeps a pool of particles and steps it
  every frame. Here, slot `j` of a source is born at `j / rate_most`. It
  lives if a seeded draw falls under the rate the source asked for at that
  moment. It is then integrated from birth in six fixed steps, using the
  source's settings at its birth. The PRNG is a 32-bit integer hash rather
  than Rocco's SplitMix64, so the scene needs no 64-bit integers. A particle
  is an octagon, not a soft sprite, so the smoke is painted at half its
  alpha.
- **Our own backdrop.** The pines, the rocks, the road, the stars, the sky
  gradient and the camera's drift are new. The truck is a few boxes in the
  company's colours, not `WorkTruckArt.roc`.

## The pixel buffer

`raster.js` fills the same polygons into a buffer of RGBA bytes, with no
canvas. It is the reference for the typed KavaScript kernel that will do
this in wasm: the kernel is right when its buffer hashes the same.
`raster_check.mjs` runs it under node; the page itself still draws with the
canvas's own paths, and will switch to a blitted buffer when the kernel
does, with no option between the two.

- **The fill rule** is nonzero winding, sampled at pixel centers, with the
  top-left tie rule. Pixel (x, y) is filled when its center (x + 1/2,
  y + 1/2) is inside. A center exactly on a left or top edge is in, and one
  on a right or bottom edge is out, so two faces that share an edge fill
  each pixel along it once. There is no antialiasing, so no hairline is
  needed to hide seams.
- **The blends**, with A = round(a * 255), on bytes:
  over is `d = (s * A + d * (255 - A) + 127) div 255`, and additive is
  `d = min(255, d + (s * A + 127) div 255)`. These are canvas's
  `source-over` and `lighter` on an opaque destination, rounded to the
  nearest byte. The sky makes the destination opaque before anything else
  is painted.
- **What is integer:** everything after two roundings. Each vertex is
  rounded to 1/16 of a pixel (28.4 fixed point, clamped to 2^20 pixels) and
  each alpha to a byte. After that, the edge crossings, spans and blends
  are integer arithmetic. A crossing's products reach about 2^50. They are
  exact in a JS number and need an i64 in the kernel.

`node canvas/campfire/raster_check.mjs` checks hand-worked cases (a
triangle's 28 pixels, a shared edge, both blends), prints each frame's
FNV-1a hash at 320 by 180, holds the same t to the same hash and times
the fill. `kava/lib/raster.kava` is its typed KavaScript port, held to the same
hashes by `shale canvas/campfire/raster_kava_check.shale`;
`RASTER_FRICTION.md` says where the types made it differ.

## The wasm pages

- **`kava.html` is the whole scene in KavaScript compiled to wasm.** One
  module, built from `page.program`'s files (the math and scene libraries,
  `campfire.kava`, `kava/lib/raster.kava` and `kava_scene.kava`), works out each frame's polygons and fills the pixel
  buffer; the page only blits it. It loads no JavaScript core or raster, so
  nothing on it could draw without wasm, and a line on it names the sources
  and the module's size. A link under that line, "Read the KavaScript",
  opens those files read-only (`source_view.js`), each function's cost
  claim named above the text; it pauses the scene until it is closed. `shale canvas/campfire/kava_page_check.shale`
  builds the module (a few minutes) and holds the page's canvas to
  campfire.js and raster.js.
- **`wasm.html` is the raster-only preview:** campfire.js (with math.js) makes the
  polygons and raster.kava, compiled to wasm, fills them.
  `shale canvas/campfire/raster_wasm_check.shale` builds and checks it.

Each check writes its module beside the page as base64 in a script
(`kava_module.js`, `raster_wasm_module.js`), so a page opens from a file
with no server; neither is kept in git. `kava_module.js` also carries the
KavaScript the module was compiled from, for the source view. Every path is relative, so a host
copies the files of a page into one folder:

| Page | Files a host needs |
|---|---|
| `kava.html` | `kava.html`, `wasm_convention.js`, `kava_module.js`, `source_view.js`, `kava_driver.js` |
| `wasm.html` | `wasm.html`, `math.js`, `campfire.js`, `wasm_convention.js`, `raster_wasm_module.js`, `wasm_driver.js` |
| `index.html` | `index.html`, `math.js`, `campfire.js`, `driver.js` |

## Good kernel material

These are the loops a small KavaScript/wasm kernel could take first. Each is
numbers and flat arrays in, numbers out:

- **The particle update** (`particle_at`, `particle_about_axis`, `mix32`):
  a seeded draw, a spawn on a disc, and a fixed-step integration with
  acceleration, drag and swirl.
- **The vertex transform** (`rotate_into`, `emit_draw`): a quaternion
  rotation inlined into a flat array, with back-face culling on a normal
  passed through the inverse scale.
- **The projection loop** (`emit_polygon`, `clip_near`): a world-to-camera
  transform, a Sutherland-Hodgman clip against the near plane, and a
  perspective divide.
- **The painter's sort** (`painter_sort`, `poly_before`): a bottom-up merge
  sort on two keys.
- **The light** (`shade`, `tone`): a Lambert term from a point light, a
  smoothstep falloff, an exponential tone curve and gamma.
- **The two-bone IK** (`limb_bend`): a closed-form elbow or knee from a
  shoulder, a hand and a pole.
