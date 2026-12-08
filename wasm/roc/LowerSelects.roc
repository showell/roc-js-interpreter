## This module is the wasm lowering's integer selects (wasm/roc/Lower.roc):
## a conditional of two integer arms after a comparison (`s >= BASE ? 1 :
## 0`), found (`integer_selects`) and lowered as an `i64` `select` with no
## branch (`select_lowered`); LowerProducts.roc reads their arms' ranges. The
## conditional's shape is x86/roc/IntegerSelect.roc's, js-x86's too.

import js.Bytecode
import x86.IntegerSelect
import Wasm
import LowerTypes
import LowerStack
import LowerLoops
import LowerInstructions

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Leaf : LowerTypes.Leaf

Low : LowerTypes.Low

Selected : LowerTypes.Selected

States : LowerTypes.States

LowerSelects :: [].{

	## The conditionals of a code lowered as an `i64` `select`: a comparison,
	## then IntegerSelect.roc's shape, each arm a whole literal within 2^53
	## that isn't -0, negated or not, or a plain `Integer` local certainly
	## assigned there; and no jump but the conditional's own two landing from
	## the first arm to the instruction after the second. Its answer is an
	## `Integer`, whole whichever arm is taken. Any other conditional keeps
	## its branch. `landing_places` is every place a jump lands, once a jump
	## (LowerLoops.roc's `jump_targets`).
	integer_selects : Context, { states : States, landing_places : List(U64) } -> List(Selected)
	integer_selects = |context, { states, landing_places }| {
		ops = context.code.ops
		var $landed = Dict.empty()
		for target in landing_places {
			count_before = match $landed.get(target) {
				Ok(found) => found
				Err(_) => 0
			}
			$landed = $landed.insert(target, count_before + 1)
		}
		landed = $landed
		var $found = []
		var $at = 0
		count = ops.len()
		while $at < count {
			match ops.get($at) {
				Ok(Binary(operator, _)) if LowerInstructions.is_comparison(operator) =>
					match select_at(context, { states, landed, at: $at }) {
						Ok(select) => {
							$found = $found.append(select)
						}
						Err(NoSelect) => {}
					}
				_ => {}
			}
			$at = $at + 1
		}
		$found
	}

	## A select's code, from its comparison to its second arm: the comparison
	## lowered as it was, an `i32`, then the arm it picks as an `Integer`. Arms
	## 1 and 0 are the comparison's answer widened (its opposite's for 0 and
	## 1); any other two are wasm's `select`, the answer waiting in its depth's
	## `i32` local while the arms are pushed.
	select_lowered : Context, { low : Low, select : Selected } -> Try(Low, Str)
	select_lowered = |context, { low, select }| {
		instruction = LowerTypes.item_at(context.code.ops, select.at)
		compared = LowerInstructions.instruction_lowered(
			context,
			{ at: select.at, instruction, low },
		)?
		taken = LowerStack.operands(compared, 1)
		answer = LowerStack.depth_local(
			taken.low,
			{ depth: taken.low.stack_entries.len(), kind: Boolean },
		)
		code = match (select.held, select.otherwise) {
			(Whole(1), Whole(0)) => [I64ExtendI32U]
			(Whole(0), Whole(1)) => [I32Eqz, I64ExtendI32U]
			(held, otherwise) => [
				LocalSet(answer),
				leaf_instruction(held),
				leaf_instruction(otherwise),
				LocalGet(answer),
				Select,
			]
		}
		Ok(LowerStack.push(taken.low, { kind: Integer, instructions: code }))
	}

}

## The select whose comparison is at `at`, or `NoSelect`.
select_at : Context,
{
	states : States,
	landed : Dict(U64, U64),
	at : U64,
} -> Try(Selected, [NoSelect])
select_at = |context, { states, landed, at }| {
	shape = match IntegerSelect.conditional_after(context.code.ops, at) {
		Ok(found) => found
		Err(NoShape) => return Err(NoSelect)
	}
	# The `JumpIfFalse` skips the first arm and the `Jump`.
	skip = shape.held_instructions.len() + 1
	other_start = at + 2 + skip
	after = at + shape.through + 1
	for place in (at + 1)..=after {
		expected = if place == other_start or place == after {
			1
		} else {
			0
		}
		landings_here = match landed.get(place) {
			Ok(found) => found
			Err(_) => 0
		}
		if landings_here != expected {
			return Err(NoSelect)
		}
	}
	held = arm_leaf(
		context,
		{
			states,
			taken: shape.held_instructions,
			place: at + 2,
		},
	)?
	other_arm = shape.otherwise_instructions
	otherwise = arm_leaf(context, { states, taken: other_arm, place: other_start })?
	Ok({
		at,
		last: at + shape.through,
		jumps: [at + 1, at + 1 + skip],
		held,
		otherwise,
	})
}

## An arm's leaf: a whole literal within 2^53 that isn't -0, negated or not
## (a negated 0 is -0), or a load of a plain `Integer` local certainly
## assigned at the arm's `place`.
arm_leaf : Context,
{
	states : States,
	taken : List(Bytecode.Op),
	place : U64,
} -> Try(Leaf, [NoSelect])
arm_leaf = |context, { states, taken, place }| {
	whole = |x|
		if LowerLoops.is_safe_whole(x) and !(x == 0.0 and x.to_bits() != 0) {
			match x.to_i64_try() {
				Ok(found) => Ok(Whole(found))
				Err(_) => Err(NoSelect)
			}
		} else {
			Err(NoSelect)
		}
	match taken {
		[PushNumber(x), Unary(Negate, _)] if x != 0.0 => whole(0.0 - x)
		[PushNumber(x)] => whole(x)
		[LoadLocal(slot)] => {
			assigned = match states.get(place) {
				Ok(Seen(seen)) => seen.assigned.get(slot) ?? False
				_ => False
			}
			plain = LowerStack.slot_use(context, slot) == Plain
			if assigned and plain and context.integer_slots.contains(slot) {
				Ok(Slot(slot))
			} else {
				Err(NoSelect)
			}
		}
		_ => Err(NoSelect)
	}
}

## An arm's `i64` value.
leaf_instruction : Leaf -> Wasm.Instruction
leaf_instruction = |leaf|
	match leaf {
		Slot(slot) => LocalGet(slot)
		Whole(whole) => I64Const(whole)
	}
