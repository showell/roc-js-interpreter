// The one-process bench of wasm's rungs 2 and 3 (wasm/SPLIT.md, "The
// benchmarks"; x86/LADDER.md): a program's WebAssembly module, from
// js-to-wasm, and the program's own JavaScript, run in one node, so one
// engine runs both and the gap between them is our code against V8's.
//
//   node [--liftoff-only | --no-liftoff] wasm/bench.mjs <file.wasm> <file.js> [runs] [warmups]
//
// The module is compiled and instantiated once, with wasm/host_imports.mjs's
// `wasi_kept`, a WASI `fd_write` that keeps what the module prints, and its
// `main` called once a run; the JavaScript is made a
// function once (`new Function("console", text)`) and called once a run,
// with a `console` whose `log` keeps the line. So a run is the program's
// work alone, and what V8 learned in one run (its tier-up, its feedback)
// serves the next, as it would in a longer program.
//
// The two are run alternately, the module first: `warmups` runs each
// (default 2), then `runs` each (default 5). Each run is timed by
// process.hrtime (wall) and process.cpuUsage (user and system, this
// process's). The first run of each is reported apart, since it pays for
// compiling: V8 compiles the module with Liftoff, its baseline compiler,
// at once, and tiers a hot function up to TurboFan as it runs; the
// JavaScript starts in Ignition and goes up through Sparkplug and Maglev to
// TurboFan. The warm-up runs are left out of the medians. Every run's output
// must be the first's, and the module's must be the JavaScript's, or the
// bench stops with exit 1 before it reports.
//
// The tier the module's medians measured is said from node's own flags:
// with none, Liftoff then TurboFan on tier-up (after the warm-ups, its hot
// functions are most often TurboFan's); `--no-liftoff` is TurboFan from the
// start; `--liftoff-only` is Liftoff alone, never tiered up. node exposes no
// tier a function is in without --allow-natives-syntax, so the bench says
// what it asked for, not what it saw.
//
// The report is a line a field, `name<TAB>value`, for wasm/bench.shale:
// `tier`, `runs`, then for `wasm` and `js` each `<who>_first_wall_ms`,
// `<who>_first_cpu_ms`, `<who>_wall_ms`, `<who>_cpu_ms` (the medians),
// then `ratio_cpu`, wasm's median CPU over the JavaScript's, and `output`,
// the lines the program printed.
import { readFileSync } from "node:fs";
import { format } from "node:util";
import { wasi_kept } from "./host_imports.mjs";

const [wasm_path, js_path, runs_said, warmups_said] = process.argv.slice(2);
if (wasm_path === undefined || js_path === undefined) {
  process.stderr.write("usage: node wasm/bench.mjs <file.wasm> <file.js> [runs] [warmups]\n");
  process.exit(2);
}
const runs = Number(runs_said ?? 5);
const warmups = Number(warmups_said ?? 2);
if (!(Number.isInteger(runs) && runs >= 1 && Number.isInteger(warmups) && warmups >= 1)) {
  process.stderr.write("bench: runs and warmups are whole numbers, at least 1\n");
  process.exit(2);
}

function tier() {
  const flags = process.execArgv;
  if (flags.includes("--liftoff-only")) return "liftoff-only";
  if (flags.includes("--no-liftoff")) return "turbofan (--no-liftoff)";
  return "liftoff then turbofan (tier-up)";
}

// The output of the run under way, for the imports and the console.
let printed = [];
const decoder = new TextDecoder();
let memory = null;
const module = new WebAssembly.Module(readFileSync(wasm_path));
const instance = new WebAssembly.Instance(
  module,
  wasi_kept(
    (bytes) => printed.push(decoder.decode(bytes, { stream: true })),
    () => memory,
  ),
);
memory = instance.exports.memory;
const program = new Function("console", readFileSync(js_path, "utf8"));
const console_kept = { log: (...items) => printed.push(`${format(...items)}\n`) };

const contestants = {
  wasm: () => instance.exports.main(),
  js: () => program(console_kept),
};

// One run of `who`: its wall and CPU time in milliseconds, and its output.
function timed(who) {
  printed = [];
  const cpu = process.cpuUsage();
  const start = process.hrtime.bigint();
  contestants[who]();
  const wall = Number(process.hrtime.bigint() - start) / 1e6;
  const used = process.cpuUsage(cpu);
  return { wall, cpu: (used.user + used.system) / 1000, out: printed.join("") };
}

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
}

const seen = { wasm: [], js: [] };
for (let i = 0; i < warmups + runs; i++) {
  for (const who of ["wasm", "js"]) seen[who].push(timed(who));
}

const wanted = seen.js[0].out;
for (const who of ["wasm", "js"]) {
  for (const [i, run] of seen[who].entries()) {
    if (run.out !== wanted) {
      process.stderr.write(`bench: ${who}'s run ${i + 1} printed ${JSON.stringify(run.out)}, the JavaScript's first ${JSON.stringify(wanted)}\n`);
      process.exit(1);
    }
  }
}

const fixed = (x) => x.toFixed(3);
const lines = [["tier", tier()], ["runs", `${runs} after ${warmups} warm-up`]];
const medians = {};
for (const who of ["wasm", "js"]) {
  const kept = seen[who].slice(warmups);
  medians[who] = median(kept.map((run) => run.cpu));
  lines.push([`${who}_first_wall_ms`, fixed(seen[who][0].wall)]);
  lines.push([`${who}_first_cpu_ms`, fixed(seen[who][0].cpu)]);
  lines.push([`${who}_wall_ms`, fixed(median(kept.map((run) => run.wall)))]);
  lines.push([`${who}_cpu_ms`, fixed(medians[who])]);
}
lines.push(["ratio_cpu", fixed(medians.wasm / medians.js)]);
lines.push(["output", JSON.stringify(wanted)]);
process.stdout.write(lines.map(([name, value]) => `${name}\t${value}\n`).join(""));
