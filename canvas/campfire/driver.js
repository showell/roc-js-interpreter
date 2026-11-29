// The thin driver: each animation frame, ask the core (campfire.js) for
// frame(t)'s polygons and fill them on the canvas. Space pauses; the
// polygon count and the frame time show in the corner.

var canvas = document.getElementById("scene");
var g = canvas.getContext("2d");
var info = document.getElementById("info");
// The page has no hidden options: no address parameters, one way to pause.
// shots.mjs sets `clock` and `paused` from outside to take a still.
var paused = false;
var clock = 0;
var last = null;
// The clock moves by the real time between frames, so a slow frame jumps
// further ahead (frame(t) is pure in t). A hidden tab gets no frames, so
// becoming visible forgets the last frame's time and the clock resumes
// where it left off; MOST_STEP bounds a step after any other stall.
var MOST_STEP = 1;
document.addEventListener("visibilitychange", function () { last = null; });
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

function tick(now) {
	if (last !== null && !paused) clock += Math.min(MOST_STEP, (now - last) / 1000);
	last = now;
	var started = performance.now();
	var polys = frame(clock, canvas.width, canvas.height);
	paint(polys);
	average_ms = 0.9 * average_ms + 0.1 * (performance.now() - started);
	info.textContent = polys.length + " polygons, " + average_ms.toFixed(1) + " ms a frame, t " + clock.toFixed(1) + " s" + (paused ? " (paused)" : "");
	requestAnimationFrame(tick);
}

window.addEventListener("resize", fit);
window.addEventListener("keydown", function (event) {
	if (event.code === "Space") { paused = !paused; event.preventDefault(); }
});
canvas.addEventListener("click", function () { paused = !paused; });
fit();
requestAnimationFrame(tick);
