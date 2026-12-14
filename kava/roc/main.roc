# KavaScript's front end as a package, for js-x86, which reads a `.kava`
# program itself: `KavaProgram.read` gives the subset's tree of its text
# with the additions blanked out and what the ownership rules found on it
# (KavaOwnership's `Found`: each owned append's place), so the compiler
# carries the program's facts into its lowering, the types the type rules
# proved among them (`KavaTypingProved.Proved`, in `KavaTypes.Shape`, which
# js-x86 reads by its tags, so KavaTypes is exposed too). KavaOutput
# writes a program as kava's modes do, for the playground's wasm
# (js/roc/JsApp.roc), which strips a KavaScript program before it runs.
# KavaTokens, KavaReader and KavaOwnershipExpects are exposed for the
# OCaml port's oracle printers (kava-compiler's oracles/roc/PortTypes.roc
# names their types); the `kava-found 1` printer calls
# KavaProgram.found_of, the prefix KavaProgram.read goes on from, and the
# `kava-proved 1` printer KavaProgram.read_steps, read's steps named. The
# other modules these import are the package's too, unexposed.
package
	[
		KavaFacts,
		KavaOutput,
		KavaOwnership,
		KavaOwnershipExpects,
		KavaProgram,
		KavaProved,
		KavaReader,
		KavaTokens,
		KavaTypes,
		KavaTyping,
		KavaTypingProved,
	]
	{ js: "../../js/roc/main.roc" }
