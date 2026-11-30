// The all-KavaScript page's thin driver (kava.html): each animation frame,
// the wasm module (kava_scene.kava's: canvas/corner/page.program's files
// compiled together, corner.kava, its libraries and the raster) works out frame(t)'s polygons and fills
// the 960 by 540 pixel buffer, and this blits it with putImageData. No
// JavaScript draws on the canvas, and the broadcast's graphics are in the
// module's picture. Space or a click pauses. A trap's message goes to the console
// and the error line, and the drawing stops. kava_page_check.mjs sets
// `clock` and `paused` from outside to check a still, and waits for `ready`.
// The link under the running line opens the KavaScript the module was
// compiled from (../campfire/source_view.js, the text from kava_module.js).

var canvas = document.getElementById("scene");
var g = canvas.getContext("2d");
var info = document.getElementById("info");
var error_line = document.getElementById("error");
var paused = false;
var clock = 0;
var last = null;
var MOST_STEP = 1;
document.addEventListener("visibilitychange", function () { last = null; });
var average_interval = 0;
var average_ms = 0;
var scene = null;
var image = g.createImageData(canvas.width, canvas.height);
var ready = false;
var module_bytes = Uint8Array.from(atob(KAVA_WASM_BASE64), function (c) { return c.charCodeAt(0); });

document.getElementById("running").textContent =
	"KavaScript compiled to wasm: corner.kava" + (typeof KAVA_SOURCE === "undefined" ? "" : " and " + (KAVA_SOURCE.length - 1) + " more files") + ", " + module_bytes.length.toLocaleString("en") + " bytes";

source_view(document.getElementById("source-link"));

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
	if (!scene.draw(clock, canvas.width, canvas.height, image.data)) return;
	g.putImageData(image, 0, 0);
	average_ms = 0.9 * average_ms + 0.1 * (performance.now() - started);
	var fps = average_interval > 0 ? 1000 / average_interval : 0;
	info.textContent = average_ms.toFixed(1) + " ms a frame in wasm, " + fps.toFixed(0) + " frames a second, t " + clock.toFixed(1) + " s" + (paused ? " (paused)" : "");
	ready = true;
	requestAnimationFrame(tick);
}

window.addEventListener("keydown", function (event) {
	if (event.code === "Space") { paused = !paused; event.preventDefault(); }
});
canvas.addEventListener("click", function () { paused = !paused; });
wasm_module(module_bytes, said).then(
	function (made) { scene = made; requestAnimationFrame(tick); },
	function (e) { said("the wasm module didn't load: " + e); },
);
