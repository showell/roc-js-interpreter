// The one-process bench of wasm's rungs 2 and 3 (wasm/SPLIT.md, "The
// benchmarks"; benchmark_races/LADDER.md): a program's WebAssembly module, from
// js-to-wasm, timed warm in node, with the program's own JavaScript run
// once, untimed, as the oracle its output is held to. node's JavaScript is
// no contestant (RACES.md, 2026-12-06): node is the module's host here,
// not an opponent.
//
//   node [--liftoff-only | --no-liftoff] wasm/bench.mjs <file.wasm> <file.js> [runs] [warmups]
//
// The module is compiled and instantiated once, with wasm/host_imports.mjs's
// `wasi_kept`, a WASI `fd_write` that keeps what the module prints, and its
// `main` called once a run; the JavaScript is made a
// function once (`new Function("console", text)`) and called once, before
// the module's runs, with a `console` whose `log` keeps the line. So a run
// is the module's work alone, and what V8 learned in one run (its tier-up,
// its feedback) serves the next, as it would in a longer program.
//
// The module runs `warmups` times (default 2), then `runs` times (default
// 5). Each run is timed by process.hrtime (wall) and process.cpuUsage (user
// and system, this process's). The first run is reported apart, since it
// pays for compiling: V8 compiles the module with Liftoff, its baseline
// compiler, at once, and tiers a hot function up to TurboFan as it runs.
// The warm-up runs are left out of the medians. Every run's output must be
// the JavaScript's, or the bench stops with exit 1 before it reports.
//
// The tier the module's medians measured is said from node's own flags:
// with none, Liftoff then TurboFan on tier-up (after the warm-ups, its hot
// functions are most often TurboFan's); `--no-liftoff` is TurboFan from the
// start; `--liftoff-only` is Liftoff alone, never tiered up. node exposes no
// tier a function is in without --allow-natives-syntax, so the bench says
// what it asked for, not what it saw.
//
// The report is a line a field, `name<TAB>value`, for wasm/bench.shale:
// `tier`, `runs`, `wasm_first_wall_ms`, `wasm_first_cpu_ms`, `wasm_wall_ms`,
// `wasm_cpu_ms` (the medians), and `output`, the lines the program printed.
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

// The oracle: the JavaScript's output, from one run, untimed.
printed = [];
program(console_kept);
const wanted = printed.join("");

// One run of the module: its wall and CPU time in milliseconds, and its
// output.
function timed() {
  printed = [];
  const cpu = process.cpuUsage();
  const start = process.hrtime.bigint();
  instance.exports.main();
  const wall = Number(process.hrtime.bigint() - start) / 1e6;
  const used = process.cpuUsage(cpu);
  return { wall, cpu: (used.user + used.system) / 1000, out: printed.join("") };
}

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
}

const seen = [];
for (let i = 0; i < warmups + runs; i++) seen.push(timed());

for (const [i, run] of seen.entries()) {
  if (run.out !== wanted) {
    process.stderr.write(`bench: the module's run ${i + 1} printed ${JSON.stringify(run.out)}, the JavaScript's ${JSON.stringify(wanted)}\n`);
    process.exit(1);
  }
}

const fixed = (x) => x.toFixed(3);
const lines = [["tier", tier()], ["runs", `${runs} after ${warmups} warm-up`]];
const kept = seen.slice(warmups);
lines.push(["wasm_first_wall_ms", fixed(seen[0].wall)]);
lines.push(["wasm_first_cpu_ms", fixed(seen[0].cpu)]);
lines.push(["wasm_wall_ms", fixed(median(kept.map((run) => run.wall)))]);
lines.push(["wasm_cpu_ms", fixed(median(kept.map((run) => run.cpu)))]);
lines.push(["output", JSON.stringify(wanted)]);
process.stdout.write(lines.map(([name, value]) => `${name}\t${value}\n`).join(""));
