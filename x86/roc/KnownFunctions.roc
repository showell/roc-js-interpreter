## This module holds the closure analysis of the x86-64 lowering: which
## code each `MakeClosure` makes and where (`makers_of`), the functions a
## code's start declares (`declared_functions`), the function known before
## the program runs that a slot holds (`held_function`), the codes known so
## (`statics_of`), the slots that hold a cell (`celled_slots`), the captured
## cells that hold one number for good (`constant_numbers`), and the
## read-only closure records and console.log texts of the functions a value
## may hold (`closure_statements`).
##
## It stands apart from Lowering because it is an analysis of the whole
## program, run before any instruction is lowered, and reads only the
## bytecode: what it decides (a function known by its code alone, a
## variable in a cell) every lowered instruction then takes as given.
import js.Ast
import js.Bytecode
import js.Compile
import js.Parser
import Assembly
import LoopInvariants
import LoweringBasics
import Runtime

KnownFunctions :: [].{

	## Each code a `MakeClosure` makes, with where it is made: a code made at
	## two places is refused, since its captures would differ.
	makers_of : Bytecode.Program -> Try(Dict(U64, LoweringBasics.Maker), [Refused(Str)])
	makers_of = |program| {
		var $makers = Dict.empty()
		for parent in 0..<program.codes.len() {
			code = program.codes.get(parent) ?? crash "KnownFunctions.makers_of: a code's index"
			for instruction in code.ops {
				match instruction {
					MakeClosure({ code: made, captures, definition }) => {
						if $makers.contains(made) {
							name = definition.unbox().name
							return Err(Refused("the function `${name}` is made at two places"))
						}
						$makers = $makers.insert(
							made,
							{
								parent,
								captures,
								name: definition.unbox().name,
								form: definition.unbox().form,
								at: definition.unbox().at,
							},
						)
					}
					_ => {}
				}
			}
		}
		Ok($makers)
	}

	## The slots a code's declarations give their functions, and the code each
	## runs: the `MakeClosure` and `SetBoxed` pairs its instructions start with.
	declared_functions : Bytecode.Code -> Dict(U64, U64)
	declared_functions = |code| {
		var $found = Dict.empty()
		var $at = 0
		var $going = True
		while $going {
			match (code.ops.get($at), code.ops.get($at + 1)) {
				(
					Ok(
						MakeClosure(
							{
								code: made,
								captures: _,
								definition: _,
							},
						),
					),
					Ok(SetBoxed(slot)),
				) => {
					$found = $found.insert(slot, made)
					$at = $at + 2
				}
				_ => {
					$going = False
				}
			}
		}
		$found
	}

	## The function known before the program runs that a slot of `code`'s
	## frame holds: one declared at the code's start, or one its maker's slot
	## holds, for a captured slot, in turn.
	held_function : LoweringBasics.Known, { code : U64, slot : U64 } -> Try(U64, [Unheld])
	held_function = |known, { code, slot }| {
		frame = known.program.codes.get(code) ?? crash "KnownFunctions.held_function: a code"
		match declared_functions(frame).get(slot) {
			Ok(made) =>
				if known.statics.contains(made) {
					Ok(made)
				} else {
					Err(Unheld)
				}
			Err(_) => {
				captured = frame.entry.find_first(
					|step|
						match step {
							CapturedBox({ slot: held, capture: _ }) => held == slot
							_ => False
						},
				)
				match (captured, known.makers.get(code)) {
					(Ok(CapturedBox({ slot: _, capture })), Ok(maker)) => {
						from =
							maker.captures.get(capture)
								?? crash "KnownFunctions.held_function: a capture"
						held_function(known, { code: maker.parent, slot: from })
					}
					_ => Err(Unheld)
				}
			}
		}
	}

	## The codes known before the program runs: every function that is no
	## class and whose captures are all functions known so, or numbers held
	## for good (`constant_numbers`) that it passes on to no closure of its
	## own, the most that hold together (fib, which captures only itself, is
	## one; the fib race's addInto, which captures `BASE`, another). A read of
	## such a number is the number, so the function needs no cell of it, and
	## so no closure record of its own.
	statics_of : Bytecode.Program, Dict(U64, LoweringBasics.Maker) -> List(U64)
	statics_of = |program, makers| {
		var $statics =
			makers
				.to_list()
				.keep_if(|(_, maker)| maker.form == Ordinary)
				.map(|(made, _)| made)
		var $going = True
		while $going {
			known = { program, makers, statics: $statics }
			kept = $statics.keep_if(
				|made| {
					maker = makers.get(made) ?? crash "KnownFunctions.statics_of: a maker"
					numbers = KnownFunctions.constant_numbers(known, made)
					code = program.codes.get(made) ?? crash "KnownFunctions.statics_of: a code"
					maker.captures.map_with_index(|from, capture| (from, capture)).all(
						|(from, capture)|
							match held_function(known, { code: maker.parent, slot: from }) {
								Ok(_) => True
								Err(Unheld) =>
									match captured_slot(code, capture) {
										Ok(slot) =>
											numbers.contains(slot) and !passes_on(code, slot)
										Err(_) => False
									}
							},
					)
				},
			)
			$going = kept.len() != $statics.len()
			$statics = kept
		}
		$statics
	}

	## The slots of code `index`'s frame whose cell holds one number for as
	## long as the code reads it, with the number: each captured one
	## (`constant_numbers`), and each of its own boxes the code sets so
	## (`held_number`: fresh at entry, set once from a number literal in the
	## opening run its code starts with, `opening_numbers`), such as a
	## top-level `const low = 7;` that the program's own code reads. Every
	## read of its own comes after the set, since the run reads only boxes it
	## has set, and an unready read is lowered as one before this is asked
	## (`Lowering`'s `LoadBoxed`).
	held_numbers : LoweringBasics.Known, U64 -> Dict(U64, F64)
	held_numbers = |known, index| {
		code = known.program.codes.get(index) ?? crash "KnownFunctions.held_numbers: a code"
		var $found = KnownFunctions.constant_numbers(known, index)
		for step in code.entry {
			match step {
				FreshBox(slot) =>
					match held_number(known, { parent: index, slot }) {
						Ok(number) => {
							$found = $found.insert(slot, number)
						}
						Err(Unset) => {}
					}
				_ => {}
			}
		}
		$found
	}

	## The slots of code `index`'s frame that hold a cell: each a closure made
	## there captures, and each it captures itself, that holds no function
	## known before the program runs.
	celled_slots : LoweringBasics.Known, U64 -> List(U64)
	celled_slots = |known, index| {
		code = known.program.codes.get(index) ?? crash "KnownFunctions.celled_slots: a code"
		unheld = |slot|
			match held_function(known, { code: index, slot }) {
				Ok(_) => False
				Err(Unheld) => True
			}
		var $cells = []
		for instruction in code.ops {
			match instruction {
				MakeClosure({ code: _, captures, definition: _ }) =>
					for from in captures {
						if unheld(from) and !$cells.contains(from) {
							$cells = $cells.append(from)
						}
					}
				_ => {}
			}
		}
		for step in code.entry {
			match step {
				CapturedBox({ slot, capture: _ }) =>
					if unheld(slot) and !$cells.contains(slot) {
						$cells = $cells.append(slot)
					}
				_ => {}
			}
		}
		$cells
	}

	## The captured slots of code `index`'s frame whose cell holds one number
	## for as long as the code can run, with the number: a variable of the
	## maker's frame (`const BASE = 10000000;` at a program's top) that the
	## maker sets from a number literal in the opening run its code starts
	## with, before anything that can run the program's code
	## (`opening_numbers`), and that nothing else writes: not the maker again, not any
	## code it makes that captures it, and no code those make in turn (a code
	## that passes the cell on to a closure of its own keeps it a cell). A
	## closure made by the maker can run only once the maker runs code, so
	## every read of the cell comes after it is set: the number is the read's
	## value, with no tag to test and no ReferenceError to throw.
	constant_numbers : LoweringBasics.Known, U64 -> Dict(U64, F64)
	constant_numbers = |known, index| {
		code = known.program.codes.get(index) ?? crash "KnownFunctions.constant_numbers: a code"
		var $found = Dict.empty()
		match known.makers.get(index) {
			Ok(maker) =>
				for step in code.entry {
					match step {
						CapturedBox({ slot, capture }) => {
							from =
								maker.captures.get(capture)
									?? crash "KnownFunctions.constant_numbers: a capture"
							match held_number(known, { parent: maker.parent, slot: from }) {
								Ok(number) => {
									$found = $found.insert(slot, number)
								}
								Err(Unset) => {}
							}
						}
						_ => {}
					}
				}
			Err(_) => {}
		}
		$found
	}

	## The capture whose cell lands in `slot` of the code's frame, the
	## inverse of the entry's `CapturedBox`.
	capture_holding : Bytecode.Code, U64 -> Try(U64, [Unfound])
	capture_holding = |code, slot| {
		for step in code.entry {
			match step {
				CapturedBox({ slot: held, capture }) if held == slot => return Ok(capture)
				_ => {}
			}
		}
		Err(Unfound)
	}

	## The effect summary of a call to code `made`: whether it may add a key
	## to an object (ShapeGuards' header) that the caller holds. It may
	## unless every instruction it runs is one that keeps every fact
	## (LoopInvariants' `keeps_facts`) and is no property or index write,
	## whose slow way may add a key: so it calls nothing, and a key it sets
	## is set on an object literal it makes itself (`SetField`), which no
	## caller holds.
	adds_no_key : Bytecode.Program, U64 -> Bool
	adds_no_key = |program, made|
		match program.codes.get(made) {
			Ok(code) =>
				code.ops.all(
					|instruction|
						match instruction {
							SetProperty(_, _) | SetIndex(_) => False
							_ => LoopInvariants.keeps_facts(instruction)
						},
				)
			Err(_) => False
		}

	## Whether `key` names some class's method in the program (a code whose
	## form is `Method`, or a parent's method kept for `super`), so that a
	## read of it looks in an instance's class's table first (ObjectTable's
	## header).
	is_method_name : Dict(U64, LoweringBasics.Maker), Str -> Bool
	is_method_name = |makers, key|
		key.starts_with("þsuper ")
			or makers.to_list().any(|(_, maker)| maker.form == Method and maker.name == key)

	## The text console.log writes for each function a value may hold, and the
	## closure record, in the read-only segment, of each known before the
	## program runs (`Boxing.function_tag`'s layout, with no captures).
	## A class's is node's `[class C]`, or `[class C extends P]`, P read
	## from its instances' keys (`NewInstance`, its own class first).
	closure_statements : {
		program : Bytecode.Program,
		makers : Dict(U64, LoweringBasics.Maker),
		statics : List(U64),
		escaped_codes : List(U64),
	} -> List(Assembly.Statement)
	closure_statements = |{ program, makers, statics, escaped_codes }| {
		var $out = []
		for (made, maker) in makers.to_list() {
			if escaped_codes.contains(made) {
				text =
					if maker.form == MakesInstances {
						instructions = program.codes.get(made).map_ok(|code| code.ops) ?? []
						var $parents = []
						for instruction in instructions {
							match instruction {
								NewInstance(classes) => {
									$parents = classes.drop_first(1)
								}
								_ => {}
							}
						}
						match $parents.first() {
							Ok(parent) => "[class ${maker.name} extends ${parent}]"
							Err(_) => "[class ${maker.name}]"
						}
					} else if maker.name == "" {
						"[Function (anonymous)]"
					} else {
						"[Function: ${maker.name}]"
					}
				$out = $out.concat([
					Mark(LoweringBasics.function_text_label(made)),
					Data(Runtime.string_data(text)),
				])
				if statics.contains(made) {
					$out = $out.concat([
						Mark(LoweringBasics.closure_label(made)),
						Distance(LoweringBasics.value_label(made)),
						Distance(LoweringBasics.function_text_label(made)),
						Data(List.repeat(0, 8)),
					])
				}
			}
		}
		$out
	}
}

## The slot of a code's frame that holds its closure's capture `capture`.
captured_slot : Bytecode.Code, U64 -> Try(U64, [NotCaptured])
captured_slot = |code, capture| {
	for step in code.entry {
		match step {
			CapturedBox({ slot, capture: at }) if at == capture => return Ok(slot)
			_ => {}
		}
	}
	Err(NotCaptured)
}

## Whether a code passes the cell in a slot on to a closure it makes.
passes_on : Bytecode.Code, U64 -> Bool
passes_on = |code, slot|
	code.ops.any(
		|instruction|
			match instruction {
				MakeClosure({ code: _, captures, definition: _ }) => captures.contains(slot)
				_ => False
			},
	)

## The number a slot of code `parent`'s frame holds for good, as
## `constant_numbers` says: its box fresh at the code's entry, set once,
## from a number literal, in the opening run the code starts with
## (`opening_numbers`), and written by nothing else.
held_number : LoweringBasics.Known, { parent : U64, slot : U64 } -> Try(F64, [Unset])
held_number = |known, { parent, slot }| {
	code = known.program.codes.get(parent) ?? crash "KnownFunctions.held_number: a code"
	if !code.entry.contains(FreshBox(slot)) {
		return Err(Unset)
	}
	if code.ops.count_if(|instruction| writes_slot(instruction, slot)) != 1 {
		return Err(Unset)
	}
	whose = if parent == known.program.main {
		ProgramCode
	} else {
		FunctionCode
	}
	number =
		match opening_numbers({ code, whose }).get(slot) {
			Ok(found) => found
			Err(_) => return Err(Unset)
		}
	for (made, maker) in known.makers.to_list() {
		if maker.parent == parent {
			for (from, capture) in maker.captures.map_with_index(|from, capture| (from, capture)) {
				if from == slot and is_written_where_captured(known, { made, capture }) {
					return Err(Unset)
				}
			}
		}
	}
	Ok(number)
}

## Whether code `made` writes the slot its capture `capture` lands in, or
## captures that slot in a closure of its own.
is_written_where_captured : LoweringBasics.Known, { made : U64, capture : U64 } -> Bool
is_written_where_captured = |known, { made, capture }| {
	code = known.program.codes.get(made) ?? crash "KnownFunctions.is_written_where_captured: a code"
	code.entry.any(
		|step|
			match step {
				CapturedBox({ slot, capture: at }) if at == capture =>
					code.ops.any(
						|instruction|
							match instruction {
								MakeClosure(
									{ code: _, captures, definition: _ },
								) => captures.contains(slot)
								_ => writes_slot(instruction, slot)
							},
					)
				_ => False
			},
	)
}

## What a value on the stack of a code's opening run is (`opening_numbers`):
## a number literal's number; another primitive, which no conversion runs
## code to read; `process`, or `process.argv`, an array of strings that no
## code has touched yet, since only the program's own code's run reads it; a
## builtin the run may call or read from (`Number`, `String`, `Math`); a
## function of `Math` looked up; or anything else, which no instruction of
## the run takes.
Opening : [
	Literal(F64),
	Primitive,
	Process,
	Arguments,
	Builtin(Str),
	MathFunction(Str),
	Other,
]

## The builtins a code's opening run may call or read from: each, given
## primitives, runs none of the program's code.
opening_builtins : List(Str)
opening_builtins = ["Number", "String", "Math"]

## Which code an opening run starts: the program's own, at whose start no
## code has run, so `process.argv` and `Math`'s properties are as node made
## them; or a function's, after code that may have changed both (pushed an
## object onto `process.argv`, set `Math.floor`), where the run reads
## neither. `Number` and `String` are constants whose call on a primitive
## reads no property, so both runs may call them, and so are kava's
## conversions (`opening_conversions`).
OpeningCode : [ProgramCode, FunctionCode]

## kava's conversions a code's opening run may call, each a name declared
## nowhere (`MissingName`), as kava reserves it: given a primitive, each
## answers a number or ends the program with kava's trap (in plain
## JavaScript, the name's ReferenceError ends it before anything is set),
## and runs none of the program's code. kava reserves its names, so no
## program's own function is called by one.
opening_conversions : List(Str)
opening_conversions = ["toI32", "toI64", "toNumber"]

## The builtins a code's opening run may call on primitives: `Number`,
## `String` and kava's conversions.
opening_callables : List(Str)
opening_callables = ["Number", "String"].concat(opening_conversions)

## The slots each way through the opening run has set, where two ways meet:
## those both set, each with the value the two make (`meeting_value`), so a
## slot one way skips is unset after the meeting.
meeting_slots : Dict(U64, Opening), Dict(U64, Opening) -> Dict(U64, Opening)
meeting_slots = |one, other| {
	var $met = Dict.empty()
	for (slot, seen) in one.to_list() {
		match other.get(slot) {
			Ok(there) => {
				$met = $met.insert(slot, meeting_value(seen, there))
			}
			Err(_) => {}
		}
	}
	$met
}

## The functions of `Math` a code's opening run may call: each, given
## primitives, answers a number and runs none of the program's code.
opening_math_names : List(Str)
opening_math_names = ["floor", "ceil", "round", "trunc", "abs", "sign", "sqrt", "max", "min", "pow"]

## Whether a value of the opening run is a primitive, which `Number`, an
## operator or a key converts without running code (no `valueOf`, no
## `toString`, no getter).
is_primitive : Opening -> Bool
is_primitive = |seen|
	match seen {
		Literal(_) | Primitive => True
		_ => False
	}

## The value two ways' values make where they meet: the same, or two
## primitives, or anything else. Two literals are the same number only bit
## for bit, so 0 and -0 meet as a primitive.
meeting_value : Opening, Opening -> Opening
meeting_value = |one, other|
	match (one, other) {
		(Literal(left), Literal(right)) if left.to_bits() == right.to_bits() => one
		(Process, Process) | (Arguments, Arguments) => one
		(Builtin(one_name), Builtin(other_name)) if one_name == other_name => one
		(MathFunction(one_name), MathFunction(other_name)) if one_name == other_name => one
		_ if is_primitive(one) and is_primitive(other) => Primitive
		_ => Other
	}

## What one instruction of a code's opening run does (`opening_numbers`):
## pushes a value after taking `drops`, takes values, sets a slot from the
## value on top, jumps `distance` on (taking `drops` on the way that jumps,
## and the value on top on the way that falls, if it falls), or ends the run.
OpeningStep : [
	Pushes({ drops : U64, seen : Opening }),
	Drops(U64),
	Sets({ slot : U64, boxed : Bool }),
	Jumps(
		{
			distance : U64,
			drops : U64,
			falls : Bool,
		},
	),
	Ends,
]

## A slot read in the opening run: what the run set it to, or the end of the
## run, for a slot not set yet (a read that may throw or find a parameter).
opening_read : Dict(U64, Opening), U64 -> OpeningStep
opening_read = |set, slot|
	match set.get(slot) {
		Ok(seen) => Pushes({ drops: 0, seen })
		Err(_) => Ends
	}

## Whether the values the opening run passes a builtin are all primitives.
all_primitive : List(Opening) -> Bool
all_primitive = |given| given.all(is_primitive)

## One instruction of the opening run, read against the values on the stack
## and the slots set: the allow-list `opening_numbers` names.
opening_step : {
	values : List(Opening),
	set : Dict(U64, Opening),
	instruction : Bytecode.Op,
	whose : OpeningCode,
} -> OpeningStep
opening_step = |{ values, set, instruction, whose }| {
	top = values.last() ?? Other
	under = values.drop_last(1).last() ?? Other
	primitive = |drops| Pushes({ drops, seen: Primitive })
	match instruction {
		PushNumber(number) => Pushes({ drops: 0, seen: Literal(number) })
		PushText(_) | PushBoolean(_) | PushNull | PushUndefined => primitive(0)
		MakeClosure(_) => Pushes({ drops: 0, seen: Other })
		SetBoxed(slot) => Sets({ slot, boxed: True })
		SetLocal(slot) => Sets({ slot, boxed: False })
		LoadBoxed({ slot, name: _, at: _ }) => opening_read(set, slot)
		LoadLocal(slot) => opening_read(set, slot)
		Pop => Drops(1)
		Unary(_, _) if is_primitive(top) => primitive(1)
		Binary(_, _) if is_primitive(top) and is_primitive(under) => primitive(2)
		MissingName({ name, at: _ }) if name == "process" and whose == ProgramCode =>
			Pushes({ drops: 0, seen: Process })
		MissingName({ name, at: _ }) if opening_conversions.contains(name) =>
			Pushes({ drops: 0, seen: Builtin(name) })
		LoadBuiltin(place) =>
			match Ast.global_names_of(Core).get(place) {
				Ok(name) if name == "NaN" or name == "Infinity" => primitive(0)
				Ok(name) if name == "Math" and whose == FunctionCode => Ends
				Ok(name) if opening_builtins.contains(name) =>
					Pushes({ drops: 0, seen: Builtin(name) })
				_ => Ends
			}
		GetProperty(key, _) =>
			match top {
				Process if key == "argv" => Pushes({ drops: 1, seen: Arguments })
				Arguments if key == "length" => primitive(1)
				Builtin(owner) if owner == "Math" and (key == "PI" or key == "E") => primitive(1)
				_ => Ends
			}
		GetIndex(_) =>
			match (under, top) {
				(Arguments, Literal(_)) => primitive(2)
				_ => Ends
			}
		Call({ count, written: _, at: _ }) =>
			match values.drop_last(count).last() {
				Ok(Builtin(name)) if opening_callables.contains(name) =>
					if all_primitive(values.take_last(count)) {
						primitive(count + 1)
					} else {
						Ends
					}
				_ => Ends
			}
		MethodLookup(name, _) =>
			match top {
				Builtin(owner) if owner == "Math" and opening_math_names.contains(name) =>
					Pushes({ drops: 0, seen: MathFunction(name) })
				_ => Ends
			}
		CallMethod({ name, site }) => {
			called = values.drop_last(site.count)
			given = values.take_last(site.count)
			match (called.drop_last(1).last(), called.last()) {
				(Ok(Builtin("Math")), Ok(MathFunction(looked))) if looked == name =>
					if all_primitive(given) {
						primitive(site.count + 2)
					} else {
						Ends
					}
				_ => Ends
			}
		}
		JumpIfFalse(distance) => Jumps({ distance, drops: 1, falls: True })
		SkipIfFalsy(distance) => Jumps({ distance, drops: 0, falls: True })
		SkipIfTruthy(distance) => Jumps({ distance, drops: 0, falls: True })
		Jump(distance) => Jumps({ distance, drops: 0, falls: False })
		_ => Ends
	}
}

## The boxes a code's opening run sets from a number literal, with the
## number: each such `SetBoxed` that every way through the run reaches.
##
## **Why the run must not run code.** A box set here is read as its number
## everywhere (`held_number`), with no test for an unready box. That holds
## only if no read of it can come before its set: a closure made at the
## code's start runs only once the code runs some of the program's code, and
## the code's own reads in the run come after the set. So the run is an
## allow-list of instructions that run none of the program's code, by any
## way: no call of a function the program made, no getter, no `valueOf` or
## `toString` of an object an operator or a builtin converts
## (`opening_step`). It takes literals; closures made and declarations set;
## a box or slot every way to the read has set already, read (an unready
## read, or one a way may have skipped, ends it); `Pop`; operators on
## primitives; `Number(...)` and `String(...)` of primitives, kava's
## `toI32`, `toI64` and `toNumber` of primitives (`opening_conversions`),
## `NaN` and `Infinity`; in the program's own code only (`OpeningCode`),
## `process.argv`, its `length` and its items at a literal place (strings or
## `undefined`), `Math.PI`, `Math.E` and `Math`'s functions of
## `opening_math_names` on primitives; and the forward jumps of `?:`, `&&`,
## `||`, and of `if` and `else if`, which jump alike. Each way that jumps
## carries its stack and the slots it set to where it lands, and the ways
## meet there (`meeting_value`, `meeting_slots`). A box counts only where no
## jump of the run is still waiting to land, so no way skips its set.
## Anything else ends the run: a builtin's argument that may be an object
## ends it before the call.
opening_numbers : { code : Bytecode.Code, whose : OpeningCode } -> Dict(U64, F64)
opening_numbers = |{ code, whose }| {
	var $numbers = Dict.empty()
	var $stack = []
	var $set = Dict.empty()
	var $waiting = []
	var $live = True
	var $at = 0
	var $going = True
	while $going {
		at = $at
		var $here = if $live {
			Ok({ stack: $stack, set: $set })
		} else {
			Err(Unreached)
		}
		for (target, brought) in $waiting {
			if target == at {
				match $here {
					Ok(before) =>
						if before.stack.len() == brought.stack.len() {
							$here = Ok({
								stack: before.stack.map2(brought.stack, meeting_value),
								set: meeting_slots(before.set, brought.set),
							})
						} else {
							$here = Err(Unmet)
						}
					Err(Unreached) => {
						$here = Ok(brought)
					}
					Err(Unmet) => {}
				}
			}
		}
		$waiting = $waiting.drop_if(|(target, _)| target == at)
		match ($here, code.ops.get(at)) {
			(Ok({ stack, set }), Ok(instruction)) => {
				$set = set
				match opening_step({ values: stack, set, instruction, whose }) {
					Pushes({ drops, seen }) => {
						$stack = stack.drop_last(drops).append(seen)
						$live = True
						$at = at + 1
					}
					Drops(drops) => {
						$stack = stack.drop_last(drops)
						$live = True
						$at = at + 1
					}
					Sets({ slot, boxed }) => {
						top = stack.last() ?? Other
						match top {
							Literal(number) if boxed and $waiting.is_empty() => {
								$numbers = $numbers.insert(slot, number)
							}
							_ => {}
						}
						$set = $set.insert(slot, top)
						$stack = stack.drop_last(1)
						$live = True
						$at = at + 1
					}
					Jumps({ distance, drops, falls }) => {
						landed = { stack: stack.drop_last(drops), set }
						$waiting = $waiting.append((at + 1 + distance, landed))
						$stack = stack.drop_last(1)
						$live = falls
						$at = at + 1
					}
					Ends => {
						$going = False
					}
				}
			}
			_ => {
				$going = False
			}
		}
	}
	$numbers
}

## Whether an instruction writes a slot of its frame, or makes a fresh box
## there: an assignment to a `const` only throws, so it writes nothing.
writes_slot : Bytecode.Op, U64 -> Bool
writes_slot = |instruction, slot|
	match instruction {
		StoreLocal(written) | SetLocal(written) | SetBoxed(written) => written == slot
		NewBox(written) | CopyBox(written) => written == slot
		StoreBoxed(
			{
				slot: written,
				name: _,
				kind: Mutable,
				at: _,
			},
		) => written == slot
		UpdateBoxed(
			{
				slot: written,
				name: _,
				kind: Mutable,
				step: _,
			},
		) => written == slot
		AppendLocal({ slot: written, at: _ }) => written == slot
		UpdateLocal({ slot: written, step: _ }) => written == slot
		IterNext({ slot: written, exit: _ }) => written == slot
		_ => False
	}

## The captured numbers `constant_numbers` finds for the program's first
## function, each number as its bits, for the expects.
first_function_numbers : List(Str) -> List((U64, U64))
first_function_numbers = |source_lines| {
	src = Str.join_with(source_lines, "\n")
	tree = Parser.program_of(
		src,
		Core,
	) ?? crash "KnownFunctions.first_function_numbers: a program that parses"
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "KnownFunctions.first_function_numbers: a program that compiles"
	}
	makers =
		KnownFunctions.makers_of(program)
			?? crash "KnownFunctions.first_function_numbers: its makers"
	known = {
		program,
		makers,
		statics: KnownFunctions.statics_of(program, makers),
	}
	KnownFunctions.constant_numbers(known, 0).to_list().map(
		|(slot, number)| (slot, number.to_bits()),
	)
}

## A top-level `const` set from a number literal, before any call: its number.
expect {
	found = first_function_numbers(
		["const BASE = 7;", "function f() { return BASE; }", "console.log(f());"],
	)
	seven : F64
	seven = 7
	found.map(|(_, bits)| bits) == [seven.to_bits()]
}

## A `let` assigned again later holds no number for good.
expect first_function_numbers(
	["let BASE = 7;", "function f() { return BASE; }", "BASE = 8;", "console.log(f());"],
) == []

## Nor one the function itself assigns.
expect first_function_numbers(
	["let BASE = 7;", "function f() { BASE = 2; return BASE; }", "console.log(f());"],
) == []

## Nor one declared after a call, which may read it before it is set (node's
## ReferenceError).
expect first_function_numbers(
	["console.log(f());", "const BASE = 7;", "function f() { return BASE; }"],
) == []

## Nor one set from anything but a number literal.
expect first_function_numbers(
	["const BASE = 7 / 2;", "function f() { return BASE; }", "console.log(f());"],
) == []

## Nor one the function passes on to a closure of its own.
expect first_function_numbers(
	["const BASE = 7;", "function f() { return () => BASE; }", "console.log(f()());"],
) == []

## Whether `f` at a program's top finds `const BASE = 7;` a number held for
## good, with `line` the statement above BASE (`opening_numbers`): 1 when it
## does, 0 when the line ends the opening run.
held_beneath : Str -> U64
held_beneath = |line|
	first_function_numbers(
		["function f() { return BASE; }", line, "const BASE = 7;", "console.log(f());"],
	).len()

## The argv line above the constants: `process.argv`, its length, `Number`
## of an item, `| 0` and a `?:` reading a constant set above it run none of
## the program's code, so BASE keeps its number.
expect {
	found = first_function_numbers([
		"function f() { return BASE; }",
		"const ROUNDS = 3;",
		"const rounds = process.argv.length > 2 ? Number(process.argv[2]) | 0 : ROUNDS;",
		"const BASE = 7;",
		"console.log(f() + rounds);",
	])
	seven : F64
	seven = 7
	found.map(|(_, bits)| bits) == [seven.to_bits()]
}

## Each near miss beside its twin: a call of a builtin on a primitive keeps
## the run going, and the same call that may run the program's code ends it.
## `Number` of a text keeps the run going.
expect held_beneath("const x = Number(\"12\");") == 1

## A call of the program's own function ends the run.
expect held_beneath("function g() { return 1; } const x = g();") == 0

## `Number` of a function, whose `valueOf` may be the program's, ends the run.
expect held_beneath("const x = Number(f);") == 0

## `Math`'s functions of numbers keep the run going.
expect held_beneath("const x = Math.floor(2.5) + Math.max(1, 2);") == 1

## `Math.floor` of a function ends the run.
expect held_beneath("const x = Math.floor(f);") == 0

## The arguments' length and an `||` keep the run going.
expect held_beneath("const x = process.argv.length || 4;") == 1

## A property of the program's own value, a getter's way, ends the run.
expect held_beneath("const x = f.length;") == 0

## `String` of an argument, a text or `undefined`, keeps the run going.
expect held_beneath("const x = String(process.argv[2]);") == 1

## `String` of the arguments' array, an object, ends the run.
expect held_beneath("const x = String(process.argv);") == 0

## A call of the program's function after `&&` ends the run.
expect held_beneath("const x = Number(process.argv[2]) && f();") == 0

## kava's conversions of primitives keep the run going: the argv line of a
## KavaScript race, above the constants.
expect held_beneath(
	"const n = process.argv.length > 2 ? toI32(Number(process.argv[2])) | 0 : toI32(300);",
) == 1

## `toI64` and `toNumber` of a literal keep it going.
expect held_beneath("const x = toNumber(toI64(3));") == 1

## A conversion of a call of the program's own function ends the run.
expect held_beneath("const x = toI32(f());") == 0

## A conversion of a function, an object whose `valueOf` may be the
## program's, ends the run.
expect held_beneath("const x = toI64(f);") == 0

## A name declared nowhere that isn't a conversion ends the run.
expect held_beneath("const x = toI16(3);") == 0

## The numbers `opening_numbers` finds in a code of `instructions` whose
## slot 0 is a box fresh at its entry, each number as its bits, for the
## expects.
opening_bits : List(Bytecode.Op), OpeningCode -> List((U64, U64))
opening_bits = |instructions, whose| {
	code = {
		ops: instructions,
		frame_size: 2,
		arguments: Each(0),
		entry: [FreshBox(0)],
		form: Ordinary,
		declarations: [],
	}
	opening_numbers({ code, whose }).to_list().map(|(slot, number)| (slot, number.to_bits()))
}

## A slot set on only one way of an `if` or `?:` is unset where the ways
## meet: reading it there ends the run, so box 0 holds no number.
expect opening_bits(
	[
		PushBoolean(True),
		JumpIfFalse(2),
		PushNumber(1),
		SetLocal(1),
		LoadLocal(1),
		SetBoxed(0),
	],
	ProgramCode,
) == []

## The twin: a slot both ways set is set where they meet, so box 0 holds it.
expect {
	one : F64
	one = 1
	opening_bits(
		[
			PushBoolean(True),
			JumpIfFalse(3),
			PushNumber(1),
			SetLocal(1),
			Jump(2),
			PushNumber(1),
			SetLocal(1),
			LoadLocal(1),
			SetBoxed(0),
		],
		ProgramCode,
	) == [(0, one.to_bits())]
}

## `process.argv` read at the program's own start keeps the run going.
expect {
	here = { line: 1, column: 1 }
	seven : F64
	seven = 7
	opening_bits(
		[
			MissingName({ name: "process", at: here }),
			GetProperty("argv", here),
			GetProperty("length", here),
			Pop,
			PushNumber(7),
			SetBoxed(0),
		],
		ProgramCode,
	) == [(0, seven.to_bits())]
}

## The same read at a function's start, after code that may have changed
## `process.argv`, ends the run.
expect {
	here = { line: 1, column: 1 }
	opening_bits(
		[
			MissingName({ name: "process", at: here }),
			GetProperty("argv", here),
			GetProperty("length", here),
			Pop,
			PushNumber(7),
			SetBoxed(0),
		],
		FunctionCode,
	) == []
}

## An `if` and `else if` chain of builtin calls keeps the run going: its
## jumps are a `?:`'s.
expect held_beneath(
	Str.join_with(
		[
			"if (process.argv.length > 3) { Number(\"1\"); }",
			"else if (process.argv.length > 2) { Math.floor(2); }",
			"else { String(3); }",
		],
		" ",
	),
) == 1

## The chain with a call of the program's function on one way ends the run.
expect held_beneath(
	Str.join_with(
		[
			"if (process.argv.length > 3) { Number(\"1\"); }",
			"else if (process.argv.length > 2) { f(); }",
			"else { String(3); }",
		],
		" ",
	),
) == 0

## Where two ways meet, a slot only one set is unset, and one both set takes
## the value the two make.
expect {
	two : F64
	two = 2
	met = meeting_slots(
		Dict.empty().insert(0, Primitive).insert(1, Primitive),
		Dict.empty().insert(1, Literal(two)),
	)
	met.to_list().map(|(slot, _)| slot) == [1] and is_primitive(met.get(1) ?? Other)
}
