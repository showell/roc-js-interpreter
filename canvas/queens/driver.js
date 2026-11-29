// The thin driver: each animation frame, ask the core for frame(t)'s
// polygons and fill them on the canvas, then print what hud(t), strip(t)
// and ledger(t) say in the page's DOM. The picture is a fixed 960 by 540
// canvas the browser scales into a letterboxed stage (queens.css), the
// strip, counters and ledger placed on the stage. index.html runs it over
// queens.js; wasm.html over queens.js with its event_at, board_at and plan
// the module's (wasm_boot.js). Space or a click pauses; the polygon count
// and the frame time show in the corner. Adapted from canvas/corner/driver.js.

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

// The picture is always 960 by 540; the stage's CSS letterboxes it.
var W = 960;
var H = 540;
function fit() {
	canvas.width = W;
	canvas.height = H;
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
	}
	g.globalCompositeOperation = "source-over";
	g.globalAlpha = 1;
}

// The board's edge: files a to h along the bottom, ranks 1 to 8 up the side.
function edge_labels() {
	var L = layout(canvas.width, canvas.height, 8);
	g.fillStyle = "rgba(238,220,186,0.75)";
	g.font = Math.round(L.sq * 0.16) + "px system-ui, sans-serif";
	g.textAlign = "center";
	g.textBaseline = "middle";
	for (var i = 0; i < 8; i++) {
		g.fillText("abcdefgh".charAt(i), L.left + (i + 0.5) * L.sq, L.top + L.side + L.sq * 0.09);
		g.fillText(String(i + 1), L.left - L.sq * 0.09, L.top + (7 - i + 0.5) * L.sq);
	}
}

function set_text(el, text) { if (el.textContent !== text) el.textContent = text; }

// The strip: one cell a row, as strip(t) says.
var strip_el = document.getElementById("strip");
var cell_els = [];
for (var c = 0; c < 8; c++) {
	var cell = document.createElement("span");
	cell.className = "cell";
	var digit = document.createElement("b");
	var rank = document.createElement("small");
	rank.textContent = "row " + (c + 1);
	cell.appendChild(digit);
	cell.appendChild(rank);
	strip_el.appendChild(cell);
	cell_els.push({ cell: cell, digit: digit });
}
function lay_strip(t) {
	var s = strip(t);
	for (var i = 0; i < 8; i++) {
		set_text(cell_els[i].digit, s.cells[i].text);
		var cls = "cell " + s.cells[i].state;
		if (cell_els[i].cell.className !== cls) cell_els[i].cell.className = cls;
	}
}

var parts = {};
["solutions", "backtracks", "speed", "ff", "caption", "strap", "strap-title", "strap-line"].forEach(function (id) { parts[id] = document.getElementById(id); });
function lay_hud(t) {
	var h = hud(t);
	set_text(parts.solutions, h.solutions + " / " + h.of);
	set_text(parts.backtracks, String(h.backtracks));
	set_text(parts.speed, h.speed);
	parts.ff.style.opacity = h.fast;
	set_text(parts.caption, h.caption);
	parts.caption.style.opacity = h.caption_alpha;
	set_text(parts["strap-title"], h.strap.title);
	set_text(parts["strap-line"], h.strap.line);
	parts.strap.style.opacity = h.strap.alpha;
	parts.strap.style.transform = "translateX(" + (-24 * (1 - h.strap.alpha)) + "px)";
	parts.strap.classList.toggle("stuck", h.strap.title === "STUCK");
}

// The list of solutions, as ledger(t) says, in the panel layout() sets
// beside or under the board. A line is added as its solution is found; the
// list scrolls to keep the newest in view, and the newest flashes.
var ledger_el = document.getElementById("ledger");
var ledger_head = document.getElementById("ledger-head");
var ledger_list = document.getElementById("ledger-list");
var ledger_shown = 0;
function ledger_line(line) {
	var row = document.createElement("div");
	row.className = "line";
	var number = document.createElement("span");
	number.className = "number";
	number.textContent = line.number;
	row.appendChild(number);
	line.groups.forEach(function (bits) {
		var group = document.createElement("span");
		group.className = "bits";
		group.textContent = bits;
		row.appendChild(group);
	});
	return row;
}
function lay_ledger(t) {
	// The stage's CSS pixels a picture pixel.
	var scale = W / canvas.clientWidth;
	var p = layout(canvas.width, canvas.height, 8).panel;
	var box = ledger_el.style;
	box.left = (p.x / scale) + "px";
	box.top = (p.y / scale) + "px";
	box.width = (p.w / scale) + "px";
	box.height = (p.h / scale) + "px";
	// A line is about 21 em wide with its groups' padding; the box's own
	// padding, border and a scroll bar take about 26 px.
	box.fontSize = Math.max(8, Math.min(14, (p.w / scale - 26) / 21)) + "px";
	var l = ledger(t);
	set_text(ledger_head, l.header);
	if (l.lines.length < ledger_shown) {
		ledger_list.textContent = "";
		ledger_shown = 0;
	}
	while (ledger_shown < l.lines.length) {
		ledger_list.appendChild(ledger_line(l.lines[ledger_shown]));
		ledger_shown++;
		ledger_list.scrollTop = ledger_list.scrollHeight;
	}
	var newest = ledger_list.lastChild;
	if (newest) {
		var rgb = l.colour === "green" ? "70,220,110" : "255,206,64";
		newest.style.background = l.flash > 0 ? "rgba(" + rgb + "," + (0.75 * l.flash) + ")" : "";
	}
}

function tick(now) {
	if (last !== null && !paused) clock += Math.min(MOST_STEP, (now - last) / 1000);
	last = now;
	var started = performance.now();
	var polys = frame(clock, canvas.width, canvas.height);
	paint(polys);
	edge_labels();
	lay_hud(clock);
	lay_strip(clock);
	lay_ledger(clock);
	average_ms = 0.9 * average_ms + 0.1 * (performance.now() - started);
	info.textContent = polys.length + " polygons, " + average_ms.toFixed(1) + " ms a frame, t " + clock.toFixed(1) + " s" + (paused ? " (paused)" : "");
	requestAnimationFrame(tick);
}

window.addEventListener("keydown", function (event) {
	if (event.code === "Space") { paused = !paused; event.preventDefault(); }
});
canvas.addEventListener("click", function () { paused = !paused; });
fit();
requestAnimationFrame(tick);
