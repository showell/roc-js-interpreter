// The thin driver: each animation frame, ask the core (corner.js) for
// frame(t)'s polygons and fill them on the canvas. Space or a click
// pauses; the polygon count and the frame time show in the corner.
// Adapted from canvas/campfire/driver.js.

var canvas = document.getElementById("scene");
var g = canvas.getContext("2d");
var info = document.getElementById("info");
// The page has no hidden options: no address parameters, one way to pause.
// shots.mjs sets `clock` and `paused` from outside to take a still.
var paused = false;
var clock = 0;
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
		// A hairline of the same colour hides the seams between opaque faces.
		if (p.add === 0 && p.a === 1 && p.layer >= 1) {
			g.strokeStyle = g.fillStyle;
			g.lineWidth = 0.6;
			g.stroke();
		}
	}
	g.globalCompositeOperation = "source-over";
	g.globalAlpha = 1;
}

// The announcer: from the moment the ball is in the net, GOAL grows one L
// at a time, the way a Spanish-language commentator holds the note, then
// takes its "!" and fades before the play loops.
var goal = document.getElementById("goal");
var GOAL_LS = 20;
var GOAL_GROW = 2.2;
function announce(t) {
	var s = play();
	var since = (t % s.loop) - s.goal_at;
	if (since < 0) { goal.style.opacity = 0; return; }
	var ls = 1 + Math.min(GOAL_LS - 1, Math.floor(since / GOAL_GROW * (GOAL_LS - 1)));
	var text = "GOA" + "L".repeat(ls) + (since >= GOAL_GROW ? "!" : "");
	if (goal.textContent !== text) goal.textContent = text;
	var left = s.loop - 0.6 - (since + s.goal_at);
	goal.style.opacity = Math.max(0, Math.min(1, since / 0.1, left / 0.5));
	goal.style.transform = "scale(" + (1 + 0.04 * Math.sin(since * 18)) + ")";
}

function tick(now) {
	if (last !== null && !paused) clock += Math.min(0.1, (now - last) / 1000);
	last = now;
	var started = performance.now();
	var polys = frame(clock, canvas.width, canvas.height);
	paint(polys);
	announce(clock);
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
