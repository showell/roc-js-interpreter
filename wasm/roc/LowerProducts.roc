## This module is the wasm lowering's bounded products (wasm/roc/Lower.roc):
## the ranges whole literals and integer selects (LowerSelects.roc) give a
## plain `Integer` local nothing else writes, and the products of `Integer`s
## those ranges hold within their trap's type (`small_products`), each a
## plain `i64.mul` with neither a size test nor a range trap. The decision is
## this module's alone: LowerInstructions.roc only asks whether a `*`'s place
## is among them.

import SlotEffects
import LowerTypes
import LowerStack
import LowerLoops
import LowerTraps
import kava.KavaTypes

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

IntegerRange : LowerTypes.IntegerRange

Selected : LowerTypes.Selected

LowerProducts :: [].{

	## The places of the `*`s of two `Integer`s that need no check: the
	## operands' ranges hold the answer within its range trap's type. Each
	## operand is a whole literal, a function's top-level constant written as
	## one, or a plain `Integer` local every write of which is a whole literal
	## or a select of two (`slot_ranges`); no jump lands on the second operand
	## or the `*` (`landings`, every place a jump lands), so its operands are
	## those two. The answer is within ±(2^53 - 1) of 0, so `i64.mul` is exact
	## and the trap can't fire.
	small_products :
		Context,
		{
			selects : List(Selected),
			parameters : U64,
			landings : Set(U64),
		} -> Set(U64)
	small_products = |context, { selects, parameters, landings }| {
		ops = context.code.ops
		ranges = slot_ranges(context, { selects, parameters, landings })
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
		var $found = Set.empty()
		var $at = 2
		count = ops.len()
		while $at < count {
			match ops.get($at) {
				Ok(Binary(Multiply, place)) if !landings.contains($at - 1)
					and !landings.contains($at) => {
					operands = (leaf_range(ops.get($at - 2)), leaf_range(ops.get($at - 1)))
					trap = LowerTraps.trap_of(context, Binary(Multiply, place))
					match (operands, trap) {
						((Ok(left), Ok(right)), Ok(found)) =>
							match product_range(left, right) {
								Ok(range) => {
									typed = found.range
									if range.low >= typed.low and range.high <= typed.high {
										$found = $found.insert($at)
									}
								}
								Err(Unbounded) => {}
							}
						_ => {}
					}
				}
				_ => {}
			}
			$at = $at + 1
		}
		$found
	}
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
slot_ranges :
	Context,
	{
		selects : List(Selected),
		parameters : U64,
		landings : Set(U64),
	} -> Dict(U64, IntegerRange)
slot_ranges = |context, { selects, parameters, landings }| {
	ops = context.code.ops
	ends = LowerTypes.first_by_key(
		selects,
		{ key: |select| select.last + 1, value: |select| select },
	)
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
	safe = KavaTypes.safe_integer_range
	if least >= safe.low.to_i128() and most <= safe.high.to_i128() {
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
