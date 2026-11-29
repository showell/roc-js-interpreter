// The page's side of wasm/README.md's "The browser's calling convention",
// for queens' module (math.kava, queens.kava, queens_wasm.kava): the
// search and its timing, answered by the module as numbers and made back
// into what queens.js's drawing reads, `event_at(t)`, `board_at(t)` and
// `plan()`. queens_wasm.kava's header has the numbers' layout. A plain
// script, so wasm.html loads it and the check under node reads it alike.
//
//   const state = await queens_wasm(bytes, (text) => ...);
//   state.event_at(t); state.board_at(t); state.plan();
//
// `say(text)` hears what the module writes: its own run's check lines
// (`t=...`, `plan ...`) and, after a trap, the trap's message. `story()`,
// the drawing's knobs, is queens.js's, loaded before this.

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
	const made = call("plan_numbers");
	const solutions = [];
	for (let k = 0; k < made[1]; k++) solutions.push(made.slice(2 + 8 * k, 10 + 8 * k));
	const the_plan = { story: story(), solutions: solutions, family_count: made[0] };

	function board_at(t) {
		const v = call("state_numbers", t);
		let k = 20;
		function counted() {
			const n = v[k];
			const items = v.slice(k + 1, k + 1 + n);
			k += 1 + n;
			return items;
		}
		const before = counted();
		const after = counted();
		const earlier_cols = counted();
		const event = {
			kind: KINDS[v[4]], row: v[5], from: v[6], to: v[7], before: before, after: after,
			start: v[8], dur: v[9], speed: v[10], snap: v[11] === 1, victory: v[12] === 1,
			solutions: v[13], backtracks: v[14], dead_ends: v[15],
			number: v[16], family: v[17], earlier: v[18], turn: v[19],
			earlier_cols: earlier_cols.length > 0 ? earlier_cols : null,
		};
		const columns = v.slice(k, k + 8);
		k += 8;
		const queens = [];
		const count = v[k];
		k += 1;
		for (let q = 0; q < count; q++) {
			queens.push({ row: v[k], x: v[k + 1], lift: v[k + 2], alpha: v[k + 3], scale: v[k + 4], moving: v[k + 5] === 1 });
			k += 6;
		}
		return { at: { index: v[0], event: event, u: v[1], local: v[2], looped: v[3] }, queens: queens, columns: columns };
	}

	function event_at(t) {
		return board_at(t).at;
	}

	function plan() {
		return the_plan;
	}

	return { board_at, event_at, plan };
}
