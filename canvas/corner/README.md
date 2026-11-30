# A corner kick, on a canvas

A corner kick, played out in about ten seconds and looped. The taker runs
up to the ball at the corner flag and swings it in with a little
in-swinging curl. In the box the players jostle for position. A marker
holds the scorer's shirt and shoves him, and the scorer shoves back. A
decoy sprints to the near post and drags his marker with him, and both
jump as the ball goes over. The scorer checks away, then curves into the
gap with his marker a step behind. He crouches, jumps and meets the ball
with his forehead at the top of his jump, and the header goes low toward
the far post. The keeper dives late, the net bulges, and the red fans in
the stands jump. ROC, the scoring side, wear the Roc logo's purple (0x612BDE, from
roc-apps/canvas_apps/safari/BirdStills.roc); CPP wear red. The scorer, red
hair and beard, is the only man on the pitch with either. His marker is
beaten, a step behind him and jumping late, so the scorer rises above him
and meets the ball with his forehead. For half a second after the ball
goes in nobody moves; then ROC throw their hands up and CPP put theirs on
their heads, and only then does the celebration run. The scorer runs off toward the corner flag with his arms
out, his teammates follow with their fists up, and the defenders stand
with their hands on their hips. The camera is a broadcast view from high
behind the corner flag. It follows the ball through its flight, zooming in so the header and the ball going in fill the frame,
and then follows the celebration.

It is shown as a TV broadcast, and it opens on the walk-up: the taker
carries the ball to the corner arc in both hands, bends to set it down and
steps back, with a CORNER strap along the bottom. The director holds on
him, cuts tight to the jostling in the box, goes over his shoulder as he
waits with the box packed beyond him, and cuts to the wide shot for the
run-up and the kick. The scoring side ends the celebration in a
line in front of their fans, facing them, and the director cuts to a low
camera by the corner to watch the line form. The announcer waits a second and a half
after the line is set, and only then does GOAL come up, its Ls growing,
while the line breaks up and jogs slowly back toward the halfway line.
GOAL holds, fades, and a strap names the scorer; the camera stays on the
jog back for a breath, then cuts to the fans in the end stand, red flags
up and waving, before the replays. A score bug sits in the top right: the match clock, deep in added
time at 91:23 with "+7" beside it and never stopping, and ROC 1-1 CPP,
which turns to 2-1 a second after the ball goes in. Then come two slowed
replays, the first from the far side and the second from behind the net,
each lingering a moment on the net after the ball goes in and each
brought in by a stinger: red, gold and navy bands wipe across the
screen with a spinning ball and the word REPLAY, hiding the cut. While
the bands cross, the picture under them stands still: the shot as the
stinger began until the navy band covers the screen, just before the cut,
then the replay as it will be when the stinger ends, so each runs on
unbroken. A slow page (the wasm one) fills
that held picture once and then only the bands over a copy of it, and
fills the replay's held picture a third at a time on those cheap frames,
so no frame of the wipe fills a whole scene after its first
(`kava_scene.kava`'s `draw`; `stinger_cost.mjs` times it). In a
replay a REPLAY badge with the camera's name takes the score's place, and
the clock runs on beside it. In the first replay, once the ball is off his head, a strap gives the
header's speed, measured from the play at a real pace. The analyst's pen draws
the scorer's run on the grass as a dashed yellow line, with a yellow ring
under him and a blue ring under the marker he loses.

It is the same kind of program as the [robot campfire](../campfire/README.md):
plain JavaScript drawing flat-shaded low-poly polygons on an HTML canvas.
The players are the campfire's robot rig at human proportions, with no
faces or hair.

The code was written by AI coding agents (Claude), with human supervision.

## Opening it

Open `index.html` in a browser. The picture is drawn at a fixed 960 by
540 and scaled to fit the window, letterboxed and smoothed as video is,
with the broadcast's graphics drawn in the picture. It needs `corner.js`
and `driver.js` beside it, KavaScript's math, `../campfire/math.js`
(kava/lib/math.kava's sin, cos, tan, atan2, exp, pow and log, stripped),
and its font, `../font/font.js` (kava/lib/font.kava, stripped), and
nothing else. Outside the canvas are only the title and the frame time. Space or a click pauses the play, which is its only
control: the page has no hidden options or address parameters.

- `node canvas/corner/check.mjs` runs the core under node and holds its
  invariants: the polygon count stays in range, every number is finite, the
  painter's order holds, the same t gives the same frame, the play loops,
  the ball touches the scorer's head at the header and is in the net at the
  goal time, and a frame at 960 by 540 takes under 25 ms of CPU (CPU, not
  wall time, so a busy machine doesn't fail it). It holds the
  broadcast's beats too: the line-up in place and facing the fans, no GOAL
  until a second after it, the jog back under way as GOAL grows, the score
  1-1 before the goal and 2-1 a second after, the clock from 91:23 never
  stopping, the replay badge in the replays alone, and a stinger over each
  cut into a replay that covers the screen at the cut.
- `node canvas/corner/shots.mjs OUT_DIR 0.9 2.55 6` saves stills from
  headless Chromium, through `tools/chromium.mjs`.

## The story at the top

The first 70 lines of `corner.js` are the play, written to be edited by
hand: where each player stands and runs (a path of `[seconds, x, z]`
keys), who shadows whom and how far behind, who pulls whose shirt, who
shoves whom and when, who jumps, and the play's times (the kick, the
header, the goal, the celebration). The broadcast's knobs are there too:
`director` (the shots before the kick and when each starts), `straps`
(the lower-thirds), `lineup` (where the line stands, in what order, which way it faces, when
it is set and when the director cuts to it), `announce` (the silent pause
before GOAL, how long its Ls grow and hold, its fade, the breath on the jog
back and the cut to the fans), `jog_back` (the pace, the
stagger and the halfway-line target), `bug` (the teams, the score before
the goal, the clock at the start, the added time, and how long after the
goal the score changes), `stinger` (its length) and `pen` (which replay
the analyst draws on, from when, and whom). The header sets the scorer's jump, the
ball's flight is aimed at his forehead, and the keeper dives a set time
after it, so changing a time or moving a runner in the story keeps the
play whole.

The story is a function, `story()`, rather than a top-level value. A
top-level `let` would be set before the `let`s and `const`s further down
the file (the colours, the sizes), which JavaScript refuses to read
before they are set, while a function declaration is hoisted.
`frame` calls `story()` once, when everything is set, and keeps what it
gives.

## How it is built

**In KavaScript.** `corner.js` is in the JS subset, and `corner.kava` is its
core typed in KavaScript, everything inside the canvas: `shale
canvas/corner/kava_check.shale` holds `corner.js` to the subset and
`corner.kava`, in kava's checked and strip modes behind
kava/lib/math.kava, to `digest.mjs`'s digest of `corner.js`'s frames. The
header of `corner.kava` lists where the types made it differ.

`corner.js` is the pure core, built the way the campfire's is. It has no
DOM, no `Math.random` and no `Map`, and its output depends only on t.
`frame(t)` returns the polygons to paint on the fixed 960 by 540 (16:9)
picture, already in
painter's order, in the campfire's record shape.

**The broadcast.** `timeline(t)` maps the page's clock to the story's time
and a shot: the live play, then each replay slowed. `banner(t)` spells
GOAL, and `overlay(t)` gives the rest of what lies over the picture: the
clock, the added time, the teams and the score (with a flash as it
changes), the replay badge's camera name, and the stinger's progress and
its word's fade. `emit_graphics` draws these as polygons in `frame`, in
kava/lib/font.kava's letters, on the top layer, sized and coloured as the
DOM graphics they replaced; the core decides what shows when, so
`check.mjs` can hold it. The stinger's bands and ball and the analyst's pen
are polygons too, on a layer under the graphics and on the grass under the
players. With the font the program passes the 131,072 bytes Linux lets one
argument hold, so the checks hand it to kava and js-to-wasm in pieces (the
prelude's `program_argv`).

**Shared code.** Below the story come sections copied from `campfire.js`
and written in the JS subset (`let` and `const`, no `new Array(n)`, `imul`
written out, KavaScript's math): Vec3 and Quat, the primitives and how a
draw is set down, the easing curves, the eased window, the limbs' two-bone
IK, the seeded hash, the camera's frame, the tone curve, the meshes, the
face painting (`clip_near`, `emit_polygon`, `rotate_into`, `emit_draw`,
`newell_normal`), the sky's gradient and the painter's sort. Here they go
by neutral names (`limb_bend`, `eased_window`, `draw_piece`,
`smoothstep`), and the campfire's own copies still go by its rigs' names
(`robot_bend`, `crew_window`, `room_piece`, `room_smooth`). Each scene
defines what the copies call: `shade` (here a sunny afternoon rather than
the campfire's dusk and firelight), `MESHES` (here with a six-sided limb
and a rounder head added), `EXPOSURE`, `SKY_KEYS`, `NEAR` and the `LAYER_`
numbers.

**The shared module, planned.** The copies are meant to become one file,
`kava/lib/scene.kava`, which each check and page puts in front of the
scene's text as `kava/lib/math.kava` is today, and which the "Read the
KavaScript" view shows as a file of its own. It is more than a cut and
paste, so it is done in steps, each held to both scenes' digests:

1. The campfire takes the neutral names, in `campfire.kava` and
   `campfire.js` (`robot_bend` to `limb_bend` and the rest, as here).
2. `campfire.kava` takes the type aliases (`V3`, `Quat`, `Rgb`, `Draw`,
   `Polygon`, `Cam`, `Face`, `Window`) that `corner.kava` has; today it
   writes each record type out in full.
3. The two painter's sorts become one (the campfire's is split into
   `merge_pass`), and the two meshes' builders, clip and painting code are
   checked to be the same text.
4. The shared text moves to `kava/lib/scene.kava`: the aliases, Vec3, Quat,
   `rgb` and `BLACK`, the four primitives' numbers, the draw builders,
   the easing curves, `join`, `eased_window`, `limb_bend`, the seeded
   hash, `camera_view`, the mesh builders and `mesh_faces`, the clip,
   `emit_polygon`, `rotated`, `newell_normal` and the painter's sort.
   What stays in each scene is what differs: `shade` and `Light`,
   `mesh_of` and its meshes, `emit_draw`, the sky's keys and gradient,
   `tone`'s `EXPOSURE`, `NEAR`, and the `LAYER_` numbers (`draw_piece`
   reads `LAYER_SCENE`, so whether kava lets a library read a name the
   scene declares after it is the first thing to try).
5. Every assembler puts it in front: both scenes' `kava_check.shale`,
   `wasm_check.shale` and `kava_page_check.shale`, `program.shale`,
   `raster_kava_check.shale`, `stinger_cost.mjs`, the page checks' file
   lists and `source_view.js`'s `kava/lib/` names.
6. Its strip, `scene.js`, replaces the copies in `corner.js` and
   `campfire.js`, as `math.js` does. corner.js's copies hold faces as flat
   `[x, y, z, ...]` lists and the kava as lists of points, so this step
   must show the digests unchanged.

**The players.** The rig is WorkRobot's: a pelvis, a torso that stoops and
rolls, a head that turns and tips, and limbs solved by `limb_bend`'s
two-bone IK. The proportions are a person's: thinner limbs, a round head,
shorts, a shirt and socks in each team's colours, and the keeper in his
own kit with gloves. The motion comes from a few procedural parts:

- **The run.** A stride clock advances by the distance run over the stride
  length, and the stride lengthens with speed. Each foot's stance slides
  back under the runner at his own speed, so a planted foot stays put. The
  swing lifts the foot and kicks it back. The pelvis bobs at each step, the
  arms swing opposite the legs, the torso leans forward with speed and into
  turns, and the shoulders twist against the hips. The feet follow the
  runner's travel in his own frame, so a sideways shuffle steps sideways.
- **Jostling.** A shove makes the pusher lean in with both hands on, and
  rocks the other player away on a damped torso spring with his arms out.
  A shirt pull holds one hand on the other player's back.
- **The jump and the header.** A crouch, a take-off, a tuck in the air
  and a landing. The arms go up and out. The scorer arches back and snaps
  his head through the ball at the top of the jump.
- **The keeper.** He waits in a ready crouch, then dives late with his whole
  body turning about the pelvis and his arms at full stretch.

**The ball** waits on the corner arc. Its delivery is a parabola over the
chord to the scorer's forehead. Drag slows its progress, so it drops late,
and a sideways bend curls it toward the goal. The header sends it to the
story's aim, and the net catches it and lets it drop.

## What was simplified

- **The feet slip a little in turns.** The feet are set in the runner's own
  frame, which matches a planted foot only when he runs straight.
- **The keeper's dive is seen end on.** He dives across the goal, which is
  along the camera's line from behind the corner, so the dive is
  foreshortened.
- **The crowd and the stadium are stand-ins.** Two stands of concrete
  tiers, a block of colour for each two seats, a back wall and a roof. The
  red fans hop after the goal, and a few of them raise flags.
- **The disbelief beat** stops the players' own clock: every player is
  frozen as he was, mid-stride included, while the ball, the net and the
  crowd go on.
- **The taker's hands.** Carrying the ball, his hands reach for it as the
  shirt-pull's do, so the ball floats a little in front of his chest.
- **The light.** Each face gets one flat colour from a sky light, the sun
  and a little distance haze. Nothing casts a shadow except a soft blob
  under each player and the ball. The net is drawn as thin lines.
- **Painter's order instead of a depth buffer.** Faces are sorted by their
  mean depth. In a crowded box, a near player's limb is sometimes painted
  under a farther player's body, or an arm reaching onto another man's
  back is painted under him. A depth buffer would fix these overlap errors,
  in the planned pixel-buffer rasterizer (see the campfire's `raster.js`).
- **The motion is procedural, not captured.** There is no physics, and
  nobody collides. The shoves and shadows come from the story's data, not
  from the bodies meeting.
