// The wasm page's thin driver (wasm.html): each animation frame, ask the
// core (campfire.js) for frame(t)'s polygons, have the wasm raster
// (raster_wasm.kava's module, through wasm_convention.js) fill an RGBA buffer
// from them, and blit it with putImageData. Space or a click pauses; the
// polygon count, the frame time and the measured frame rate show in the
// corner. A trap's message
// goes to the console and the error line, and the drawing stops.
// raster_wasm_check.mjs sets `clock` and `paused` from outside to check a
// still, and waits for `ready`.

var canvas = document.getElementById("scene");
var g = canvas.getContext("2d");
var info = document.getElementById("info");
var error_line = document.getElementById("error");
var paused = false;
var clock = 0;
var last = null;
// The clock moves by the real time between frames, so a slow frame jumps
// further ahead (frame(t) is pure in t). A hidden tab gets no frames, so
// becoming visible forgets the last frame's time and the clock resumes
// where it left off; MOST_STEP bounds a step after any other stall.
var MOST_STEP = 1;
document.addEventListener("visibilitychange", function () { last = null; });
var average_interval = 0;
var average_ms = 0;
var raster = null;
var image = null;
var ready = false;

function fit() {
	var scale = window.devicePixelRatio || 1;
	canvas.width = Math.round(canvas.clientWidth * scale);
	canvas.height = Math.round(canvas.clientHeight * scale);
	image = g.createImageData(canvas.width, canvas.height);
}

function said(text) {
	console.error(text);
	error_line.textContent += text;
}

function tick(now) {
	if (last !== null) {
		var interval = now - last;
		average_interval = average_interval === 0 ? interval : 0.9 * average_interval + 0.1 * interval;
		if (!paused) clock += Math.min(MOST_STEP, interval / 1000);
	}
	last = now;
	var started = performance.now();
	var polys = frame(clock, canvas.width, canvas.height);
	if (!raster.render(polys, canvas.width, canvas.height, image.data)) return;
	g.putImageData(image, 0, 0);
	average_ms = 0.9 * average_ms + 0.1 * (performance.now() - started);
	var fps = average_interval > 0 ? 1000 / average_interval : 0;
	info.textContent = polys.length + " polygons, " + average_ms.toFixed(1) + " ms a frame (wasm raster), " + fps.toFixed(0) + " frames a second, t " + clock.toFixed(1) + " s" + (paused ? " (paused)" : "");
	ready = true;
	requestAnimationFrame(tick);
}

window.addEventListener("resize", fit);
window.addEventListener("keydown", function (event) {
	if (event.code === "Space") { paused = !paused; event.preventDefault(); }
});
canvas.addEventListener("click", function () { paused = !paused; });
fit();
wasm_module(Uint8Array.from(atob(RASTER_WASM_BASE64), function (c) { return c.charCodeAt(0); }), said).then(
	function (made) { raster = made; requestAnimationFrame(tick); },
	function (e) { said("the wasm raster didn't load: " + e); },
);
