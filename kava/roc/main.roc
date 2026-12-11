# KavaScript's front end as a package, for js-x86, which reads a `.kava`
# program itself: `KavaProgram.read` gives the subset's tree of its text
# with the additions blanked out and what the ownership rules found on it
# (KavaOwnership's `Found`: each owned append's place), so the compiler
# carries the program's facts into its lowering, the types the type rules
# proved among them (`KavaTypingProved.Proved`, in `KavaTypes.Shape`, which
# js-x86 reads by its tags, so KavaTypes is exposed too). KavaOutput
# writes a program as kava's modes do, for the playground's wasm
# (js/roc/JsApp.roc), which strips a KavaScript program before it runs.
# KavaTokens, KavaReader, KavaRules, KavaOwnershipExpects and KavaBindings
# are exposed for the OCaml port's oracle printers, which run
# KavaProgram.read's steps one by one to print what each one gives. The
# other modules these import are the package's too, unexposed.
package
	[
		KavaBindings,
		KavaFacts,
		KavaOutput,
		KavaOwnership,
		KavaOwnershipExpects,
		KavaProgram,
		KavaProved,
		KavaReader,
		KavaRules,
		KavaTokens,
		KavaTypes,
		KavaTyping,
		KavaTypingProved,
	]
	{ js: "../../js/roc/main.roc" }
