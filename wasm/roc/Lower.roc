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
Kind : [
	Number,
	Boolean,
	Function(U64),
	Console,
	Log,
	Undefined,
]

## Where a value on the stack is now: on wasm's stack, in its depth's
## local, or nowhere, for a kind with no wasm value.
Held : [OnStack, InLocal, Virtual]

StackEntry : { kind : Kind, held : Held }

## What a code's pass knows at a place: the kinds on the stack, bottom
## first, and which slots are certainly assigned.
State : { kinds : List(Kind), assigned : List(Bool) }

## The lowering of a run so far: the code's frame size (where the scratch
## and depth locals start), the stack, the slots assigned, and the
## instructions made.
Low : {
	frame : U64,
	stack_entries : List(StackEntry),
	assigned : List(Bool),
	out : List(Wasm.Instruction),
}

## How a code uses a slot: a plain variable (an `f64` local), a box that
## holds a function declaration for good, or a box a closure captures,
## which isn't compiled.
SlotUse : [Plain, Known(U64), Captured]

## What lowering a code needs to know of it.
Context : {
	program : Bytecode.Program,
	code : Bytecode.Code,
	slots : List(SlotUse),
	# The places of the declarations' `MakeClosure`s at the code's start.
	declared : List(U64),
	is_main : Bool,
}

## A refusal, at a place.
Refusal : { at : U64, why : Str }

## Each place's state, `Unseen` where no path reaches.
States : List([Unseen, Seen(State)])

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
		function = code_lowered(program, index)?
		$functions = $functions.append(function)
		match item_at(program.codes, index).arguments {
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
			{
				module_name: "env",
				name: "print_number",
				type_index: 0,
			},
			{
				module_name: "env",
				name: "write_number",
				type_index: 0,
			},
			{
				module_name: "env",
				name: "remainder",
				type_index: 1,
			},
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

## The function of the code at `index`, or its refusal's line.
code_lowered : Bytecode.Program, U64 -> Try(Wasm.Function, Str)
code_lowered = |program, index| {
	code = item_at(program.codes, index)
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
		code,
		slots: slot_uses(program, { index, fuel: program.codes.len() }),
		declared: declarations(code.ops).map(|each| each.place),
		is_main,
	}
	refused = |{ at, why }| "refused: ${why} (${placed(at)})"
	states = states_of(context, parameters).map_err(refused)?
	items = match Structure.structured_items(code.ops) {
		Ok(structured) => structured
		Err(fault) => {
			said = Structure.refusal_or_text(Err(fault))
			return Err("refused: ${said} (code ${index.to_str()})")
		}
	}
	body = body_instructions(context, { states, items }).map_err(refused)?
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
	type_index = if is_main {
		2
	} else {
		3 + parameters
	}
	Ok({ type_index, locals: $locals, instructions: body })
}

## The function declarations at the start of a code: each `MakeClosure`
## followed by the `SetBoxed` of its box, their place, the box's slot and
## the code made.
declarations : List(Bytecode.Op) -> List(
	{
		place : U64,
		slot : U64,
		made : U64,
	},
)
declarations = |instructions| {
	var $found = []
	var $at = 0
	for _ in 0..<instructions.len() {
		match (instructions.get($at), instructions.get($at + 1)) {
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
slot_uses : Bytecode.Program, { index : U64, fuel : U64 } -> List(SlotUse)
slot_uses = |program, { index, fuel }| {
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
					found = captured_use(program, { index, capture, fuel })
					$uses = item_set($uses, { index: slot, replacement: found })
				}
			_ => {}
		}
	}
	$uses
}

## What a closure's captured box holds: the function its maker's box holds
## for good, or `Captured`.
captured_use : Bytecode.Program,
{
	index : U64,
	capture : U64,
	fuel : U64,
} -> SlotUse
captured_use = |program, { index, capture, fuel }| {
	if fuel == 0 {
		return Captured
	}
	for maker in 0..<program.codes.len() {
		for instruction in item_at(program.codes, maker).ops {
			match instruction {
				MakeClosure({ code, captures, .. }) if code == index =>
					return match captures.get(capture) {
						Ok(slot) =>
							match slot_uses(program, { index: maker, fuel: fuel - 1 }).get(slot) {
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

## The state at each place of the code, or the first refusal: a worklist
## over the places until no state changes.
states_of : Context, U64 -> Try(States, Refusal)
states_of = |context, parameters| {
	size = context.code.ops.len()
	frame = context.code.frame_size
	var $assigned = List.repeat(False, frame)
	for slot in 0..<parameters {
		if slot < frame {
			$assigned = item_set($assigned, { index: slot, replacement: True })
		}
	}
	var $states = List.repeat(Unseen, size)
	if size == 0 {
		return Ok($states)
	}
	first = Seen({ kinds: [], assigned: $assigned })
	$states = item_set($states, { index: 0, replacement: first })
	var $work = [0]
	# Each pass of a place can only take slots out of its assigned ones, so
	# the work ends; the bound is that many passes over every place.
	for _ in 0..<(size * (frame + 2) + 1) {
		match $work.last() {
			Err(_) => return Ok($states)
			Ok(at) => {
				$work = $work.drop_last(1)
				state = state_at($states, at)
				nexts = successors(context, { at, state }).map_err(|why| { at, why })?
				for next in nexts {
					if next.to >= size {
						return Err({ at, why: "code that runs past its end" })
					}
					merged = merged_state(item_at($states, next.to), next.state)
					match merged {
						Same => {}
						Changed(made) => {
							$states = item_set($states, { index: next.to, replacement: Seen(made) })
							$work = $work.append(next.to)
						}
						Clash => {
							why = "values of different kinds meeting at one place"
							return Err({ at: next.to, why })
						}
					}
				}
			}
		}
	}
	Ok($states)
}

## A state arriving at a place merged with what the place had: the slots
## assigned on both ways, and the same kinds on the stack, or a clash.
merged_state : [Unseen, Seen(State)], State -> [Same, Changed(State), Clash]
merged_state = |old, arriving| match old {
	Unseen => Changed(arriving)
	Seen(seen) =>
		if seen.kinds != arriving.kinds {
			Clash
		} else {
			var $merged = seen.assigned
			for slot in 0..<seen.assigned.len() {
				both = item_at(seen.assigned, slot) and item_at(arriving.assigned, slot)
				$merged = item_set($merged, { index: slot, replacement: both })
			}
			if $merged == seen.assigned {
				Same
			} else {
				Changed({ kinds: seen.kinds, assigned: $merged })
			}
		}
}

## The places an instruction goes on to, each with the state there.
successors : Context, { at : U64, state : State } -> Try(List({ to : U64, state : State }), Str)
successors = |context, { at, state }| {
	low = run_start(state, { frame: context.code.frame_size, out: [] })
	instruction = item_at(context.code.ops, at)
	match instruction {
		Jump(count) => Ok([{ to: at + 1 + count, state }])
		Loop(count) =>
			if count <= at + 1 {
				Ok([{ to: at + 1 - count, state }])
			} else {
				Err("a jump before the code's start")
			}
		JumpIfFalse(count) | SkipIfFalsy(count) | SkipIfTruthy(count) | JumpIfSame(count) => {
			jumped = jump_lowered(low, instruction)?
			Ok([
				{
					to: at + 1 + count,
					state: { kinds: jumped.taken_kinds, assigned: state.assigned },
				},
				{ to: at + 1, state: { kinds: jumped.fall_kinds, assigned: state.assigned } },
			])
		}
		Return | Finish => {
			_ = instruction_lowered(context, { at, instruction, low })?
			Ok([])
		}
		_ => {
			after = instruction_lowered(context, { at, instruction, low })?
			kinds = after.stack_entries.map(|entry| entry.kind)
			Ok([{ to: at + 1, state: { kinds, assigned: after.assigned } }])
		}
	}
}

## The function's body: the structure's items, each `Code` lowered, each
## `Taken` its test, the values left set into locals before each control.
## A function with a result ends in `unreachable`, since every way out of
## it is a `return`.
body_instructions : Context,
{
	states : States,
	items : List(Structure.Item),
} -> Try(List(Wasm.Instruction), Refusal)
body_instructions = |context, { states, items }| {
	frame = context.code.frame_size
	var $low = { frame, stack_entries: [], assigned: [], out: [] }
	var $running = False
	for item in items {
		match item {
			Code(at) => {
				low = if $running {
					$low
				} else {
					run_start(state_at(states, at), { frame, out: $low.out })
				}
				instruction = item_at(context.code.ops, at)
				lowered = instruction_lowered(context, { at, instruction, low })
				$low = lowered.map_err(|why| { at, why })?
				$running = True
			}
			Taken(at) => {
				low = if $running {
					$low
				} else {
					run_start(state_at(states, at), { frame, out: $low.out })
				}
				jumped = jump_lowered(
					low,
					item_at(context.code.ops, at),
				).map_err(|why| { at, why })?
				$low = jumped.low
				$running = False
			}
			Wasm(instruction) => {
				ready = if $running {
					spill($low)
				} else {
					$low
				}
				$low = { ..ready, out: ready.out.append(instruction) }
				$running = False
			}
		}
	}
	finished = if $running {
		spill($low)
	} else {
		$low
	}
	if context.is_main {
		Ok(finished.out)
	} else {
		Ok(finished.out.append(Unreachable))
	}
}

## The state the pass found at a place the structure reaches.
state_at : States, U64 -> State
state_at = |states, at| match item_at(states, at) {
	Seen(seen) => seen
	Unseen => crash "Lower.state_at: the structure reaches only places the pass reached"
}

## A run's start at a place: every value in its depth's local.
run_start : State, { frame : U64, out : List(Wasm.Instruction) } -> Low
run_start = |state, { frame, out }| {
	stack = state.kinds.map(|kind| { kind, held: resting(kind) })
	{
		frame,
		stack_entries: stack,
		assigned: state.assigned,
		out,
	}
}

## Where a value of a kind rests between runs: in its local, or nowhere.
resting : Kind -> Held
resting = |kind| match kind {
	Number | Boolean => InLocal
	_ => Virtual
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

## The local holding the value of a kind at a depth of the stack_entries: past the
## frame's slots and the two scratch `f64`s, an `f64` and an `i32` a depth.
depth_local : U64, { depth : U64, kind : Kind } -> U64
depth_local = |frame, { depth, kind }| match kind {
	Boolean => frame + 3 + 2 * depth
	_ => frame + 2 + 2 * depth
}

## The code that reads the entry at a depth back from its local, or none
## for a kind with no wasm value.
read_instructions : Low, U64 -> List(Wasm.Instruction)
read_instructions = |low, depth| {
	entry = item_at(low.stack_entries, depth)
	match entry.held {
		Virtual => []
		_ => [LocalGet(depth_local(low.frame, { depth, kind: entry.kind }))]
	}
}

## The run with every value on wasm's stack set into its depth's local, the
## top first.
spill : Low -> Low
spill = |low| {
	var $stack = low.stack_entries
	var $out = low.out
	count = low.stack_entries.len()
	for back in 0..<count {
		depth = count - 1 - back
		entry = item_at($stack, depth)
		match entry.held {
			OnStack => {
				$out = $out.append(LocalSet(depth_local(low.frame, { depth, kind: entry.kind })))
				$stack = item_set(
					$stack,
					{ index: depth, replacement: { kind: entry.kind, held: InLocal } },
				)
			}
			_ => {}
		}
	}
	{ ..low, stack_entries: $stack, out: $out }
}

## The top `count` values' kinds, bottom first, taken off the stack with
## their values on wasm's stack in that picks.
operands : Low, U64 -> { low : Low, kinds : List(Kind) }
operands = |low, count| {
	size = low.stack_entries.len()
	if count > size {
		crash "Lower.operands: an instruction takes no more values than the stack holds"
	}
	base = size - count
	top = low.stack_entries.drop_first(base)
	loaded = top.all(|entry| entry.held != InLocal)
	ready = if loaded {
		low
	} else {
		spill(low)
	}
	var $out = ready.out
	if !loaded {
		for i in 0..<count {
			$out = $out.concat(read_instructions(ready, base + i))
		}
	}
	kinds = top.map(|entry| entry.kind)
	{
		low: {
			..ready,
			stack_entries: ready.stack_entries.take_first(base),
			out: $out,
		},
		kinds,
	}
}

## The run with a value of `kind` push, its code `code`.
push : Low, { kind : Kind, instructions : List(Wasm.Instruction) } -> Low
push = |low, { kind, instructions }| {
	held = match resting(kind) {
		Virtual => Virtual
		_ => OnStack
	}
	{
		..low,
		stack_entries: low.stack_entries.append({ kind, held }),
		out: low.out.concat(instructions),
	}
}

## The top `count` values replaced by those `picks` picks of them, by their
## places from the lowest: `Duplicate` and its kin, through the locals.
shuffle : Low, { count : U64, picks : List(U64) } -> Low
shuffle = |low, { count, picks }| {
	ready = spill(low)
	size = ready.stack_entries.len()
	if count > size {
		crash "Lower.shuffle: an instruction takes no more values than the stack holds"
	}
	base = size - count
	top = ready.stack_entries.drop_first(base)
	var $out = ready.out
	for i in picks {
		$out = $out.concat(read_instructions(ready, base + i))
	}
	made = picks.map(|i| item_at(top, i))
	for back in 0..<made.len() {
		place = made.len() - 1 - back
		entry = item_at(made, place)
		if entry.held != Virtual {
			$out = $out.append(
				LocalSet(depth_local(ready.frame, { depth: base + place, kind: entry.kind })),
			)
		}
	}
	{
		..ready,
		stack_entries: ready.stack_entries.take_first(base).concat(made),
		out: $out,
	}
}

## The run with a slot marked assigned or not.
with_assigned : Low, { slot : U64, assigned : Bool } -> Low
with_assigned = |low, { slot, assigned }|
	if slot < low.assigned.len() {
		{ ..low, assigned: item_set(low.assigned, { index: slot, replacement: assigned }) }
	} else {
		low
	}

## How the code uses a slot.
slot_use : Context, U64 -> SlotUse
slot_use = |context, slot| context.slots.get(slot) ?? Plain

## Whether a slot of the run is certainly assigned.
is_assigned : Low, U64 -> Bool
is_assigned = |low, slot| low.assigned.get(slot) ?? False

## A read of a slot: a plain variable's value, or the function a box holds.
slot_read : Context, { low : Low, slot : U64 } -> Try(Low, Str)
slot_read = |context, { low, slot }| match slot_use(context, slot) {
	Plain =>
		if is_assigned(low, slot) {
			Ok(push(low, { kind: Number, instructions: [LocalGet(slot)] }))
		} else {
			Err("a variable read where it may not be assigned yet")
		}
	Known(made) => Ok(push(low, { kind: Function(made), instructions: [] }))
	Captured => Err("a variable a closure captures")
}

## A write of the top value to a slot, kept on the stack when `keep`.
slot_written : Context,
{
	low : Low,
	slot : U64,
	keep : Bool,
} -> Try(Low, Str)
slot_written = |context, { low, slot, keep }| {
	taken = operands(low, 1)
	kind = taken.kinds.first() ?? Undefined
	match (slot_use(context, slot), kind) {
		(Plain, Number) => {
			written = if keep {
				push(taken.low, { kind: Number, instructions: [LocalTee(slot)] })
			} else {
				{ ..taken.low, out: taken.low.out.append(LocalSet(slot)) }
			}
			Ok(with_assigned(written, { slot, assigned: True }))
		}
		(Plain, Function(_)) => Err("a function used as a value")
		(Plain, other) => Err("a variable holding ${kind_said(other)}")
		(Known(made), Function(written)) if made == written and !keep =>
			Ok(with_assigned(taken.low, { slot, assigned: True }))
		(Known(_), _) => Err("a function declaration's name assigned")
		(Captured, _) => Err("a variable a closure captures")
	}
}

## A plain variable a `++`, `--` or `+=` changes, or why it can't be.
changed_slot : Context, { low : Low, slot : U64 } -> Try(U64, Str)
changed_slot = |context, { low, slot }| match slot_use(context, slot) {
	Plain =>
		if is_assigned(low, slot) {
			Ok(slot)
		} else {
			Err("a variable updated where it may not be assigned yet")
		}
	Known(_) => Err("a function declaration's name updated")
	Captured => Err("a variable a closure captures")
}

## `++` or `--` of a plain variable, the value it answers left.
update_slot : Context,
{
	low : Low,
	slot : U64,
	step : Bytecode.Update,
} -> Try(Low, Str)
update_slot = |context, { low, slot, step }| {
	changed = changed_slot(context, { low, slot })?
	code = match step.fixity {
		Postfix => [
			LocalGet(changed),
			LocalGet(changed),
			F64Const(step.delta),
			F64Add,
			LocalSet(changed),
		]
		Prefix => [
			LocalGet(changed),
			F64Const(step.delta),
			F64Add,
			LocalTee(changed),
		]
	}
	Ok(push(low, { kind: Number, instructions: code }))
}

## `+=` of a plain variable that holds a number: the sum set and left.
## A double's `+` is commutative, so the variable's value can go second.
slot_sum : Context, { low : Low, slot : U64 } -> Try(Low, Str)
slot_sum = |context, { low, slot }| {
	changed = changed_slot(context, { low, slot })?
	taken = operands(low, 1)
	match taken.kinds.first() ?? Undefined {
		Number => Ok(
			push(
				taken.low,
				{ kind: Number, instructions: [LocalGet(changed), F64Add, LocalTee(changed)] },
			),
		)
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
test_instructions : U64, { kind : Kind, falsy : Bool } -> Try(List(Wasm.Instruction), Str)
test_instructions = |frame, { kind, falsy }| {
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

## The code that leaves 1 when the double in `local` is an integer no
## larger than 2^53 (so never NaN or infinite).
whole_instructions : U64 -> List(Wasm.Instruction)
whole_instructions = |local| [
	LocalGet(local),
	F64Trunc,
	LocalGet(local),
	F64Eq,
	LocalGet(local),
	F64Abs,
	F64Const(exact_limit),
	F64Le,
	I32And,
]

## JavaScript's `%` of the two numbers on top. When both are integers no
## larger than 2^53 and the divisor isn't 0, it is i64's `rem_s`, exact; the
## result takes the dividend's sign, so a zero is -0 after a negative one,
## as in JavaScript. Any other pair goes to the host's `%`.
remainder_instructions : U64 -> List(Wasm.Instruction)
remainder_instructions = |frame| {
	dividend = frame
	divisor = frame + 1
	tested = [LocalSet(divisor), LocalSet(dividend)]
		.concat(whole_instructions(dividend))
		.concat(whole_instructions(divisor))
		.concat([
			I32And,
			LocalGet(divisor),
			F64Const(0.0),
			F64Ne,
			I32And,
			If(Value(F64)),
		])
	exact = [
		LocalGet(dividend),
		I64TruncF64S,
		LocalGet(divisor),
		I64TruncF64S,
		I64RemS,
		F64ConvertI64S,
		LocalGet(dividend),
		F64Copysign,
	]
	tested.concat(exact).concat([
		Else,
		LocalGet(dividend),
		LocalGet(divisor),
		Call(remainder_function),
		End,
	])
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
binary_lowered : Low, Ast.BinaryOperator -> Try(Low, Str)
binary_lowered = |low, operator| {
	taken = operands(low, 2)
	(left, right) = match taken.kinds {
		[first_kind, second_kind] => (first_kind, second_kind)
		_ => crash "Lower.binary_lowered: two operands"
	}
	said = operator_said(operator)
	numbers = |code, kind|
		match (left, right) {
			(Number, Number) => Ok(push(taken.low, { kind, instructions: code }))
			(Number, other) | (other, _) => Err("`${said}` of ${kind_said(other)}")
		}
	match operator {
		Add => numbers([F64Add], Number)
		Subtract => numbers([F64Sub], Number)
		Multiply => numbers([F64Mul], Number)
		Divide => numbers([F64Div], Number)
		Remainder => numbers(remainder_instructions(low.frame), Number)
		Less => numbers([F64Lt], Boolean)
		LessOrEqual => numbers([F64Le], Boolean)
		Greater => numbers([F64Gt], Boolean)
		GreaterOrEqual => numbers([F64Ge], Boolean)
		StrictEqual | StrictNotEqual => {
			same = operator == StrictEqual
			compared = match (left, right) {
				(Number, Number) => if same {
					F64Eq
				} else {
					F64Ne
				}
				(Boolean, Boolean) => if same {
					I32Eq
				} else {
					I32Ne
				}
				_ => return Err("`${said}` of ${kind_said(left)} and ${kind_said(right)}")
			}
			Ok(push(taken.low, { kind: Boolean, instructions: [compared] }))
		}
		Power => Err("`**`")
		_ => Err("the bitwise operator `${said}`")
	}
}

## One instruction at a place that isn't a jump, lowered onto the run.
instruction_lowered : Context,
{
	at : U64,
	instruction : Bytecode.Op,
	low : Low,
} -> Try(Low, Str)
instruction_lowered = |context, { at, instruction, low }| match instruction {
	PushNumber(x) => Ok(push(low, { kind: Number, instructions: [F64Const(x)] }))
	PushBoolean(truth) => {
		bit = if truth {
			1
		} else {
			0
		}
		Ok(push(low, { kind: Boolean, instructions: [I32Const(bit)] }))
	}
	Pop => {
		top = low.stack_entries.last() ?? crash "Lower.instruction_lowered: a value to pop"
		dropped = if top.held == OnStack {
			[Drop]
		} else {
			[]
		}
		Ok({
			..low,
			stack_entries: low.stack_entries.drop_last(1),
			out: low.out.concat(dropped),
		})
	}
	Duplicate => Ok(shuffle(low, { count: 1, picks: [0, 0] }))
	DuplicatePair => Ok(shuffle(low, { count: 2, picks: [0, 1, 0, 1] }))
	Nip => Ok(shuffle(low, { count: 2, picks: [1] }))
	Swap => Ok(shuffle(low, { count: 2, picks: [1, 0] }))
	Rotate => Ok(shuffle(low, { count: 3, picks: [1, 2, 0] }))
	LoadLocal(slot) => slot_read(context, { low, slot })
	LoadBoxed({ slot, .. }) => slot_read(context, { low, slot })
	PeekBoxed(slot) => slot_read(context, { low, slot })
	StoreLocal(slot) => slot_written(context, { low, slot, keep: True })
	StoreBoxed({ slot, .. }) => slot_written(context, { low, slot, keep: True })
	SetLocal(slot) => slot_written(context, { low, slot, keep: False })
	SetBoxed(slot) => slot_written(context, { low, slot, keep: False })
	NewBox(slot) =>
		match slot_use(context, slot) {
			Plain => Ok(with_assigned(low, { slot, assigned: False }))
			_ => Err("a variable a closure captures")
		}
	CopyBox(slot) =>
		match slot_use(context, slot) {
			Plain => Ok(low)
			_ => Err("a variable a closure captures")
		}
	UpdateLocal({ slot, step }) => update_slot(context, { low, slot, step })
	UpdateBoxed({ slot, step, .. }) => update_slot(context, { low, slot, step })
	AppendLocal({ slot, .. }) => slot_sum(context, { low, slot })
	LoadBuiltin(0) => Ok(push(low, { kind: Console, instructions: [] }))
	LoadBuiltin(6) => Ok(push(low, { kind: Number, instructions: [F64Const(0.0 / 0.0)] }))
	LoadBuiltin(7) => Ok(push(low, { kind: Number, instructions: [F64Const(1.0 / 0.0)] }))
	LoadBuiltin(place) => {
		match Ast.global_names_of(Core).get(place) {
			Ok(name) => Err("the builtin `${name}`")
			Err(_) => Err("a builtin of the canvas library")
		}
	}
	MethodLookup(name, _) =>
		match low.stack_entries.last() {
			Ok({ kind: Console, .. }) if name == "log" => Ok(
				push(low, { kind: Log, instructions: [] }),
			)
			_ => Err("the method `${name}`")
		}
	CallMethod({ name, site }) => log_numbers({ low, name, count: site.count })
	Unary(Negate, _) => unary_lowered(low, { said: "-", instructions: [F64Neg] })
	Unary(Plus, _) => unary_lowered(low, { said: "+", instructions: [] })
	Unary(Not, _) => {
		taken = operands(low, 1)
		kind = taken.kinds.first() ?? Undefined
		code = test_instructions(low.frame, { kind, falsy: True })?
		Ok(push(taken.low, { kind: Boolean, instructions: code }))
	}
	Unary(TypeOf, _) => Err("`typeof`")
	Unary(BitNot, _) => Err("the bitwise operator `~`")
	Binary(operator, _) => binary_lowered(low, operator)
	MakeClosure({ code, captures, .. }) =>
		if !context.declared.contains(at) {
			Err("a function used as a value (only function declarations are compiled)")
		} else if !captures.all(|slot| is_known(slot_use(context, slot))) {
			Err("a closure, a function that captures a variable")
		} else {
			Ok(push(low, { kind: Function(code), instructions: [] }))
		}
	Call({ count, .. }) => call_declaration(context, { low, count })
	Return =>
		if context.is_main {
			Err("a `return` outside a function")
		} else {
			taken = operands(low, 1)
			match taken.kinds.first() ?? Undefined {
				Number => Ok({ ..taken.low, out: taken.low.out.append(Return) })
				other => Err("a function returning ${kind_said(other)}")
			}
		}
	Finish => Ok({ ..low, out: low.out.append(Return) })
	PushText(_) | TemplatePart(_) => Err("a string")
	PushNull => Err("`null`")
	PushUndefined => Err("`undefined`")
	NewObject | SetField(_) | SpreadFields(_) => Err("an object")
	GetProperty(_, _) | SetProperty(_, _) | UpdateProperty(_) => Err("an object")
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
	SkipIfDefined(_) | SkipIfNotUndefined(_) => Err("`??` or a default value")
	ShortIfNullish(_) => Err("an optional chain `?.`")
	_ => Err("an instruction the lowering doesn't take yet")
}

## Whether a slot's box holds a function declaration for good.
is_known : SlotUse -> Bool
is_known = |slot_kind| match slot_kind {
	Known(_) => True
	_ => False
}

## A unary operator of numbers.
unary_lowered : Low, { said : Str, instructions : List(Wasm.Instruction) } -> Try(Low, Str)
unary_lowered = |low, { said, instructions }| {
	taken = operands(low, 1)
	match taken.kinds.first() ?? Undefined {
		Number => Ok(push(taken.low, { kind: Number, instructions }))
		other => Err("`${said}` of ${kind_said(other)}")
	}
}

## A call of a function declaration with `count` numbers, a wasm `call`.
call_declaration : Context, { low : Low, count : U64 } -> Try(Low, Str)
call_declaration = |context, { low, count }| {
	size = low.stack_entries.len()
	callee_entry = match low.stack_entries.get(size - 1 - count) {
		Ok(found) => found
		Err(_) => crash "Lower: a callee under the arguments"
	}
	callee = callee_entry.kind
	callee_code = match callee {
		Function(found) => found
		other => return Err("a call of ${kind_said(other)}")
	}
	match item_at(context.program.codes, callee_code).arguments {
		Each(parameters) if parameters == count => {}
		Each(parameters) => {
			wanted = "a function of ${parameters.to_str()} parameters"
			counts = "${count.to_str()} arguments of ${wanted}"
			return Err("a call with ${counts}")
		}
		Packed(_) => return Err("a call of a function with default, rest or patterned parameters")
	}
	taken = operands(low, count)
	if !taken.kinds.all(|kind| kind == Number) {
		return Err("an argument that is not a number")
	}
	rest = { ..taken.low, stack_entries: taken.low.stack_entries.drop_last(1) }
	Ok(push(rest, { kind: Number, instructions: [Call(code_function(callee_code))] }))
}

## `console.log` of `count` numbers: each but the last written with a space
## after it, the last with a newline, by the host.
log_numbers : {
	low : Low,
	name : Str,
	count : U64,
} -> Try(Low, Str)
log_numbers = |{ low, name, count }| {
	if name != "log" {
		return Err("the method `${name}`")
	}
	if count == 0 {
		return Err("`console.log()` with no arguments")
	}
	ready = spill(low)
	size = ready.stack_entries.len()
	base = size - count
	under = ready.stack_entries.drop_first(base - 2).take_first(2).map(|entry| entry.kind)
	if under != [Console, Log] {
		return Err("the method `log` of a value but console")
	}
	var $out = ready.out
	for i in 0..<count {
		entry = item_at(ready.stack_entries, base + i)
		if entry.kind != Number {
			return Err("`console.log` of ${kind_said(entry.kind)}")
		}
		host = if i + 1 == count {
			print_number_function
		} else {
			write_number_function
		}
		$out = $out.concat(read_instructions(ready, base + i)).append(Call(host))
	}
	rest = {
		..ready,
		stack_entries: ready.stack_entries.take_first(base - 2),
		out: $out,
	}
	Ok(push(rest, { kind: Undefined, instructions: [] }))
}

## A conditional jump's test: the `i32` that is nonzero when it is taken,
## with every value set into its local first, and the kinds left on each
## way. A `Skip*` keeps its value on the way it jumps.
jump_lowered : Low,
Bytecode.Op -> Try(
	{
		low : Low,
		taken_kinds : List(Kind),
		fall_kinds : List(Kind),
	},
	Str,
)
jump_lowered = |low, instruction| {
	ready = spill(low)
	kinds = ready.stack_entries.map(|entry| entry.kind)
	size = kinds.len()
	top = kinds.last() ?? crash "Lower.jump_lowered: a value to test"
	popped = kinds.drop_last(1)
	tested = |falsy| test_instructions(ready.frame, { kind: top, falsy })
	(test, taken, fall) = match instruction {
		JumpIfFalse(_) => (
			read_instructions(ready, size - 1).concat(tested(True)?),
			popped,
			popped,
		)
		SkipIfFalsy(_) => (
			read_instructions(ready, size - 1).concat(tested(True)?),
			kinds,
			popped,
		)
		SkipIfTruthy(_) => (
			read_instructions(ready, size - 1).concat(tested(False)?),
			kinds,
			popped,
		)
		JumpIfSame(_) => {
			under = item_at(kinds, size - 2)
			same = match (under, top) {
				(Number, Number) => F64Eq
				(Boolean, Boolean) => I32Eq
				_ => return Err("a `switch` case of ${kind_said(under)} and ${kind_said(top)}")
			}
			both = kinds.drop_last(2)
			(
				read_instructions(
					ready,
					size - 2,
				).concat(read_instructions(ready, size - 1)).append(same),
				both,
				both,
			)
		}
		_ => crash "Lower.jump_lowered: a conditional jump"
	}
	stack = fall.map(|kind| { kind, held: resting(kind) })
	Ok({
		low: {
			..ready,
			stack_entries: stack,
			out: ready.out.concat(test),
		},
		taken_kinds: taken,
		fall_kinds: fall,
	})
}

# A program of numbers compiles.
expect Lower.refusal_text("function f(n) { return n * 2; } console.log(f(21));") == "compiled"

# Loops, `break` and `continue`, `&&`, `%` and `+=` compile.
expect {
	src = [
		"let t = 0;",
		"for (let i = 0; i < 9; i++) {",
		"if (i % 2 === 0 && i > 2) continue;",
		"if (i > 7) break;",
		"t += i;",
		"}",
		"console.log(t);",
	]
	Lower.refusal_text(Str.join_with(src, " ")) == "compiled"
}

# A string is refused, naming it and its place.
expect Lower.refusal_text("console.log(\"hi\");") == "refused: a string (code 0, instruction 2)"

# An object is refused.
expect {
	said = Lower.refusal_text("let o = {}; console.log(1);")
	said == "refused: an object (code 0, instruction 0)"
}

# A function that reads a variable around it is refused at the read.
expect {
	src = "let k = 1; function f() { return k; } console.log(f());"
	Lower.refusal_text(src) == "refused: a variable a closure captures (code 0, instruction 0)"
}

# `undefined`, here a declaration's with no value, is refused.
expect {
	said = Lower.refusal_text("let t; console.log(t);")
	said == "refused: `undefined` (code 0, instruction 0)"
}

# A boolean held in a variable is refused.
expect {
	said = Lower.refusal_text("let b = 1 < 2; console.log(1);")
	said == "refused: a variable holding a boolean (code 0, instruction 3)"
}

# The module for `console.log(-0)`: the three imports, main as function 3,
# its body the constant, its negation set into depth 2's local and read
# back for print_number.
expect {
	made = Lower.module_of("console.log(-0);") ?? crash "a module"
	main = made.functions.first() ?? crash "a function"
	wanted = [
		F64Const(0.0),
		F64Neg,
		LocalSet(6),
		LocalGet(6),
		Call(0),
		Return,
	]
	held = { ..made, functions: [{ ..main, instructions: wanted }] }
	Wasm.module_bytes(made) == Wasm.module_bytes(held) and made.function_imports.len() == 3
}
