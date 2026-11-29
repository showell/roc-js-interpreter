// The page's side of wasm/README.md's "The browser's calling convention",
// for raster_wasm.kava's module: polygons in, RGBA bytes out. A plain
// script, so wasm.html loads it beside campfire.js and the checks under node
// read it as raster_kava_oracle.mjs reads campfire.js.
//
//   const raster = await raster_wasm(bytes, (text) => ...);
//   raster.render(polys, w, h, image.data);   // false once it has trapped
//
// `say(text)` hears what the module writes (a trap's message, before its
// `proc_exit(1)`). After a trap, `render` answers false and draws nothing.

// The module's own exit, thrown through its frames by `proc_exit`.
function RasterExit(code) {
	this.code = code;
}

async function raster_wasm(bytes, say) {
	let memory = null;
	let stopped = false;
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
			say(text);
			return 0;
		},
		proc_exit(code) {
			throw new RasterExit(code);
		},
	};
	const { instance } = await WebAssembly.instantiate(bytes, { wasi_snapshot_preview1: wasi });
	const exports = instance.exports;
	memory = exports.memory;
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

	function render(polys, w, h, out) {
		if (stopped) return false;
		let n = 0;
		for (const p of polys) n += 6 + p.pts.length;
		try {
			if (buffer_size !== w + "x" + h) {
				exports.heap.value = start;
				buffer = exports.buffer(BigInt(w), BigInt(h));
				buffer_size = w + "x" + h;
				frame_base = exports.heap.value;
			}
			exports.heap.value = frame_base;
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
			// One item a pixel, R in its low byte: as an unsigned 32-bit word,
			// little-endian, it is the pixel's four bytes in ImageData's order.
			exports.render(stream, buffer, BigInt(w), BigInt(h));
			const pixels = items(buffer);
			const words = new Uint32Array(out.buffer, out.byteOffset, pixels.length);
			for (let i = 0; i < pixels.length; i++) words[i] = pixels[i];
			return true;
		} catch (e) {
			stopped = true;
			if (e instanceof RasterExit) return false;
			say(String(e));
			return false;
		}
	}

	return { render };
}
