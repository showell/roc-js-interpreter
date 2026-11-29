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
the stands jump. The scorer runs off toward the corner flag with his arms
out, his teammates follow with their fists up, and the defenders stand
with their hands on their hips. The camera is a broadcast view from high
behind the corner flag. It eases after the ball, pushes in for the header
and then follows the celebration.

It is the same kind of program as the [robot campfire](../campfire/README.md):
plain JavaScript drawing flat-shaded low-poly polygons on an HTML canvas.
The players are the campfire's robot rig at human proportions, with no
faces or hair.

The code was written by AI coding agents (Claude), with human supervision.

## Opening it

Open `index.html` in a browser. It needs `corner.js` and `driver.js` beside
it, and nothing else. Space or a click pauses the play, which is its only
control: the page has no hidden options or address parameters.

- `node canvas/corner/check.mjs` runs the core under node and holds its
  invariants: the polygon count stays in range, every number is finite, the
  painter's order holds, the same t gives the same frame, the play loops,
  the ball touches the scorer's head at the header and is in the net at the
  goal time, and a frame at 960 by 600 takes under 25 ms.
- `node canvas/corner/shots.mjs OUT_DIR 0.9 2.55 6` saves stills from
  headless Chromium, through `tools/chromium.mjs`.

## The story at the top

The first 70 lines of `corner.js` are the play, written to be edited by
hand: where each player stands and runs (a path of `[seconds, x, z]`
keys), who shadows whom and how far behind, who pulls whose shirt, who
shoves whom and when, who jumps, and the play's times (the kick, the
header, the goal, the celebration). The header sets the scorer's jump, the
ball's flight is aimed at his forehead, and the keeper dives a set time
after it, so changing a time or moving a runner in the story keeps the
play whole.

The story is a function, `story()`, rather than a top-level value. A
top-level `var` would run before the `var`s further down the file (the
colours, the sizes) are set, while a function declaration is hoisted.
`frame` calls `story()` once, when everything is set, and keeps what it
gives.

## How it is built

`corner.js` is the pure core, built the way the campfire's is. It has no
DOM, no `Math.random` and no `Map`, and its output depends only on t.
`frame(t, width, height)` returns the polygons to paint, already in
painter's order, in the campfire's record shape.

**Shared code.** Below the story come sections copied byte for byte from
`campfire.js`, each headed with the lines it came from: Vec3 and Quat, the
Room primitives and easing curves, the eased window, the two-bone IK, the
seeded hash, the camera's frame, the tone curve, the meshes, the face
painting (`clip_near`, `emit_polygon`, `rotate_into`, `emit_draw`,
`newell_normal`), the sky's gradient and the painter's sort. A shared
module can take these out of both scenes later. Each scene defines what
the copies call: `shade` (here a sunny afternoon rather than the campfire's
dusk and firelight), `MESHES` (here with a six-sided limb and a rounder
head added), `EXPOSURE`, `SKY_KEYS`, `NEAR` and the `LAYER_` numbers.

**The players.** The rig is WorkRobot's: a pelvis, a torso that stoops and
rolls, a head that turns and tips, and limbs solved by `robot_bend`'s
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
  red fans hop after the goal.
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
