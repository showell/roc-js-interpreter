// The page's side of wasm/README.md's "The browser's calling convention",
// for queens' module (math.kava, queens.kava and queens_wasm.kava): the
// core's frame, hud, strip, ledger and layout, answered from the module, so
// driver.js runs over it as it runs over queens.js. A plain script, so
// wasm.html loads it and the check under node reads it the same way.
//
//   const core = await queens_wasm(bytes, (text) => ...);
//   core.frame(t, w, h); core.hud(t); core.strip(t); core.ledger(t); core.layout(w, h, 8);
//
// The module crosses numbers alone (queens_wasm.kava's header says which);
// the words of the caption, the strap and the strip are written here, as
// queens.js writes them. `say(text)` hears what the module writes.

function QueensExit(code) {
	this.code = code;
}

async function queens_wasm(bytes, say) {
	let memory = null;
	const wasi = {
		fd_write(fd, iovs, count, written) {
			const view = new DataView(memory.buffer);
			let text = "";
			let total = 0;
			for (let i = 0; i < count; i++) {
				const at = view.getUint32(iovs + 8 * i, true);
				const length = view.getUint32(iovs + 8 * i + 4, true);
				text += new TextDecoder().decode(new Uint8Array(memory.buffer, at, length));
				total += length;
			}
			view.setUint32(written, total, true);
			say(text);
			return 0;
		},
		proc_exit(code) {
			throw new QueensExit(code);
		},
	};
	const { instance } = await WebAssembly.instantiate(bytes, { wasi_snapshot_preview1: wasi });
	const exports = instance.exports;
	memory = exports.memory;
	// The program's top level makes the plan, once; every call after it
	// starts the heap again past it.
	exports._start();
	const base = exports.heap.value;

	// An export's answer, a number[], copied out of the module's memory.
	function call(name, ...args) {
		exports.heap.value = base;
		const boxed = exports[name](...args);
		const record = Number(boxed & 0xffffffffn);
		const view = new DataView(memory.buffer);
		const length = Number(view.getBigUint64(record, true));
		const at = view.getUint32(record + 16, true);
		return Array.from(new Float64Array(memory.buffer, at, length));
	}

	const KINDS = ["intro", "place", "stuck", "advance", "remove", "solution", "final"];
	const STATES = ["set", "empty", "changing", "stuck", "solved", "won"];
	const TURN_NAMES = ["the same", "a quarter turn of", "a half turn of", "three quarter turns of", "the mirror of", "the upside-down of", "the diagonal mirror of", "the other diagonal mirror of"];
	const solutions = [];
	const columns = call("solution_columns");
	for (let k = 0; k < columns.length; k += 8) solutions.push(columns.slice(k, k + 8));

	function frame(t, w, h) {
		const s = call("frame_stream", t, w, h);
		const polys = [];
		let k = 0;
		while (k < s.length) {
			const n = s[k];
			polys.push({ pts: s.slice(k + 6, k + 6 + n), r: s[k + 1], g: s[k + 2], b: s[k + 3], a: s[k + 4], add: s[k + 5] });
			k += 6 + n;
		}
		return polys;
	}

	function layout(w, h) {
		const L = call("layout_numbers", w, h);
		return { left: L[0], top: L[1], sq: L[2], side: L[3], panel: { x: L[4], y: L[5], w: L[6], h: L[7] } };
	}

	function square_name(col, row) {
		return "abcdefgh".charAt(col) + String(row + 1);
	}

	function speed_text(s) {
		if (s < 10) return "×" + String(Math.round(s * 10) / 10);
		return "×" + String(Math.round(s));
	}

	function hud(t) {
		const v = call("hud_numbers", t);
		const kind = KINDS[v[7]];
		const row = v[8];
		const to = v[9];
		const earlier = v[12];
		const family_count = v[16];
		let caption = "";
		if (kind === "intro") caption = "One queen a row, none attacking another. Squares under attack are skipped.";
		if (kind === "place") caption = "Queen " + String(row + 1) + " takes the first safe square in its row, " + square_name(to, row) + ".";
		if (kind === "stuck") caption = "Row " + String(row + 1) + " has no safe square. Stuck: back up.";
		if (kind === "advance") caption = "Queen " + String(row + 1) + " moves on to its next safe square, " + square_name(to, row) + ".";
		if (kind === "remove") caption = "Queen " + String(row + 1) + " has no safe square left, so it comes off; the queen below moves on.";
		if (kind === "solution") caption = "Eight queens, none attacking. The search goes on from here.";
		let title = "";
		let line = "";
		if (kind === "intro") { title = "EIGHT QUEENS"; line = "every solution, by backtracking"; }
		if (kind === "stuck") { title = "STUCK"; line = "row " + String(row + 1) + ": nowhere safe"; }
		if (kind === "solution") {
			if (earlier < 0) line = "a new family, " + String(v[11]) + " of " + String(family_count);
			else line = TURN_NAMES[v[13]] + " #" + String(earlier + 1);
			if (v[14] === 1) line = "the first one! family 1 of " + String(family_count);
			title = "SOLUTION " + String(v[10]) + " OF 92";
		}
		if (kind === "final") { title = "ALL 92"; line = String(family_count) + " families, " + String(v[1]) + " backtracks"; }
		return {
			solutions: v[0],
			of: 92,
			backtracks: v[1],
			dead_ends: v[2],
			speed: speed_text(v[3]),
			fast: v[4],
			caption: caption,
			caption_alpha: v[5],
			strap: { title: title, line: line, alpha: v[6] },
		};
	}

	function strip(t) {
		const v = call("strip_numbers", t);
		const cells = [];
		for (let k = 0; k < v.length; k += 2) {
			const col = v[k];
			const state = STATES[v[k + 1]];
			let text = col >= 0 ? String(col + 1) : "_";
			if (state === "stuck") text = "×";
			cells.push({ text: text, state: state });
		}
		return { cells: cells, text: cells.map((c) => c.text).join(" ") };
	}

	function bits3(col) {
		return String(Math.floor(col / 4)) + String(Math.floor(col / 2) % 2) + String(col % 2);
	}

	function ledger(t) {
		const v = call("ledger_numbers", t);
		const lines = [];
		for (let k = 0; k < v[0]; k++) {
			const groups = solutions[k].map((c) => bits3(c));
			const number = (k < 9 ? "#0" : "#") + String(k + 1);
			lines.push({ number: number, groups: groups, text: number + " " + groups.join(" ") });
		}
		return {
			header: "Each queen's column, 0 to 7, in 3 bits, bottom row first: 24 bits a solution.",
			lines: lines,
			flash: v[1],
			colour: v[2] === 1 ? "green" : "gold",
		};
	}

	return { frame, hud, strip, ledger, layout };
}
