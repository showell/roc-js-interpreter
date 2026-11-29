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

// The announcer's GOAL, as the core's `banner(t)` spells it.
var goal = document.getElementById("goal");
function announce(t) {
	var b = banner(t);
	if (goal.textContent !== b.text) goal.textContent = b.text;
	goal.style.opacity = b.alpha;
}

// The score bug, the replay badge and the stinger's word, as the core's
// `overlay(t)` says.
var bug = document.getElementById("bug");
var parts = {};
["clock", "added", "home", "away", "score"].forEach(function (id) { parts[id] = document.getElementById(id); });
var replay_angle = document.querySelector("#replay small");
var replay_dot = document.querySelector("#replay i");
var sting = document.getElementById("sting");
var strap = document.getElementById("strap");
var strap_title = document.getElementById("strap-title");
var strap_line = document.getElementById("strap-line");
function set_text(el, text) { if (el.textContent !== text) el.textContent = text; }
function lay_over(t) {
	var o = overlay(t);
	set_text(parts.clock, o.clock);
	set_text(parts.added, o.added);
	set_text(parts.home, o.home);
	set_text(parts.away, o.away);
	set_text(parts.score, o.score[0] + "–" + o.score[1]);
	parts.score.style.background = o.flash > 0 ? "rgb(255," + Math.round(242 - 32 * o.flash) + "," + Math.round(246 - 200 * o.flash) + ")" : "";
	parts.score.style.transform = o.flash > 0 ? "scale(" + (1 + 0.12 * o.flash) + ")" : "";
	bug.classList.toggle("replay", o.replay !== "");
	set_text(replay_angle, o.replay);
	replay_dot.style.opacity = o.replay_blink ? 1 : 0.25;
	sting.style.opacity = o.stinger_word;
	set_text(strap_title, o.strap.title);
	set_text(strap_line, o.strap.line);
	strap.style.opacity = o.strap.alpha;
	strap.style.transform = "translateX(" + (-24 * (1 - o.strap.alpha)) + "px)";
}

function tick(now) {
	if (last !== null && !paused) clock += Math.min(MOST_STEP, (now - last) / 1000);
	last = now;
	var started = performance.now();
	var polys = frame(clock, canvas.width, canvas.height);
	paint(polys);
	announce(clock);
	lay_over(clock);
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
