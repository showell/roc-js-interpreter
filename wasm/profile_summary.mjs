// A .cpuprofile's self time by function, the top 15, each with its share:
//
//   node wasm/profile_summary.mjs PROFILE.cpuprofile
//
// A wasm function with no name section is `wasm-function[N]` (code k of a
// js-to-wasm module is function 2 + k).

import { readFileSync } from "node:fs";

const profile = JSON.parse(readFileSync(process.argv[2], "utf8"));
const self = new Map();
const by_id = new Map(profile.nodes.map((n) => [n.id, n]));
const deltas = profile.timeDeltas;
let total = 0;
for (let i = 0; i < profile.samples.length; i++) {
	const node = by_id.get(profile.samples[i]);
	const name = (node.callFrame.functionName || "(anonymous)") + (node.callFrame.url.endsWith(".wasm") || node.callFrame.url.startsWith("wasm") ? " [wasm]" : "");
	const dt = deltas[i] || 0;
	self.set(name, (self.get(name) || 0) + dt);
	total += dt;
}
const rows = [...self.entries()].sort((a, b) => b[1] - a[1]).slice(0, 15);
for (const [name, us] of rows) console.log((100 * us / total).toFixed(1).padStart(5) + "%  " + (us / 1000).toFixed(0).padStart(6) + " ms  " + name);
console.log("total " + (total / 1000).toFixed(0) + " ms");
