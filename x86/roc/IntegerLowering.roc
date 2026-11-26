## This module lowers what takes an `Integer` as it is (x86/README.md, "An
## integer kind"): a whole number literal made one, `+`, `-` and `*` of two
## of them with the range of what they give, an ordering of two of them and
## the `JumpIfFalse` after it as one, which narrows the range of the slot
## each came from on the way that falls through, and `++` or `--` of a slot
## that holds one. Lowering decides where an `Integer` is kept or made a
## double (`integers_made`); this module asks only what each gives.
##
## **A RANGE THAT WOULD LEAVE ±2^53 GIVES NO `Integer`.** Each function here
## that answers a kind answers `NotInteger` when the result's bounds could
## pass `LoweringBasics.integer_limit`, or when it could be -0 (a product
## with a factor that may be negative and one that may be 0), and Lowering
## then makes the operands doubles first, so the double's way runs as it
## did. Within the bounds no operation overflows 64 bits, and every result
## is what JavaScript's doubles give exactly.
import js.Ast
import js.Bytecode
import Assembly
import Emit
import IndexLowering
import LoweringBasics
import X86

IntegerLowering :: [].{

	## The `Integer` a number literal makes: a whole number within ±2^53
	## that isn't -0.
	literal_kind : F64 -> Try(LoweringBasics.Kind, [NotInteger])
	literal_kind = |number| {
		limit = LoweringBasics.integer_limit.to_f64()
		if number.is_nan() or number.is_infinite() or number < 0 - limit or number > limit {
			return Err(NotInteger)
		}
		if number.to_bits() == negative_zero_bits or number.div_trunc_by(1.0) != number {
			return Err(NotInteger)
		}
		whole = whole_of(number)
		Ok(Integer({ low: whole, high: whole }))
	}

	## The literal `number`, an `Integer`, pushed at `to`.
	literal_items : F64, X86.Mem -> List(Assembly.Statement)
	literal_items = |number, to| [
		Emit.imm(Rax, whole_of(number)),
		Emit.store(to, Rax),
	]

	## The `Integer` `+`, `-` or `*` gives of two `Integer`s (the header's
	## rule), or `NotInteger`.
	arithmetic_kind : Ast.BinaryOperator, LoweringBasics.Kind, LoweringBasics.Kind -> Try(LoweringBasics.Kind, [NotInteger])
	arithmetic_kind = |operator, left, right|
		match (left, right) {
			(Integer(one), Integer(other)) =>
				match operator {
					Add => within(one.low + other.low, one.high + other.high)
					Subtract => within(one.low - other.high, one.high - other.low)
					Multiply =>
					# A product of factors at least 0 is never -0, and its
					# bounds are the bounds' products, checked as doubles
					# first so the integers' product can't overflow.
						if one.low < 0 or other.low < 0 {
							Err(NotInteger)
						} else if one.high.to_f64() * other.high.to_f64() > LoweringBasics.integer_limit.to_f64() {
							Err(NotInteger)
						} else {
							within(one.low * other.low, one.high * other.high)
						}
					_ => Err(NotInteger)
				}
			_ => Err(NotInteger)
		}

	## `+`, `-` or `*` of the two `Integer`s on top, which give `kind`, in the
	## lower one's place.
	arithmetic_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.BinaryOperator,
		kind : LoweringBasics.Kind,
	} -> LoweringBasics.Lowered
	arithmetic_items = |site, { state, operator, kind }| {
		left = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 2)
		right = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		operated = match operator {
			Add => Emit.plus(Rax, Rcx)
			Subtract => Emit.minus(Rax, Rcx)
			_ => Instruction(Imul({ to: Rax, from: Rcx }))
		}
		LoweringBasics.falling(
			[Emit.load(Rax, left), Emit.load(Rcx, right), operated, Emit.store(left, Rax)],
			LoweringBasics.with_top(LoweringBasics.without_top(state, 2), kind),
		)
	}

	## Whether an operator is one of the four orderings, which an `Integer`
	## pair takes fused with its `JumpIfFalse`.
	is_ordering : Ast.BinaryOperator -> Bool
	is_ordering = |operator|
		match operator {
			Less | LessOrEqual | Greater | GreaterOrEqual => True
			_ => False
		}

	## An ordering of the two `Integer`s on top and the `JumpIfFalse` after
	## it, as one: a `cmp` and a signed jump to the target when the ordering
	## is false. On the way that falls through, the ordering holds, so a slot
	## either one was loaded from (`origins`, IndexLowering's) has its range
	## narrowed by the other's: `i < n` gives `i` at most `n`'s high less 1.
	ordered_jump_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.BinaryOperator,
		skip : U64,
		origins : List(IndexLowering.Origin),
	} -> LoweringBasics.Lowered
	ordered_jump_items = |site, { state, operator, skip, origins }| {
		depth = state.stack_kinds.len()
		left = LoweringBasics.stack_place(site.code, depth - 2)
		right = LoweringBasics.stack_place(site.code, depth - 1)
		target = site.at + 2 + skip
		label = LoweringBasics.place_label(site.context, target)
		falsy = match operator {
			Less => Ge
			LessOrEqual => G
			Greater => Le
			_ => L
		}
		after = LoweringBasics.without_top(state, 2)
		left_side = { kind: LoweringBasics.kind_below(state, 1), origin: origins.get(depth - 2) ?? Other }
		right_side = { kind: LoweringBasics.kind_below(state, 0), origin: origins.get(depth - 1) ?? Other }
		# What holds when the ordering is true, as `lower <= upper - gap`.
		narrowed = match operator {
			Less => below_by(after, { lower: left_side, upper: right_side, gap: 1 })
			LessOrEqual => below_by(after, { lower: left_side, upper: right_side, gap: 0 })
			Greater => below_by(after, { lower: right_side, upper: left_side, gap: 1 })
			_ => below_by(after, { lower: right_side, upper: left_side, gap: 0 })
		}
		{
			statements: [
				Emit.load(Rax, left),
				Emit.load(Rcx, right),
				Emit.cmp(Rax, Rcx),
				Emit.jcc(falsy, label),
			],
			falls: Falls(narrowed),
			branch: Branch({ target, state: after }),
			result: GivesNothing,
		}
	}

	## The `Integer` a slot holding `kind` holds after `++` or `--` steps it
	## by `delta`, or `NotInteger`.
	stepped_kind : LoweringBasics.Kind, F64 -> Try(LoweringBasics.Kind, [NotInteger])
	stepped_kind = |kind, delta|
		match (kind, IntegerLowering.literal_kind(delta)) {
			(Integer(range), Ok(Integer(step))) => within(range.low + step.low, range.high + step.low)
			_ => Err(NotInteger)
		}

	## `++` or `--` of a slot holding an `Integer`, which then holds
	## `stepped`: the slot stepped, and its old value (postfix) or its new
	## (prefix) pushed.
	update_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		slot : U64,
		step : Bytecode.Update,
		kind : LoweringBasics.Kind,
		stepped : LoweringBasics.Kind,
	} -> LoweringBasics.Lowered
	update_items = |site, { state, slot, step, kind, stepped }| {
		top = LoweringBasics.stack_place(site.code, state.stack_kinds.len())
		place = LoweringBasics.slot_place(slot)
		moved = [
			Emit.load(Rax, place),
			Emit.plus_imm(Rax, whole_of(step.delta)),
			Emit.store(place, Rax),
		]
		(items, pushed) = match step.fixity {
			Postfix => (LoweringBasics.copy_items({ from: place, to: top }).concat(moved), kind)
			Prefix => (moved.append(Emit.store(top, Rax)), stepped)
		}
		slots = state.slots.set(slot, Ready(stepped)) ?? crash "IntegerLowering.update_items: a slot"
		LoweringBasics.falling(items, LoweringBasics.with_top({ ..state, slots }, pushed))
	}
}

## The bits of -0.
negative_zero_bits : U64
negative_zero_bits = 0x8000000000000000

## The `Integer` of a range, or `NotInteger` when it leaves ±2^53.
within : I64, I64 -> Try(LoweringBasics.Kind, [NotInteger])
within = |low, high|
	if low < 0 - LoweringBasics.integer_limit or high > LoweringBasics.integer_limit {
		Err(NotInteger)
	} else {
		Ok(Integer({ low, high }))
	}

## One side of an ordering: its kind, and where its stack place came from.
Side : { kind : LoweringBasics.Kind, origin : IndexLowering.Origin }

## `state` with what `lower <= upper - gap` says, on the way an ordering of
## two `Integer`s holds: the slot `lower` was loaded from holds at most
## `upper`'s high less the gap, and the slot `upper` was loaded from at least
## `lower`'s low and the gap. A range that would be empty is left as it
## was, since that way is never taken.
below_by : LoweringBasics.State, { lower : Side, upper : Side, gap : I64 } -> LoweringBasics.State
below_by = |state, { lower, upper, gap }| {
	narrowed = |slots, origin, bound|
		match origin {
			Local(slot) =>
				match slots.get(slot) {
					Ok(Ready(Integer(range))) => {
						kept = bound(range)
						if kept.low > kept.high {
							slots
						} else {
							slots.set(slot, Ready(Integer(kept))) ?? slots
						}
					}
					_ => slots
				}
			_ => slots
		}
	match (lower.kind, upper.kind) {
		(Integer(low_side), Integer(high_side)) => {
			capped = narrowed(
				state.slots,
				lower.origin,
				|range| { ..range, high: I64.min(range.high, high_side.high - gap) },
			)
			floored = narrowed(
				capped,
				upper.origin,
				|range| { ..range, low: I64.max(range.low, low_side.low + gap) },
			)
			{ ..state, slots: floored }
		}
		_ => state
	}
}

## A whole number within ±2^53, as an integer.
whole_of : F64 -> I64
whole_of = |number|
	match number.floor_to_i64_try() {
		Ok(whole) => whole
		Err(_) => crash "IntegerLowering.whole_of: a whole number within ±2^53"
	}
