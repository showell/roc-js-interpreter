// Queens' wasm module, through the page's own side (queens_wasm.js), held
// to queens.js, under node and in wasm.html. queens_wasm_check.shale runs
// it after compiling the module and holding its own run to queens.kava's:
//
//   node canvas/queens/queens_wasm_check.mjs MODULE.wasm
//
// 1. It writes queens_wasm_module.js beside wasm.html: the module as
//    base64, so the page opens from a file with no server, and the
//    KavaScript it was compiled from, for the page's source view
//    (../campfire/source_view.js).
// 2. At each of kava_oracle.mjs's values of t, the state queens_wasm.js
//    makes from the module's numbers (event_at(t), board_at(t), and the
//    plan's solutions and families) must be queens.js's own exactly, as
//    JSON, and so must queens.js's frame, hud, strip and ledger drawn from
//    it, at 960 by 540.
// 3. It opens wasm.html in headless Chromium and pauses it at a few t,
//    and holds its canvas pixels and text, drawn from the module's state, to
//    the same page drawn from queens.js's own search (wasm_boot.js keeps it
//    as `js_state`). Anything wasm.html throws or prints to its error line
//    fails the run, and the page must say what of it is KavaScript. Its
//    source view must open on queens.kava with its four cost claims named,
//    pause the animation, and close again.
// The last line is `queens_wasm_check: ...`, or it exits 1 saying what differed.

import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { withBrowser, tab, load, evaluate, sleep } from "../../tools/chromium.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const repo_root = join(here, "..", "..");
const [module_path] = process.argv.slice(2);
if (!module_path) {
	console.error("usage: node canvas/queens/queens_wasm_check.mjs MODULE.wasm");
	process.exit(2);
}
const bytes = readFileSync(module_path);
// The module's source, in the order queens_wasm_check.shale compiles it.
const KAVA_SOURCE = [
	{ name: "math.kava", path: "../../kava/lib/math.kava" },
	{ name: "queens.kava", path: "queens.kava", main: true },
	{ name: "queens_wasm.kava", path: "queens_wasm.kava" },
	{ name: "queens_state_check.kava", path: "queens_state_check.kava" },
].map((f) => ({ name: f.name, repo: relative(repo_root, join(here, f.path)), main: f.main === true, text: readFileSync(join(here, f.path), "utf8") }));
writeFileSync(join(here, "queens_wasm_module.js"), "// Written by queens_wasm_check.mjs from queens_wasm.kava's module; not kept in git.\nvar QUEENS_WASM_BASE64 = \"" + bytes.toString("base64") + "\";\nvar KAVA_SOURCE = " + JSON.stringify(KAVA_SOURCE) + ";\n");

const read = (name) => readFileSync(join(here, name), "utf8");
const core = read("../campfire/math.js") + "\n" + read("queens.js");
// queens.js alone, its own search; and queens.js over the module's state.
const js = new Function(core + "\nreturn { event_at, board_at, plan, frame, hud, strip, ledger };")();
const over_module = new Function("bytes", "say", core + "\n" + read("queens_wasm.js") + `
	return (async () => {
		const state = await queens_wasm(bytes, say);
		event_at = state.event_at;
		board_at = state.board_at;
		plan = state.plan;
		return { event_at, board_at, plan, frame, hud, strip, ledger };
	})();`);

let said = "";
const wasm = await over_module(bytes, (text) => { said += text; });
// The module's own run prints its check lines; anything else is a trap's.
const unsaid = () => said.split("\n").filter((l) => l !== "" && !l.startsWith("t=") && !l.startsWith("plan ")).join("\n");
let wrong = 0;
let compared = 0;

function same(what, want, got) {
	compared++;
	if (want !== got) {
		let at = 0;
		while (at < want.length && want[at] === got[at]) at++;
		console.log("FAIL " + what + ": queens.js " + want.slice(Math.max(0, at - 40), at + 80) + "\n  the module " + got.slice(Math.max(0, at - 40), at + 80));
		wrong++;
	}
}

// queens.js's events carry a solution's fields only on a solution, and
// `earlier_cols` only there: compared on the fields the drawing reads.
function event_shown(e) {
	const solution = e.kind === "solution";
	return JSON.stringify({
		kind: e.kind, row: e.row, from: e.from, to: e.to, before: e.before, after: e.after,
		start: e.start, dur: e.dur, speed: e.speed, snap: e.snap, victory: e.victory,
		solutions: e.solutions, backtracks: e.backtracks, dead_ends: e.dead_ends,
		number: solution ? e.number : 0, family: solution ? e.family : 0, earlier: solution ? e.earlier : -1, turn: solution ? e.turn : 0,
		earlier_cols: solution ? e.earlier_cols : null,
	});
}

function board_shown(B) {
	return JSON.stringify({ index: B.at.index, u: B.at.u, local: B.at.local, looped: B.at.looped, queens: B.queens, columns: B.columns });
}

const TIMES = [0, 2, 5, 9, 14, 21, 30, 38, 41, 44, 47, 52, 58, 66, 70, 75, 90, 110, 130, 170, 175.5, 200];
same("the solutions", JSON.stringify(js.plan().solutions), JSON.stringify(wasm.plan().solutions));
same("the families' count", String(js.plan().family_count), String(wasm.plan().family_count));
for (const t of TIMES) {
	const want = js.board_at(t);
	const got = wasm.board_at(t);
	same("the event at " + t, event_shown(want.at.event), event_shown(got.at.event));
	same("the board at " + t, board_shown(want), board_shown(got));
	same("frame(" + t + ")", JSON.stringify(js.frame(t, 960, 540)), JSON.stringify(wasm.frame(t, 960, 540)));
	same("hud(" + t + ")", JSON.stringify(js.hud(t)), JSON.stringify(wasm.hud(t)));
	same("strip(" + t + ")", JSON.stringify(js.strip(t)), JSON.stringify(wasm.strip(t)));
	same("ledger(" + t + ")", JSON.stringify(js.ledger(t)), JSON.stringify(wasm.ledger(t)));
}
console.log("queens.js drawn from the module's state is queens.js: " + (compared - wrong) + " of " + compared + " at " + TIMES.length + " values of t");

// The page, at a few t, drawn from the module and from queens.js's own search.
const PAGE_TIMES = [5, 44, 75];
const look = `(() => {
	const d = g.getImageData(0, 0, canvas.width, canvas.height).data;
	let h = 2166136261;
	for (let i = 0; i < d.length; i++) h = Math.imul(h ^ d[i], 16777619) >>> 0;
	const text = (id) => document.getElementById(id).textContent;
	return { h: h >>> 0, size: canvas.width + "x" + canvas.height, words: [text("strip"), text("solutions"), text("backtracks"), text("speed"), text("caption"), text("strap-title"), text("strap-line"), document.getElementById("ledger-list").children.length].join(" | ") };
})()`;
await withBrowser(async (link) => {
	const page = await tab(link, { width: 1200, height: 700 });
	await load(link, page, pathToFileURL(join(here, "wasm.html")).href);
	for (let i = 0; i < 100 && !(await evaluate(page, "typeof tick === 'function'")); i++) await sleep(100);
	const note = await evaluate(page, "document.getElementById('note').textContent");
	if (!note.startsWith("The backtracking search and its timing are KavaScript compiled to wasm")) { console.log("FAIL the page's note: " + note); wrong++; }
	// The source view: the link opens it on queens.kava, its cost claims
	// named above the text, the animation paused behind it; its button
	// closes it and the animation runs again.
	const source = await evaluate(page, `(() => {
		document.getElementById("source-link").click();
		const v = document.getElementById("source-view");
		const r = { shown: v.style.display !== "none", paused_open: paused,
			files: [...v.querySelectorAll(".files button")].map((b) => b.textContent).join(","),
			on: v.querySelector(".files button.on").textContent,
			claims: [...v.querySelectorAll(".claims a")].map((a) => a.textContent),
			lines: v.querySelectorAll("pre .ln").length };
		v.querySelector("header button").click();
		r.closed = v.style.display === "none";
		r.paused_after = paused;
		return r;
	})()`);
	const want_files = "math.kava,queens.kava,queens_wasm.kava,queens_state_check.kava";
	const want_lines = read("queens.kava").split("\n").length;
	if (!source.shown || !source.paused_open || !source.closed || source.paused_after || source.files !== want_files || source.on !== "queens.kava" || source.lines !== want_lines || source.claims.length !== 4 || source.claims[0] !== "is_safe: cost linear(row)") {
		console.log("FAIL the source view: " + JSON.stringify(source));
		wrong++;
	} else {
		console.log("the source view: " + source.files + "; queens.kava's " + source.lines + " lines, its cost claims " + source.claims.join(", ") + "; closing it runs the animation again");
	}
	const drawn = {};
	for (const source of ["wasm", "js"]) {
		if (source === "js") await evaluate(page, "event_at = js_state.event_at; board_at = js_state.board_at; plan = js_state.plan;");
		drawn[source] = [];
		for (const t of PAGE_TIMES) {
			await evaluate(page, "paused = true; clock = " + t + "; ledger_list.textContent = ''; ledger_shown = 0;");
			await sleep(400);
			drawn[source].push(await evaluate(page, look));
		}
		if (source === "wasm") {
			const error_text = await evaluate(page, "document.getElementById('error').textContent");
			if (error_text !== "") { console.log("FAIL wasm.html's error line: " + error_text); wrong++; }
		}
	}
	for (const e of page.thrown) { console.log("FAIL wasm.html threw: " + e); wrong++; }
	PAGE_TIMES.forEach((t, i) => {
		const want = drawn.js[i];
		const got = drawn.wasm[i];
		if (want.h !== got.h || want.words !== got.words || got.size !== "960x540") {
			console.log("FAIL page t=" + t + ": from queens.js " + want.size + " " + want.h.toString(16) + " " + want.words + "\n  from the module " + got.size + " " + got.h.toString(16) + " " + got.words);
			wrong++;
		} else {
			console.log("page t=" + t + ": the canvas (" + got.size + ") and text drawn from the module are those drawn from queens.js (" + got.h.toString(16) + ")");
		}
	});
	console.log("the page's note: " + note);
});

if (unsaid() !== "") { console.log("FAIL the module wrote: " + unsaid()); wrong++; }
if (wrong > 0) {
	console.log("queens_wasm_check: " + wrong + " differences");
	process.exit(1);
}
console.log("queens_wasm_check: queens.js drawn from the module's search is queens.js, under node and in wasm.html at t=" + PAGE_TIMES.join(", "));
