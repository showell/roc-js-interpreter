// wasm.html's start: the module (queens_wasm_module.js's base64) made into
// the core's five functions through queens_wasm.js, set as the globals
// driver.js calls, then driver.js loaded to run over them. No JavaScript
// core is loaded: the board, the pieces, the pacing and the search all
// come from the module.

(async function () {
	var error = document.getElementById("error");
	// The module's own run says its warm-up line, `queens: ...`, which is
	// no error; anything else it writes is (a trap's message).
	var heard = "";
	function say(text) {
		heard += text;
		var lines = heard.split("\n").filter(function (l) { return l !== "" && l.indexOf("queens: ") !== 0; });
		error.textContent = lines.join("\n");
	}
	var bytes = Uint8Array.from(atob(QUEENS_WASM_BASE64), function (c) { return c.charCodeAt(0); });
	var core = await queens_wasm(bytes, say);
	window.frame = core.frame;
	window.hud = core.hud;
	window.strip = core.strip;
	window.ledger = core.ledger;
	window.layout = core.layout;
	var driver = document.createElement("script");
	driver.src = "driver.js";
	document.body.appendChild(driver);
})();
