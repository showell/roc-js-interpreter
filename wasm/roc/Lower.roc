## This module lowers a program's bytecode to a WebAssembly module, for
## programs of numbers alone: every value a JavaScript number held as an
## `f64` (a parameter, a variable, an argument, a function's result), the
## arithmetic `+ - * / %`, the comparisons, whose booleans are `i32`s that
## only tests and `===` read, `if`, the loops with `break` and `continue`,
## calls between the program's function declarations, `return`, and
## `console.log` of numbers, which the host prints (wasm/host.mjs) with
## JavaScript's own number-to-text. Anything else (a string, an object, an
## array, a closure, a `try`) is refused with a line naming the construct,
## never compiled to a wrong answer.
##
## **The bytecode's stack is wasm's own where it maps directly.** Inside a
## run of instructions with no control between them, a value is left on
## wasm's stack for the instruction that takes it. Before each `block`,
## `loop`, `if`, `br` and test the values left are set into locals, one a
## depth of the stack and a kind, and the code after the control gets them
## back from there. So the two arms of a `Skip*`-style jump, one keeping
## its value and one dropping it (wasm/roc/Structure.roc), both find the
## values below it where they were, and a dropped one is never read.
##
## **Before any code is made, a pass over each function's places** finds
## the kinds on the stack at each place and the variables certainly
## assigned there, and refuses what isn't compiled: a read of a variable
## that may not be assigned yet, two kinds meeting at one place, or any
## instruction outside the subset. The control's shape is Structure.roc's.
##
## **A call names its function statically.** A function declaration is
## made at the start of its code (`MakeClosure` then `SetBoxed`, hoisted),
## and a box set so, or one a closure captures from such a box, holds that
## function for good; reading it names the function, and a call of it is a
## wasm `call`. Code k is function 3 + k: the host's three imports come
## first.
import js.Ast
import js.Bytecode
import js.Compile
import js.Parser
import Structure
import Wasm

Lower :: [].{

	## The module a program's text compiles to, or the line that says why it
	## has none: the parser's fault, the bytecode compiler's, or a refusal
	## (`refused: <what> (code <k>, instruction <place>)`).
	module_of : Str -> Try(Wasm.Module, Str)
	module_of = |src| {
		tree = match Parser.program_of(src, Core) {
			Ok(parsed) => parsed
			Err(fault) => {
				place = "line ${fault.line.to_str()}, column ${fault.column.to_str()}"
				return Err("${fault.why} (${place})")
			}
		}
		program = match Compile.program(tree) {
			Ok(compiled) => compiled
			Err(Unsupported(why)) => return Err(why)
		}
		program_module(program)
	}

	## The refusal's line for a program's text, or `compiled` when it
	## compiles: what the expects hold.
	refusal_text : Str -> Str
	refusal_text = |src| match module_of(src) {
		Ok(_) => "compiled"
		Err(why) => why
	}
}

## What a value on the stack is: a number, a boolean, a function by its
## code, `console`, its `log`, or the `undefined` a call of it answers.
## Only numbers and booleans are wasm values; the rest are known at compile
## time and have no code.
Kind : [Number, Boolean, Function(U64), Console, Log, Undefined]

## Where a value on the stack is now: on wasm's stack, in its depth's
## local, or nowhere, for a kind with no wasm value.
Held : [OnStack, InLocal, Virtual]

Entry : { kind : Kind, held : Held }

## What a code's pass knows at a place: the kinds on the stack, bottom
## first, and which slots are certainly assigned.
State : { kinds : List(Kind), assigned : List(Bool) }

## The lowering of a run so far: the stack, the slots assigned, and the
## instructions made.
Low : { stack : List(Entry), assigned : List(Bool), out : List(Wasm.Instruction) }

## How a code uses a slot: a plain variable (an `f64` local), a box that
## holds a function declaration for good, or a box a closure captures,
## which isn't compiled.
SlotUse : [Plain, Known(U64), Captured]

## What lowering a code needs to know of it.
Context : {
	program : Bytecode.Program,
	index : U64,
	code : Bytecode.Code,
	slots : List(SlotUse),
	# The places of the declarations' `MakeClosure`s at the code's start.
	declared : List(U64),
	frame : U64,
	is_main : Bool,
}

## The host's imports, by their function index.
print_number_function : U64
print_number_function = 0

write_number_function : U64
write_number_function = 1

remainder_function : U64
remainder_function = 2

## The function index of code `index`, after the imports.
code_function : U64 -> U64
code_function = |index| index + 3

## The largest double up to which every integer is exact, 2^53.
exact_limit : F64
exact_limit = 9007199254740992.0

## The item at an index every caller knows is inside the list.
item_at : List(item), U64 -> item
item_at = |items, index| items.get(index) ?? crash "Lower.item_at: an index inside its list"

## The list with the item at an index every caller knows is inside it set.
item_set : List(item), { index : U64, replacement : item } -> List(item)
item_set = |items, { index, replacement }|
	items.set(index, replacement) ?? crash "Lower.item_set: an index inside its list"

## The module of a compiled program: the imports, a type for `main`, one for
## each arity, and every code a function.
program_module : Bytecode.Program -> Try(Wasm.Module, Str)
program_module = |program| {
	var $functions = []
	var $widest = 0
	for index in 0..<program.codes.len() {
		code = item_at(program.codes, index)
		function = code_lowered(program, index, code)?
		$functions = $functions.append(function)
		match code.arguments {
			Each(count) =>
				if count > $widest {
					$widest = count
				}
			Packed(_) => {}
		}
	}
	var $types = [
		{ parameters: [F64], results: [] },
		{ parameters: [F64, F64], results: [F64] },
		{ parameters: [], results: [] },
	]
	for count in 0..<($widest + 1) {
		$types = $types.append({ parameters: List.repeat(F64, count), results: [F64] })
	}
	Ok({
		types: $types,
		function_imports: [
			{ module_name: "env", name: "print_number", type_index: 0 },
			{ module_name: "env", name: "write_number", type_index: 0 },
			{ module_name: "env", name: "remainder", type_index: 1 },
		],
		functions: $functions,
		tables: [],
		memories: [],
		globals: [],
		exports: [{ name: "main", target: Function(code_function(program.main)) }],
		element_segments: [],
		data_segments: [],
	})
}

## One code's function, or its refusal's line.
code_lowered : Bytecode.Program, U64, Bytecode.Code -> Try(Wasm.Function, Str)
code_lowered = |program, index, code| {
	is_main = index == program.main
	placed = |at| "code ${index.to_str()}, instruction ${at.to_str()}"
	parameters = match code.arguments {
		Each(count) => count
		Packed(_) => return Err("refused: default, rest or patterned parameters (${placed(0)})")
	}
	if is_main and parameters > 0 {
		return Err("refused: a program with parameters (${placed(0)})")
	}
	context = {
		program,
		index,
		code,
		slots: slot_uses(program, index, program.codes.len()),
		declared: declarations(code.ops).map(|each| each.place),
		frame: code.frame_size,
		is_main,
	}
	states = states_of(context, parameters).map_err(|{ at, why }| "refused: ${why} (${placed(at)})")?
	items = match Structure.structured_items(code.ops) {
		Ok(structured) => structured
		Err(fault) => return Err("refused: ${Structure.refusal_or_text(Err(fault))} (code ${index.to_str()})")
	}
	body = body_of(context, states, items).map_err(|{ at, why }| "refused: ${why} (${placed(at)})")?
	var $depths = 0
	for state in states {
		match state {
			Seen(seen) =>
				if seen.kinds.len() > $depths {
					$depths = seen.kinds.len()
				}
			Unseen => {}
		}
	}
	var $locals = List.repeat(F64, code.frame_size - parameters).concat([F64, F64])
	for _ in 0..<($depths + 3) {
		$locals = $locals.concat([F64, I32])
	}
	type_index = if is_main { 2 } else { 3 + parameters }
	Ok({ type_index, locals: $locals, instructions: body })
}

## The function declarations at the start of a code: each `MakeClosure`
## followed by the `SetBoxed` of its box, their place, the box's slot and
## the code made.
declarations : List(Bytecode.Op) -> List({ place : U64, slot : U64, made : U64 })
declarations = |ops| {
	var $found = []
	var $at = 0
	for _ in 0..<ops.len() {
		match (ops.get($at), ops.get($at + 1)) {
			(Ok(MakeClosure({ code, .. })), Ok(SetBoxed(slot))) => {
				$found = $found.append({ place: $at, slot, made: code })
				$at = $at + 2
			}
			_ => return $found
		}
	}
	$found
}

## How the code at `index` uses each slot. A captured box is followed to
## the code that made the closure, `fuel` codes deep at most.
slot_uses : Bytecode.Program, U64, U64 -> List(SlotUse)
slot_uses = |program, index, fuel| {
	code = item_at(program.codes, index)
	var $uses = List.repeat(Plain, code.frame_size)
	for each in declarations(code.ops) {
		if each.slot < code.frame_size {
			$uses = item_set($uses, { index: each.slot, replacement: Known(each.made) })
		}
	}
	for entry in code.entry {
		match entry {
			CapturedBox({ slot, capture }) =>
				if slot < code.frame_size {
					$uses = item_set($uses, { index: slot, replacement: captured_use(program, { index, capture, fuel }) })
				}
			_ => {}
		}
	}
	$uses
}

## What a closure's captured box holds: the function its maker's box holds
## for good, or `Captured`.
captured_use : Bytecode.Program, { index : U64, capture : U64, fuel : U64 } -> SlotUse
captured_use = |program, { index, capture, fuel }| {
	if fuel == 0 {
		return Captured
	}
	for maker in 0..<program.codes.len() {
		for op in item_at(program.codes, maker).ops {
			match op {
				MakeClosure({ code, captures, .. }) if code == index =>
					return match captures.get(capture) {
						Ok(slot) =>
							match slot_uses(program, maker, fuel - 1).get(slot) {
								Ok(Known(made)) => Known(made)
								_ => Captured
							}
						Err(_) => Captured
					}
				_ => {}
			}
		}
	}
	Captured
}

## A refusal, at a place.
Refusal : { at : U64, why : Str }

## The state at each place of the code, `Unseen` where no path reaches, or
## the first refusal: a worklist over the places until no state changes.
states_of : Context, U64 -> Try(List([Unseen, Seen(State)]), Refusal)
states_of = |context, parameters| {
	ops = context.code.ops
	size = ops.len()
	var $assigned = List.repeat(False, context.frame)
	for slot in 0..<parameters {
		if slot < context.frame {
			$assigned = item_set($assigned, { index: slot, replacement: True })
		}
	}
	var $states = List.repeat(Unseen, size)
	if size == 0 {
		return Ok($states)
	}
	$states = item_set($states, { index: 0, replacement: Seen({ kinds: [], assigned: $assigned }) })
	var $work = [0]
	# Each pass of a place can only take slots out of its assigned ones, so
	# the work ends; the bound is that many passes over every place.
	for _ in 0..<(size * (context.frame + 2) + 1) {
		match $work.last() {
			Err(_) => return Ok($states)
			Ok(at) => {
				$work = $work.drop_last(1)
				state = match item_at($states, at) {
					Seen(seen) => seen
					Unseen => crash "Lower.states_of: a place on the worklist has a state"
				}
				nexts = successors(context, at, state).map_err(|why| { at, why })?
				for next in nexts {
					if next.to >= size {
						return Err({ at, why: "code that runs past its end" })
					}
					match item_at($states, next.to) {
						Unseen => {
							$states = item_set($states, { index: next.to, replacement: Seen(next.state) })
							$work = $work.append(next.to)
						}
						Seen(old) => {
							if old.kinds != next.state.kinds {
								return Err({ at: next.to, why: "values of different kinds meeting at one place" })
							}
							var $merged = old.assigned
							for slot in 0..<old.assigned.len() {
								both = item_at(old.assigned, slot) and item_at(next.state.assigned, slot)
								$merged = item_set($merged, { index: slot, replacement: both })
							}
							if $merged != old.assigned {
								$states = item_set($states, { index: next.to, replacement: Seen({ kinds: old.kinds, assigned: $merged }) })
								$work = $work.append(next.to)
							}
						}
					}
				}
			}
		}
	}
	Ok($states)
}

## The places an instruction goes on to, each with the state there.
successors : Context, U64, State -> Try(List({ to : U64, state : State }), Str)
successors = |context, at, state| {
	low = resumed(state, [])
	op = item_at(context.code.ops, at)
	match op {
		Jump(count) => Ok([{ to: at + 1 + count, state }])
		Loop(count) =>
			if count <= at + 1 {
				Ok([{ to: at + 1 - count, state }])
			} else {
				Err("a jump before the code's start")
			}
		JumpIfFalse(count) | SkipIfFalsy(count) | SkipIfTruthy(count) | JumpIfSame(count) => {
			jumped = jump_lowered(context, op, low)?
			Ok([
				{ to: at + 1 + count, state: { kinds: jumped.taken, assigned: state.assigned } },
				{ to: at + 1, state: { kinds: jumped.fall, assigned: state.assigned } },
			])
		}
		Return | Finish => {
			_ = op_lowered(context, at, op, low)?
			Ok([])
		}
		_ => {
			after = op_lowered(context, at, op, low)?
			Ok([{ to: at + 1, state: { kinds: after.stack.map(|entry| entry.kind), assigned: after.assigned } }])
		}
	}
}

## The function's body: the structure's items, each `Code` lowered, each
## `Taken` its test, the values left set into locals before each control.
## A function with a result ends in `unreachable`, since every way out of
## it is a `return`.
body_of : Context, List([Unseen, Seen(State)]), List(Structure.Item) -> Try(List(Wasm.Instruction), Refusal)
body_of = |context, states, items| {
	var $low = { stack: [], assigned: [], out: [] }
	var $running = False
	for item in items {
		match item {
			Code(at) => {
				started = if $running { $low } else { resumed(state_at(states, at), $low.out) }
				$low = op_lowered(context, at, item_at(context.code.ops, at), started).map_err(|why| { at, why })?
				$running = True
			}
			Taken(at) => {
				started = if $running { $low } else { resumed(state_at(states, at), $low.out) }
				jumped = jump_lowered(context, item_at(context.code.ops, at), started).map_err(|why| { at, why })?
				$low = jumped.low
				$running = False
			}
			Wasm(instruction) => {
				ready = if $running { spilled(context.frame, $low) } else { $low }
				$low = { ..ready, out: ready.out.append(instruction) }
				$running = False
			}
		}
	}
	finished = if $running { spilled(context.frame, $low) } else { $low }
	if context.is_main {
		Ok(finished.out)
	} else {
		Ok(finished.out.append(Unreachable))
	}
}

## The state the pass found at a place the structure reaches.
state_at : List([Unseen, Seen(State)]), U64 -> State
state_at = |states, at| match item_at(states, at) {
	Seen(seen) => seen
	Unseen => crash "Lower.state_at: the structure reaches only places the pass reached"
}

## A run's start at a place: every value in its depth's local.
resumed : State, List(Wasm.Instruction) -> Low
resumed = |state, out| {
	stack = state.kinds.map(|kind| { kind, held: if is_virtual(kind) { Virtual } else { InLocal } })
	{ stack, assigned: state.assigned, out }
}

## Whether a kind has no wasm value.
is_virtual : Kind -> Bool
is_virtual = |kind| match kind {
	Number | Boolean => False
	_ => True
}

## A kind's name, for a refusal.
kind_said : Kind -> Str
kind_said = |kind| match kind {
	Number => "a number"
	Boolean => "a boolean"
	Function(_) => "a function"
	Console => "console"
	Log => "console.log"
	Undefined => "undefined"
}

## The local holding the value of a kind at a depth of the stack: past the
## frame's slots and the two scratch `f64`s, an `f64` and an `i32` a depth.
depth_local : U64, U64, Kind -> U64
depth_local = |frame, depth, kind| match kind {
	Boolean => frame + 3 + 2 * depth
	_ => frame + 2 + 2 * depth
}

## The run with every value on wasm's stack set into its depth's local, the
## top first.
spilled : U64, Low -> Low
spilled = |frame, low| {
	var $stack = low.stack
	var $out = low.out
	count = low.stack.len()
	for back in 0..<count {
		depth = count - 1 - back
		entry = item_at($stack, depth)
		match entry.held {
			OnStack => {
				$out = $out.append(LocalSet(depth_local(frame, depth, entry.kind)))
				$stack = item_set($stack, { index: depth, replacement: { kind: entry.kind, held: InLocal } })
			}
			_ => {}
		}
	}
	{ ..low, stack: $stack, out: $out }
}

## The top `count` values' kinds, bottom first, taken off the stack with
## their values on wasm's stack in that order.
operands : U64, Low, U64 -> { low : Low, kinds : List(Kind) }
operands = |frame, low, count| {
	size = low.stack.len()
	if count > size {
		crash "Lower.operands: an instruction takes no more values than the stack holds"
	}
	base = size - count
	top = low.stack.drop_first(base)
	loaded = top.all(|entry| entry.held != InLocal)
	ready = if loaded { low } else { spilled(frame, low) }
	var $out = ready.out
	if !loaded {
		for i in 0..<count {
			entry = item_at(top, i)
			if entry.held != Virtual {
				$out = $out.append(LocalGet(depth_local(frame, base + i, entry.kind)))
			}
		}
	}
	{ low: { ..ready, stack: ready.stack.take_first(base), out: $out }, kinds: top.map(|entry| entry.kind) }
}

## The run with a value of `kind` pushed, its code `instructions`.
pushed : Low, Kind, List(Wasm.Instruction) -> Low
pushed = |low, kind, instructions| {
	held = if is_virtual(kind) { Virtual } else { OnStack }
	{ ..low, stack: low.stack.append({ kind, held }), out: low.out.concat(instructions) }
}

## The top `count` values replaced by those `order` picks of them, by their
## places from the lowest: `Duplicate` and its kin, through the locals.
shuffled : U64, Low, { count : U64, order : List(U64) } -> Low
shuffled = |frame, low, { count, order }| {
	ready = spilled(frame, low)
	size = ready.stack.len()
	if count > size {
		crash "Lower.shuffled: an instruction takes no more values than the stack holds"
	}
	base = size - count
	top = ready.stack.drop_first(base)
	var $out = ready.out
	for i in order {
		entry = item_at(top, i)
		if entry.held != Virtual {
			$out = $out.append(LocalGet(depth_local(frame, base + i, entry.kind)))
		}
	}
	made = order.map(|i| item_at(top, i))
	for back in 0..<made.len() {
		j = made.len() - 1 - back
		entry = item_at(made, j)
		if entry.held != Virtual {
			$out = $out.append(LocalSet(depth_local(frame, base + j, entry.kind)))
		}
	}
	{ ..ready, stack: ready.stack.take_first(base).concat(made), out: $out }
}

## The run with a slot marked assigned or not.
with_assigned : Low, U64, Bool -> Low
with_assigned = |low, slot, assigned|
	if slot < low.assigned.len() {
		{ ..low, assigned: item_set(low.assigned, { index: slot, replacement: assigned }) }
	} else {
		low
	}

## How the code uses a slot.
slot_use : Context, U64 -> SlotUse
slot_use = |context, slot| context.slots.get(slot) ?? Plain

## A read of a slot: a plain variable's value, or the function a box holds.
slot_read : Context, Low, U64 -> Try(Low, Str)
slot_read = |context, low, slot| match slot_use(context, slot) {
	Plain =>
		if low.assigned.get(slot) ?? False {
			Ok(pushed(low, Number, [LocalGet(slot)]))
		} else {
			Err("a variable read where it may not be assigned yet")
		}
	Known(made) => Ok(pushed(low, Function(made), []))
	Captured => Err("a variable a closure captures")
}

## A write of the top value to a slot, kept on the stack when `keep`.
slot_written : Context, Low, { slot : U64, keep : Bool } -> Try(Low, Str)
slot_written = |context, low, { slot, keep }| {
	taken = operands(context.frame, low, 1)
	kind = taken.kinds.first() ?? Undefined
	match (slot_use(context, slot), kind) {
		(Plain, Number) =>
			if keep {
				Ok(with_assigned(pushed(taken.low, Number, [LocalTee(slot)]), slot, True))
			} else {
				Ok(with_assigned({ ..taken.low, out: taken.low.out.append(LocalSet(slot)) }, slot, True))
			}
		(Plain, Function(_)) => Err("a function used as a value")
		(Plain, other) => Err("a variable holding ${kind_said(other)}")
		(Known(made), Function(written)) if made == written and !keep => Ok(with_assigned(taken.low, slot, True))
		(Known(_), _) => Err("a function declaration's name assigned")
		(Captured, _) => Err("a variable a closure captures")
	}
}

## `++` or `--` of a plain variable, the value it answers left.
updated : Context, Low, { slot : U64, step : Bytecode.Update } -> Try(Low, Str)
updated = |context, low, { slot, step }| match slot_use(context, slot) {
	Plain =>
		if low.assigned.get(slot) ?? False {
			code = match step.fixity {
				Postfix => [LocalGet(slot), LocalGet(slot), F64Const(step.delta), F64Add, LocalSet(slot)]
				Prefix => [LocalGet(slot), F64Const(step.delta), F64Add, LocalTee(slot)]
			}
			Ok(pushed(low, Number, code))
		} else {
			Err("a variable updated where it may not be assigned yet")
		}
	Known(_) => Err("a function declaration's name updated")
	Captured => Err("a variable a closure captures")
}

## `+=` of a plain variable that holds a number: the sum set and left.
## A double's `+` is commutative, so the variable's value can go second.
appended : Context, Low, U64 -> Try(Low, Str)
appended = |context, low, slot| {
	ready = match slot_use(context, slot) {
		Plain =>
			if low.assigned.get(slot) ?? False {
				low
			} else {
				return Err("a variable updated where it may not be assigned yet")
			}
		_ => return Err("a variable a closure captures")
	}
	taken = operands(context.frame, ready, 1)
	match taken.kinds.first() ?? Undefined {
		Number => Ok(pushed(taken.low, Number, [LocalGet(slot), F64Add, LocalTee(slot)]))
		other => Err("`+=` of ${kind_said(other)}")
	}
}

## The code that leaves 1 when the number on top is truthy (neither 0, -0
## nor NaN), through the first scratch local.
truthy_instructions : U64 -> List(Wasm.Instruction)
truthy_instructions = |frame| [
	LocalTee(frame),
	F64Const(0.0),
	F64Ne,
	LocalGet(frame),
	LocalGet(frame),
	F64Eq,
	I32And,
]

## The code that turns the value on top into an `i32`, 1 when it is truthy,
## or 1 when it is falsy with `falsy`.
test_instructions : U64, Kind, { falsy : Bool } -> Try(List(Wasm.Instruction), Str)
test_instructions = |frame, kind, { falsy }| {
	truthy = match kind {
		Number => truthy_instructions(frame)
		Boolean => []
		other => return Err("a test of ${kind_said(other)}")
	}
	if falsy {
		Ok(truthy.append(I32Eqz))
	} else {
		Ok(truthy)
	}
}

## JavaScript's `%` of the two numbers on top. When both are integers no
## larger than 2^53 and the divisor isn't 0, it is i64's `rem_s`, exact; the
## result takes the dividend's sign, so a zero is -0 after a negative one,
## as in JavaScript. Any other pair goes to the host's `%`.
remainder_instructions : U64 -> List(Wasm.Instruction)
remainder_instructions = |frame| {
	a = frame
	b = frame + 1
	whole = |local| [LocalGet(local), F64Trunc, LocalGet(local), F64Eq, LocalGet(local), F64Abs, F64Const(exact_limit), F64Le, I32And]
	[LocalSet(b), LocalSet(a)]
		.concat(whole(a))
		.concat(whole(b))
		.concat([I32And, LocalGet(b), F64Const(0.0), F64Ne, I32And, If(Value(F64))])
		.concat([LocalGet(a), I64TruncF64S, LocalGet(b), I64TruncF64S, I64RemS, F64ConvertI64S, LocalGet(a), F64Copysign])
		.concat([Else, LocalGet(a), LocalGet(b), Call(remainder_function), End])
}

## An operator as the program writes it, for a refusal.
operator_said : Ast.BinaryOperator -> Str
operator_said = |operator| match operator {
	Add => "+"
	Subtract => "-"
	Multiply => "*"
	Divide => "/"
	Remainder => "%"
	Power => "**"
	StrictEqual => "==="
	StrictNotEqual => "!=="
	Less => "<"
	LessOrEqual => "<="
	Greater => ">"
	GreaterOrEqual => ">="
	BitAnd => "&"
	BitOr => "|"
	BitExclusiveOr => "^"
	ShiftLeft => "<<"
	ShiftRight => ">>"
	ShiftRightUnsigned => ">>>"
}

## A binary operator of the two values on top.
binary_lowered : U64, Low, Ast.BinaryOperator -> Try(Low, Str)
binary_lowered = |frame, low, operator| {
	taken = operands(frame, low, 2)
	(left, right) = match taken.kinds {
		[l, r] => (l, r)
		_ => crash "Lower.binary_lowered: two operands"
	}
	said = operator_said(operator)
	numbers = |code, result|
		match (left, right) {
			(Number, Number) => Ok(pushed(taken.low, result, code))
			(Number, other) | (other, _) => Err("`${said}` of ${kind_said(other)}")
		}
	match operator {
		Add => numbers([F64Add], Number)
		Subtract => numbers([F64Sub], Number)
		Multiply => numbers([F64Mul], Number)
		Divide => numbers([F64Div], Number)
		Remainder => numbers(remainder_instructions(frame), Number)
		Less => numbers([F64Lt], Boolean)
		LessOrEqual => numbers([F64Le], Boolean)
		Greater => numbers([F64Gt], Boolean)
		GreaterOrEqual => numbers([F64Ge], Boolean)
		StrictEqual | StrictNotEqual => {
			same = operator == StrictEqual
			match (left, right) {
				(Number, Number) => Ok(pushed(taken.low, Boolean, [if same { F64Eq } else { F64Ne }]))
				(Boolean, Boolean) => Ok(pushed(taken.low, Boolean, [if same { I32Eq } else { I32Ne }]))
				_ => Err("`${said}` of ${kind_said(left)} and ${kind_said(right)}")
			}
		}
		Power => Err("`**`")
		_ => Err("the bitwise operator `${said}`")
	}
}

## One instruction that isn't a jump, lowered onto the run.
op_lowered : Context, U64, Bytecode.Op, Low -> Try(Low, Str)
op_lowered = |context, at, op, low| {
	frame = context.frame
	match op {
		PushNumber(x) => Ok(pushed(low, Number, [F64Const(x)]))
		PushBoolean(b) => Ok(pushed(low, Boolean, [I32Const(if b { 1 } else { 0 })]))
		Pop => {
			top = low.stack.last() ?? crash "Lower.op_lowered: a value to pop"
			dropped = if top.held == OnStack { [Drop] } else { [] }
			Ok({ ..low, stack: low.stack.drop_last(1), out: low.out.concat(dropped) })
		}
		Duplicate => Ok(shuffled(frame, low, { count: 1, order: [0, 0] }))
		DuplicatePair => Ok(shuffled(frame, low, { count: 2, order: [0, 1, 0, 1] }))
		Nip => Ok(shuffled(frame, low, { count: 2, order: [1] }))
		Swap => Ok(shuffled(frame, low, { count: 2, order: [1, 0] }))
		Rotate => Ok(shuffled(frame, low, { count: 3, order: [1, 2, 0] }))
		LoadLocal(slot) => slot_read(context, low, slot)
		LoadBoxed({ slot, .. }) => slot_read(context, low, slot)
		PeekBoxed(slot) => slot_read(context, low, slot)
		StoreLocal(slot) => slot_written(context, low, { slot, keep: True })
		StoreBoxed({ slot, .. }) => slot_written(context, low, { slot, keep: True })
		SetLocal(slot) => slot_written(context, low, { slot, keep: False })
		SetBoxed(slot) => slot_written(context, low, { slot, keep: False })
		NewBox(slot) =>
			match slot_use(context, slot) {
				Plain => Ok(with_assigned(low, slot, False))
				_ => Err("a variable a closure captures")
			}
		CopyBox(slot) =>
			match slot_use(context, slot) {
				Plain => Ok(low)
				_ => Err("a variable a closure captures")
			}
		UpdateLocal({ slot, step }) => updated(context, low, { slot, step })
		UpdateBoxed({ slot, step, .. }) => updated(context, low, { slot, step })
		LoadBuiltin(0) => Ok(pushed(low, Console, []))
		LoadBuiltin(6) => Ok(pushed(low, Number, [F64Const(0.0 / 0.0)]))
		LoadBuiltin(7) => Ok(pushed(low, Number, [F64Const(1.0 / 0.0)]))
		LoadBuiltin(place) => {
			name = Ast.global_names_of(Core).get(place) ?? "a builtin"
			Err("the builtin `${name}`")
		}
		MethodLookup(name, _) =>
			match low.stack.last() {
				Ok({ kind: Console, .. }) if name == "log" => Ok(pushed(low, Log, []))
				_ => Err("the method `${name}`")
			}
		CallMethod({ name, site }) => logged(context, low, { name, count: site.count })
		Unary(Negate, _) => unary_lowered(frame, low, { said: "-", number: [F64Neg], result: Number })
		Unary(Plus, _) => unary_lowered(frame, low, { said: "+", number: [], result: Number })
		Unary(Not, _) => {
			taken = operands(frame, low, 1)
			kind = taken.kinds.first() ?? Undefined
			code = test_instructions(frame, kind, { falsy: True })?
			Ok(pushed(taken.low, Boolean, code))
		}
		Unary(TypeOf, _) => Err("`typeof`")
		Unary(BitNot, _) => Err("the bitwise operator `~`")
		Binary(operator, _) => binary_lowered(frame, low, operator)
		MakeClosure({ code, captures, .. }) =>
			if !context.declared.contains(at) {
				Err("a function used as a value (only function declarations are compiled)")
			} else if !captures.all(|slot| is_known(slot_use(context, slot))) {
				Err("a closure, a function that captures a variable")
			} else {
				Ok(pushed(low, Function(code), []))
			}
		Call({ count, .. }) => called(context, low, count)
		Return =>
			if context.is_main {
				Err("a `return` outside a function")
			} else {
				taken = operands(frame, low, 1)
				match taken.kinds.first() ?? Undefined {
					Number => Ok({ ..taken.low, out: taken.low.out.append(Return) })
					other => Err("a function returning ${kind_said(other)}")
				}
			}
		Finish => Ok({ ..low, out: low.out.append(Return) })
		AppendLocal({ slot, .. }) => appended(context, low, slot)
		PushText(_) | TemplatePart(_) => Err("a string")
		PushNull => Err("`null`")
		PushUndefined => Err("`undefined`")
		NewObject | SetField(_) | SpreadFields(_) | GetProperty(_, _) | SetProperty(_, _) | UpdateProperty(_) => Err("an object")
		CheckDestructurable(_) | PropertiesLeft(_) => Err("an object pattern")
		MakeArray(_) | NewArray | AppendItem | AppendSpread(_) => Err("an array")
		GetIndex(_) | SetIndex(_) | UpdateIndex(_) => Err("an index `[...]`")
		DestructureItems(_) | ItemOf(_) | ItemsFrom(_) => Err("an array pattern")
		IterStart(_) | IterNext(_) => Err("a `for ... of`")
		NewInstance(_) | InstanceOf(_) | Construct(_) => Err("a class or `new`")
		CallSpread(_) | CallMethodSpread(_) => Err("a call with a spread")
		CallIndexed(_) => Err("a method call by a computed key")
		EnterTry(_) | LeaveTry | Rethrow => Err("a `try`")
		Throw(_) => Err("a `throw`")
		MissingName({ name, .. }) => Err("the name `${name}`, declared nowhere")
		ThrowUnready({ name, .. }) => Err("the variable `${name}` read before its declaration")
		ThrowConstant(_) | UpdateFixed(_) => Err("a constant assigned")
		Refuse(why) => Err(why)
		Jump(_) | Loop(_) | JumpIfFalse(_) | SkipIfFalsy(_) | SkipIfTruthy(_) | JumpIfSame(_) => crash "Lower.op_lowered: a jump is the structure's"
		SkipIfDefined(_) | SkipIfNotUndefined(_) => Err("`??` or a default value")
		ShortIfNullish(_) => Err("an optional chain `?.`")
	}
}

## Whether a slot's box holds a function declaration for good.
is_known : SlotUse -> Bool
is_known = |slot_kind| match slot_kind {
	Known(_) => True
	_ => False
}

## A unary operator of numbers.
unary_lowered : U64, Low, { said : Str, number : List(Wasm.Instruction), result : Kind } -> Try(Low, Str)
unary_lowered = |frame, low, { said, number, result }| {
	taken = operands(frame, low, 1)
	match taken.kinds.first() ?? Undefined {
		Number => Ok(pushed(taken.low, result, number))
		other => Err("`${said}` of ${kind_said(other)}")
	}
}

## A call of a function declaration with `count` numbers, a wasm `call`.
called : Context, Low, U64 -> Try(Low, Str)
called = |context, low, count| {
	size = low.stack.len()
	callee = (low.stack.get(size - 1 - count) ?? crash "Lower.called: a callee under the arguments").kind
	callee_code = match callee {
		Function(found) => found
		other => return Err("a call of ${kind_said(other)}")
	}
	match item_at(context.program.codes, callee_code).arguments {
		Each(parameters) if parameters == count => {}
		Each(parameters) => return Err("a call with ${count.to_str()} arguments of a function of ${parameters.to_str()} parameters")
		Packed(_) => return Err("a call of a function with default, rest or patterned parameters")
	}
	taken = operands(context.frame, low, count)
	if !taken.kinds.all(|kind| kind == Number) {
		return Err("an argument that is not a number")
	}
	rest = { ..taken.low, stack: taken.low.stack.drop_last(1) }
	Ok(pushed(rest, Number, [Call(code_function(callee_code))]))
}

## `console.log` of `count` numbers: each but the last written with a space
## after it, the last with a newline, by the host.
logged : Context, Low, { name : Str, count : U64 } -> Try(Low, Str)
logged = |context, low, { name, count }| {
	if name != "log" {
		return Err("the method `${name}`")
	}
	if count == 0 {
		return Err("`console.log()` with no arguments")
	}
	ready = spilled(context.frame, low)
	size = ready.stack.len()
	base = size - count
	under = ready.stack.drop_first(base - 2).take_first(2).map(|entry| entry.kind)
	if under != [Console, Log] {
		return Err("the method `log` of a value but console")
	}
	var $out = ready.out
	for i in 0..<count {
		entry = item_at(ready.stack, base + i)
		if entry.kind != Number {
			return Err("`console.log` of ${kind_said(entry.kind)}")
		}
		host = if i + 1 == count { print_number_function } else { write_number_function }
		$out = $out.concat([LocalGet(depth_local(context.frame, base + i, Number)), Call(host)])
	}
	rest = { ..ready, stack: ready.stack.take_first(base - 2), out: $out }
	Ok(pushed(rest, Undefined, []))
}

## A conditional jump's test: the `i32` that is nonzero when it is taken,
## with every value set into its local first, and the kinds left on each
## way. A `Skip*` keeps its value on the way it jumps.
jump_lowered : Context, Bytecode.Op, Low -> Try({ low : Low, taken : List(Kind), fall : List(Kind) }, Str)
jump_lowered = |context, op, low| {
	frame = context.frame
	ready = spilled(frame, low)
	kinds = ready.stack.map(|entry| entry.kind)
	size = kinds.len()
	top = kinds.last() ?? crash "Lower.jump_lowered: a value to test"
	got = |depth| {
		entry = item_at(ready.stack, depth)
		if entry.held == Virtual { [] } else { [LocalGet(depth_local(frame, depth, entry.kind))] }
	}
	popped = kinds.drop_last(1)
	(test, taken, fall) = match op {
		JumpIfFalse(_) => (got(size - 1).concat(test_instructions(frame, top, { falsy: True })?), popped, popped)
		SkipIfFalsy(_) => (got(size - 1).concat(test_instructions(frame, top, { falsy: True })?), kinds, popped)
		SkipIfTruthy(_) => (got(size - 1).concat(test_instructions(frame, top, { falsy: False })?), kinds, popped)
		JumpIfSame(_) => {
			under = item_at(kinds, size - 2)
			same = match (under, top) {
				(Number, Number) => F64Eq
				(Boolean, Boolean) => I32Eq
				_ => return Err("a `switch` case of ${kind_said(under)} and ${kind_said(top)}")
			}
			both = kinds.drop_last(2)
			(got(size - 2).concat(got(size - 1)).append(same), both, both)
		}
		_ => crash "Lower.jump_lowered: a conditional jump"
	}
	stack = fall.map(|kind| { kind, held: if is_virtual(kind) { Virtual } else { InLocal } })
	Ok({ low: { ..ready, stack, out: ready.out.concat(test) }, taken, fall })
}

# A program of numbers compiles.
expect Lower.refusal_text("function f(n) { return n * 2; } console.log(f(21));") == "compiled"

# Loops, `break` and `continue`, `&&` and `%` compile.
expect {
	src = "let t = 0; for (let i = 0; i < 9; i++) { if (i % 2 === 0 && i > 2) continue; if (i > 7) break; t += i; } console.log(t);"
	Lower.refusal_text(src) == "compiled"
}

# A string is refused, naming it and its place.
expect Lower.refusal_text("console.log(\"hi\");") == "refused: a string (code 0, instruction 2)"

# An object is refused.
expect Lower.refusal_text("let o = {}; console.log(1);") == "refused: an object (code 0, instruction 0)"

# A closure over a variable is refused where it is made.
expect {
	src = "let k = 1; function f() { return k; } console.log(f());"
	Lower.refusal_text(src) == "refused: a variable a closure captures (code 0, instruction 0)"
}

# A variable read before anything is assigned to it is refused.
expect {
	src = "let t; console.log(t);"
	Lower.refusal_text(src) == "refused: `undefined` (code 0, instruction 0)"
}

# A boolean held in a variable is refused.
expect Lower.refusal_text("let b = 1 < 2; console.log(1);") == "refused: a variable holding a boolean (code 0, instruction 3)"

# The module for `console.log(-0)`: the three imports, main as function 3,
# its body the constant, its negation set into depth 2's local and read
# back for print_number.
expect {
	made = Lower.module_of("console.log(-0);") ?? crash "a module"
	main = made.functions.first() ?? crash "a function"
	wanted = [F64Const(0.0), F64Neg, LocalSet(6), LocalGet(6), Call(0), Return]
	held = { ..made, functions: [{ ..main, instructions: wanted }] }
	Wasm.module_bytes(made) == Wasm.module_bytes(held) and made.function_imports.len() == 3
}
