// wasm.html's start: the module (queens_wasm_module.js's base64) made into
// the search's three functions through queens_wasm.js, `event_at`,
// `board_at` and `plan`, set over queens.js's own, so queens.js's drawing
// reads the module's state; then driver.js loaded to draw. queens.js's
// originals stay as `js_state`, for queens_wasm_check.mjs to draw the same
// frame from queens.js's own search and compare. The link under the
// counters opens the KavaScript the module was compiled from
// (../campfire/source_view.js, the text from queens_wasm_module.js).

(async function () {
	var error = document.getElementById("error");
	source_view(document.getElementById("source-link"));
	// The module's own run prints its check lines (`t=...`, `plan ...`),
	// which are no error; anything else it writes is (a trap's message).
	var heard = "";
	function say(text) {
		heard += text;
		var lines = heard.split("\n").filter(function (l) { return l !== "" && l.indexOf("t=") !== 0 && l.indexOf("plan ") !== 0; });
		error.textContent = lines.join("\n");
	}
	var bytes = Uint8Array.from(atob(QUEENS_WASM_BASE64), function (c) { return c.charCodeAt(0); });
	document.getElementById("note").textContent = "The backtracking search and its timing are KavaScript compiled to wasm (" + Math.round(bytes.length / 1024) + " KB). The drawing is plain JavaScript.";
	window.js_state = { event_at: event_at, board_at: board_at, plan: plan };
	var state = await queens_wasm(bytes, say);
	window.event_at = state.event_at;
	window.board_at = state.board_at;
	window.plan = state.plan;
	var driver = document.createElement("script");
	driver.src = "driver.js";
	document.body.appendChild(driver);
})();
