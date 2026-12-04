# js-x86's lowering as a package, for a second backend that reads what it
# proved (wasm/SPLIT.md, "The seam"): `Lowering.program_lowering` and its
# `analysis` (Facts.roc), with the kinds and states they are written in
# (LoweringBasics), the closure analysis (KnownFunctions) and the NaN-boxed
# layout (Boxing), and the typed IR both backends write from (Intermediate).
# The modules these import are the package's too, unexposed.
package
	[
		Boxing,
		CountedWalks,
		Escapes,
		Facts,
		Inlining,
		Intermediate,
		KnownFunctions,
		Lowering,
		LoweringBasics,
		SkipThreading,
	]
	{ js: "../../js/roc/main.roc" }
