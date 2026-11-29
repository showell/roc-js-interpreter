// The thin driver: each animation frame, ask the core (queens.js) for
// frame(t)'s polygons and fill them on the canvas, then print what hud(t)
// and strip(t) say in the page's DOM. Space or a click pauses; the polygon
// count and the frame time show in the corner. Adapted from
// canvas/corner/driver.js.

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

function tick(now) {
	if (last !== null && !paused) clock += Math.min(0.1, (now - last) / 1000);
	last = now;
	var started = performance.now();
	var polys = frame(clock, canvas.width, canvas.height);
	paint(polys);
	edge_labels();
	lay_hud(clock);
	lay_strip(clock);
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
