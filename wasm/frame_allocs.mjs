// The corner kick's frame's allocations, counted by call site: corner.kava
// (behind the math, font and scene libraries) written by kava's strip mode,
// its record literals, array literals and pushes counted by the function
// they are written in, over one frame(t). The wasm module runs the same
// code, so each record literal is a runtime.object_new there, each array
// literal a runtime.array_new, and each pushed item a runtime.array_push.
// frame_allocs.shale runs it:
//
//   node wasm/frame_allocs.mjs STRIP.js [t]
//
// The counts are by text, so a literal kava writes in a loop counts once a
// pass, as the module allocates it.

import { readFileSync } from "node:fs";

const [path, t_arg] = process.argv.slice(2);
const T = t_arg === undefined ? 7.1 : Number(t_arg);
let text = readFileSync(path, "utf8").replace(/\nmain\(\);\s*$/, "\n");

const records = {};
const arrays = {};
const pushes = {};
const calls = {};
const bump = (m, k, n) => { m[k] = (m[k] || 0) + n; };

let fn = "(top)";
const lines = text.split("\n").map((line) => {
	const head = /^function (\w+)\(/.exec(line);
	if (head) fn = head[1];
	else if (/^\S/.test(line) && !/^}/.test(line)) fn = "(top)";
	const at = JSON.stringify(fn);
	let out = line;
	if (head) out = out.replace(/^(function \w+\([^)]*\)\s*\{)/, "$1 __call(" + at + ");");
	// A record literal: `{ name: `, after something that starts a value.
	out = out.replace(/(^|[=(,?:\[]\s*|return\s+)\{ (\w+): /g, "$1__rec(" + at + ") || { $2: ");
	// An array literal, after the same.
	out = out.replace(/(^|[=(,?:]\s*|return\s+)\[/g, "$1__arr(" + at + ") || [");
	out = out.replace(/\.push\(/g, ".__push(" + at + ")(");
	return out;
});

let counting = false;
globalThis.__call = (f) => { if (counting) bump(calls, f, 1); };
globalThis.__rec = (f) => { if (counting) bump(records, f, 1); return 0; };
globalThis.__arr = (f) => { if (counting) bump(arrays, f, 1); return 0; };
Object.defineProperty(Array.prototype, "__push", {
	value: function (f) {
		return (...items) => { if (counting) bump(pushes, f, items.length); return this.push(...items); };
	},
});

const { frame, scratch_lengths } = new Function(lines.join("\n") + "\nreturn { frame, scratch_lengths: () => [VIEW_X.length, CLIP_X.length] };")();
frame(T);
counting = true;
const polys = frame(T);
counting = false;

// node grows a list written past its end, where wasm traps: the scratch
// lists must be the lengths kava/lib/view.kava made them.
const [view_length, clip_length] = scratch_lengths();
if (view_length !== 64 || clip_length !== 128) throw new Error("emit_polygon's scratch grew to " + view_length + " and " + clip_length);

const total = (m) => Object.values(m).reduce((a, b) => a + b, 0);
const names = new Set([...Object.keys(records), ...Object.keys(arrays), ...Object.keys(pushes)]);
const rows = [...names].map((f) => ({ f, rec: records[f] || 0, arr: arrays[f] || 0, push: pushes[f] || 0, calls: calls[f] || 0 }));
rows.sort((a, b) => (b.rec + b.arr + b.push) - (a.rec + a.arr + a.push));
console.log("frame(" + T + "): " + polys.length + " polygons; records " + total(records) + ", arrays " + total(arrays) + ", pushed items " + total(pushes));
console.log("function                     records   arrays   pushed    calls");
for (const r of rows.slice(0, 25)) {
	console.log(r.f.padEnd(26) + String(r.rec).padStart(10) + String(r.arr).padStart(9) + String(r.push).padStart(9) + String(r.calls).padStart(9));
}
