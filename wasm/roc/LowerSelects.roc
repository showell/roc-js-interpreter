## This module is the wasm lowering's integer selects (wasm/roc/Lower.roc):
## a conditional of two integer arms after a comparison (`s >= BASE ? 1 :
## 0`), found (`integer_selects`) and lowered as an `i64` `select` with no
## branch (`select_lowered`); and the ranges those arms and whole literals
## give a slot nothing else writes, which bound a product of `Integer`s
## (`small_products`), so it is a plain `i64.mul` with no range trap. The
## conditional's shape is x86/roc/IntegerSelect.roc's, js-x86's too.

import js.Bytecode
import x86.IntegerSelect
import Wasm
import SlotEffects
import LowerTypes
import LowerStack
import LowerLoops
import LowerInstructions

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Leaf : LowerTypes.Leaf

Low : LowerTypes.Low

IntegerRange : LowerTypes.IntegerRange

Selected : LowerTypes.Selected

States : LowerTypes.States

LowerSelects :: [].{

	## The conditionals of a code lowered as an `i64` `select`: a comparison,
	## then IntegerSelect.roc's shape, each arm a whole literal within 2^53
	## that isn't -0, negated or not, or a plain `Integer` local certainly
	## assigned there; and no jump but the conditional's own two landing from
	## the first arm to the instruction after the second. Its answer is an
	## `Integer`, whole whichever arm is taken. Any other conditional keeps
	## its branch.
	integer_selects : Context, States -> List(Selected)
	integer_selects = |context, states| {
		ops = context.code.ops
		var $landed = Dict.empty()
		for target in LowerLoops.jump_targets(ops) {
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

	## The products of two `Integer`s whose answer's range the operands' ranges
	## hold, by the place of the `*`: each operand a whole literal, a function's
	## top-level constant written as one, or a plain `Integer` local every write
	## of which is a whole literal or a select of two (`slot_ranges`); no jump
	## landing on the second operand or the `*`, so its operands are those two.
	## The answer is within ±(2^53 - 1) of 0, so `i64.mul` is exact, and the
	## lowering drops its range trap where the range is within the trap's type
	## (LowerInstructions.roc's `is_small_product`).
	small_products :
		Context, { selects : List(Selected), parameters : U64 } -> Dict(U64, IntegerRange)
	small_products = |context, { selects, parameters }| {
		ops = context.code.ops
		ranges = slot_ranges(context, { selects, parameters })
		landings = Set.from_list(LowerLoops.jump_targets(ops))
		leaf_range = |instruction|
			match instruction {
				Ok(PushNumber(x)) => literal_range(x)
				Ok(LoadLocal(slot)) | Ok(LoadBoxed({ slot, .. })) =>
					match LowerStack.slot_use(context, slot) {
						Plain => ranges.get(slot).map_err(|_| NoRange)
						Constant(held) if !context.is_main =>
							match context.top_constants.get(held) {
								Ok({ read_as: Literal(x), .. }) => literal_range(x)
								_ => Err(NoRange)
							}
						_ => Err(NoRange)
					}
				_ => Err(NoRange)
			}
		var $found = Dict.empty()
		var $at = 2
		count = ops.len()
		while $at < count {
			match ops.get($at) {
				Ok(Binary(Multiply, _)) if !landings.contains($at - 1)
					and !landings.contains($at) =>
					match (leaf_range(ops.get($at - 2)), leaf_range(ops.get($at - 1))) {
						(Ok(left), Ok(right)) =>
							match product_range(left, right) {
								Ok(range) => {
									$found = $found.insert($at, range)
								}
								Err(Unbounded) => {}
							}
						_ => {}
					}
				_ => {}
			}
			$at = $at + 1
		}
		$found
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

## The range of a whole literal within 2^53, or `NoRange`.
literal_range : F64 -> Try(IntegerRange, [NoRange])
literal_range = |x|
	if LowerLoops.is_safe_whole(x) {
		match x.to_i64_try() {
			Ok(whole) => Ok({ low: whole, high: whole })
			Err(_) => Err(NoRange)
		}
	} else {
		Err(NoRange)
	}

## The plain `Integer` locals of a code, but its parameters, that hold only
## whole literals: each write a set of a literal just before it with no jump
## landing on the set, or a set just after a select of two whole arms, by
## the range of every value written. A `let`'s fresh box writes no value. Any
## other write, or an instruction SlotEffects.roc doesn't name, leaves the
## slot out.
slot_ranges : Context, { selects : List(Selected), parameters : U64 } -> Dict(U64, IntegerRange)
slot_ranges = |context, { selects, parameters }| {
	ops = context.code.ops
	ends = LowerTypes.first_by_key(
		selects,
		{ key: |select| select.last + 1, value: |select| select },
	)
	landings = Set.from_list(LowerLoops.jump_targets(ops))
	var $ranges = Dict.empty()
	var $spoiled = Set.empty()
	var $at = 0
	count = ops.len()
	while $at < count {
		instruction = LowerTypes.item_at(ops, $at)
		effect = match SlotEffects.of(instruction) {
			Ok(found) => found
			Err(Unnamed) => return Dict.empty()
		}
		for slot in effect.writes {
			written = match instruction {
				StoreLocal(_) | SetLocal(_) =>
					match ends.get($at) {
						Ok({ held: Whole(one), otherwise: Whole(other), .. }) => Ok(
							Written({ low: I64.min(one, other), high: I64.max(one, other) }),
						)
						Ok(_) => Err(NoRange)
						Err(_) if landings.contains($at) or $at == 0 => Err(NoRange)
						Err(_) =>
							match ops.get($at - 1) {
								Ok(PushNumber(x)) => literal_range(x).map_ok(|range| Written(range))
								_ => Err(NoRange)
							}
					}
				NewBox(_) => Ok(NoValue)
				_ => Err(NoRange)
			}
			match written {
				Ok(Written(range)) => {
					hull = match $ranges.get(slot) {
						Ok(had) => {
							low: I64.min(had.low, range.low),
							high: I64.max(had.high, range.high),
						}
						Err(_) => range
					}
					$ranges = $ranges.insert(slot, hull)
				}
				Ok(NoValue) => {}
				Err(NoRange) => {
					$spoiled = $spoiled.insert(slot)
				}
			}
		}
		$at = $at + 1
	}
	kept = |slot|
		slot >= parameters
			and !$spoiled.contains(slot)
			and context.integer_slots.contains(slot)
			and LowerStack.slot_use(context, slot) == Plain
	var $out = Dict.empty()
	for (slot, range) in $ranges.to_list() {
		if kept(slot) {
			$out = $out.insert(slot, range)
		}
	}
	$out
}

## The range of the product of two ranges, when it is within ±(2^53 - 1),
## or `Unbounded`: the least and the most of the four corners' products,
## each exact in I128.
product_range : IntegerRange, IntegerRange -> Try(IntegerRange, [Unbounded])
product_range = |left, right| {
	corners = [
		left.low.to_i128() * right.low.to_i128(),
		left.low.to_i128() * right.high.to_i128(),
		left.high.to_i128() * right.low.to_i128(),
		left.high.to_i128() * right.high.to_i128(),
	]
	first = left.low.to_i128() * right.low.to_i128()
	least = corners.fold(first, |so_far, corner| I128.min(so_far, corner))
	most = corners.fold(first, |so_far, corner| I128.max(so_far, corner))
	limit = 9007199254740991
	if least >= 0 - limit and most <= limit {
		Ok({ low: least.to_i64_wrap(), high: most.to_i64_wrap() })
	} else {
		Err(Unbounded)
	}
}

## A carry of 0 or 1 times 10^7 is within 2^53, -3 to 2 times 5 has its
## least and most at the corners, and 2^27 by 2^27 is past 2^53.
expect {
	carried = product_range({ low: 0, high: 1 }, { low: 10000000, high: 10000000 })
	signed = product_range({ low: -3, high: 2 }, { low: 5, high: 5 })
	big = product_range({ low: 0, high: 134217728 }, { low: 0, high: 134217728 })
	carried_within = carried == Ok({ low: 0, high: 10000000 })
	carried_within and signed == Ok({ low: -15, high: 10 }) and big == Err(Unbounded)
}
