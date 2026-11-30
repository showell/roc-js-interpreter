// A .cpuprofile's self time by function, the top 15, each with its share:
//
//   node wasm/profile_summary.mjs PROFILE.cpuprofile
//   node wasm/profile_summary.mjs PROFILE.cpuprofile wasm
//
// With `wasm`, the module's functions alone, each share of the module's
// time (frame_profile.shale's `prof=1` prints that one). A wasm function
// with no name in the name section (wasm/roc/Names.roc names the program's
// codes, not the runtime's routines) is `wasm-function[N]`.

import { readFileSync } from "node:fs";

const [path, only] = process.argv.slice(2);
const profile = JSON.parse(readFileSync(path, "utf8"));
const self = new Map();
const by_id = new Map(profile.nodes.map((n) => [n.id, n]));
const deltas = profile.timeDeltas;
let total = 0;
for (let i = 0; i < profile.samples.length; i++) {
	const node = by_id.get(profile.samples[i]);
	const in_wasm = node.callFrame.url.endsWith(".wasm") || node.callFrame.url.startsWith("wasm");
	if (only === "wasm" && !in_wasm) continue;
	const name = (node.callFrame.functionName || "(anonymous)") + (in_wasm && only !== "wasm" ? " [wasm]" : "");
	const dt = deltas[i] || 0;
	self.set(name, (self.get(name) || 0) + dt);
	total += dt;
}
const rows = [...self.entries()].sort((a, b) => b[1] - a[1]).slice(0, 15);
for (const [name, us] of rows) console.log((100 * us / total).toFixed(1).padStart(5) + "%  " + (us / 1000).toFixed(0).padStart(6) + " ms  " + name);
console.log((only === "wasm" ? "wasm total " : "total ") + (total / 1000).toFixed(0) + " ms");
