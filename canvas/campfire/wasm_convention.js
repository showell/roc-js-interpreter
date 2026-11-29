// The page's side of wasm/README.md's "The browser's calling convention",
// for the campfire's two modules. A plain script, so a page loads it with a
// <script> tag and the checks under node read it as raster_kava_oracle.mjs
// reads campfire.js.
//
//   const module = await wasm_module(bytes, (text) => ...);
//   module.render(polys, w, h, image.data);  // raster_wasm.kava's: polygons in
//   module.draw(t, w, h, image.data);        // kava_scene.kava's: all in wasm
//
// Each answers false once the module has trapped, and draws nothing after.
// `say(text)` hears what the module writes (a trap's message, before its
// `proc_exit(1)`).

// The module's own exit, thrown through its frames by `proc_exit`.
function WasmExit(code) {
	this.code = code;
}

async function wasm_module(bytes, say) {
	let memory = null;
	let stopped = false;
	// While `_start` runs, what the module writes is its own run's report
	// (raster_wasm.kava prints its hand-worked cases), for the console alone.
	let starting = false;
	const wasi = {
		// WASI's fd_write: each of `count` (address, length) pairs at `iovs`,
		// as text, to `say`; the bytes written go to `written`.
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
			if (starting) console.log(text);
			else say(text);
			return 0;
		},
		proc_exit(code) {
			throw new WasmExit(code);
		},
	};
	const { instance } = await WebAssembly.instantiate(bytes, { wasi_snapshot_preview1: wasi });
	const exports = instance.exports;
	memory = exports.memory;
	// The program's own code runs once, first: it sets the top-level
	// constants that calls make (campfire.kava's meshes), which live in the
	// heap below `start`, so no frame's reset reaches them.
	starting = true;
	try {
		exports._start();
	} catch (e) {
		if (!(e instanceof WasmExit && e.code === 0)) throw e;
	} finally {
		starting = false;
	}
	// The heap as the module starts it. The buffer is made past it once a
	// size, and every block a frame makes is past the buffer (`frame_base`),
	// where the next frame starts again.
	const start = exports.heap.value;
	let frame_base = start;
	let buffer = null;
	let buffer_size = "";

	// An array's items, as the module lays them out: the boxed value's low
	// 32 bits are its record, whose words are the length and, at 16, the
	// items' address; each item a double.
	function items(boxed) {
		const record = Number(boxed & 0xffffffffn);
		const view = new DataView(memory.buffer);
		const length = Number(view.getBigUint64(record, true));
		const at = view.getUint32(record + 16, true);
		return new Float64Array(memory.buffer, at, length);
	}

	// The buffer for w by h, made once a size, and the heap set back to just
	// past it.
	function frame_start(w, h) {
		if (buffer_size !== w + "x" + h) {
			exports.heap.value = start;
			buffer = exports.buffer(BigInt(w), BigInt(h));
			buffer_size = w + "x" + h;
			frame_base = exports.heap.value;
		}
		exports.heap.value = frame_base;
	}

	// The buffer's pixels into `out`, an ImageData's bytes. One item a pixel,
	// R in its low byte: as an unsigned 32-bit word, little-endian, it is the
	// pixel's four bytes in ImageData's order.
	function blitted(out) {
		const pixels = items(buffer);
		const words = new Uint32Array(out.buffer, out.byteOffset, pixels.length);
		for (let i = 0; i < pixels.length; i++) words[i] = pixels[i];
	}

	// `work()` run, the module's trap or a JS error caught: false, and the
	// module stopped for good.
	function guarded(work) {
		if (stopped) return false;
		try {
			work();
			return true;
		} catch (e) {
			stopped = true;
			if (!(e instanceof WasmExit)) say(String(e));
			return false;
		}
	}

	function draw(t, w, h, out) {
		return guarded(() => {
			frame_start(w, h);
			exports.draw(t, buffer, BigInt(w), BigInt(h));
			blitted(out);
		});
	}

	function render(polys, w, h, out) {
		let n = 0;
		for (const p of polys) n += 6 + p.pts.length;
		return guarded(() => {
			frame_start(w, h);
			const stream = exports.input(BigInt(n));
			const into = items(stream);
			let k = 0;
			for (const p of polys) {
				into[k++] = p.pts.length;
				into[k++] = p.r;
				into[k++] = p.g;
				into[k++] = p.b;
				into[k++] = p.a;
				into[k++] = p.add;
				for (const v of p.pts) into[k++] = v;
			}
			exports.render(stream, buffer, BigInt(w), BigInt(h));
			blitted(out);
		});
	}

	return { render, draw };
}
