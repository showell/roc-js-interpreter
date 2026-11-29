// The all-KavaScript page's thin driver (kava.html): each animation frame,
// the wasm module (kava_scene.kava's: corner.kava, math.kava and
// raster.kava compiled together) works out frame(t)'s polygons and fills
// the 960 by 540 pixel buffer, and this blits it with putImageData. No
// JavaScript draws on the canvas; the broadcast's DOM graphics over it are
// corner.js's `banner` and `overlay`, as on index.html, until they move into
// the canvas. Space or a click pauses. A trap's message goes to the console
// and the error line, and the drawing stops. kava_page_check.mjs sets
// `clock` and `paused` from outside to check a still, and waits for `ready`.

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
	"KavaScript compiled to wasm: corner.kava + math.kava + raster.kava, " + module_bytes.length.toLocaleString("en") + " bytes";

function said(text) {
	console.error(text);
	error_line.textContent += text;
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
	if (last !== null) {
		var interval = now - last;
		average_interval = average_interval === 0 ? interval : 0.9 * average_interval + 0.1 * interval;
		if (!paused) clock += Math.min(MOST_STEP, interval / 1000);
	}
	last = now;
	var started = performance.now();
	if (!scene.draw(clock, canvas.width, canvas.height, image.data)) return;
	g.putImageData(image, 0, 0);
	announce(clock);
	lay_over(clock);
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
