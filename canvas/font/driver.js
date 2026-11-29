// The thin driver: fill the demo's polygons (demo.js's `font_demo()`) on the
// 960 by 540 canvas once, in order, each with nonzero winding, as
// canvas/corner/driver.js fills a frame's. It strokes no hairline: a
// glyph's holes are bridged in by a cut along a row, which a fill never
// shows and a stroke would.

var canvas = document.getElementById("scene");
var g = canvas.getContext("2d");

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
		g.fill("nonzero");
	}
	g.globalCompositeOperation = "source-over";
	g.globalAlpha = 1;
}

paint(font_demo());
