# js-x86's lowering as a package, for a second backend that reads what it
# proved (wasm/SPLIT.md, "The seam"): `Lowering.program_lowering` and its
# `analysis` (Facts.roc), with the kinds and states they are written in
# (LoweringBasics), the closure analysis (KnownFunctions), the NaN-boxed
# layout (Boxing), the typed IR both backends write from (Intermediate), the
# rule for which slots keep a typed integer (IntegerSlots), an integer
# select's shape (IntegerSelect), what a constant
# divisor's division becomes (ConstantDivisor), how an integer `**` is
# computed (IntegerPower), whether an integer
# quotient's range is tested (QuotientRange), how an
# array's items are laid out by their type (ItemLayouts) and which programs
# keep a layout (LaidOut), and which object
# literals are scalar replaced (ScalarSites). It reads kava's
# package for the facts kava proves (KavaProved's kinds and item types,
# KavaTypingProved's sites), so each has one home.
# The modules these import are the package's too, unexposed.
package
	[
		Boxing,
		ConstantDivisor,
		CountedWalks,
		Escapes,
		Facts,
		Inlining,
		IntegerPower,
		IntegerSelect,
		IntegerSlots,
		Intermediate,
		ItemLayouts,
		KnownFunctions,
		LaidOut,
		Lowering,
		LoweringBasics,
		QuotientRange,
		ScalarSites,
		SkipThreading,
	]
	{ js: "../../js/roc/main.roc", kava: "../../kava/roc/main.roc" }
