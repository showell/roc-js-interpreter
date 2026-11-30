// A read-only view of the KavaScript a page's wasm module was compiled from,
// shared by the campfire's kava.html and queens' wasm.html. The page's
// module file (kava_module.js, queens_wasm_module.js) carries the source
// beside the module's bytes, as `KAVA_SOURCE`, a list of { name, text } in
// the order they were compiled, written by the check that compiled it; so
// the view works from a file with no server, and shows the text the module
// was made from.
//
// `source_view(link)` makes `link` (an element on the page, outside the
// picture) open the view. The view lists the files, names each function's
// cost claim in a line above the text (`cost linear(n)` and the like,
// kava/LANGUAGE.md, which kava's cost check holds), each a jump to its line,
// and shows the text plain and monospaced. Opening it pauses the page's
// animation (its driver's `paused`); "Back to the animation" or Escape
// closes it and puts `paused` back as it was. Each file links to its copy
// on GitHub (master), by the repo path its check wrote (`repo`), or, for a
// module built before checks wrote one, by the path its name implies.

function source_view(link) {
	var view = null;
	var was_paused = false;
	var FUNCTION = /^function (\w+)\(/;
	var COST = /\bcost (\w+(?:\([^)]*\))?)/;
	var CLAUSE = /\b(requires|ensures) (.+?)(?=\s+(?:requires|ensures|cost)\b|\s*\{|$)/g;
	var REPO = "https://github.com/showell/roc-js-interpreter";

	// The file's path in the repo. A module built before its check wrote
	// `repo` has only names, which say the path: the library files live in
	// kava/lib, the raster with the campfire, and a scene file with its page's
	// main file.
	function repo_path(file) {
		if (file.repo) return file.repo;
		if (file.name === "math.kava" || file.name === "font.kava" || file.name === "scene.kava") return "kava/lib/" + file.name;
		if (file.name === "raster.kava") return "canvas/campfire/raster.kava";
		var home = null;
		KAVA_SOURCE.forEach(function (f) {
			if (f.main) home = { "corner.kava": "canvas/corner/", "campfire.kava": "canvas/campfire/", "queens.kava": "canvas/queens/" }[f.name] || null;
		});
		return home === null ? null : home + file.name;
	}

	function make(tag, cls, text) {
		var el = document.createElement(tag);
		if (cls) el.className = cls;
		if (text !== undefined) el.textContent = text;
		return el;
	}

	function style() {
		var css = make("style");
		css.textContent = [
			"#source-view { position: fixed; inset: 0; z-index: 10; display: flex; flex-direction: column; background: #0d1117; color: #d7dde4; font: 14px/1.4 system-ui, sans-serif; }",
			"#source-view header { display: flex; flex-wrap: wrap; align-items: center; gap: 8px 12px; padding: 10px 16px; border-bottom: 1px solid #30363d; }",
			"#source-view h2 { margin: 0; font-size: 15px; font-weight: 600; flex: 1 1 auto; }",
			"#source-view button { font: inherit; color: inherit; background: #21262d; border: 1px solid #30363d; border-radius: 6px; padding: 3px 10px; cursor: pointer; }",
			"#source-view button.on { background: #612bde; border-color: #612bde; color: #fff; }",
			"#source-view .contracts { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; padding: 0 16px 8px; border-bottom: 1px solid #30363d; color: #8d96a3; }",
			"#source-view .contracts a { color: #7ee2a8; cursor: pointer; text-decoration: underline dotted; font-family: ui-monospace, Menlo, Consolas, monospace; font-size: 13px; }",
			"#source-view .files, #source-view .claims { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; padding: 8px 16px 0; }",
			"#source-view .claims { padding-bottom: 8px; border-bottom: 1px solid #30363d; color: #8d96a3; }",
			"#source-view a.gh { color: #7aa2f0; font-size: 13px; }",
			"#source-view .claims a { color: #ffce40; cursor: pointer; text-decoration: underline dotted; font-family: ui-monospace, Menlo, Consolas, monospace; font-size: 13px; }",
			"#source-view pre { flex: 1; margin: 0; padding: 8px 0; overflow: auto; font: 13px/1.45 ui-monospace, Menlo, Consolas, monospace; tab-size: 4; }",
			"#source-view .ln { display: block; padding: 0 16px 0 0; white-space: pre; }",
			"#source-view .ln::before { content: attr(data-n); display: inline-block; width: 4.5em; padding-right: 1em; text-align: right; color: #4d5560; user-select: none; }",
			"#source-view .ln.claim { background: rgba(255,206,64,0.12); }",
			"#source-view .ln.claim.here { background: rgba(255,206,64,0.35); }",
			// The number on a claim's line, light against its yellow.
			"#source-view .ln.claim::before { color: #c9b77a; }",
			"#source-view .ln.claim.here::before { color: #fff4cc; }",
		].join("\n");
		document.head.appendChild(css);
	}

	function show(i) {
		var file = KAVA_SOURCE[i];
		var buttons = view.files.querySelectorAll("button");
		for (var b = 0; b < buttons.length; b++) buttons[b].className = b === i ? "on" : "";
		view.pre.textContent = "";
		view.claims.textContent = "";
		var path = repo_path(file);
		view.gh.style.display = path === null ? "none" : "";
		if (path !== null) {
			view.gh.href = REPO + "/blob/master/" + path;
			view.gh.textContent = path + " on GitHub";
		}
		// A function's header runs from its `function` line to the line with
		// its body's `{`, so a claim or a contract on a line of its own still
		// belongs to it.
		var claims = [];
		var contracts = [];
		var header = null;
		file.text.split("\n").forEach(function (text, k) {
			var line = make("span", "ln", text);
			line.setAttribute("data-n", String(k + 1));
			var start = FUNCTION.exec(text);
			if (start) header = start[1];
			if (header !== null) {
				var cost = COST.exec(text);
				if (cost) {
					line.className = "ln claim";
					claims.push({ name: header, text: "cost " + cost[1], line: line });
				}
				var clause;
				CLAUSE.lastIndex = 0;
				while ((clause = CLAUSE.exec(text)) !== null) {
					line.className = "ln claim";
					contracts.push({ name: header, text: clause[1] + " " + clause[2].trim(), line: line });
				}
				if (text.indexOf("{") >= 0) header = null;
			}
			view.pre.appendChild(line);
		});
		function jump(c) {
			var a = make("a", "", c.name + ": " + c.text);
			a.addEventListener("click", function () {
				var here = view.pre.querySelector(".here");
				if (here) here.classList.remove("here");
				c.line.classList.add("here");
				view.pre.scrollTop = c.line.offsetTop - view.pre.offsetTop - 40;
			});
			return a;
		}
		view.claims.appendChild(make("span", "", claims.length === 0
			? "No cost claims in " + file.name + "."
			: "Cost claims in " + file.name + ", held by kava's cost check:"));
		claims.forEach(function (c) { view.claims.appendChild(jump(c)); });
		view.contracts.textContent = "";
		view.contracts.style.display = contracts.length === 0 ? "none" : "";
		view.contracts.appendChild(make("span", "", "Contracts in " + file.name + ", proved by kava before it compiles:"));
		contracts.forEach(function (c) { view.contracts.appendChild(jump(c)); });
		view.pre.scrollTop = 0;
	}

	function build() {
		style();
		var root = make("div");
		root.id = "source-view";
		root.setAttribute("role", "dialog");
		root.setAttribute("aria-label", "The KavaScript source");
		var header = make("header");
		var total = 0;
		KAVA_SOURCE.forEach(function (f) { total += f.text.split("\n").length; });
		header.appendChild(make("h2", "", "The KavaScript compiled into this page's wasm module: " + KAVA_SOURCE.length + " files, " + total.toLocaleString("en") + " lines, read-only"));
		var repo = make("a", "gh", "The repo on GitHub");
		repo.href = REPO;
		repo.target = "_blank";
		repo.rel = "noopener";
		header.appendChild(repo);
		var back = make("button", "", "Back to the animation");
		back.addEventListener("click", close);
		header.appendChild(back);
		var files = make("div", "files");
		KAVA_SOURCE.forEach(function (f, i) {
			var b = make("button", "", f.name);
			b.addEventListener("click", function () { show(i); });
			files.appendChild(b);
		});
		var gh = make("a", "gh");
		gh.target = "_blank";
		gh.rel = "noopener";
		files.appendChild(gh);
		var claims = make("div", "claims");
		var contracts = make("div", "contracts");
		var pre = make("pre");
		root.appendChild(header);
		root.appendChild(files);
		root.appendChild(claims);
		root.appendChild(contracts);
		root.appendChild(pre);
		document.body.appendChild(root);
		view = { root: root, files: files, claims: claims, contracts: contracts, pre: pre, gh: gh };
		var first = 0;
		KAVA_SOURCE.forEach(function (f, i) { if (first === 0 && f.main) first = i; });
		show(first);
	}

	function open(event) {
		if (event) event.preventDefault();
		if (view === null) build();
		view.root.style.display = "";
		was_paused = window.paused;
		window.paused = true;
	}

	function close() {
		view.root.style.display = "none";
		window.paused = was_paused;
	}

	// While the view is open, Escape closes it, and no key reaches the
	// driver's (Space would unpause behind it).
	window.addEventListener("keydown", function (event) {
		if (view === null || view.root.style.display === "none") return;
		if (event.key === "Escape") close();
		event.stopPropagation();
	}, true);

	if (typeof KAVA_SOURCE === "undefined") {
		link.style.display = "none";
		return;
	}
	link.addEventListener("click", open);
}
