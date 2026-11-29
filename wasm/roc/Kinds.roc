## This module holds what wasm reads of js-x86's lowering (wasm/SPLIT.md,
## "The seam"): the program it lowered, with what it proved of it
## (x86/roc/Facts.roc's `Analysis`). wasm reads two things of it: which codes
## the lowered program never runs, and (Lower.roc) the escape facts by which
## an object literal is scalar replaced. Every kind it lowers by, an integer's
## among them, is kava's types' (wasm/roc/Lower.roc's `typed_signatures`,
## `whole_locals_of` and `is_whole_answer`), never these facts'.
import js.Bytecode
import x86.Facts
import x86.Lowering
import x86.LoweringBasics

Kinds :: [].{

	## What js-x86's analysis proved of a compiled program, given what kava's
	## rules proved of it (its traps, so its conversions are known), or the
	## analysis's refusal: never one of x86's own limits
	## (`Lowering.program_analysis`).
	analysis_of : Bytecode.Program, LoweringBasics.Proved -> Try(Facts.Analysis, Str)
	analysis_of = |program, proved|
		match Lowering.program_analysis_with(program, proved) {
			Ok(analysis) => Ok(analysis)
			Err(Refused(why)) => Err(why)
		}

	## Whether js-x86's lowered program never runs a code: no direct call
	## reaches it once Inlining has put its calls in line, it never escapes as
	## a value, and it isn't the program's own (Facts.Analysis's `called` and
	## `escaped`). Its parameters have nothing to be gathered from, so it isn't
	## lowered.
	is_unreached : Facts.Analysis, U64 -> Bool
	is_unreached = |analysis, index|
		index != analysis.program.main
			and !analysis.called.contains(index)
			and !analysis.settled.escaped.contains(index)
}
