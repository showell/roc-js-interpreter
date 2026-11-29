// The thin driver: each animation frame, ask the core (campfire.js) for
// frame(t)'s polygons and fill them on the canvas. Space pauses; the
// polygon count and the frame time show in the corner.

var canvas = document.getElementById("scene");
var g = canvas.getContext("2d");
var info = document.getElementById("info");
// `?t=12.5` in the address starts the clock there, paused, for a still.
var asked = parseFloat(new URLSearchParams(location.search).get("t"));
var paused = isFinite(asked);
// `?raster=1` fills the polygons with raster.js into a pixel buffer and
// blits it, instead of the canvas's own paths.
var by_raster = new URLSearchParams(location.search).get("raster") === "1";
var clock = isFinite(asked) ? asked : 0;
var last = null;
var average_ms = 0;

function fit() {
	var scale = window.devicePixelRatio || 1;
	canvas.width = Math.round(canvas.clientWidth * scale);
	canvas.height = Math.round(canvas.clientHeight * scale);
}

function paint(polys) {
	for (var i = 0; i < polys.length; i++) {
		var p = polys[i];
		g.globalCompositeOperation = p.add === 1 ? "lighter" : "source-over";
		g.globalAlpha = p.a;
		g.fillStyle = "rgb(" + p.r + "," + p.g + "," + p.b + ")";
		g.beginPath();
		g.moveTo(p.pts[0], p.pts[1]);
		for (var k = 2; k < p.pts.length; k += 2) g.lineTo(p.pts[k], p.pts[k + 1]);
		g.closePath();
		g.fill();
		// A hairline of the same colour hides the seams between faces.
		if (p.add === 0 && p.layer >= 2) {
			g.strokeStyle = g.fillStyle;
			g.lineWidth = 0.6;
			g.stroke();
		}
	}
	g.globalCompositeOperation = "source-over";
	g.globalAlpha = 1;
}

// The blit: raster.js fills an ImageData's own bytes, from opaque black.
function paint_raster(polys) {
	var image = g.createImageData(canvas.width, canvas.height);
	var px = image.data;
	for (var i = 3; i < px.length; i += 4) px[i] = 255;
	raster(polys, canvas.width, canvas.height, px);
	g.putImageData(image, 0, 0);
}

function tick(now) {
	if (last !== null && !paused) clock += Math.min(0.1, (now - last) / 1000);
	last = now;
	var started = performance.now();
	var polys = frame(clock, canvas.width, canvas.height);
	if (by_raster) paint_raster(polys);
	else paint(polys);
	average_ms = 0.9 * average_ms + 0.1 * (performance.now() - started);
	info.textContent = polys.length + " polygons, " + average_ms.toFixed(1) + " ms a frame, t " + clock.toFixed(1) + " s" + (paused ? " (paused)" : "") + (by_raster ? ", raster.js" : "");
	requestAnimationFrame(tick);
}

window.addEventListener("resize", fit);
window.addEventListener("keydown", function (event) {
	if (event.code === "Space") { paused = !paused; event.preventDefault(); }
});
canvas.addEventListener("click", function () { paused = !paused; });
fit();
requestAnimationFrame(tick);
