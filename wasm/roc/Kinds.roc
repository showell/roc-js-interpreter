## This module holds what wasm reads of js-x86's lowering (wasm/SPLIT.md,
## "The seam"): the program it lowered, with what it proved of it
## (x86/roc/Facts.roc's `Analysis`), and the questions a wasm lowering asks
## of those facts. It derives nothing of its own: an `Integer`, its range and
## where it widens are js-x86's, read here, so the rule has one home.
##
## Which slots and parameters are integers (`i64` locals) is kava's types'
## now (wasm/roc/Lower.roc's `whole_locals_of` and `typed_signatures`), not
## these facts'. **A conversion** is a place whose instruction js-x86 lowers
## after making an `Integer` operand a double: the stack depths its
## `arrived` state holds an `Integer` at and its `states` a `Number`
## (`conversion_depths`), and **a floored quotient** a `/` whose
## `Math.floor` call js-x86 took as its own (`floored_quotient`).
import js.Bytecode
import js.Compile
import js.Parser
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

	## Which depths of the stack (0 the bottom) hold an `Integer` in the state
	## js-x86 lowers the instruction at `at` with (`states`), or none for a
	## place it never reached.
	integers_taken : Facts.CodeFacts, U64 -> Try(List(Bool), [Unreached])
	integers_taken = |facts, at|
		match facts.states.get(at) {
			Ok(state) => Ok(state.stack_kinds.map(|kind| is_integer(Ok(kind))))
			Err(_) => Err(Unreached)
		}

	## Which depths of the stack hold an `Integer` as the instruction at `at`
	## is reached: the state it arrived with (`arrived`, where the lowering
	## changed it first, else `states`), or none for a place never reached.
	arriving_integers : Facts.CodeFacts, U64 -> Try(List(Bool), [Unreached])
	arriving_integers = |facts, at|
		match facts.arrived.get(at) {
			Ok(state) => Ok(state.stack_kinds.map(|kind| is_integer(Ok(kind))))
			Err(_) => integers_taken(facts, at)
		}

	## A `/` that js-x86 lowered with the `Math.floor` call after it as one
	## division of `Integer`s, `signed` when its dividend may be below 0.
	Quotient : [Floored({ signed : Bool }), Unfloored]

	## Whether js-x86 lowered the `/` at `at` and the call of `Math.floor` after
	## it as one division of two `Integer`s, its divisor at least 1 (the call's
	## place is in its `fused`), and whether the dividend's range reaches below
	## 0, where the quotient is rounded down, not toward 0.
	floored_quotient : Facts.CodeFacts, { at : U64, code : Bytecode.Code } -> Kinds.Quotient
	floored_quotient = |facts, { at, code }| {
		floor_call = match (code.ops.get(at), code.ops.get(at + 1)) {
			(Ok(Binary(Divide, _)), Ok(CallMethod({ name, .. }))) => name == "floor"
			_ => False
		}
		if !floor_call or !facts.fused.contains(at + 1) {
			return Unfloored
		}
		kinds = match facts.states.get(at) {
			Ok(state) => state.stack_kinds
			Err(_) => return Unfloored
		}
		size = kinds.len()
		if size < 2 {
			return Unfloored
		}
		match (kinds.get(size - 2), kinds.get(size - 1)) {
			(Ok(Integer(dividend)), Ok(Integer(divisor))) if divisor.low >= 1 =>
				Floored({ signed: dividend.low < 0 })
			_ => Unfloored
		}
	}

	## The stack depths (0 the bottom) whose `Integer` js-x86 makes a double
	## before it lowers the instruction at `at`, ascending.
	conversion_depths : Facts.CodeFacts, U64 -> List(U64)
	conversion_depths = |facts, at|
		match (facts.arrived.get(at), facts.states.get(at)) {
			(Ok(before), Ok(after)) => {
				var $depths = []
				for depth in 0..<before.stack_kinds.len() {
					was = before.stack_kinds.get(depth)
					if is_integer(was) and !is_integer(after.stack_kinds.get(depth)) {
						$depths = $depths.append(depth)
					}
				}
				$depths
			}
			_ => []
		}
}

analysis_of_text : Str -> Try(Facts.Analysis, Str)
analysis_of_text = |src| {
	tree = match Parser.program_of(src, Core) {
		Ok(parsed) => parsed
		Err(fault) => return Err(fault.why)
	}
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(Unsupported(why)) => return Err(why)
	}
	Kinds.analysis_of(program, LoweringBasics.unannotated)
}

is_integer : Try(LoweringBasics.Kind, _) -> Bool
is_integer = |kind|
	match kind {
		Ok(Integer(_)) => True
		_ => False
	}

## The facts of a program's code `index`, for the expects.
code_facts : Str, U64 -> Facts.CodeFacts
code_facts = |src, index| {
	analysis = analysis_of_text(src) ?? crash "Kinds.code_facts: a program js-x86 lowers"
	analysis.codes.get(index) ?? crash "Kinds.code_facts: a code of the program"
}

## `Math.floor((i - 4) / 2)` of a counter is one division of `Integer`s
## that rounds down, its dividend from -4; `Math.floor(7 / (j - 4))`, whose
## divisor may be 0, is none. (A literal `-4` is a negation, a double.)
expect {
	src = Str.join_with(
		[
			"let s = 0;",
			"for (let i = 0; i < 8; i++) s = s + Math.floor((i - 4) / 2);",
			"for (let j = 0; j < 8; j++) s = s + Math.floor(7 / (j - 4));",
			"console.log(s);",
		],
		"\n",
	)
	analysis = analysis_of_text(src) ?? crash "Kinds: a program js-x86 lowers"
	facts = code_facts(src, 0)
	code = analysis.program.codes.get(0) ?? crash "Kinds: the program's code"
	signs = facts.states.keys().keep_oks(
		|at|
			match Kinds.floored_quotient(facts, { at, code }) {
				Floored({ signed }) => Ok(signed)
				Unfloored => Err(Unfloored)
			},
	)
	signs == [True]
}

## A counter added to a sum of halves: the sum is a Number, the counter an
## Integer in the facts, and the `+` takes a double, so the counter is
## converted there.
expect {
	src = "let s = 0; for (let i = 0; i < 4; i++) { s = s + 0.5; s = s + i; } console.log(s);"
	facts = code_facts(src, 0)
	conversions = facts.states.keys().join_map(|at| Kinds.conversion_depths(facts, at))
	!conversions.is_empty()
}
