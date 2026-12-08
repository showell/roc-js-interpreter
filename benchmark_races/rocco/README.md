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
| full | 60,000 (`const ROUNDS` in rocco.js), about 55 s compiled at the sweep's 0.9 ms a round, as the other races' full sizes take about a minute compiled; not yet run at full size | rung 3, `shale benchmark_races/run_rocco_race.shale runs=3` |
| medium | 3,000 (`size=medium`), 5% until rung 2's calibration measures it | rung 2, once RUNG2 in benchmark_races/run_benchmark_ladder.shale holds it |
| small | 40 (`size=small`) | rung 1 (x86/cost.shale's `races` and benchmark_races/run_benchmark_ladder.shale's RACES) |

## Rocco's routines, and where each came from

All from rocco-engine at `b1194ae` (Steve's fork's checkout), `packages/linalg/`:

| routine | Rocco's file | in rocco.js | in the Roc |
|---|---|---|---|
| `add`, `scale`, `dot`, `cross`, `length`, `normalize` | Vec3.roc | `vec3Add`, `vec3Scale`, `vec3Dot`, `vec3Cross`, `vec3Length`, `vec3Normalize` | benchmark_roc_programs/RoccoVector.roc, the same names |
| `mul`, `between`, `rotate` | Quat.roc | `quatMul`, `quatBetween`, `quatRotate` | benchmark_roc_programs/RoccoRotation.roc: `multiply`, `between`, `rotate` |
| `compose` | Pose.roc | `poseCompose` | benchmark_roc_programs/RoccoPose.roc, `compose` |

The JS functions are Rocco's expressions in Rocco's order, a record a plain object, with Rocco's names.

**The Roc copies are restyled** (Steve's call, 2026-11-28), so that they pass this repository's lints (quality_assurance/lint_roc_files.shale runs over every .roc file git tracks) and no folder is held apart from them. Each of benchmark_roc_programs/RoccoVector.roc, RoccoRotation.roc and RoccoPose.roc is the whole of Rocco's file, every routine and all 30 of its expects (`roc test benchmark_roc_programs/RoccoPose.roc` runs them), with:

- every `F32` made `F64`;
- the modules and their types renamed: `Vec3` is the module `RoccoVector` with its type `Vector`, `Quat` is `RoccoRotation` with `Rotation`, and `Pose` is `RoccoPose` with `Pose` (each module's name says its race, since every Roc race program shares benchmark_roc_programs/);
- the names spelled out: `sub` is `subtract`, `neg` is `negate`, `mul` is `multiply`, `one` is `identity_scale`, Pose's fields `pos` and `rot` are `position` and `rotation`, and the one-letter parameters and locals have names (`a`, `b` are `left`, `right` or `from`, `to` or `outer`, `inner`; `v` is `vector`, `q` is `turn`, `s` is `factor` or `sine`, `w` in `between` is `scalar`, `c` is `crossed`, `n` is `norm` or `unit_axis`, `u` and `t` in `rotate` are `axis_part` and `twice_cross`, `len` is `size`);
- `lerp`'s last two arguments a record (`{ toward, fraction }`), as the stacking rule wants for three bare arguments;
- groups stacked by the stacking recipe's own `write=1`, and the expects given named vectors (`plus_x`, `vector_of`) in place of calls nested four deep;
- `between`'s norm split in two lines, `crossed_squared` the first three terms of Rocco's one left-to-right sum, so the additions happen in the same order.

No expression changed its operations or their order. **The checksum is the proof of that:** rocco.js is Rocco's text, and the restyled Roc prints the same checksum, bit for bit, at 40 and 300 rounds.

**One routine isn't Rocco's:** a quaternion normalise (`quatNormalize` in the JS, `normalized_turn` in rocco.roc). Rocco has none; its Odin host normalises. Ours is Vec3.normalize's shape over four components, with a zero length giving the identity.

## The three contestants

- **compiled:** rocco.js, compiled by js-x86 (this tree's, its dev build) into an x86-64 executable. Its sizes are `const`s of the source, so js-x86 knows them when it compiles.
- **roc:** benchmark_roc_programs/rocco.roc, which imports the three restyled copies of Rocco's files, built by Roc's release build (LLVM, `--opt=speed`, through the prelude's `built_roc`, from the shared cache). Its sizes are its three arguments (`rocco-roc ROUNDS NODES POINTS`, NODES and POINTS read from rocco.js's lines by benchmark_races/run_rocco_race.shale), so nothing of the race is known when Roc compiles it: Roc runs at compile time any call whose arguments are all known then. rocco.roc's scene and frame are written as rocco.js's are, its loops as `var` and `while`, so their shapes match.

**The Roc is RC1 for every Roc contestant,** this repo's pin (`roc-version`, `0.1.0_RC1`). Rocco pins the same release: its `scripts/linux/Dockerfile` names `ROC_RELEASE=0.1.0_RC1` (commit 15177e91), so Rocco's Roc needed no syntax changes for it. Rocco's Tour builds with patches of its own on that Roc (`tour/roc-patches/`); this race uses none of them.

## Every asymmetry between the contestants

Named before any number is read:

- **Process start:** each contestant is one process, timed from outside by its wall clock, start to exit, niced, one at a time, never at once. Start-up is in every time: the compiled executable's and Roc's, a few milliseconds each. Not measured on its own here.
- **Sizes:** the compiled program sees ROUNDS, NODES and POINTS as `const`s in the source; Roc gets them as arguments. js-x86 may use the constants (a loop bound known at compile time). This is the races' usual arrangement (nibble and bank have it), chosen so that Roc can't run the race at compile time.
- **Printing:** two lines at the end, once. Negligible.
- **Warm-up:** none for the compiled program or Roc, which are ahead-of-time compiled.
- **node** is no contestant: it left the benchmarks on 2026-12-06 (RACES.md), and node rows and ratios below that date are history. It runs rocco.js once, untimed, as the oracle the outputs are held to.
- **Float type:** doubles in all three (JS numbers; Roc F64). Rocco itself is F32; see the F32 row below.
- **Records:** a Rocco record is an unboxed value in Roc (on the stack or in registers, and in a list's own memory). In JS each `{x, y, z}` is an object on the heap: js-x86 allocates every one and its collector frees them; V8 may take a short-lived one out by escape analysis. That is each language's own way with the same code, and so part of the race, not removable without writing the JS other than as Rocco's code is.
- **Lists:** the JS overwrites the `locals` and `worlds` arrays in place. The Roc writes its lists with `List.set`, in place when the list has one reference. Its first frame copies the locals and the worlds once (each starts out shared with the scene), and no frame after does.
- **Index checks:** every JS array read is checked by the language; Roc's `List.get` is checked and crashes on a miss (`item_at`). Both check.
- **Parent index:** JS `Math.floor((i - 1) / 2)`, Roc `(i - 1) // 2` of a U64. The same numbers.
- **The compilers and their flags:** js-x86's dev build compiles rocco.js with its defaults (it has no flags). Roc is `roc build --opt=speed` (LLVM). Whether LLVM fuses a multiply and an add (FMA) would change the checksum, and the checksums are held equal, so it doesn't.
- **The quaternion normalise** is ours in all three, the same expression in each.

## The first run (2026-11-28, not a verdict)

`shale benchmark_races/run_rocco_race.shale size=small`'s first run, at 300 rounds (since cut to 40), one run of each, on a shared box (load 2.66), master 772514f's compiler:

    300 rounds of 63 nodes and 1000 points; the executable: 71152 bytes; node v22.23.2
    checksum -205615632042
    compiled: 7.59 s, matched
    node: 0.29 s, matched; compiled/node 26.17
    roc: 0.40 s, matched; compiled/roc 18.78

The three checksums agree bit for bit. At 40 rounds the same day (load 3.0), all three matched again (checksum -27649710216): compiled 0.04 s, node 0.10 s, Roc under 0.01 s.

**There is no cliff: the first 300-round run was an outlier.** The sweep below was run under the whole heavy lock (load 1.07 to 1.47), on commit 2e5ee59, with medians of 3 for each contestant and size. Each size's three outputs matched.

| rounds | compiled | node | Roc | compiled a round | node a round | Roc a round | heapstat (compiled) |
|---|---|---|---|---|---|---|---|
| 40 | 42 ms | 86 ms | 2 ms | 1,050 µs | 2,150 µs | 50 µs | 379,613 allocations, 5 collections, 137 pages at most |
| 80 | 73 ms | 134 ms | 3 ms | 912 µs | 1,675 µs | 37 µs | 757,173 allocations, 11 collections, 137 pages |
| 160 | 153 ms | 137 ms | 4 ms | 956 µs | 856 µs | 25 µs | 1,512,293 allocations, 23 collections, 137 pages |
| 320 | 287 ms | 133 ms | 8 ms | 896 µs | 415 µs | 25 µs | 3,022,533 allocations, 47 collections, 137 pages |
| 640 | 572 ms | 179 ms | 14 ms | 893 µs | 279 µs | 21 µs | 6,043,013 allocations, 94 collections, 137 pages |

Every size ends with 4 blocks live (32 bytes asked). Measured, not guessed:

- **The compiled program is linear:** about 0.9 ms a round at every size. Its counted instructions grow 7.98 times from 40 to 320 rounds (242.9 million to 1,937.7 million), for 8 times the rounds. A round is about 9,400 allocations and one collection in every 64,000 allocations. The heap never passes 137 pages. The earlier 7.59 s at 300 rounds is about nine times this sweep's 0.85 s and 0.29 s for the same work. It was a single run without the whole lock, and its cause is not known. A later 300-round run of the same rocco.js, from the restyle's gates, took 0.85 s.
- **Node's warm-up is what changes with size:** 2.15 ms a round at 40 rounds, 0.28 ms at 640. So compiled/node went from 0.5 at 40 rounds to 3.2 at 640, and the gap will be wider at full size.
- **Roc's earlier 0.40 s at 300 rounds was the same outlier:** here it takes 21 to 50 µs a round, about 40 times faster than the compiled program.
- **Where the compiled program's instructions go** (`x86/cost.shale races=<copy> counted=1`, at 40 and at 320 rounds; the two splits agree to the percent). 59% is in the runtime (1,149 million of 1,938 million at 320 rounds), and the collector isn't among its top routines. The top functions at 320 rounds:

  | function | instructions | share |
  |---|---|---|
  | code_5 (the program) | 265.8 M | 13.7% |
  | code_2 (the program) | 217.3 M | 11.2% |
  | runtime_set_property | 173.0 M | 8.9% |
  | runtime_set_property_unshadowed | 127.5 M | 6.6% |
  | runtime_set_property_room | 118.4 M | 6.1% |
  | code_3 (the program) | 114.8 M | 5.9% |
  | runtime_object_entry_next | 92.0 M | 4.8% |
  | runtime_set_property_new | 85.1 M | 4.4% |
  | code_14 (the program) | 75.2 M | 3.9% |
  | runtime_text_equal | 64.6 M | 3.3% |
  | runtime_is_index_key, and its `_digit` | 63.8 M each | 3.3% each |
  | runtime_new_object_alloc_header | 63.3 M | 3.3% |
  | code_10 (the program) | 53.6 M | 2.8% |

  The four `set_property` routines, with `object_entry_next`, `text_equal` and `is_index_key`, are about 41% of everything. That is the cost of building each `{ x, y, z }` and `{ x, y, z, w }` literal key by key, through the general property write. Each key's text is compared with the entries already there, and each key is checked for being an array index. Allocating the headers is 3%, and collecting doesn't show. **The most likely cause of the gap to node and Roc** (from the counts; no fix has been tried) is that js-x86 makes an object literal by general property writes. A literal of known keys could be made at once in a known shape. That is a compiler lane, not this one.

The full size is now 60,000 rounds (about 55 s compiled at 0.9 ms a round), so that it takes about a minute compiled, as the other races do.

## The F32 row

Not built. Rocco's own math is F32; a JS F32 version would need `Math.fround` after every operation, which would mostly measure that conversion. It would be a second, clearly labelled row: the JS with `Math.fround` where Rocco rounds, against the Roc in F32 (Rocco's files as they are). It was left for time.

## Running it

From the repository's root:

    shale benchmark_races/run_rocco_race.shale size=small          # 40 rounds, the checksums checked
    shale benchmark_races/run_rocco_race.shale runs=3              # full size, rung 3's run, the medians
    shale benchmark_races/run_benchmark_ladder.shale race=rocco rung=1  # counted against master's js-x86

benchmark_races/run_rocco_race.shale builds js-x86 and rocco.roc, writes the executable, runs node once, untimed, as the oracle, then the compiled executable and Roc in turn, and holds both outputs to node's: the sizes' line and the checksum. It takes the box's heavy lock, one slot for a single run and the whole box for `runs=` above 1.

## A KavaScript port

The races' compiled contestants are moving to typed KavaScript (benchmark_races/LADDER.md, "Each race's rungs"). On 2026-12-07 a draft port exists, uncommitted; it waits on kava's item loans (kava/LOANS.md, part B), and QUEUE.md tracks it.

**The types it should use, to match rocco.roc** (from the fidelity audit of 2026-12-06):

- Vec3 `{ x: number, y: number, z: number }`, Quat `{ x: number, y: number, z: number, w: number }` and Pose `{ pos: Vec3, rot: Quat }`, Rocco's own shapes.
- The loop counters, NODES, POINTS, ROUNDS and the seed as `i64`. Roc uses U64; kava has no u64, every value is far below 2^53, and the seed's products stay below 2^46.
- The parent's index `(i - 1) // 2` as `divTrunc(i - 1, 2)` on i64, and `j % NODES` on i64.
- `unitOf` as `toNumber(seed) / 1073741823.5 - 1`, and the sum as a `number`.

**The one risk the audit names.** If kava refuses reading a Pose out of an array, flattening Pose into 7 number fields would match Roc's layout but change Rocco's routine signatures. That change would be forced by kava, so it must be disclosed here, not made quietly. The item loans are the fix the port waits for instead. Records stay heap objects with identity in kava (it has no value marker), so the allocation difference stays a forced one (x86/ALLOCATION.md).

**The audit's other findings.** Rocco's math is verbatim and Roc's count is real work: nothing is dead or folded (counted with callgrind, 2,943,522 instructions at 40 rounds, 63 nodes and 1,000 points). Roc is built with AVX2, and LLVM's vectoriser pairs the x and y lanes, so its point loop's 36 float operations take about 27 instructions where scalar code would take about 55 to 60 (inferred): every instruction ratio against Roc should name that. Roc's start-up is 13% of its 40-round count, so a ratio per round, about 39x at the time (inferred), is wider than a whole-run one; compare one-round and 40-round counts per contestant.

**The frame's four steps.** One frame runs:

- **A, spin:** turns each local's rotation by its spin and normalises it. The only state carried from round to round.
- **B, compose:** rebuilds every world pose from the locals, parents first.
- **C, the between loop:** `between` for each node, added to the sum.
- **D, the point loop:** rotate and add for each point, added to the sum.

The flow is A, then B, then C and D side by side; C and D share only the running sum. Roc's instructions a round (counted, 40 rounds):

| step | instructions a round | share |
|---|---|---|
| D, the point loop (49 a point, 1,000 points) | 49,000 | 77% |
| B, compose (67 a node, 62 nodes) | 4,154 | 6% |
| A and C together (168 a node, 63 nodes) | 10,584 | 17% |
| the frame's own overhead | 150 | under 1% |
| a round | 63,900 | |
| start-up and the scene, once | about 388,000 | |

A alone is about 3.5 K and C about 7 K (inferred from their float operations). The race is not split along these steps: both halves would have to keep A and B (with fixed worlds, every round computes the same values and LLVM could collapse the rounds), and two half-sums don't add back to the published checksum bit for bit. The maintainer's rule was to split only at a clean seam, and this isn't one. Counts per step at 1 and 40 rounds, for each contestant, separate C from D without new programs; with Roc twins of the point loop and compose kernels, that is the next analysis once the port exists.

**What the port found in kava, 2026-12-06.** Rocco's port keeps `Pose[]` as rocco.roc keeps `List(Pose)`, a pose a record of a vector and a quaternion. kava refuses an index read of such an array today: ``kava: type: `locals[i]`: an item read of a { pos: { x: number, y: number, z: number }, rot: { x: number, y: number, z: number, w: number } }[] would share the item, which can change: loop with `for (const item of ...)`, where each item is lent in place``. A `for ... of` can't reach a parent's pose (`worlds[(i - 1) / 2]`) or a point's (`worlds[j % NODES]`). Kava has a rule for this read decided but not built (kava/LANGUAGE.md, section 3, "Index reads of arrays and records"). The port waits for that rule rather than splitting the poses into parallel arrays, so rocco.js stays the contestant until then. Nothing else in the port was refused: the seed, the sizes and the counters are `i64` (Roc's U64), and the parent's index is `divTrunc(i - 1, 2)`, Roc's `//`.
