# The rocco race

The code here was written by AI coding agents (Claude), with human supervision.

A fair fight on float code: what a frame of a game does with Rocco's 3D math, in doubles, three ways. Rocco is Braeden Foster's game engine, [rocco-engine](https://github.com/Pixelsprout/rocco-engine), written in Roc with an Odin host. Its math lives in `packages/linalg/`: `Vec3.roc`, `Quat.roc` and `Pose.roc`, all in F32. The race takes those routines as they are, changes F32 to F64, and runs them in JavaScript (compiled by js-x86, and under node) and in Roc.

## The workload

`rocco.js` sets up a scene from a fixed seed (a Park-Miller generator, whose every product is exact in a double), then runs `ROUNDS` frames of it:

- **The scene:** `NODES` poses (63) in a binary tree, node i's parent being node (i - 1) / 2 rounded down, so six levels. Each node has a local pose (a position, and a rotation made by `Quat.between` of two random unit vectors), a spin (a small rotation, `between` of a unit vector and a nudge of it), and an axis (a unit vector). There are `POINTS` points (1,000), point j in node j % 63's space.
- **A frame:** each node's local rotation is turned by its spin (`Quat.mul`) and normalised. Then every node's world pose is composed from its parent's (`Pose.compose`, which is `Quat.rotate`, `Vec3.add` and `Quat.mul`). Then for each node, `Quat.between` from its world position's direction (`Vec3.normalize`) to its axis turned by its world rotation (`Quat.rotate`). Finally, every point is moved to the world (`Quat.rotate` and `Vec3.add`).
- **The checksum:** the sum, over every frame, of each `between`'s four components and each world point's three, times a million, truncated toward zero (`Math.trunc`, and Roc's `to_i64_wrap`), printed as a whole number. Each frame's sum starts from 0 and is added to the total. Every operation in the workload is `+ - * /` or a square root. IEEE rounds those the same way everywhere, and the three contestants do them in the same order, so all three print the same checksum. No sine or cosine is used, since each library computes those its own way.

A frame is 63 normalised spins, 62 composes, 63 `between`s and 1,000 point moves: about 1,190 rotations of a vector by a quaternion.

| size | rounds | used by |
|---|---|---|
| full | 3,000 (`const ROUNDS` in rocco.js), aimed at about a minute compiled, as the other races' full sizes are, from the 300-round run below; not yet run at full size | rung 3, `shale x86/rocco.shale runs=3` |
| medium | 150 (`size=medium`), 5% until rung 2's calibration measures it | rung 2, once RUNG2 in x86/ladder.shale holds it |
| small | 40 (`size=small`) | rung 1 (x86/cost.shale's `races` and x86/ladder.shale's RACES) |

## Rocco's routines, and where each came from

All from rocco-engine at `b1194ae` (Steve's fork's checkout), `packages/linalg/`:

| routine | file | in rocco.js | in the Roc |
|---|---|---|---|
| `add`, `scale`, `dot`, `cross`, `length`, `normalize` | Vec3.roc | `vec3Add`, `vec3Scale`, `vec3Dot`, `vec3Cross`, `vec3Length`, `vec3Normalize` | x86/rocco/Vec3.roc, Rocco's file |
| `mul`, `between`, `rotate` | Quat.roc | `quatMul`, `quatBetween`, `quatRotate` | x86/rocco/Quat.roc, Rocco's file |
| `compose` | Pose.roc | `poseCompose` | x86/rocco/Pose.roc, Rocco's file |

x86/rocco/Vec3.roc, Quat.roc and Pose.roc are Rocco's files copied whole, Rocco's expects included, with a three-line comment at the top and every `F32` made `F64` (7 in Vec3.roc, 7 in Quat.roc, 1 in Pose.roc). Nothing else changed, since Rocco pins the same Roc we do (below). The JS functions are the same expressions in the same order, a record a plain object.

**One routine isn't Rocco's:** a quaternion normalise (`quatNormalize` in the JS, `normalized_turn` in rocco.roc). Rocco has none; its Odin host normalises. Ours is Vec3.normalize's shape over four components, with a zero length giving the identity.

## The three contestants

- **compiled:** rocco.js, compiled by js-x86 (this tree's, its dev build) into an x86-64 executable. Its sizes are `const`s of the source, so js-x86 knows them when it compiles.
- **node:** the same rocco.js (the same copy, when `rounds=` or `size=` writes one) under node, its JIT warming up as it runs.
- **roc:** x86/rocco/rocco.roc, which imports Rocco's three files, built by Roc's release build (LLVM, `--opt=speed`, through the prelude's `built_roc`, from the shared cache). Its sizes are its three arguments (`rocco-roc ROUNDS NODES POINTS`, NODES and POINTS read from rocco.js's lines by x86/rocco.shale), so nothing of the race is known when Roc compiles it: Roc runs at compile time any call whose arguments are all known then. rocco.roc's scene and frame are written as rocco.js's are, its loops as `var` and `while`, so their shapes match.

**The Roc is RC1 for every Roc contestant,** this repo's pin (`roc-version`, `0.1.0_RC1`). Rocco pins the same release: its `scripts/linux/Dockerfile` names `ROC_RELEASE=0.1.0_RC1` (commit 15177e91), so Rocco's Roc needed no syntax changes for it. Rocco's Tour builds with patches of its own on that Roc (`tour/roc-patches/`); this race uses none of them.

## Every asymmetry between the contestants

Named before any number is read:

- **Process start:** each contestant is one process, timed from outside by its wall clock, start to exit, niced, one at a time, never at once. Start-up is in every time: the compiled executable's (a few milliseconds), node's (about 40 ms to start V8 and parse the file), Roc's (a few milliseconds). Not measured on its own here.
- **Sizes:** the compiled program and node see ROUNDS, NODES and POINTS as `const`s in the source; Roc gets them as arguments. js-x86 may use the constants (a loop bound known at compile time); V8 sees them too. This is the races' usual arrangement (fourteen and bank have it), chosen so that Roc can't run the race at compile time.
- **Printing:** two lines at the end, once. Negligible.
- **Warm-up:** none for the compiled program or Roc, which are ahead-of-time compiled. node interprets, then optimizes as it runs; its warm-up is in its time. Rung 2's middle size is chosen so that warm-up is a small part of node's time.
- **Float type:** doubles in all three (JS numbers; Roc F64). Rocco itself is F32; see the F32 row below.
- **Records:** a Rocco record is an unboxed value in Roc (on the stack or in registers, and in a list's own memory). In JS each `{x, y, z}` is an object on the heap: js-x86 allocates every one and its collector frees them; V8 may take a short-lived one out by escape analysis. That is each language's own way with the same code, and so part of the race, not removable without writing the JS other than as Rocco's code is.
- **Lists:** the JS overwrites the `locals` and `worlds` arrays in place. The Roc writes its lists with `List.set`, in place when the list has one reference. Its first frame copies the locals and the worlds once (each starts out shared with the scene), and no frame after does.
- **Index checks:** every JS array read is checked by the language; Roc's `List.get` is checked and crashes on a miss (`item_at`). Both check.
- **Parent index:** JS `Math.floor((i - 1) / 2)`, Roc `(i - 1) // 2` of a U64. The same numbers.
- **The compilers and their flags:** js-x86's dev build compiles rocco.js with its defaults (it has no flags). node runs with none. Roc is `roc build --opt=speed` (LLVM). Whether LLVM fuses a multiply and an add (FMA) would change the checksum, and the checksums are held equal, so it doesn't.
- **The quaternion normalise** is ours in all three, the same expression in each.

## The first run (2026-11-28, not a verdict)

`shale x86/rocco.shale size=small`'s first run, at 300 rounds (since cut to 40), one run of each, on a shared box (load 2.66), master 772514f's compiler:

    300 rounds of 63 nodes and 1000 points; the executable: 71152 bytes; node v22.23.2
    checksum -205615632042
    compiled: 7.59 s, matched
    node: 0.29 s, matched; compiled/node 26.17
    roc: 0.40 s, matched; compiled/roc 18.78

The three checksums agree bit for bit. At 40 rounds the same day (load 3.0), all three matched again (checksum -27649710216): compiled 0.04 s, node 0.10 s, Roc under 0.01 s.

**The times don't scale with the rounds, and that isn't explained yet.** The compiled program took 0.04 s for 40 rounds and 7.59 s for 300, about 1 ms a round against 25 ms a round. Roc took under 0.01 s for 40 and 0.40 s for 300. These are single runs on a busy box. A guess for the compiled program is its collector: a frame makes about 24,000 short-lived objects, since every Rocco record is a heap object to it (about 20 for each vector rotated), where V8 takes most of them out and Roc never makes them. Roc has no such cause, so its 300-round time needs a second look. Until both are measured, the full size of 3,000 rounds is a guess, and rung 2's calibration and a `rounds=` sweep should come before rung 3.

## Open: Rocco's files against this repo's lints

tools/lints.shale runs over every .roc file git tracks, so it reads Rocco's three files too. rocco.roc is at zero (apart from its `main!`, which HELD's `dead` count of 18 names, as it does every race twin's). Rocco's files, as Rocco wrote them, are not at zero. On the first run: `short_name` 50 (`a`, `b`, `v`, `q`, `s`, `t`, ...), `taken_word` 1, `stack` 73, `unstack` 1, `long` 1, `nested` 3 and `abbreviation` 8. Bringing them to zero means renaming Rocco's parameters and restacking its groups. The math would stay the same, but the files would no longer be Rocco's text. Holding the counts in HELD, or leaving the folder out of the lints, is the vendoring that the SAT race was retired for. Which way to go is Steve's call; until then, tools/lints.shale fails on this branch.

## The F32 row

Not built. Rocco's own math is F32; a JS F32 version would need `Math.fround` after every operation, which would mostly measure that conversion. It would be a second, clearly labelled row: the JS with `Math.fround` where Rocco rounds, against the Roc in F32 (Rocco's files as they are). It was left for time.

## Running it

From the repository's root:

    shale x86/rocco.shale size=small          # 40 rounds, the checksums checked
    shale x86/rocco.shale runs=3              # full size, rung 3's run, the medians
    shale x86/ladder.shale race=rocco rung=1  # counted against master's js-x86

x86/rocco.shale builds js-x86 and rocco.roc, writes the executable, runs node, the compiled executable and Roc in turn, and holds the three outputs equal: the sizes' line and the checksum. It takes the box's heavy lock, one slot for a single run and the whole box for `runs=` above 1.
