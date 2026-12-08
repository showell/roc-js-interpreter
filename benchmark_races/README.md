# benchmark_races/: the races against Roc

Each race holds this repository's compiled KavaScript (or JavaScript) to a
Roc port of the same program, timed on this box. Where each race stands is
[RACES.md](../RACES.md), at the repository's root; how a timing is taken,
rung by rung, is [LADDER.md](LADDER.md). The races are not gates: the
default gates run only `test_timing_rules.shale` from here.

The programs are not here: the KavaScript contestants are in
benchmark_kava_programs/ and the Roc ones in benchmark_roc_programs/.

## The scripts

Each runs from the repository's root, and its header says its arguments.

| script | the race |
|---|---|
| `shale benchmark_races/run_fib_race.shale` | fib: F(N) in big integers |
| `shale benchmark_races/run_bank_race.shale` | bank: a ledger's transfers |
| `shale benchmark_races/run_nibble_race.shale` | nibble: the Nibble machine |
| `shale benchmark_races/run_city_race.shale` | city: a little city's rounds |
| `shale benchmark_races/run_squares_race.shale` | squares: seeded maps, wasm against wasm |
| `shale benchmark_races/run_rocco_race.shale` | rocco: a frame's 3D math |
| `shale benchmark_races/run_text_race.shale` | text: text layout over a corpus |
| `shale benchmark_races/run_build_race.shale` | the build race: source in, executable out |
| `shale benchmark_races/run_benchmark_ladder.shale` | the ladder's rungs over the races (its key for the text race is `textrace`) |
| `shale benchmark_races/measure_squares_scaling.shale` | whether either squares solution grows faster than its algorithm |
| `shale benchmark_races/test_timing_rules.shale` | the timing's rules held to planted numbers |

## The folders and the libraries

Each race's folder (fib/, bank/, nibble/, city/, squares/, rocco/, text/,
build_race/) holds its README and its data: the JavaScript port, the
oracle that checks an answer, the squares programs.

The scripts sit here, not in their race's folder, because a Shale `use`
names a library beside its script or below it, never through `..`. The
libraries beside them:

- `pinned_runs_and_box_health.shale`: a contestant's timed run pinned to
  core 1, and the box's health around it;
- `timing_rules.shale`: the order, spread and manifest a timing keeps;
- `wasm_contestants.shale`: a race's two wasm contestants.

What they share with x86/'s scripts (the driver's run, the executables
written, the heavy lock) is the repository's prelude's,
.shale/prelude.shale.
