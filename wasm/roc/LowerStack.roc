## This module is the wasm lowering's stack and slots (wasm/roc/Lower.roc):
## where each value of the bytecode's stack is held (on wasm's stack, in its
## depth's local, or nowhere for a kind with no wasm value), the spills
## before a control and the reads after it, a kind converted where two meet,
## and a variable's reads, writes and updates, each held to what its slot
## holds.

import js.Bytecode
import kava.KavaTypes
import Strings
import Wasm
import LowerTypes

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Held : LowerTypes.Held

Holds : LowerTypes.Holds

Kind : LowerTypes.Kind

Layout : LowerTypes.Layout

Low : LowerTypes.Low

Refusal : LowerTypes.Refusal

SlotUse : LowerTypes.SlotUse

State : LowerTypes.State

States : LowerTypes.States

TopConstant : LowerTypes.TopConstant

LowerStack :: [].{

	## What each slot holds in all the function, from every place's state, or
	## the refusal where one holds a number at one place and a string at
	## another, which no join of the two ways met. A slot that holds nothing
	## at a place is passed by: it neither sets nor clashes. A place whose holds
	## are the last place read's is passed by whole: once a place's holds are
	## read, each slot it holds something in holds that here for good, so a
	## second reading changes nothing and finds no clash. Most places hold what
	## the place before held, so a large frame is read at the few places where
	## what its slots hold changes (QUADRATIC.md, entry 14).
	slot_holds : States, U64 -> Try(List(Holds), Refusal)
	slot_holds = |states, frame| {
		var $holds = List.repeat(Unset, frame)
		var $last = []
		for at in 0..<states.len() {
			match LowerTypes.item_at(states, at) {
				Seen(seen) =>
					if seen.holds != $last {
						var $slot = 0
						for held in seen.holds {
							if held != Unset {
								had = LowerTypes.item_at($holds, $slot)
								if had == Unset {
									$holds = LowerTypes.item_set(
										$holds,
										{ index: $slot, replacement: held },
									)
								} else if held != had {
									return Err({ at, why: LowerTypes.mixed_said(had, held) })
								}
							}
							$slot = $slot + 1
						}
						$last = seen.holds
					}
				Unseen => {}
			}
		}
		Ok($holds)
	}

	## The state the pass found at a place the structure reaches.
	state_at : States, U64 -> State
	state_at = |states, at| match LowerTypes.item_at(states, at) {
		Seen(seen) => seen
		Unseen => crash "LowerStack.state_at: the structure reaches only places the pass reached"
	}

	## A run's start at a place: every value in its depth's local.
	run_start : State, { layout : Layout, out : List(Wasm.Instruction) } -> Low
	run_start = |state, { layout, out }| {
		stack = state.kinds.map(|kind| { kind, held: resting(kind) })
		{
			frame: layout.frame,
			texts: layout.texts,
			routines: layout.routines,
			integers: layout.integers,
			scalars: layout.scalars,
			stack_entries: stack,
			assigned: state.assigned,
			holds: state.holds,
			out,
		}
	}

	## Where a value of a kind rests between runs: in its local, or nowhere.
	resting : Kind -> Held
	resting = |kind| match kind {
		Number | Integer | Text | Boolean | Array(_) | Object(_) => InLocal
		_ => Virtual
	}

	## The kind a value of `kind` rests as between runs: an `Integer` as a
	## number, its double's `f64` local, so each place's kinds are one.
	resting_kind : Kind -> Kind
	resting_kind = |kind| match kind {
		Integer => Number
		other => other
	}

	## The local holding the value of a kind at a depth of the stack: past the
	## frame's slots and the two scratch `f64`s, an `f64` and an `i32` a depth;
	## a string's past the scratch `i64`, an `i64` a depth.
	depth_local : Low, { depth : U64, kind : Kind } -> U64
	depth_local = |low, { depth, kind }| match kind {
		Boolean => low.frame + 3 + 2 * depth
		Text | Array(_) | Object(_) => low.texts + 1 + depth
		Integer => low.integers + depth
		_ => low.frame + 2 + 2 * depth
	}

	## The code that reads the entry at a depth back from its local, or none
	## for a kind with no wasm value.
	read_instructions : Low, U64 -> List(Wasm.Instruction)
	read_instructions = |low, depth| {
		entry = LowerTypes.item_at(low.stack_entries, depth)
		match entry.held {
			Virtual => []
			_ => [LocalGet(depth_local(low, { depth, kind: entry.kind }))]
		}
	}

	## The run with every value on wasm's stack set into its depth's local, the
	## top first. Its stack and code are taken out of the run before they grow,
	## and the run read without them: a run still holding its code while a var
	## grows the same list copies the whole list at the first append
	## (QUADRATIC.md, entry 14). `kind_converted` and `operands` do the same.
	spill : Low -> Low
	spill = |given| {
		var $stack = given.stack_entries
		var $out = given.out
		low = { ..given, stack_entries: [], out: [] }
		count = $stack.len()
		for back in 0..<count {
			depth = count - 1 - back
			entry = LowerTypes.item_at($stack, depth)
			match entry.held {
				OnStack => {
					$out = $out.append(LocalSet(depth_local(low, { depth, kind: entry.kind })))
					$stack = LowerTypes.item_set(
						$stack,
						{ index: depth, replacement: { kind: entry.kind, held: InLocal } },
					)
				}
				_ => {}
			}
		}
		{ ..low, stack_entries: $stack, out: $out }
	}

	## The run with every value set into its depth's local as `spill` sets it,
	## and each `Integer` then made a number, as every run's start reads it
	## (`run_start`): before a control, whose way on may be met by another.
	settled_run : Low -> Low
	settled_run = |low| {
		var $low = spill(low)
		for depth in 0..<$low.stack_entries.len() {
			$low = number_at($low, depth)
		}
		$low
	}

	## The run with the `Integer` at a depth made a number (exactly: js-x86's
	## `Integer`s are within 2^53, `kind_converted`). Any other kind is left.
	number_at : Low, U64 -> Low
	number_at = |low, depth| kind_converted(low, { depth, from: Integer, to: Number })

	## The run with the number at a depth made an `Integer`, where js-x86's
	## facts prove it one, so `i64.trunc_f64_s` is exact and never traps
	## (`kind_converted`). Any other kind is left.
	integer_at : Low, U64 -> Low
	integer_at = |low, depth| kind_converted(low, { depth, from: Number, to: Integer })

	## The two values on top made `Integer`s (`integer_at`), the rule's one
	## home for an operator's two `Integer`s. A whole literal on
	## top (`literal_on_top`) is taken off while the value under it is made
	## one and put back as an `i64.const`, so it is never set aside into a
	## local and stays a constant wasm's compiler sees (and a constant
	## divisor's way, LowerOperators' `constant_remainder_instructions`).
	integers_on_top : Low -> Low
	integers_on_top = |low| {
		size = low.stack_entries.len()
		match literal_on_top(low) {
			Ok(whole) => {
				under = {
					..low,
					stack_entries: low.stack_entries.drop_last(1),
					out: low.out.drop_last(1),
				}
				literal = { kind: Integer, instructions: [I64Const(whole)] }
				push(integer_at(under, size - 2), literal)
			}
			Err(NotLiteral) => integer_at(integer_at(low, size - 2), size - 1)
		}
	}

	## The whole literal on top, when the value on top is on wasm's stack and
	## its code is one constant: an `i64.const`, or an `f64.const` of a whole
	## number within 2^53.
	literal_on_top : Low -> Try(I64, [NotLiteral])
	literal_on_top = |low| match (low.stack_entries.last(), low.out.last()) {
		(Ok({ held: OnStack, kind: Integer }), Ok(I64Const(whole))) => Ok(whole)
		(Ok({ held: OnStack, kind: Number }), Ok(F64Const(x))) =>
			match x.to_i64_try() {
				Ok(whole) if whole.to_f64() == x and is_exact(whole) => Ok(whole)
				_ => Err(NotLiteral)
			}
		_ => Err(NotLiteral)
	}

	## The top `count` values' kinds, bottom first, taken off the stack with
	## their values on wasm's stack in that picks.
	operands : Low, U64 -> { low : Low, kinds : List(Kind) }
	operands = |low, count| {
		size = low.stack_entries.len()
		if count > size {
			crash "LowerStack.operands: an instruction takes no more values than the stack holds"
		}
		base = size - count
		top = low.stack_entries.drop_first(base)
		# The values on wasm's stack stay there when none in a local is under
		# one of them: those in locals are read on top of them.
		# While loops, not `for`s, whose every step cost the dev build a thousand
		# instructions and more, at every instruction's operands.
		var $local = False
		var $ordered = True
		var $at = base
		while $at < size {
			match LowerTypes.item_at(low.stack_entries, $at).held {
				InLocal => {
					$local = True
				}
				OnStack if $local => {
					$ordered = False
				}
				_ => {}
			}
			$at = $at + 1
		}
		ready = if $ordered {
			low
		} else {
			spill(low)
		}
		var $out = ready.out
		rest = { ..ready, out: [] }
		var $i = 0
		while $i < count {
			if LowerTypes.item_at(rest.stack_entries, base + $i).held == InLocal {
				$out = $out.concat(read_instructions(rest, base + $i))
			}
			$i = $i + 1
		}
		kinds = top.map(|entry| entry.kind)
		{
			low: {
				..rest,
				stack_entries: rest.stack_entries.take_first(base),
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
			crash "LowerStack.shuffle: an instruction takes no more values than the stack holds"
		}
		base = size - count
		top = ready.stack_entries.drop_first(base)
		var $out = ready.out
		rest = { ..ready, out: [] }
		for i in picks {
			$out = $out.concat(read_instructions(rest, base + i))
		}
		made = picks.map(|i| LowerTypes.item_at(top, i))
		for back in 0..<made.len() {
			place = made.len() - 1 - back
			entry = LowerTypes.item_at(made, place)
			if entry.held != Virtual {
				$out = $out.append(
					LocalSet(depth_local(rest, { depth: base + place, kind: entry.kind })),
				)
			}
		}
		{
			..rest,
			stack_entries: rest.stack_entries.take_first(base).concat(made),
			out: $out,
		}
	}

	## The run with a slot marked assigned or not.
	with_assigned : Low, { slot : U64, assigned : Bool } -> Low
	with_assigned = |low, { slot, assigned }|
		if slot < low.assigned.len() {
			{
				..low,
				assigned: LowerTypes.item_set(low.assigned, { index: slot, replacement: assigned }),
			}
		} else {
			low
		}

	## What a slot of the run holds.
	held_by : Low, U64 -> Holds
	held_by = |low, slot| low.holds.get(slot) ?? Unset

	## How the code uses a slot.
	slot_use : Context, U64 -> SlotUse
	slot_use = |context, slot| context.slots.get(slot) ?? Plain

	## Whether a slot of the run is certainly assigned.
	is_assigned : Low, U64 -> Bool
	is_assigned = |low, slot| low.assigned.get(slot) ?? False

	## A read of a slot: a plain variable's value, a top-level constant's, or
	## the function a box holds.
	slot_read : Context, { low : Low, slot : U64 } -> Try(Low, Str)
	slot_read = |context, { low, slot }| match slot_use(context, slot) {
		Plain => plain_read(context, { low, slot })
		Constant(_) if context.is_main => plain_read(context, { low, slot })
		Constant(held) => {
			constant = top_constant(context, held)
			code = match constant.read_as {
				Literal(x) => [F64Const(x)]
				Global(index) => [GlobalGet(index)]
			}
			Ok(push(low, { kind: constant.kind, instructions: code }))
		}
		Known(made) => Ok(push(low, { kind: Function(made), instructions: [] }))
		Table(name) => Ok(push(low, { kind: ClassTable(name), instructions: [] }))
		Captured => Err("a variable a closure captures")
	}

	## A write of the top value to a slot, kept on the stack when `keep`; a
	## top-level constant's value is set in its global too.
	slot_written : Context,
	{
		low : Low,
		slot : U64,
		keep : Bool,
	} -> Try(Low, Str)
	slot_written = |context, { low, slot, keep }| {
		written = variable_written(context, { low, slot, keep })?
		match slot_use(context, slot) {
			Constant(held) if context.is_main =>
				match top_constant(context, held).read_as {
					Global(index) => Ok({
						..written,
						out: written.out.concat([LocalGet(slot), GlobalSet(index)]),
					})
					Literal(_) => Ok(written)
				}
			_ => Ok(written)
		}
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
		match held_by(low, changed) {
			HoldsText => return Err("`++` or `--` of a string")
			HoldsBoolean => return Err("`++` or `--` of a boolean")
			HoldsArray(_) => return Err("`++` or `--` of an array")
			HoldsObject(_) | HoldsScalar(_) => return Err("`++` or `--` of an object")
			_ => {}
		}
		if context.integer_slots.contains(changed) {
			# The facts keep an `Integer` in the slot, stepped or not.
			delta = I64Const(
				step.delta.to_i64_try() ?? crash "LowerStack.update_slot: a step of 1 or -1",
			)
			stepped = match step.fixity {
				Postfix => [
					LocalGet(changed),
					LocalGet(changed),
					delta,
					I64Add,
					LocalSet(changed),
				]
				Prefix => [
					LocalGet(changed),
					delta,
					I64Add,
					LocalTee(changed),
				]
			}
			return Ok(push(low, { kind: Integer, instructions: stepped }))
		}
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

	## `+=` of a plain variable: the sum set and left. A double's `+` is
	## commutative, so the variable's value can go second; a string's is not,
	## so the value added waits in the scratch `i64` (a number made its string
	## first) while the variable's goes under it.
	slot_sum : Context, { low : Low, slot : U64 } -> Try(Low, Str)
	slot_sum = |context, { low, slot }| {
		changed = changed_slot(context, { low, slot })?
		size = low.stack_entries.len()
		if context.integer_slots.contains(changed) {
			# The facts keep an `Integer` in the slot, so the sum is one.
			summed = operands(integer_top(low), 1)
			if summed.kinds == [Integer] {
				code = [LocalGet(changed), I64Add, LocalTee(changed)]
				return Ok(push(summed.low, { kind: Integer, instructions: code }))
			}
		}
		taken = operands(number_at(low, size - 1), 1)
		operand = taken.kinds.first() ?? Undefined
		concat = [
			LocalSet(low.texts),
			LocalGet(changed),
			LocalGet(low.texts),
			Call(low.routines + Strings.concat_routine),
			LocalTee(changed),
		]
		match (held_by(low, changed), operand) {
			(HoldsText, Text) => Ok(push(taken.low, { kind: Text, instructions: concat }))
			(HoldsText, Number) => {
				code = [
					LocalGet(changed),
					I64Const(0),
					Call(low.routines + Strings.number_joined_routine),
					LocalTee(changed),
				]
				Ok(push(taken.low, { kind: Text, instructions: code }))
			}
			(HoldsText, other) => Err("`+=` of ${LowerTypes.kind_said(other)} to a string")
			(HoldsBoolean, _) => Err("`+=` to a boolean")
			(HoldsArray(_), _) => Err("`+=` to an array")
			(HoldsObject(_), _) | (HoldsScalar(_), _) => Err("`+=` to an object")
			(_, Text) => Err(mixed_slot)
			(_, Number) => Ok(
				push(
					taken.low,
					{ kind: Number, instructions: [LocalGet(changed), F64Add, LocalTee(changed)] },
				),
			)
			(_, other) => Err("`+=` of ${LowerTypes.kind_said(other)}")
		}
	}
}

## A refusal of a variable that holds both kinds.
mixed_slot : Str
mixed_slot = "a variable holding a number and a string"

## The run with the number on top made an `Integer` (`integer_at`).
integer_top : Low -> Low
integer_top = |low| LowerStack.integer_at(low, low.stack_entries.len() - 1)

## The run with the value at a depth, of kind `from`, made one of `to`, a
## number and an `Integer` either way. In its local, it goes from its depth's
## local of the one kind to the other's. On wasm's stack, the values over it
## are set into their locals first, so it is the top, and it is converted
## there; a literal is made the other kind's literal.
kind_converted : Low,
{
	depth : U64,
	from : Kind,
	to : Kind,
} -> Low
kind_converted = |low, { depth, from, to }| {
	entry = LowerTypes.item_at(low.stack_entries, depth)
	if entry.kind != from {
		return low
	}
	conversion = if to == Integer {
		I64TruncF64S
	} else {
		F64ConvertI64S
	}
	match entry.held {
		InLocal => {
			code = [
				LocalGet(LowerStack.depth_local(low, { depth, kind: from })),
				conversion,
				LocalSet(LowerStack.depth_local(low, { depth, kind: to })),
			]
			stack = LowerTypes.item_set(
				low.stack_entries,
				{ index: depth, replacement: { kind: to, held: InLocal } },
			)
			{
				..low,
				stack_entries: stack,
				out: low.out.concat(code),
			}
		}
		OnStack => {
			var $stack = low.stack_entries
			var $out = low.out
			rest = { ..low, stack_entries: [], out: [] }
			count = $stack.len()
			for back in 0..<(count - 1 - depth) {
				above = count - 1 - back
				over = LowerTypes.item_at($stack, above)
				if over.held == OnStack {
					$out = $out.append(
						LocalSet(LowerStack.depth_local(rest, { depth: above, kind: over.kind })),
					)
					$stack = LowerTypes.item_set(
						$stack,
						{ index: above, replacement: { ..over, held: InLocal } },
					)
				}
			}
			converted = match ($out.last(), to) {
				(Ok(F64Const(x)), Integer) =>
					match x.to_i64_try() {
						Ok(whole) if whole.to_f64() == x =>
							$out.drop_last(1).append(I64Const(whole))
						_ => $out.append(conversion)
					}
				(Ok(I64Const(whole)), Number) => $out.drop_last(1).append(F64Const(whole.to_f64()))
				_ => $out.append(conversion)
			}
			stack = LowerTypes.item_set(
				$stack,
				{ index: depth, replacement: { kind: to, held: OnStack } },
			)
			{ ..rest, stack_entries: stack, out: converted }
		}
		Virtual => low
	}
}

## The run with what a slot holds set.
with_held : Low, { slot : U64, held : Holds } -> Low
with_held = |low, { slot, held }|
	if slot < low.holds.len() {
		{ ..low, holds: LowerTypes.item_set(low.holds, { index: slot, replacement: held }) }
	} else {
		low
	}

## A plain variable's value, where it is certainly assigned: an `Integer`
## from an integer local (`integer_locals`).
plain_read : Context, { low : Low, slot : U64 } -> Try(Low, Str)
plain_read = |context, { low, slot }|
	if LowerStack.is_assigned(low, slot) {
		kind = match LowerStack.held_by(low, slot) {
			HoldsText => Text
			HoldsBoolean => Boolean
			HoldsArray(items) => Array(items)
			HoldsObject(shape) => Object(shape)
			HoldsScalar(replaced) => {
				return Ok(LowerStack.push(low, { kind: Scalar(replaced), instructions: [] }))
			}
			_ if context.integer_slots.contains(slot) => Integer
			_ => Number
		}
		Ok(LowerStack.push(low, { kind, instructions: [LocalGet(slot)] }))
	} else {
		Err("a variable read where it may not be assigned yet")
	}

## The top-level constant the program's own code keeps in `slot`.
top_constant : Context, U64 -> TopConstant
top_constant = |context, slot|
	context.top_constants.get(slot)
		?? crash "top_constant: a constant's slot is one of top_constants"

## How a code uses a slot it writes: a top-level constant is a plain
## variable in the program's own code, which sets it, and refused as a
## closure's in a function, which may not.
written_use : Context, U64 -> SlotUse
written_use = |context, slot| match LowerStack.slot_use(context, slot) {
	Constant(_) if context.is_main => Plain
	Constant(_) => Captured
	other => other
}

## A write of the top value to a variable's slot, kept on the stack when
## `keep`.
variable_written : Context,
{
	low : Low,
	slot : U64,
	keep : Bool,
} -> Try(Low, Str)
variable_written = |context, { low, slot, keep }| {
	# An integer local takes an `Integer` (a number the facts prove one there
	# made one); any other local a number.
	given = if low.stack_entries.is_empty() {
		low
	} else if context.integer_slots.contains(slot) {
		integer_top(low)
	} else {
		LowerStack.number_at(low, low.stack_entries.len() - 1)
	}
	taken = LowerStack.operands(given, 1)
	kind = taken.kinds.first() ?? Undefined
	match (written_use(context, slot), kind) {
		# A scalar replaced object has no wasm value: the slot only names it.
		(Plain, Scalar(replaced)) => {
			had = LowerStack.held_by(taken.low, slot)
			if had != Unset and had != HoldsScalar(replaced) {
				return Err(LowerTypes.mixed_said(had, HoldsScalar(replaced)))
			}
			written = if keep {
				LowerStack.push(taken.low, { kind, instructions: [] })
			} else {
				taken.low
			}
			assigned = LowerStack.with_assigned(written, { slot, assigned: True })
			Ok(with_held(assigned, { slot, held: HoldsScalar(replaced) }))
		}
		(Plain, value) if LowerTypes.is_value(value) => {
			held = match LowerTypes.holds_of(kind) {
				Holding(found) => found
				NotHeld => crash "LowerStack.slot_written: a value of these kinds is held"
			}
			had = LowerStack.held_by(taken.low, slot)
			if had != Unset and had != held {
				return Err(LowerTypes.mixed_said(had, held))
			}
			written = if keep {
				LowerStack.push(taken.low, { kind, instructions: [LocalTee(slot)] })
			} else {
				{ ..taken.low, out: taken.low.out.append(LocalSet(slot)) }
			}
			assigned = LowerStack.with_assigned(written, { slot, assigned: True })
			Ok(with_held(assigned, { slot, held }))
		}
		(Plain, Function(_)) => Err("a function used as a value")
		(Plain, other) => Err("a variable holding ${LowerTypes.kind_said(other)}")
		(Known(made), Function(written)) if made == written and !keep =>
			Ok(LowerStack.with_assigned(taken.low, { slot, assigned: True }))
		(Known(_), _) => Err("a function declaration's name assigned")
		(Table(name), ClassTable(made)) if name == made and !keep =>
			Ok(LowerStack.with_assigned(taken.low, { slot, assigned: True }))
		(Table(_), _) => Err("a class's table assigned")
		(Constant(_), _) | (Captured, _) => Err("a variable a closure captures")
	}
}

## A plain variable a `++`, `--` or `+=` changes, or why it can't be.
changed_slot : Context, { low : Low, slot : U64 } -> Try(U64, Str)
changed_slot = |context, { low, slot }| match written_use(context, slot) {
	Plain =>
		if LowerStack.is_assigned(low, slot) {
			Ok(slot)
		} else {
			Err("a variable updated where it may not be assigned yet")
		}
	Known(_) => Err("a function declaration's name updated")
	Table(_) => Err("a class's table updated")
	Constant(_) | Captured => Err("a variable a closure captures")
}

## Whether an integer is a safe integer (KavaTypes' `safe_integer_range`),
## where a double holds every integer exactly.
is_exact : I64 -> Bool
is_exact = |whole| {
	safe = KavaTypes.safe_integer_range
	whole >= safe.low and whole <= safe.high
}
