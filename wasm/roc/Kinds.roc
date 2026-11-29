## This module holds what wasm reads of js-x86's lowering (wasm/SPLIT.md,
## "The seam"): the program it lowered, with what it proved of it
## (x86/roc/Facts.roc's `Analysis`), and the questions a wasm lowering asks
## of those facts. It derives nothing of its own: an `Integer`, its range and
## where it widens are js-x86's, read here, so the rule has one home.
##
## **A wasm local has one type in all its function**, so a slot is an
## integer local (an `i64`) only where every reached place's state holds an
## `Integer` in it, or nothing yet (`integer_slots`). **A conversion** is a
## place whose instruction js-x86 lowers after making an `Integer` operand a
## double: the stack depths its `arrived` state holds an `Integer` at and its
## `states` a `Number` (`conversion_depths`). **An `Integer` parameter** is
## one js-x86's passes settled at an `Integer` and the code keeps one in at
## every place (`integer_parameters`), and **a floored quotient** a `/`
## whose `Math.floor` call js-x86 took as its own (`floored_quotient`).
import js.Bytecode
import js.Compile
import js.Parser
import x86.Facts
import x86.Lowering
import x86.LoweringBasics

Kinds :: [].{

	## What js-x86's analysis proved of a compiled program, or the
	## analysis's refusal: never one of x86's own limits
	## (`Lowering.program_analysis`).
	analysis_of : Bytecode.Program -> Try(Facts.Analysis, Str)
	analysis_of = |program|
		match Lowering.program_analysis(program) {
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

	## The facts' text (Facts.text_of) of a program's text, or why there are
	## none: `js-to-wasm "<program>" facts`, beside js-x86's own.
	facts_text : Str -> Str
	facts_text = |src|
		match analysis_of_text(src) {
			Ok(analysis) => Facts.text_of(analysis)
			Err(why) => why
		}

	## The slots of a code whose every reached state holds an `Integer` in
	## them or nothing yet, and an `Integer` at one place at least: the
	## slots an `i64` local holds, ascending.
	integer_slots : Facts.CodeFacts -> List(U64)
	integer_slots = |facts| {
		states = facts.states.to_list().map(|(_, state)| state)
		count = states.fold(0, |most, state| U64.max(most, state.slots.len()))
		var $slots = []
		for slot in 0..<count {
			var $integer = False
			var $other = False
			for state in states {
				match state.slots.get(slot) {
					Ok(Ready(Integer(_))) => {
						$integer = True
					}
					Ok(Ready(_)) => {
						$other = True
					}
					_ => {}
				}
			}
			if $integer and !$other {
				$slots = $slots.append(slot)
			}
		}
		$slots
	}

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

	## The parameters of code `index` that a raw `i64` passes: those js-x86's
	## passes settled at an `Integer` (every direct call passes one, so its
	## lowering passes it as it is) and that hold one at every place of the
	## code (`integer_slots`), ascending.
	integer_parameters : Facts.Analysis, U64 -> List(U64)
	integer_parameters = |analysis, index| {
		settled = analysis.settled.parameters.get(index) ?? []
		inside = match analysis.codes.get(index) {
			Ok(facts) => Kinds.integer_slots(facts)
			Err(_) => []
		}
		settled
			.map_with_index(|kind, slot| (kind, slot))
			.keep_if(|(kind, slot)| is_integer(Ok(kind)) and inside.contains(slot))
			.map(|(_, slot)| slot)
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
	Kinds.analysis_of(program)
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

## A counter compared with a literal is an Integer everywhere; the sum it is
## added to is a Number (slot 1 holds a call's result), so only the counter
## is an i64 local.
expect {
	src = Str.join_with(
		[
			"function g(a) { return a + 1; }",
			"let s = 0;",
			"for (let i = 0; i < 10; i++) s = g(s);",
			"console.log(s);",
		],
		"\n",
	)
	facts = code_facts(src, 1)
	Kinds.integer_slots(facts) == [2]
}

## A parameter every call passes a whole number to, compared and stepped by
## whole numbers, is an `Integer` parameter; one passed a fraction is not.
expect {
	src = Str.join_with(
		[
			"function g(n, x) { let s = 0; for (let i = 0; i < n; i++) s = s + x; return s; }",
			"let t = 0;",
			"for (let k = 0; k < 5; k++) t = t + g(k, 0.5);",
			"console.log(t);",
		],
		"\n",
	)
	analysis = analysis_of_text(src) ?? crash "Kinds: a program js-x86 lowers"
	Kinds.integer_parameters(analysis, 0) == [0]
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
## Integer, and the `+` takes a double, so the counter is converted there.
expect {
	src = "let s = 0; for (let i = 0; i < 4; i++) { s = s + 0.5; s = s + i; } console.log(s);"
	facts = code_facts(src, 0)
	conversions = facts.states.keys().join_map(|at| Kinds.conversion_depths(facts, at))
	Kinds.integer_slots(facts).contains(1) and !conversions.is_empty()
}
