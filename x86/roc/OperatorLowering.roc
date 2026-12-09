## This module lowers JavaScript's operators and the conditional jumps
## that test a value: a binary operator on the stack's top two values
## (`binary_items`, the arithmetic, the comparisons, `+` of what isn't numbers), `===`
## and `!==` of values whose kinds may differ (`equality_plan`), a
## unary operator on the top value (`unary_items`), and the jumps of `??`
## and a default, a `switch`'s case, an optional link, and `if`, the loops
## and the logical operators.
##
## It stands apart from Lowering because the operators are a family read
## whole beside the runtime routines they call, and none of them needs the
## walk: Lowering's dispatch hands each its site and state, and takes back
## what it lowered.
##
## **`%` BY A KNOWN WHOLE NUMBER IS A MULTIPLY, NOT A CALL.** `%` of two
## values that may be numbers is otherwise `runtime_remainder`'s: both
## tags tested, both numbers made whole numbers of at most 2^53 in size (or
## the program stopped), and an `idiv`. When the divisor is known before
## the program runs (`known_divisor`), the work is in line instead. The
## divisor is known when the straight run says where the stack's top came
## from (IndexLowering's `Checked`, whose origins are forgotten wherever two
## ways meet, so a divisor two ways bring, `n % (c ? 3 : 4)`, is never taken
## for either): a number literal, or a boxed variable that holds one number
## for good (`KnownFunctions.constant_numbers`, a `const` set from a literal
## and captured by the function). The number must be whole, not 0, and at
## most 2^53 in size; its sign is dropped, as JavaScript's `n % -d` is
## `n % d`. A `const` of the code's own frame that no closure captures is a
## slot, not a box, and takes the routine. In line
## (`constant_remainder_items`):
## - the dividend's tag is tested when its kind may not be a number, and it
##   is made a 64-bit integer (`cvttsd2si`), held to it by the round trip
##   back (`cvtsi2sd`, `ucomisd`): a fraction, an infinity, a NaN or a
##   number of 2^63 or more in size fails it and takes the routine, which
##   gives NaN for an infinity or a NaN. A whole double below 2^63 is an
##   exact integer, so the in-line way takes dividends past 2^53 too, which
##   the routine stops at;
## - the quotient, rounded toward 0, is a multiply by a magic reciprocal
##   (MagicDivision.roc, Hacker's Delight's for a signed dividend: the high
##   half of a 128-bit product, a shift, and 1 more for a negative
##   dividend), and the remainder is the dividend less the quotient times
##   the divisor, with the dividend's sign; a divisor of 1 leaves 0;
## - the remainder is made a double and the dividend's sign bit or-ed in, so
##   a remainder of 0 is -0 when the dividend is negative or -0, as
##   JavaScript's, and one not 0 keeps the sign it has.
## MagicDivision's expects hold the multiply to Roc's own
## remainder for the divisors the tests use, over dividends to 2^63 in
## size, and x86/tests/remainder-constant.js holds the whole of it to node.
import js.Ast
import js.Bytecode
import js.ValueRules
import Assembly
import Boxing
import ConstantDivisor
import Emit
import IndexLowering
import LoweringBasics
import MagicDivision
import Runtime
import TypedLowering
import X86

OperatorLowering :: [].{

	## A binary operator on the two values on top of the stack, its answer in
	## the place of the first. `checked` is what the straight run before it
	## proved (IndexLowering's header), which says where the top came from.
	binary_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.BinaryOperator,
		checked : IndexLowering.Checked,
	} -> Try(OperatorLowering.Lowered(others), [Refused(Str)])
	binary_items = |site, { state, operator, checked }| {
		left = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 2)
		right = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		kinds = (LoweringBasics.kind_below(state, 1), LoweringBasics.kind_below(state, 0))
		# The plan is made where the code is written: `planned` inside the
		# thunk.
		lowered = |planned, kind|
			Ok(
				LoweringBasics.falling(
					OperatorLowering.operator_at(site, planned({})),
					LoweringBasics.with_top(LoweringBasics.without_top(state, 2), kind),
				),
			)
		operated = |operation|
			lowered(
				|_| NumbersOperated({
					tests: number_tests([(kinds.0, left), (kinds.1, right)]),
					left,
					right,
					operation,
				}),
				Number,
			)
		match (operator, kinds) {
			(Add, (Number, Number)) => operated(Addsd)
			(Subtract, (Number, Number)) => operated(Subsd)
			(Multiply, (Number, Number)) => operated(Mulsd)
			(Divide, (Number, Number)) => operated(Divsd)
			(Less, (Number, Number))
			| (LessOrEqual, (Number, Number))
			| (Greater, (Number, Number))
			| (GreaterOrEqual, (Number, Number)) =>
				lowered(
					|_| NumbersOrdered({
						order: number_order({ operator, left, right }),
						answer: left,
					}),
					Boolean,
				)
			(StrictEqual, _) | (StrictNotEqual, _) => {
				equality_checked(site, kinds)?
				lowered(|_| equality_plan({ operator, kinds, left, right }), Boolean)
			}
			(Add, _) =>
				match LoweringBasics.added_kind(kinds) {
					# Two values that may be numbers are added in line when they
					# are, and by `runtime_add` when either isn't.
					Ok(kind) => lowered(
						|_| Added({
							left,
							right,
							dispatch: binary_dispatch(site, { kinds, left, right }),
						}),
						kind,
					)
					Err(Unadded) => {
						first = LoweringBasics.kind_phrase(kinds.0)
						second = LoweringBasics.kind_phrase(kinds.1)
						LoweringBasics.refusal(site, "`+` of ${first} and ${second} isn't compiled")
					}
				}
			(Subtract, _)
			| (Multiply, _)
			| (
				Divide,
				_,
			) if LoweringBasics.is_numeric(kinds.0) and LoweringBasics.is_numeric(kinds.1) =>
				match operator {
					Subtract => operated(Subsd)
					Multiply => operated(Mulsd)
					_ => operated(Divsd)
				}
			(Less, _)
			| (LessOrEqual, _)
			| (Greater, _)
			| (GreaterOrEqual, _) if LoweringBasics.is_ordered(kinds) =>
			# Two values that may be numbers are ordered in line when they are,
			# and by `runtime_compare` when either isn't (two strings).
				lowered(
					|_| Ordered({
						left,
						right,
						order: number_order({ operator, left, right }),
						read: compare_read(operator),
						dispatch: binary_dispatch(site, { kinds, left, right }),
					}),
					Boolean,
				)
			(
				Remainder,
				_,
			) if LoweringBasics.is_numeric(kinds.0) and LoweringBasics.is_numeric(kinds.1) => {
				divided = known_divisor(site, { state, checked })
				lowered(
					|_| Remaindered({
						left,
						right,
						way: remainder_way(site, { divided, kind: kinds.0, left }),
					}),
					Number,
				)
			}
			(
				Power,
				_,
			) if LoweringBasics.is_numeric(kinds.0) and LoweringBasics.is_numeric(kinds.1) =>
				lowered(
					|_| Powered({
						left,
						right,
						tests: number_tests([(kinds.0, left), (kinds.1, right)]),
					}),
					Number,
				)
			_ => {
				named = Str.inspect(operator)
				first = LoweringBasics.kind_phrase(kinds.0)
				second = LoweringBasics.kind_phrase(kinds.1)
				LoweringBasics.refusal(
					site,
					"`${named}` of ${first} and ${second} is not compiled yet",
				)
			}
		}
	}

	## A bitwise operator on the two values on top (x86/README.md, "The
	## bitwise operators"), its answer in the first's place: each operand
	## made its 32-bit integer in its own place (`word_made_items`), then the
	## operator on the low 32 bits of `rax` and `rcx` (or an immediate, for a
	## side known before the program runs), the answer sign-extended from 32
	## bits (`movsxd`), or for `>>>` its operand zero-extended first
	## (`mov eax, eax`). A shift's count is made modulo 32 (`and ecx, 31`),
	## since the processor's 64-bit shifts take it modulo 64. The answer is
	## an `Integer` of `LoweringBasics.bitwise_kind`'s range, or a double in a
	## program with a `try`, where no `Integer` is made.
	bitwise_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.BinaryOperator,
		checked : IndexLowering.Checked,
	} -> Try(OperatorLowering.Lowered(others), [Refused(Str)])
	bitwise_items = |site, { state, operator, checked }| {
		depth = state.stack_kinds.len()
		left = LoweringBasics.stack_place(site.code, depth - 2)
		right = LoweringBasics.stack_place(site.code, depth - 1)
		kinds = (LoweringBasics.kind_below(state, 1), LoweringBasics.kind_below(state, 0))
		if !LoweringBasics.takes_bitwise(kinds.0) or !LoweringBasics.takes_bitwise(kinds.1) {
			first = LoweringBasics.kind_phrase(kinds.0)
			second = LoweringBasics.kind_phrase(kinds.1)
			return LoweringBasics.refusal(
				site,
				"`${bitwise_symbol(operator)}` of ${first} and ${second} is not compiled yet",
			)
		}
		origin = |down|
			if checked.origins.len() == depth {
				checked.origins.get(depth - 1 - down) ?? Other
			} else {
				Other
			}
		planned = |_| {
			one = word_constant(kinds.0, origin(1))
			other = word_constant(kinds.1, origin(0))
			loaded = match one {
				Ok(word) => Constant(word)
				Err(Unknown) => Loaded(left)
			}
			# `&` with a side whose 64 bits are an integer of 0 to 2^31 - 1 clears
			# every bit from 31 up, so its answer needs no sign-extending.
			masked = is_low_word(kinds.0, one) or is_low_word(kinds.1, other)
			Bitwise({
				first: word_made(
					site,
					{
						kind: kinds.0,
						place: left,
						constant: one,
						piece: "left_word",
					},
				),
				second: word_made(
					site,
					{
						kind: kinds.1,
						place: right,
						constant: other,
						piece: "right_word",
					},
				),
				loaded,
				operation: word_operation({ operator, count: other, right, masked }),
				stored: word_stored(site, left),
			})
		}
		kind = LoweringBasics.bitwise_kind({ operator, left: kinds.0, right: kinds.1 })
		after = LoweringBasics.with_top(LoweringBasics.without_top(state, 2), word_kind(site, kind))
		Ok(
			LoweringBasics.falling(
				OperatorLowering.operator_at(site, planned({})),
				after,
			),
		)
	}

	## `~` of the value on top, in its place: the operand made its 32-bit
	## integer (`word_made_items`), its bits turned over, and the answer
	## sign-extended from 32 bits, an `Integer` of
	## `LoweringBasics.bitwise_not_kind`'s range (a double where a `try` is).
	bitwise_not_items : LoweringBasics.Site,
	LoweringBasics.State -> Try(
		OperatorLowering.Lowered(others),
		[Refused(Str)],
	)
	bitwise_not_items = |site, state| {
		top = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		kind = LoweringBasics.kind_below(state, 0)
		if !LoweringBasics.takes_bitwise(kind) {
			phrase = LoweringBasics.kind_phrase(kind)
			return LoweringBasics.refusal(site, "`~` of ${phrase} is not compiled yet")
		}
		planned = |_|
			BitwiseNot({
				made: word_made(
					site,
					{
						kind,
						place: top,
						constant: Err(Unknown),
						piece: "word",
					},
				),
				top,
				stored: word_stored(site, top),
			})
		answer = word_kind(site, LoweringBasics.bitwise_not_kind(kind))
		after = LoweringBasics.with_top(LoweringBasics.without_top(state, 1), answer)
		Ok(
			LoweringBasics.falling(
				OperatorLowering.operator_at(site, planned({})),
				after,
			),
		)
	}

	## An ordering of the two values on top that may be numbers, followed by a
	## `JumpIfFalse`, as one: both values dropped, and the jump taken to the
	## `JumpIfFalse`'s target when the ordering is false. Two numbers take a
	## `ucomisd` and a jump on its flags, with no boolean made and tested; a
	## value that turns out not to be a number takes `runtime_compare`, its
	## answer tested in place of the boolean. `Lowering` fuses the two only
	## where no other way reaches the `JumpIfFalse`.
	ordered_jump_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.BinaryOperator,
		skip : U64,
	} -> OperatorLowering.Lowered(others)
	ordered_jump_items = |site, { state, operator, skip }| {
		left = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 2)
		right = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		kinds = (LoweringBasics.kind_below(state, 1), LoweringBasics.kind_below(state, 0))
		target = site.at + 2 + skip
		label = LoweringBasics.place_label(site.context, target)
		planned = |_|
			OrderedJumped({
				left,
				right,
				order: number_order({ operator, left, right }),
				read: compare_read(operator),
				label,
				dispatch: jump_dispatch(site, { kinds, left, right }),
			})
		after = LoweringBasics.without_top(state, 2)
		LoweringBasics.with_ways(OperatorLowering.operator_at(site, planned({})), { falls: Falls(after), branch: Branch({ target, state: after }), result: GivesNothing })
	}

	## `+`, `-`, `*` or `%` of the two `Integer`s on top, which give `kind`
	## (`LoweringBasics.integer_arithmetic`), in the first's place: integer
	## arithmetic, which the bounds keep from overflowing. A sum or a
	## difference whose second is a literal (`checked`'s origins say where the
	## top came from) adds or takes its integer as an immediate; a remainder
	## is `integer_remainder_items`'.
	integer_arithmetic_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.BinaryOperator,
		kind : LoweringBasics.Kind,
		checked : IndexLowering.Checked,
	} -> OperatorLowering.Lowered(others)
	integer_arithmetic_items = |site, { state, operator, kind, checked }| {
		depth = state.stack_kinds.len()
		left = LoweringBasics.stack_place(site.code, depth - 2)
		right = LoweringBasics.stack_place(site.code, depth - 1)
		planned = |_| match operator {
			Remainder =>
				IntegerRemaindered({
					left,
					right,
					way: integer_remainder_way({
						dividend: LoweringBasics.kind_below(state, 1),
						divisor: LoweringBasics.kind_below(state, 0),
					}),
				})
			_ => IntegerOperated({
				left,
				operation: integer_operation({ operator, right, checked, depth }),
			})
		}
		LoweringBasics.falling(
			OperatorLowering.operator_at(site, planned({})),
			LoweringBasics.with_top(LoweringBasics.without_top(state, 2), kind),
		)
	}

	## `Math.floor(a / b)` of the two `Integer`s on top, the divisor at least
	## 1 (`LoweringBasics.integer_floor_quotient`, which gives `kind`): the
	## quotient rounded down, in the place of `Math` below the function, the
	## call's four places taken. A divisor whose range is one value is a
	## constant: 1 gives the dividend, a power of two an arithmetic shift
	## (which rounds down), any other the magic multiply. Any other divisor
	## takes a 32-bit `div` when both ranges fit one (TypedLowering's `fits_div32`), else an
	## `idiv`. Both round toward 0, so a dividend that may be negative takes 1
	## from the quotient where the remainder is negative.
	integer_floor_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		kind : LoweringBasics.Kind,
	} -> OperatorLowering.Lowered(others)
	integer_floor_items = |site, { state, kind }| {
		depth = state.stack_kinds.len()
		receiver = LoweringBasics.stack_place(site.code, depth - 4)
		left = LoweringBasics.stack_place(site.code, depth - 2)
		right = LoweringBasics.stack_place(site.code, depth - 1)
		dividend = LoweringBasics.kind_below(state, 1)
		divisor = LoweringBasics.kind_below(state, 0)
		signed = match dividend {
			Integer({ low, high: _ }) => low < 0
			_ => crash "OperatorLowering.integer_floor_items: an Integer dividend"
		}
		planned = |_| {
			way = match MagicDivision.constant_size(divisor).map_ok(ConstantDivisor.way_of) {
				Ok(One) => ByOne
				Ok(Power(power)) => Shifted(power)
				Ok(Other(size)) => Multiplied({ size, signed })
				Err(Unknown) if TypedLowering.fits_div32({ dividend, divisor }) => Divided32
				Err(Unknown) => Divided64({ signed: signed })
			}
			IntegerFloored({ left, right, receiver, way })
		}
		LoweringBasics.falling(
			OperatorLowering.operator_at(site, planned({})),
			LoweringBasics.with_top(LoweringBasics.without_top(state, 4), kind),
		)
	}

	## An ordering, a `===` or a `!==` of the two `Integer`s on top whose
	## answer is a value (no `JumpIfFalse` fused with it, `integer_jump_items`):
	## a `cmp`, a signed `setcc` and the boolean's bits in the first's place.
	## Each `Integer` is a whole number its double holds exactly, never NaN or
	## -0, so the signed compare answers as the doubles' `ucomisd` would.
	integer_compared_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.BinaryOperator,
	} -> OperatorLowering.Lowered(others)
	integer_compared_items = |site, { state, operator }| {
		depth = state.stack_kinds.len()
		left = LoweringBasics.stack_place(site.code, depth - 2)
		right = LoweringBasics.stack_place(site.code, depth - 1)
		planned = |_| IntegersCompared({
			left,
			right,
			condition: integer_conditions(operator).holds,
		})
		LoweringBasics.falling(
			OperatorLowering.operator_at(site, planned({})),
			LoweringBasics.with_top(LoweringBasics.without_top(state, 2), Boolean),
		)
	}

	## An ordering, a `===` or a `!==` of the two `Integer`s on top and the
	## `JumpIfFalse` after it, as one: a `cmp` and a signed jump to the target
	## when the operator's answer is false. On the way that falls through the
	## answer is true, so a slot either side was loaded from (`origins`,
	## IndexLowering's) has its range narrowed by the other side's
	## (x86/README.md, "A loop's head"): `i < n` leaves `i` at most `n`'s most
	## less 1, and `n` at least `i`'s least and 1; `i === n` leaves each in
	## both ranges. An equality narrows on the jump's way too, where its
	## answer is false: there `i === n` and `!==` true say `i` isn't `n`,
	## which takes `n` off an end of `i`'s range when `n` is one value
	## (`narrowed_apart`: `run` of 0 to 3 is 1 to 3 where `run !== 0`), and
	## `!==` false says what `===` true does. An ordering's jump's way
	## narrows nothing.
	integer_jump_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.BinaryOperator,
		skip : U64,
		origins : List(IndexLowering.Origin),
	} -> OperatorLowering.Lowered(others)
	integer_jump_items = |site, { state, operator, skip, origins }| {
		depth = state.stack_kinds.len()
		left = LoweringBasics.stack_place(site.code, depth - 2)
		right = LoweringBasics.stack_place(site.code, depth - 1)
		target = site.at + 2 + skip
		label = LoweringBasics.place_label(site.context, target)
		falsy = integer_conditions(operator).fails
		after = LoweringBasics.without_top(state, 2)
		side = |down| {
			kind: LoweringBasics.kind_below(state, down),
			origin: origins.get(depth - 1 - down) ?? Other,
		}
		# What `===` says on the way it holds: each side in both ranges.
		equal = |{}| {
			capped = narrowed_below(
				after,
				{
					lower: side(1),
					upper: side(0),
					gap: 0,
				},
			)
			narrowed_below(
				capped,
				{
					lower: side(0),
					upper: side(1),
					gap: 0,
				},
			)
		}
		apart = |{}| narrowed_apart(after, { one: side(1), other: side(0) })
		# What holds where the ordering is true, as `lower <= upper - gap`.
		narrowed = match operator {
			Less => narrowed_below(
				after,
				{
					lower: side(1),
					upper: side(0),
					gap: 1,
				},
			)
			LessOrEqual => narrowed_below(
				after,
				{
					lower: side(1),
					upper: side(0),
					gap: 0,
				},
			)
			Greater => narrowed_below(
				after,
				{
					lower: side(0),
					upper: side(1),
					gap: 1,
				},
			)
			StrictEqual => equal({})
			StrictNotEqual => apart({})
			_ => narrowed_below(
				after,
				{
					lower: side(0),
					upper: side(1),
					gap: 0,
				},
			)
		}
		# What holds where the answer is false, on the jump's way: an
		# equality's opposite; an ordering's narrows nothing.
		failed = match operator {
			StrictEqual => apart({})
			StrictNotEqual => equal({})
			_ => after
		}
		# A chain's range tests moved here (TypedLowering's `chain_moved`).
		chained = |_| match operator {
			Less =>
				match TypedLowering.chain_compare(site, { state, left, target: label }) {
					Ok(compare) => Chained({ compare, way: LoweringBasics.slow_way(site, "chain") })
					Err(NotCompared) => Unchained
				}
			_ => Unchained
		}
		LoweringBasics.with_ways(
			OperatorLowering.operator_at(
				site,
				IntegerJumped({
					left,
					right,
					falsy,
					label,
					chain: chained({}),
				}),
			),
			{ falls: Falls(narrowed), branch: Branch({ target, state: failed }), result: GivesNothing },
		)
	}

	## `++` or `--` of a slot that holds an `Integer` and then holds
	## `stepped` (`LoweringBasics.integer_stepped`): the slot stepped by an
	## integer add, and its old value (postfix) or its new (prefix) pushed.
	integer_update_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		slot : U64,
		step : Bytecode.Update,
		stepped : LoweringBasics.Kind,
	} -> OperatorLowering.Lowered(others)
	integer_update_items = |site, { state, slot, step, stepped }| {
		top = LoweringBasics.stack_place(site.code, state.stack_kinds.len())
		place = LoweringBasics.slot_place(slot)
		held = match state.slots.get(slot) {
			Ok(Ready(kind)) => kind
			_ => crash "OperatorLowering.integer_update_items: a slot that holds an Integer"
		}
		(pushing, pushed) = match step.fixity {
			Postfix => (OldPushed, held)
			Prefix => (NewPushed, stepped)
		}
		planned = |_|
			IntegerStepped({
				place,
				delta: LoweringBasics.whole_of_literal(step.delta),
				top,
				pushing,
			})
		slots = state.slots.set(
			slot,
			Ready(stepped),
		) ?? crash "OperatorLowering.integer_update_items: a slot"
		LoweringBasics.falling(
			OperatorLowering.operator_at(site, planned({})),
			LoweringBasics.with_top({ ..state, slots }, pushed),
		)
	}

	## A `===` or `!==` of the two values on top, each a known number or a
	## `Value`, followed by a `JumpIfFalse`, as one (Lowering's `fused_jump`
	## has the rule): both dropped, and the jump taken to the `JumpIfFalse`'s
	## target when the operator's answer is false. Two doubles are equal when
	## `ucomisd` sets ZF and not PF, NaN's flag, so `===` is false on either
	## `jne` or `jp`, and `!==` is false when `je` holds and `jp` doesn't. A
	## `Value` is tested for a number in line first, and when either side
	## isn't one, `runtime_strict_equal` answers, its boolean tested.
	equal_jump_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.BinaryOperator,
		skip : U64,
	} -> OperatorLowering.Lowered(others)
	equal_jump_items = |site, { state, operator, skip }| {
		left = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 2)
		right = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		kinds = (LoweringBasics.kind_below(state, 1), LoweringBasics.kind_below(state, 0))
		target = site.at + 2 + skip
		label = LoweringBasics.place_label(site.context, target)
		planned = |_| {
			jumps = match operator {
				StrictEqual => WhenUnequal
				_ => WhenEqual(LoweringBasics.inner_label(site, "unordered"))
			}
			EqualJumped({
				left,
				right,
				label,
				jumps,
				dispatch: jump_dispatch(site, { kinds, left, right }),
			})
		}
		after = LoweringBasics.without_top(state, 2)
		LoweringBasics.with_ways(OperatorLowering.operator_at(site, planned({})), { falls: Falls(after), branch: Branch({ target, state: after }), result: GivesNothing })
	}

	## Where a select's arm finds its known number: a literal's bits, or a
	## place of the frame.
	Arm : [Bits(I64), Place(X86.Mem)]

	## An ordering of two known numbers and a conditional of two known numbers
	## after it, lowered as one with no jump (Lowering's `fused_jump` says
	## when): the arm `held` when the ordering holds, `otherwise` when it
	## doesn't, in the place of the ordering's first operand. Both arms'
	## bits are loaded (`rax`, `rcx`) before the `ucomisd`, and `cmov` on its
	## flags keeps `held`'s: CF and ZF are clear only when the first is the
	## greater and neither is a NaN (`cmova`), and CF alone when the first is
	## at least the second (`cmovae`), so an ordering with a NaN keeps
	## `otherwise`, as JavaScript's false.
	selected_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.BinaryOperator,
		held : OperatorLowering.Arm,
		otherwise : OperatorLowering.Arm,
	} -> OperatorLowering.Lowered(others)
	selected_items = |site, { state, operator, held, otherwise }| {
		left = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 2)
		right = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		planned = |_| Selected({
			held,
			otherwise,
			order: number_order({ operator, left, right }),
			answer: left,
		})
		LoweringBasics.falling(
			OperatorLowering.operator_at(site, planned({})),
			LoweringBasics.with_top(LoweringBasics.without_top(state, 2), Number),
		)
	}

	## How an integer select (`integer_selected_items`) makes its answer:
	## arms 1 and 0, either way round, are the compare's flag (`setcc`,
	## `movzx`); any other two are a `cmov`.
	integer_select_form : OperatorLowering.Arm, OperatorLowering.Arm -> [Flag, Cmov]
	integer_select_form = |held, otherwise|
		match (held, otherwise) {
			(Bits(1), Bits(0)) | (Bits(0), Bits(1)) => Flag
			_ => Cmov
		}

	## An ordering, `===` or `!==` of the two `Integer`s on top and a
	## conditional of two integer arms after it, as one with no jump
	## (Lowering's `integer_select` says when): `held`, an int64, when the
	## operator's answer is true, `otherwise` when it is false, in the place
	## of the first operand, an `Integer` of `kind`. A `cmp` of the two, then
	## arms 1 and 0 are the signed `setcc` (of the answer, or of its
	## opposite for 0 and 1) and a `movzx`; any other arms are loaded after
	## the `cmp` (a `mov` leaves the flags) and a `cmov` on the answer keeps
	## `held`. Each `Integer` is a whole number its double holds exactly, so
	## the signed compare answers as the doubles' would (`integer_compared_items`).
	integer_selected_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.BinaryOperator,
		held : OperatorLowering.Arm,
		otherwise : OperatorLowering.Arm,
		kind : LoweringBasics.Kind,
	} -> OperatorLowering.Lowered(others)
	integer_selected_items = |site, { state, operator, held, otherwise, kind }| {
		depth = state.stack_kinds.len()
		left = LoweringBasics.stack_place(site.code, depth - 2)
		right = LoweringBasics.stack_place(site.code, depth - 1)
		planned = |_| {
			conditions = integer_conditions(operator)
			# Arms 1 and 0 are the answer's flag, 0 and 1 its opposite's.
			choice = match (integer_select_form(held, otherwise), held) {
				(Flag, Bits(1)) => Flagged(conditions.holds)
				(Flag, _) => Flagged(conditions.fails)
				(Cmov, _) => Moved({ held, otherwise, holds: conditions.holds })
			}
			IntegerSelected({ left, right, choice })
		}
		LoweringBasics.falling(
			OperatorLowering.operator_at(site, planned({})),
			LoweringBasics.with_top(LoweringBasics.without_top(state, 2), kind),
		)
	}

	## A unary operator on the value on top of the stack.
	unary_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.UnaryOperator,
	} -> Try(OperatorLowering.Lowered(others), [Refused(Str)])
	unary_items = |site, { state, operator }| {
		top = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		lowered = |planned, after|
			Ok(
				LoweringBasics.falling(
					OperatorLowering.operator_at(site, planned({})),
					after,
				),
			)
		match (operator, LoweringBasics.kind_below(state, 0)) {
			(Negate, Number) => lowered(|_| NumberNegated(top), state)
			(Plus, Number) => Ok(LoweringBasics.falling(LoweringBasics.nothing_planned({}), state))
			(Not, Boolean) => lowered(|_| BooleanNot(top), state)
			(Not, Number) => {
				truth = truth_test(site, state)?
				lowered(
					|_| TruthNot({ truth, top }),
					LoweringBasics.with_top(LoweringBasics.without_top(state, 1), Boolean),
				)
			}
			(Negate, Value) | (Plus, Value) => {
				sign = match operator {
					Negate => Negated
					_ => Kept
				}
				lowered(
					|_| ValueNumbered({ top, sign }),
					LoweringBasics.with_top(LoweringBasics.without_top(state, 1), Number),
				)
			}
			(Not, kind) if LoweringBasics.is_value_kind(kind) => {
				truth = truth_test(site, state)?
				lowered(
					|_| TruthNot({ truth, top }),
					LoweringBasics.with_top(LoweringBasics.without_top(state, 1), Boolean),
				)
			}
			(TypeOf, kind) => {
				named = |label| TypeNamed({ top, label })
				planned = |_| match kind {
					Number | Integer(_) => named("runtime_text_type_number")
					String => named("runtime_text_type_string")
					Boolean => named("runtime_text_type_boolean")
					Undefined => named("runtime_text_undefined")
					Null | Array(_) | Object | Int32Items => named("runtime_text_type_object")
					Numbers | Integers(_) | Console => named("runtime_text_type_object")
					Function(_) | Closure(_) => named("runtime_text_type_function")
					Log | Method(_) => named("runtime_text_type_function")
					ErrorClass(_) | StaticMethod(_) => named("runtime_text_type_function")
					Conversion(_) => named("runtime_text_type_function")
					CollectionClass(_) | TimerFunction(_) => named("runtime_text_type_function")
					Static("Math") => named("runtime_text_type_object")
					Static(_) => named("runtime_text_type_function")
					Value => TypeAsked(top)
				}
				lowered(
					planned,
					LoweringBasics.with_top(LoweringBasics.without_top(state, 1), String),
				)
			}
			(_, kind) => {
				phrase = LoweringBasics.kind_phrase(kind)
				named = Str.inspect(operator)
				LoweringBasics.refusal(site, "`${named}` of ${phrase} is not compiled yet")
			}
		}
	}

	## A jump taken, the value on top kept, when it is not `null` or
	## `undefined` (`??`'s) or not `undefined` (a default's); otherwise the
	## value is dropped and the next instruction follows.
	defined_jump_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		skip : U64,
		settles : [Defined, NotUndefined],
	} -> Try(OperatorLowering.Lowered(others), [Refused(Str)])
	defined_jump_items = |site, { state, skip, settles }| {
		kind = LoweringBasics.kind_below(state, 0)
		if !LoweringBasics.is_value_kind(kind) {
			return LoweringBasics.refusal(
				site,
				"`??` or a default of ${LoweringBasics.kind_phrase(kind)}",
			)
		}
		top = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		target = LoweringBasics.forward(site, skip)
		planned = |_|
			DefinedJumped({
				top,
				settles,
				label: LoweringBasics.place_label(site.context, target),
			})
		Ok(LoweringBasics.with_ways(OperatorLowering.operator_at(site, planned({})), { falls: Falls(LoweringBasics.without_top(state, 1)), branch: Branch({ target, state }), result: GivesNothing }))
	}

	## A `switch`'s case: the two values on top compared by `===`, both
	## dropped, and the jump taken when they are the same.
	same_jump_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		skip : U64,
	} -> Try(OperatorLowering.Lowered(others), [Refused(Str)])
	same_jump_items = |site, { state, skip }| {
		kinds = (LoweringBasics.kind_below(state, 1), LoweringBasics.kind_below(state, 0))
		equality_checked(site, kinds)?
		left = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 2)
		right = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		after = LoweringBasics.with_top(LoweringBasics.without_top(state, 2), Boolean)
		target = LoweringBasics.forward(site, skip)
		dropped = LoweringBasics.without_top(after, 1)
		compared = OperatorLowering.operator_at(site, equality_plan({ operator: StrictEqual, kinds, left, right }))
		jumped = OperatorLowering.operator_at(
			site,
			SameJumped({ answer: left, label: LoweringBasics.place_label(site.context, target) }),
		)
		Ok(LoweringBasics.with_ways(LoweringBasics.then_planned(compared, jumped), { falls: Falls(dropped), branch: Branch({ target, state: dropped }), result: GivesNothing }))
	}

	## An optional link: `undefined` or `null` on top ends the chain, its
	## answer `undefined`, by a jump to the chain's end. A kind known to be
	## neither makes no code, and one known to be either only the jump.
	nullish_jump_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		skip : U64,
	} -> Try(OperatorLowering.Lowered(others), [Refused(Str)])
	nullish_jump_items = |site, { state, skip }| {
		target = LoweringBasics.forward(site, skip)
		top = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		shorted = LoweringBasics.with_top(LoweringBasics.without_top(state, 1), Undefined)
		label = |_| LoweringBasics.place_label(site.context, target)
		match LoweringBasics.kind_below(state, 0) {
			Undefined | Null =>
				Ok(LoweringBasics.with_ways(OperatorLowering.operator_at(site, NullishShorted({ top, label: label({}) })), { falls: Ends, branch: Branch({ target, state: shorted }), result: GivesNothing }))
			Value => {
				planned = |_| {
					here = LoweringBasics.place_label(site.context, site.at)
					NullishTested({
						top,
						short_label: "${here}_short",
						going_label: "${here}_going",
						label: label({}),
					})
				}
				Ok(LoweringBasics.with_ways(OperatorLowering.operator_at(site, planned({})), { falls: Falls(state), branch: Branch({ target, state: shorted }), result: GivesNothing }))
			}
			kind if LoweringBasics.is_value_kind(kind) => Ok(LoweringBasics.falling(LoweringBasics.nothing_planned({}), state))
			kind => LoweringBasics.refusal(
				site,
				"an optional link of ${LoweringBasics.kind_phrase(kind)}",
			)
		}
	}

	## A jump taken when the value on top is falsy (`E`) or truthy (`Ne`):
	## `JumpIfFalse` drops the value either way, the logical operators' skips
	## keep it where they jump.
	test_jump_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		skip : U64,
		condition : X86.Condition,
		kept : [Kept, Dropped],
	} -> Try(OperatorLowering.Lowered(others), [Refused(Str)])
	test_jump_items = |site, { state, skip, condition, kept }| {
		truth = truth_test(site, state)?
		target = LoweringBasics.forward(site, skip)
		sent = match kept {
			Kept => state
			Dropped => LoweringBasics.without_top(state, 1)
		}
		Ok(
			LoweringBasics.with_ways(
				OperatorLowering.operator_at(
					site,
					TruthJumped({
						truth,
						condition,
						label: LoweringBasics.place_label(site.context, target),
					}),
				),
				{ falls: Falls(LoweringBasics.without_top(state, 1)), branch: Branch({ target, state: sent }), result: GivesNothing },
			),
		)
	}

	## How a truth test reads the value at its place (`truth_test`), the
	## flags set so that `E` holds when it is falsy (false, 0, -0 or NaN): a
	## boolean compared with `false`'s bits, a number with 0 by `ucomisd`, any
	## other value by `runtime_truthy`.
	TruthTest : [
		BooleanTested(X86.Mem),
		NumberTested(X86.Mem),
		ValueTested(X86.Mem),
	]

	## The truth test of the value on top of the stack, refused for a kind
	## that is no value.
	truth_test : LoweringBasics.Site,
	LoweringBasics.State -> Try(
		OperatorLowering.TruthTest,
		[Refused(Str)],
	)
	truth_test = |site, state| {
		top = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		match LoweringBasics.kind_below(state, 0) {
			Boolean => Ok(BooleanTested(top))
			Number => Ok(NumberTested(top))
			kind if LoweringBasics.is_value_kind(kind) => Ok(ValueTested(top))
			kind => LoweringBasics.refusal(site, "a test of ${LoweringBasics.kind_phrase(kind)}")
		}
	}

	## What this module's lowerings decided to emit for an operator or a
	## jump, as plain data: `operator_items` emits it.
	OperatorPlan : [
		## `+`, `-`, `*` or `/` of the doubles at `left` and `right`
		## (`operation`), after the stop of a side that isn't a number
		## (`tests`), the answer at `left`.
		NumbersOperated(
			{
				tests : OperatorLowering.NumberTests,
				left : X86.Mem,
				right : X86.Mem,
				operation : X86.SseOperation,
			},
		),

		## An ordering of two numbers by `ucomisd` (`order`), the boolean at
		## `answer`.
		NumbersOrdered({ order : OperatorLowering.NumberOrder, answer : X86.Mem }),

		## `+` of the values at `left` and `right` that aren't both numbers:
		## `runtime_add`, after an `addsd` in line where `dispatch` tests them.
		Added(
			{
				left : X86.Mem,
				right : X86.Mem,
				dispatch : OperatorLowering.Dispatch,
			},
		),

		## An ordering of the values at `left` and `right` that aren't both
		## numbers: `runtime_compare`, its answer read as `read` says, after
		## a `ucomisd` in line (`order`) where `dispatch` tests them; the
		## boolean at `left`.
		Ordered(
			{
				left : X86.Mem,
				right : X86.Mem,
				order : OperatorLowering.NumberOrder,
				read : OperatorLowering.CompareRead,
				dispatch : OperatorLowering.Dispatch,
			},
		),

		## `%` of the values at `left` and `right` that may be numbers, by
		## `runtime_remainder` or by a known divisor in line (`way`).
		Remaindered(
			{
				left : X86.Mem,
				right : X86.Mem,
				way : OperatorLowering.RemainderWay,
			},
		),

		## `**` of the values at `left` and `right` by `runtime_power`, after
		## the stop of each place `tests` names, whose value may not be a
		## number, each tested on its own.
		Powered(
			{
				left : X86.Mem,
				right : X86.Mem,
				tests : OperatorLowering.NumberTests,
			},
		),

		## A bitwise operator: each operand made its 32-bit integer (`first`,
		## `second`), the first `loaded` into `rax`, the `operation`, and the
		## answer `stored`.
		Bitwise(
			{
				first : OperatorLowering.WordMade,
				second : OperatorLowering.WordMade,
				loaded : OperatorLowering.WordLoad,
				operation : OperatorLowering.WordOperation,
				stored : OperatorLowering.WordStore,
			},
		),

		## `~` of the value at `top`: made its 32-bit integer, its bits turned
		## over and sign-extended, and the answer `stored`.
		BitwiseNot(
			{
				made : OperatorLowering.WordMade,
				top : X86.Mem,
				stored : OperatorLowering.WordStore,
			},
		),

		## An ordering of the values at `left` and `right` and the jump to
		## `label` where it is false: on the `ucomisd`'s flags (`order`), or
		## on `runtime_compare`'s answer (`read`), as `dispatch` says.
		OrderedJumped(
			{
				left : X86.Mem,
				right : X86.Mem,
				order : OperatorLowering.NumberOrder,
				read : OperatorLowering.CompareRead,
				label : Str,
				dispatch : OperatorLowering.Dispatch,
			},
		),

		## `===` or `!==` of the values at `left` and `right` and the jump to
		## `label` where it is false: on the `ucomisd`'s flags (`jumps`), or
		## on `runtime_strict_equal`'s boolean, as `dispatch` says.
		EqualJumped(
			{
				left : X86.Mem,
				right : X86.Mem,
				label : Str,
				jumps : OperatorLowering.EqualJumps,
				dispatch : OperatorLowering.Dispatch,
			},
		),

		## `Math.floor(a / b)` of the `Integer`s at `left` and `right` the way
		## `way` says, the quotient at `receiver`.
		IntegerFloored(
			{
				left : X86.Mem,
				right : X86.Mem,
				receiver : X86.Mem,
				way : OperatorLowering.FloorWay,
			},
		),

		## A `cmp` of the `Integer`s at `left` and `right` and the boolean of
		## `condition` at `left`.
		IntegersCompared(
			{
				left : X86.Mem,
				right : X86.Mem,
				condition : X86.Condition,
			},
		),

		## The `Integer` slot at `place` stepped by `delta`, its old value
		## (`OldPushed`) or its new (`NewPushed`) pushed at `top`.
		IntegerStepped(
			{
				place : X86.Mem,
				delta : I64,
				top : X86.Mem,
				pushing : [OldPushed, NewPushed],
			},
		),

		## Both arms loaded, the `ucomisd` of an ordering (`order`), and a
		## `cmov` that keeps `held` where it holds, the number at `answer`.
		Selected(
			{
				held : OperatorLowering.Arm,
				otherwise : OperatorLowering.Arm,
				order : OperatorLowering.NumberOrder,
				answer : X86.Mem,
			},
		),

		## A `cmp` of the `Integer`s at `left` and `right` and the arm
		## `choice` makes, at `left`.
		IntegerSelected(
			{
				left : X86.Mem,
				right : X86.Mem,
				choice : OperatorLowering.IntegerChoice,
			},
		),

		## `-` of the number at `top`: its sign bit turned over.
		NumberNegated(X86.Mem),

		## `!` of the boolean at `top`: its lowest bit turned over.
		BooleanNot(X86.Mem),

		## Unary `+` (`Kept`) or `-` (`Negated`) of the value at `top`: made a number by
		## `runtime_check_number`, its sign bit turned over for `-`.
		ValueNumbered({ top : X86.Mem, sign : [Kept, Negated] }),

		## `typeof` of a value of a known kind: the string at `label`, boxed,
		## at `top`.
		TypeNamed({ top : X86.Mem, label : Str }),

		## `typeof` of the value at `top` by `runtime_type_of`.
		TypeAsked(X86.Mem),

		## The jump to `label` when the value at `top` settles `??`
		## (`Defined`: not `null` or `undefined`) or a default
		## (`NotUndefined`): `undefined` and `null` differ in their lowest bit
		## alone.
		DefinedJumped(
			{
				top : X86.Mem,
				settles : [Defined, NotUndefined],
				label : Str,
			},
		),

		## An optional link on `undefined` or `null`: `undefined` at `top`, and
		## the jump to the chain's end at `label`.
		NullishShorted({ top : X86.Mem, label : Str }),

		## An optional link on a value: `undefined` or `null` at `top` goes to
		## `short_label`, where `undefined` is set and the jump to `label`
		## taken, and any other on to `going_label`.
		NullishTested(
			{
				top : X86.Mem,
				short_label : Str,
				going_label : Str,
				label : Str,
			},
		),

		## `===` (`Same`) or `!==` (`Flipped`) of the two numbers at `left`
		## and `right`, the boolean at `left`: two doubles are equal when ZF is
		## set and PF, the NaN's flag, is not.
		NumbersEqual(
			{
				left : X86.Mem,
				right : X86.Mem,
				sense : [Same, Flipped],
			},
		),

		## `===` (`E`) or `!==` (`Ne`) of the two booleans at `left` and
		## `right` by their bits, the boolean at `left`.
		BooleansCompared(
			{
				left : X86.Mem,
				right : X86.Mem,
				condition : X86.Condition,
			},
		),

		## `===` of two values whose kinds aren't both numbers or both
		## booleans, the boolean at `left`: `false` when their kinds are
		## known to differ (`Unequal`), else `runtime_strict_equal`'s answer
		## (`Asked`), turned over for `!==` (`Flipped`).
		DynamicallyEqual(
			{
				left : X86.Mem,
				right : X86.Mem,
				answer : [Unequal, Asked],
				sense : [Same, Flipped],
			},
		),

		## A `switch`'s case after its `===`: the jump to `label` when the
		## boolean at `answer` is `true`.
		SameJumped({ answer : X86.Mem, label : Str }),

		## `!` of the value at `top` by its truth test, the boolean in its
		## place.
		TruthNot({ truth : OperatorLowering.TruthTest, top : X86.Mem }),

		## The jump to `label` when the truth test's flags meet `condition`
		## (`E` for falsy, `Ne` for truthy).
		TruthJumped(
			{
				truth : OperatorLowering.TruthTest,
				condition : X86.Condition,
				label : Str,
			},
		),

		## `+`, `-` or `*` of the `Integer` at `left` and a second
		## (`operation`), in int64, the answer at `left`.
		IntegerOperated({ left : X86.Mem, operation : OperatorLowering.IntegerOperation }),

		## `%` of the `Integer` at `left` by the one at `right`, the way
		## `integer_remainder_way` chose, the remainder at `left`.
		IntegerRemaindered(
			{
				left : X86.Mem,
				right : X86.Mem,
				way : OperatorLowering.IntegerRemainder,
			},
		),

		## A `cmp` of the `Integer`s at `left` and `right` and the signed jump
		## to `label` on `falsy`, after a chain's cold way where its range
		## tests moved here (`chain`).
		IntegerJumped(
			{
				left : X86.Mem,
				right : X86.Mem,
				falsy : X86.Condition,
				label : Str,
				chain : OperatorLowering.ChainWay,
			},
		),
	]

	## The second operand of an `Integer`'s `+`, `-` or `*`: a literal's
	## integer added or taken as an immediate, or the `Integer` at a place.
	IntegerOperation : [
		AddedImmediate(I64),
		TakenImmediate(I64),
		Added(X86.Mem),
		Taken(X86.Mem),
		Multiplied(X86.Mem),
	]

	## How `%` of two `Integer`s finds its remainder (`integer_remainder_way`):
	## 0 by a divisor of size 1, an `and` with `Masked`'s mask by a power of
	## two up to 2^31, the magic multiply by any other constant of its size, a
	## 32-bit `div` where both ranges fit one, else an `idiv`.
	IntegerRemainder : [
		ByOne,
		Masked(I64),
		Magic(U64),
		Divided32,
		Divided64,
	]

	## Whether an integer compare's chain's range tests moved to it
	## (TypedLowering's `chain_compare`): a sum below the length unsigned, so
	## in [0, length), falls through, and any other takes the slow way
	## (`way`), which tests the chain in order, then compares signed.
	ChainWay : [
		Unchained,
		Chained({ compare : TypedLowering.ChainCompare, way : { slow : Str, done : Str } }),
	]

	## The places whose values an operator tests for a number, from the
	## least tag's bits loaded once: none where every side is known to be
	## one.
	NumberTests : [Untested, Tested(List(X86.Mem))]

	## How an operator on two values that may be numbers takes them: in line
	## alone (two known numbers), by the runtime's routine alone (a side
	## that is no number), or in line when `tests` find both numbers, else by
	## the routine on the slow way (`way`).
	Dispatch : [
		InlineOnly,
		RoutineOnly,
		NumbersFirst({ tests : OperatorLowering.NumberTests, way : { slow : Str, done : Str } }),
	]

	## An ordering of two numbers by `ucomisd` (`number_order`): `first`
	## and `second` the operands in its order, `holds` the condition where
	## the ordering is true and `fails` where it is false.
	NumberOrder : {
		first : X86.Mem,
		second : X86.Mem,
		holds : X86.Condition,
		fails : X86.Condition,
	}

	## How an ordering reads `runtime_compare`'s answer (`compare_read`):
	## `rax` less 1 first where `lowered`, then compared with `value`; the
	## ordering true on `holds` and false on `fails`.
	CompareRead : {
		lowered : Bool,
		value : I64,
		holds : X86.Condition,
		fails : X86.Condition,
	}

	## How `%` of two values that may be numbers is done: by
	## `runtime_remainder`, or by a known divisor in line (the header's
	## rule), after `tests` of the dividend, `size` 1 giving 0 and any other
	## the magic multiply, the routine on the slow way (`way`).
	RemainderWay : [
		RoutineRemainder,
		ConstantRemainder(
			{
				tests : OperatorLowering.NumberTests,
				size : [Unit, Sized(U64)],
				way : { slow : Str, done : Str },
			},
		),
	]

	## How a bitwise operand is made its 32-bit integer in its place:
	## `Ready` already (a constant or an `Integer`), or `Converted` by a
	## `cvttsd2si` in line, `runtime_word_of` standing in where it gives
	## -2^63, `label` past it.
	WordMade : [Ready, Converted({ place : X86.Mem, label : Str })]

	## How a bitwise operator's first operand comes into `rax`: a constant's
	## bits, or the integer at its place.
	WordLoad : [Constant(I64), Loaded(X86.Mem)]

	## A bitwise operator on `rax`'s low 32 bits: `&`, `|` or `^` of the
	## second operand, sign-extended unless masked; `<<` (sign-extended
	## after), `>>` (before) or `>>>` (zero-extended before) by its count.
	WordOperation : [
		Combined(
			{
				operation : X86.AluOperation,
				operand : OperatorLowering.WordOperand,
				extended : Bool,
			},
		),
		ShiftedLeft(OperatorLowering.WordCount),
		ShiftedRight(OperatorLowering.WordCount),
		ShiftedUnsigned(OperatorLowering.WordCount),
	]

	## A bitwise operator's second operand: an immediate, or the integer at
	## its place, loaded into `rcx`.
	WordOperand : [Immediate(I32), Held(X86.Mem)]

	## A shift's count: none (a constant whose count modulo 32 is 0), a
	## constant modulo 32, or the integer at its place, taken modulo 32.
	WordCount : [Unshifted, By(U8), Counted(X86.Mem)]

	## A bitwise operator's answer in `rax`, stored at its place as the
	## integer it is, or made a double where a `try` is (`word_kind`).
	WordStore : [AsInteger(X86.Mem), AsDouble(X86.Mem)]

	## Where `===` or `!==` of two numbers jumps on the `ucomisd`'s flags:
	## `===` when they are unequal (`jne` or `jp`), `!==` when they are equal
	## (`je`, a NaN's `jp` going past to the `unordered` label). Its slow
	## way compares `runtime_strict_equal`'s boolean with `true`: `===` is
	## false on `jne`, `!==` on `je`.
	EqualJumps : [WhenUnequal, WhenEqual(Str)]

	## How `Math.floor(a / b)` of two `Integer`s divides: by 1, an arithmetic
	## shift by a power of two, the magic multiply by any other constant of
	## its size, a 32-bit `div` where both fit, or an `idiv`; `signed` where
	## the dividend may be negative, which rounds the quotient down.
	FloorWay : [
		ByOne,
		Shifted(U8),
		Multiplied({ size : U64, signed : Bool }),
		Divided32,
		Divided64({ signed : Bool }),
	]

	## How an integer select makes its answer: arms 1 and 0 the compare's
	## flag on a condition, or any other two loaded and a `cmov` on `holds`
	## keeping `held`.
	IntegerChoice : [
		Flagged(X86.Condition),
		Moved(
			{
				held : OperatorLowering.Arm,
				otherwise : OperatorLowering.Arm,
				holds : X86.Condition,
			},
		),
	]

	## An operator plan at a site (`LoweringBasics.site_items`).
	operator_at : LoweringBasics.Site, OperatorLowering.OperatorPlan -> LoweringBasics.Emitted([Operator(OperatorLowering.OperatorPlan), ..others])
	operator_at = |site, plan| LoweringBasics.site_items(site, Operator(plan), |_| operator_items(plan))

	## What this module's lowerings give: its plans, and the typed and step plans of the lowerings it asks.
	Lowered(others) : LoweringBasics.Lowered([Operator(OperatorLowering.OperatorPlan), Typed(TypedLowering.Plan), Step(LoweringBasics.StepPlan), ..others])

	## The statements that carry out an operator plan.
	operator_items : OperatorLowering.OperatorPlan -> List(Assembly.Statement)
	operator_items = |plan|
		match plan {
			NumbersEqual({ left, right, sense }) => {
				(same, parity, joined) = match sense {
					Same => (E, Np, And)
					Flipped => (Ne, P, Or)
				}
				[
					Instruction(MovsdLoad({ to: Xmm0, from: left })),
					Instruction(MovsdLoad({ to: Xmm1, from: right })),
					Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
					Instruction(Setcc({ condition: same, to: Al })),
					Instruction(Setcc({ condition: parity, to: Cl })),
					Instruction(MovzxByte({ to: Rax, from: Al })),
					Instruction(MovzxByte({ to: Rcx, from: Cl })),
					Instruction(
						Alu({
							operation: joined,
							to: Rax,
							from: Rcx,
						}),
					),
					Emit.imm(Rcx, Boxing.false_bits),
					Emit.plus(Rax, Rcx),
					Emit.store(left, Rax),
				]
			}
			BooleansCompared({ left, right, condition }) =>
				[
					Emit.load(Rax, left),
					Emit.load(Rcx, right),
					Emit.cmp(Rax, Rcx),
					Instruction(Setcc({ condition, to: Al })),
				]
					.concat(LoweringBasics.boolean_items)
					.append(Emit.store(left, Rax))
			DynamicallyEqual({ left, right, answer, sense }) => {
				compared = match answer {
					Unequal => [Emit.imm(Rax, Boxing.false_bits)]
					Asked => [
						Emit.load(Rdi, left),
						Emit.load(Rsi, right),
						Emit.call(Runtime.strict_equal),
					]
				}
				turned = match sense {
					Flipped => [
						Instruction(
							AluImm({
								operation: Xor,
								to: Rax,
								value: 1,
							}),
						),
					]
					Same => []
				}
				compared.concat(turned).append(Emit.store(left, Rax))
			}
			SameJumped({ answer, label }) => [
				Emit.load(Rax, answer),
				Emit.imm(Rcx, Boxing.true_bits),
				Emit.cmp(Rax, Rcx),
				Emit.jcc(E, label),
			]
			TruthNot({ truth, top }) =>
				truth_tested_items(truth)
					.append(Instruction(Setcc({ condition: E, to: Al })))
					.concat(LoweringBasics.boolean_items)
					.append(Emit.store(top, Rax))
			TruthJumped({ truth, condition, label }) =>
				truth_tested_items(truth).append(JccTo({ condition, label }))
			IntegerOperated({ left, operation }) =>
				[Emit.load(Rax, left)]
					.concat(integer_operation_items(operation))
					.append(Emit.store(left, Rax))
			IntegerRemaindered(
				{ left, right, way },
			) => integer_remainder_items({ left, right, way })
			IntegerJumped({ left, right, falsy, label, chain }) => {
				compared = [
					Emit.load(Rax, left),
					Emit.load(Rcx, right),
					Emit.cmp(Rax, Rcx),
				]
				match chain {
					Chained({ compare, way }) =>
						[
							compared,
							[
								Emit.jcc(Ae, way.slow),
								Emit.jmp(way.done),
								Emit.slow_mark(way),
							],
							TypedLowering.chain_compare_items(compare),
							compared,
							[Emit.jcc(falsy, label), Emit.mark(way.done)],
						].join()
					Unchained => compared.append(Emit.jcc(falsy, label))
				}
			}
			NumbersOperated({ tests, left, right, operation }) =>
				tested_items(tests, Runtime.not_a_number_stop)
					.concat(numbers_operated_items({ left, right, operation }))
			NumbersOrdered({ order, answer }) => numbers_ordered_items(order, answer)
			Added({ left, right, dispatch }) =>
				dispatched_items(
					dispatch,
					{
						fast_items: numbers_operated_items({ left, right, operation: Addsd }),
						slow_items: [
							Emit.load(Rdi, left),
							Emit.load(Rsi, right),
							Emit.call(Runtime.add),
							Emit.store(left, Rax),
						],
					},
				)
			Ordered({ left, right, order, read, dispatch }) =>
				dispatched_items(
					dispatch,
					{
						fast_items: numbers_ordered_items(order, left),
						slow_items: [
							Emit.load(Rdi, left),
							Emit.load(Rsi, right),
							Emit.call(Runtime.compare),
						]
							.concat(compare_read_items(read))
							.append(Instruction(Setcc({ condition: read.holds, to: Al })))
							.concat(LoweringBasics.boolean_items)
							.append(Emit.store(left, Rax)),
					},
				)
			Remaindered({ left, right, way }) => {
				called = [
					Emit.load(Rdi, left),
					Emit.load(Rsi, right),
					Emit.call(Runtime.remainder),
					Emit.store(left, Rax),
				]
				match way {
					RoutineRemainder => called
					ConstantRemainder({ tests, size, way: slow_way }) =>
						constant_remainder_items({
							tests,
							left,
							size,
							way: slow_way,
							slow_items: called,
						})
				}
			}
			Powered({ left, right, tests }) => {
				# Each place's test loads the least tag's bits itself.
				tested = match tests {
					Untested => []
					Tested(places) =>
						places.join_map(
							|place| numbers_tested_items([place], Runtime.not_a_number_stop),
						)
				}
				tested.concat([
					Emit.load(Rdi, left),
					Emit.load(Rsi, right),
					Emit.call(Runtime.power),
					Emit.store(left, Rax),
				])
			}
			Bitwise({ first, second, loaded, operation, stored }) => {
				loading = match loaded {
					Constant(word) => Emit.imm(Rax, word)
					Loaded(place) => Emit.load(Rax, place)
				}
				[
					word_made_items(first),
					word_made_items(second),
					[loading],
					word_operation_items(operation),
					word_stored_items(stored),
				].join()
			}
			BitwiseNot({ made, top, stored }) =>
				[
					word_made_items(made),
					[
						Emit.load(Rax, top),
						Instruction(Not(Rax)),
						Instruction(Movsxd({ to: Rax, from: Rax })),
					],
					word_stored_items(stored),
				].join()
			OrderedJumped(
				{
					left,
					right,
					order,
					read,
					label,
					dispatch,
				},
			) =>
				dispatched_items(
					dispatch,
					{
						fast_items: [
							Instruction(MovsdLoad({ to: Xmm0, from: order.first })),
							Instruction(MovsdLoad({ to: Xmm1, from: order.second })),
							Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
							Emit.jcc(order.fails, label),
						],
						slow_items: [
							Emit.load(Rdi, left),
							Emit.load(Rsi, right),
							Emit.call(Runtime.compare),
						]
							.concat(compare_read_items(read))
							.append(Emit.jcc(read.fails, label)),
					},
				)
			EqualJumped({ left, right, label, jumps, dispatch }) => {
				# `runtime_strict_equal`'s boolean is false on `unequal`.
				(jumped, unequal) = match jumps {
					WhenUnequal => ([Emit.jcc(Ne, label), Emit.jcc(P, label)], Ne)
					WhenEqual(unordered) => (
						[
							Emit.jcc(P, unordered),
							Emit.jcc(E, label),
							Emit.mark(unordered),
						],
						E,
					)
				}
				dispatched_items(
					dispatch,
					{
						fast_items: [
							Instruction(MovsdLoad({ to: Xmm0, from: left })),
							Instruction(MovsdLoad({ to: Xmm1, from: right })),
							Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
						].concat(jumped),
						slow_items: [
							Emit.load(Rdi, left),
							Emit.load(Rsi, right),
							Emit.call(Runtime.strict_equal),
							Emit.imm(Rcx, Boxing.true_bits),
							Emit.cmp(Rax, Rcx),
							Emit.jcc(unequal, label),
						],
					},
				)
			}
			IntegerFloored({ left, right, receiver, way }) =>
				match way {
					ByOne => [Emit.load(Rax, left), Emit.store(receiver, Rax)]
					Shifted(power) => [
						Emit.load(Rax, left),
						Instruction(
							Shift({
								operation: Sar,
								reg: Rax,
								count: power,
							}),
						),
						Emit.store(receiver, Rax),
					]
					Multiplied({ size, signed }) => {
						# The remainder's sign, -1 or 0, added to the quotient in `rdx`.
						rounded =
							if signed {
								[
									Emit.imm(Rax, size.to_i64_wrap()),
									Instruction(Imul({ to: Rax, from: Rdx })),
									Emit.minus(Rcx, Rax),
									Instruction(
										Shift({
											operation: Sar,
											reg: Rcx,
											count: 63,
										}),
									),
									Emit.plus(Rdx, Rcx),
								]
							} else {
								[]
							}
						[Emit.load(Rcx, left)]
							.concat(MagicDivision.magic_quotient_items({ divisor: size, signed }))
							.concat(rounded)
							.append(Emit.store(receiver, Rdx))
					}
					Divided32 => TypedLowering.div32_items({
						left,
						right,
					}).append(Emit.store(receiver, Rax))
					Divided64({ signed }) => {
						rounded =
							if signed {
								[
									Instruction(
										Shift({
											operation: Sar,
											reg: Rdx,
											count: 63,
										}),
									),
									Emit.plus(Rax, Rdx),
								]
							} else {
								[]
							}
						[
							Emit.load(Rax, left),
							Instruction(Cqo),
							Emit.load(Rcx, right),
							Instruction(Idiv(Rcx)),
						]
							.concat(rounded)
							.append(Emit.store(receiver, Rax))
					}
				}
			IntegersCompared({ left, right, condition }) =>
				[
					Emit.load(Rax, left),
					Emit.load(Rcx, right),
					Emit.cmp(Rax, Rcx),
					Instruction(Setcc({ condition, to: Al })),
				]
					.concat(LoweringBasics.boolean_items)
					.append(Emit.store(left, Rax))
			IntegerStepped({ place, delta, top, pushing }) => {
				moved = [
					Emit.load(Rax, place),
					Emit.plus_imm(Rax, delta),
					Emit.store(place, Rax),
				]
				match pushing {
					OldPushed => LoweringBasics.copy_items({ from: place, to: top }).concat(moved)
					NewPushed => moved.append(Emit.store(top, Rax))
				}
			}
			Selected({ held, otherwise, order, answer }) => [
				Instruction(arm_load(held, Rax)),
				Instruction(arm_load(otherwise, Rcx)),
				Instruction(MovsdLoad({ to: Xmm0, from: order.first })),
				Instruction(MovsdLoad({ to: Xmm1, from: order.second })),
				Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
				Instruction(
					Cmov({
						condition: order.holds,
						to: Rcx,
						from: Rax,
					}),
				),
				Emit.store(answer, Rcx),
			]
			IntegerSelected({ left, right, choice }) => {
				chosen = match choice {
					Flagged(condition) => [
						Instruction(Setcc({ condition, to: Al })),
						Instruction(MovzxByte({ to: Rax, from: Al })),
					]
					Moved({ held, otherwise, holds }) => [
						Instruction(arm_load(held, Rcx)),
						Instruction(arm_load(otherwise, Rax)),
						Instruction(
							Cmov({
								condition: holds,
								to: Rax,
								from: Rcx,
							}),
						),
					]
				}
				[
					Emit.load(Rax, left),
					Emit.load(Rcx, right),
					Emit.cmp(Rax, Rcx),
				]
					.concat(chosen)
					.append(Emit.store(left, Rax))
			}
			NumberNegated(top) => [
				Emit.load(Rax, top),
				Emit.imm(Rcx, (0x8000000000000000).to_i64_wrap()),
				Instruction(
					Alu({
						operation: Xor,
						to: Rax,
						from: Rcx,
					}),
				),
				Emit.store(top, Rax),
			]
			BooleanNot(top) => [
				Emit.load(Rax, top),
				Instruction(
					AluImm({
						operation: Xor,
						to: Rax,
						value: 1,
					}),
				),
				Emit.store(top, Rax),
			]
			ValueNumbered({ top, sign }) => {
				turned = match sign {
					Negated => [
						Emit.imm(Rcx, (0x8000000000000000).to_i64_wrap()),
						Instruction(
							Alu({
								operation: Xor,
								to: Rax,
								from: Rcx,
							}),
						),
					]
					Kept => []
				}
				[Emit.load(Rax, top), Emit.call(Runtime.check_number)]
					.concat(turned)
					.append(Emit.store(top, Rax))
			}
			TypeNamed({ top, label }) => [
				Emit.address_of(Rax, label),
				Emit.imm(Rcx, Boxing.tag_bits(Boxing.string_tag)),
				Emit.plus(Rax, Rcx),
				Emit.store(top, Rax),
			]
			TypeAsked(top) => [
				Emit.load(Rdi, top),
				Emit.call(Runtime.type_of),
				Emit.store(top, Rax),
			]
			DefinedJumped({ top, settles, label }) => {
				tested = match settles {
					Defined => [
						Emit.load(Rax, top),
						Instruction(
							AluImm({
								operation: Or,
								to: Rax,
								value: 1,
							}),
						),
						Emit.imm(Rcx, Boxing.null_bits),
						Emit.cmp(Rax, Rcx),
					]
					NotUndefined => [
						Emit.load(Rax, top),
						Emit.imm(Rcx, Boxing.undefined_bits),
						Emit.cmp(Rax, Rcx),
					]
				}
				tested.append(Emit.jcc(Ne, label))
			}
			NullishShorted({ top, label }) => nullish_shorted_items({ top, label })
			NullishTested({ top, short_label, going_label, label }) =>
				[
					Emit.load(Rax, top),
					Emit.imm(Rcx, Boxing.undefined_bits),
					Emit.cmp(Rax, Rcx),
					Emit.jcc(E, short_label),
					Emit.imm(Rcx, Boxing.null_bits),
					Emit.cmp(Rax, Rcx),
					Emit.jcc(Ne, going_label),
					Emit.mark(short_label),
				]
					.concat(nullish_shorted_items({ top, label }))
					.append(Emit.mark(going_label))
		}
}

## The statements of an optional link's short way: `undefined` at `top`,
## and the jump to the chain's end at `label`.
nullish_shorted_items : { top : X86.Mem, label : Str } -> List(Assembly.Statement)
nullish_shorted_items = |{ top, label }|
	LoweringBasics.constant_items({ bits: Boxing.undefined_bits.to_u64_wrap(), to: top })
		.append(JmpTo(label))

## The statements of `+`, `-`, `*` or `/` of the doubles at `left` and
## `right`, the answer at `left`.
numbers_operated_items : {
	left : X86.Mem,
	right : X86.Mem,
	operation : X86.SseOperation,
} -> List(Assembly.Statement)
numbers_operated_items = |{ left, right, operation }| [
	Instruction(MovsdLoad({ to: Xmm0, from: left })),
	Instruction(MovsdLoad({ to: Xmm1, from: right })),
	Instruction(Sse({ operation, to: Xmm0, from: Xmm1 })),
	Instruction(MovsdStore({ to: left, from: Xmm0 })),
]

## The statements of an ordering of two numbers by `ucomisd`, the boolean
## at `answer`.
numbers_ordered_items : OperatorLowering.NumberOrder, X86.Mem -> List(Assembly.Statement)
numbers_ordered_items = |order, answer|
	[
		Instruction(MovsdLoad({ to: Xmm0, from: order.first })),
		Instruction(MovsdLoad({ to: Xmm1, from: order.second })),
		Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
		Instruction(Setcc({ condition: order.holds, to: Al })),
	]
		.concat(LoweringBasics.boolean_items)
		.append(Emit.store(answer, Rax))

## The statements that read `runtime_compare`'s answer in `rax`, the flags
## set for the read's conditions.
compare_read_items : OperatorLowering.CompareRead -> List(Assembly.Statement)
compare_read_items = |
	{
		lowered,
		value,
		holds: _,
		fails: _,
	},
|
	if lowered {
		[Emit.minus_imm(Rax, 1), Emit.cmp_imm(Rax, value)]
	} else {
		[Emit.cmp_imm(Rax, value)]
	}

## An operator's statements as its dispatch says: `fast_items`, in line,
## `slow_items`, the runtime's routine, or `fast_items` when the tests find
## both numbers and `slow_items` on the slow way.
dispatched_items : OperatorLowering.Dispatch,
{
	fast_items : List(Assembly.Statement),
	slow_items : List(Assembly.Statement),
} -> List(Assembly.Statement)
dispatched_items = |dispatch, { fast_items, slow_items }|
	match dispatch {
		InlineOnly => fast_items
		RoutineOnly => slow_items
		NumbersFirst({ tests, way }) =>
			tested_items(tests, way.slow)
				.concat(fast_items)
				.concat([Emit.jmp(way.done), Emit.slow_mark(way)])
				.concat(slow_items)
				.append(Emit.mark(way.done))
	}

## The statements that jump to `label` unless each tested value is a
## number (`numbers_tested_items`); none where nothing is tested.
tested_items : OperatorLowering.NumberTests, Str -> List(Assembly.Statement)
tested_items = |tests, label|
	match tests {
		Untested => []
		Tested(places) => numbers_tested_items(places, label)
	}

## The statements that jump to `label` unless the value at each place is a
## number: the least tag's bits loaded into `rcx` once, then each value
## compared with them, unsigned. Two places cost 7 instructions, where a
## shift for each cost 10. They change `rax` and `rcx`.
numbers_tested_items : List(X86.Mem), Str -> List(Assembly.Statement)
numbers_tested_items = |places, label|
	[Emit.imm(Rcx, Boxing.tag_bits(Boxing.first_tag))].concat(
		places.join_map(
			|place| [
				Emit.load(Rax, place),
				Emit.cmp(Rax, Rcx),
				Emit.jcc(Ae, label),
			],
		),
	)

## The tests of the places whose kinds may not be numbers.
number_tests : List((LoweringBasics.Kind, X86.Mem)) -> OperatorLowering.NumberTests
number_tests = |sides| {
	places = sides.keep_if(|(kind, _)| kind != Number).map(|(_, place)| place)
	if places.is_empty() {
		Untested
	} else {
		Tested(places)
	}
}

## How a binary operator takes two values of `kinds`: in line first when
## both may be numbers, else by the routine alone.
binary_dispatch : LoweringBasics.Site,
{
	kinds : (LoweringBasics.Kind, LoweringBasics.Kind),
	left : X86.Mem,
	right : X86.Mem,
} -> OperatorLowering.Dispatch
binary_dispatch = |site, { kinds, left, right }|
	if LoweringBasics.are_numeric(kinds) {
		NumbersFirst({
			tests: number_tests([(kinds.0, left), (kinds.1, right)]),
			way: LoweringBasics.slow_way(site, ""),
		})
	} else {
		RoutineOnly
	}

## How a fused jump takes two values of `kinds`, each a number or a value:
## in line alone for two numbers, else in line first.
jump_dispatch : LoweringBasics.Site,
{
	kinds : (LoweringBasics.Kind, LoweringBasics.Kind),
	left : X86.Mem,
	right : X86.Mem,
} -> OperatorLowering.Dispatch
jump_dispatch = |site, { kinds, left, right }|
	if kinds == (Number, Number) {
		InlineOnly
	} else {
		NumbersFirst({
			tests: number_tests([(kinds.0, left), (kinds.1, right)]),
			way: LoweringBasics.slow_way(site, ""),
		})
	}

## The order of a `ucomisd` for an ordering of the numbers at `left` and
## `right`. Its flags leave CF and ZF clear only when the first is the
## greater and neither is a NaN, so `a < b` is `b > a` (`seta`), false
## when `b > a` isn't (`jbe`), and `a <= b` is `b >= a` (`setae`), false
## when it isn't (`jb`); a NaN sets CF, so every ordering with one is false.
number_order : {
	operator : Ast.BinaryOperator,
	left : X86.Mem,
	right : X86.Mem,
} -> OperatorLowering.NumberOrder
number_order = |{ operator, left, right }|
	match operator {
		Less => {
			first: right,
			second: left,
			holds: A,
			fails: Be,
		}
		LessOrEqual => {
			first: right,
			second: left,
			holds: Ae,
			fails: B,
		}
		Greater => {
			first: left,
			second: right,
			holds: A,
			fails: Be,
		}
		_ => {
			first: left,
			second: right,
			holds: Ae,
			fails: B,
		}
	}

## How an ordering reads `runtime_compare`'s answer, 0 for less, 1 equal, 2
## greater, 3 unordered: `<` on 0, `<=` on at most 1, `>` on 2, and `>=`
## on 1 or 2, made 0 or 1 by taking 1 first.
compare_read : Ast.BinaryOperator -> OperatorLowering.CompareRead
compare_read = |operator|
	match operator {
		Less => {
			lowered: False,
			value: 0,
			holds: E,
			fails: Ne,
		}
		LessOrEqual => {
			lowered: False,
			value: 1,
			holds: Be,
			fails: A,
		}
		Greater => {
			lowered: False,
			value: 2,
			holds: E,
			fails: Ne,
		}
		_ => {
			lowered: True,
			value: 1,
			holds: Be,
			fails: A,
		}
	}

## How `%` of a dividend of `kind` at `left` is done: in line by a divisor
## known before the program runs (`divided`, `known_divisor`'s), else by
## the routine.
remainder_way : LoweringBasics.Site,
{
	divided : Try(U64, [Unknown]),
	kind : LoweringBasics.Kind,
	left : X86.Mem,
} -> OperatorLowering.RemainderWay
remainder_way = |site, { divided, kind, left }|
	match divided {
		Ok(divisor) => {
			size =
				if divisor == 1 {
					Unit
				} else {
					Sized(divisor)
				}
			ConstantRemainder({
				tests: number_tests([(kind, left)]),
				size,
				way: LoweringBasics.slow_way(site, ""),
			})
		}
		Err(Unknown) => RoutineRemainder
	}

## How a bitwise operand of `kind` at `place` is made its 32-bit integer:
## ready for a constant or an `Integer`, whose bits are its integer
## already, else converted in line, `piece` naming its label.
word_made : LoweringBasics.Site,
{
	kind : LoweringBasics.Kind,
	place : X86.Mem,
	constant : Try(I64, [Unknown]),
	piece : Str,
} -> OperatorLowering.WordMade
word_made = |site, { kind, place, constant, piece }|
	match (kind, constant) {
		(_, Ok(_)) | (Integer(_), _) => Ready
		_ => Converted({ place, label: LoweringBasics.inner_label(site, piece) })
	}

## The statements that make a bitwise operand its 32-bit integer in place,
## as 64 bits whose low 32 are its ToInt32: none when it is ready; for a
## number or a value, a `cvttsd2si` in line, which `runtime_word_of` stands
## in for when it gives -2^63 (NaN, an infinity, or 2^63 or more in size:
## `cmp rax, 1` overflows on it alone). A value needs no test of its tag
## first: one that isn't a number is a NaN's bits (Boxing), which
## `cvttsd2si` makes -2^63 too, so it reaches `runtime_word_of`, which stops
## the program.
word_made_items : OperatorLowering.WordMade -> List(Assembly.Statement)
word_made_items = |made|
	match made {
		Ready => []
		Converted({ place, label }) => [
			Instruction(MovsdLoad({ to: Xmm0, from: place })),
			Instruction(Cvttsd2si({ to: Rax, from: Xmm0 })),
			Emit.cmp_imm(Rax, 1),
			Emit.jcc(No, label),
			Emit.load(Rdi, place),
			Emit.call(Runtime.word_of),
			Emit.mark(label),
			Emit.store(place, Rax),
		]
	}

## A bitwise operator on `rax`'s low 32 bits and the second operand's (an
## immediate when `count` knows it, else `rcx`, loaded from `right`), its
## answer sign-extended in `rax` unless `masked`, or zero-extended for
## `>>>`; a shift's count taken modulo 32.
word_operation : {
	operator : Ast.BinaryOperator,
	count : Try(I64, [Unknown]),
	right : X86.Mem,
	masked : Bool,
} -> OperatorLowering.WordOperation
word_operation = |{ operator, count, right, masked }| {
	operand = match count {
		Ok(word) => Immediate(word.to_i32_wrap())
		Err(Unknown) => Held(right)
	}
	shift = match count {
		Ok(word) if I64.bitwise_and(word, 31) == 0 => Unshifted
		Ok(word) => By(I64.bitwise_and(word, 31).to_u8_wrap())
		Err(Unknown) => Counted(right)
	}
	match operator {
		BitAnd => Combined({ operation: And, operand, extended: !masked })
		BitOr => Combined({ operation: Or, operand, extended: True })
		BitExclusiveOr => Combined({ operation: Xor, operand, extended: True })
		ShiftLeft => ShiftedLeft(shift)
		ShiftRight => ShiftedRight(shift)
		_ => ShiftedUnsigned(shift)
	}
}

## The statements of a bitwise operator on `rax`'s low 32 bits.
word_operation_items : OperatorLowering.WordOperation -> List(Assembly.Statement)
word_operation_items = |operation| {
	extended = Instruction(Movsxd({ to: Rax, from: Rax }))
	match operation {
		Combined({ operation: alu, operand, extended: sign_extended }) => {
			combined = match operand {
				Immediate(word) => [
					Instruction(
						AluImm({
							operation: alu,
							to: Rax,
							value: word,
						}),
					),
				]
				Held(right) => [
					Emit.load(Rcx, right),
					Instruction(
						Alu({
							operation: alu,
							to: Rax,
							from: Rcx,
						}),
					),
				]
			}
			if sign_extended {
				combined.append(extended)
			} else {
				combined
			}
		}
		ShiftedLeft(count) => word_shift_items(Shl, count).append(extended)
		ShiftedRight(count) => [extended].concat(word_shift_items(Sar, count))
		ShiftedUnsigned(count) =>
			[Instruction(Mov32({ to: Rax, from: Rax }))].concat(word_shift_items(Shr, count))
	}
}

## The statements of a shift of `rax` by a bitwise operator's count.
word_shift_items : X86.ShiftOperation, OperatorLowering.WordCount -> List(Assembly.Statement)
word_shift_items = |operation, count|
	match count {
		Unshifted => []
		By(bits) => [Instruction(Shift({ operation, reg: Rax, count: bits }))]
		Counted(right) => [
			Emit.load(Rcx, right),
			Emit.bit_and_imm(Rcx, 31),
			Instruction(ShiftCl({ operation, reg: Rax })),
		]
	}

## Where a bitwise operator's answer is stored: as the integer it is, or
## made a double in a program with a `try` (`word_kind`).
word_stored : LoweringBasics.Site, X86.Mem -> OperatorLowering.WordStore
word_stored = |site, place|
	if site.context.trying {
		AsDouble(place)
	} else {
		AsInteger(place)
	}

## The statements that store a bitwise operator's answer in `rax`.
word_stored_items : OperatorLowering.WordStore -> List(Assembly.Statement)
word_stored_items = |stored|
	match stored {
		AsDouble(place) => [
			Instruction(Cvtsi2sd({ to: Xmm0, from: Rax })),
			Instruction(MovsdStore({ to: place, from: Xmm0 })),
		]
		AsInteger(place) => [Emit.store(place, Rax)]
	}

## `%` of the value at `left` by a whole number known before the program
## runs, in line when the value is a number with no fraction of less than
## 2^63 in size, else `slow_items`, the routine's call, on the slow way
## (the header's rule).
constant_remainder_items : {
	tests : OperatorLowering.NumberTests,
	left : X86.Mem,
	size : [Unit, Sized(U64)],
	way : { slow : Str, done : Str },
	slow_items : List(Assembly.Statement),
} -> List(Assembly.Statement)
constant_remainder_items = |{ tests, left, size, way, slow_items }| {
	# The dividend in `rcx`: a double with no fraction, of less than 2^63 in
	# size, survives the round trip through an integer; a fraction, an
	# infinity, a NaN or a number past 2^63 doesn't.
	whole = tested_items(tests, way.slow)
		.concat([
			Instruction(MovsdLoad({ to: Xmm0, from: left })),
			Instruction(Cvttsd2si({ to: Rcx, from: Xmm0 })),
			Instruction(Cvtsi2sd({ to: Xmm1, from: Rcx })),
			Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
			Emit.jcc(P, way.slow),
			Emit.jcc(Ne, way.slow),
		])
	# The remainder in `rcx`, the dividend less the quotient times the
	# divisor; the quotient, rounded toward 0, is the high half of the
	# dividend times the magic multiplier, shifted, plus 1 for a negative
	# dividend.
	remainder = match size {
		Unit => [Emit.zero(Rcx)]
		Sized(divisor) => MagicDivision.magic_remainder_items({ divisor, signed: True })
	}
	# The remainder made a double, with the dividend's sign bit or-ed in: a
	# remainder not 0 has the dividend's sign already, and a 0 one is -0
	# when the dividend is negative or -0.
	signed = [
		Instruction(Cvtsi2sd({ to: Xmm0, from: Rcx })),
		Instruction(MovqFromXmm({ to: Rax, from: Xmm0 })),
		Emit.load(Rdx, left),
		Emit.shr(Rdx, 63),
		Emit.shl(Rdx, 63),
		Instruction(
			Alu({
				operation: Or,
				to: Rax,
				from: Rdx,
			}),
		),
		Emit.store(left, Rax),
		Emit.jmp(way.done),
		Emit.slow_mark(way),
	]
	whole
		.concat(remainder)
		.concat(signed)
		.concat(slow_items)
		.append(Emit.mark(way.done))
}

## The statements of a truth test (`OperatorLowering.TruthTest`).
truth_tested_items : OperatorLowering.TruthTest -> List(Assembly.Statement)
truth_tested_items = |truth|
	match truth {
		BooleanTested(top) => [
			Emit.load(Rax, top),
			Emit.imm(Rcx, Boxing.false_bits),
			Emit.cmp(Rax, Rcx),
		]
		NumberTested(top) => [
			Instruction(MovsdLoad({ to: Xmm0, from: top })),
			Instruction(
				Alu({
					operation: Xor,
					to: Rcx,
					from: Rcx,
				}),
			),
			Instruction(MovqToXmm({ to: Xmm1, from: Rcx })),
			Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
		]
		ValueTested(top) => [
			Emit.load(Rdi, top),
			Emit.call(Runtime.truthy),
			Emit.test(Rax, Rax),
		]
	}

## `===` or `!==` of two values refused unless both are numbers, both
## booleans, or both values.
equality_checked : LoweringBasics.Site,
(LoweringBasics.Kind, LoweringBasics.Kind) -> Try(
	{},
	[Refused(Str)],
)
equality_checked = |site, (one, other)|
	match (one, other) {
		(Number, Number) | (Boolean, Boolean) => Ok({})
		_ if LoweringBasics.is_value_kind(one) and LoweringBasics.is_value_kind(other) => Ok({})
		_ => {
			one_phrase = LoweringBasics.kind_phrase(one)
			other_phrase = LoweringBasics.kind_phrase(other)
			LoweringBasics.refusal(site, "`===` of ${one_phrase} and ${other_phrase}")
		}
	}

## The plan of `===` or `!==` of the values at `left` and `right`, of
## `kinds`, which `equality_checked` took: two numbers by `ucomisd`, two
## booleans by their bits, and any other two settled when their kinds are
## known to differ, else by `runtime_strict_equal`.
equality_plan : {
	operator : Ast.BinaryOperator,
	kinds : (LoweringBasics.Kind, LoweringBasics.Kind),
	left : X86.Mem,
	right : X86.Mem,
} -> OperatorLowering.OperatorPlan
equality_plan = |{ operator, kinds, left, right }| {
	sense = match operator {
		StrictNotEqual => Flipped
		_ => Same
	}
	match kinds {
		(Number, Number) => NumbersEqual({ left, right, sense })
		(Boolean, Boolean) =>
			BooleansCompared({
				left,
				right,
				condition: match sense {
					Same => E
					Flipped => Ne
				},
			})
		(one, other) => {
			answer =
				if one != other and one != Value and other != Value {
					Unequal
				} else {
					Asked
				}
			DynamicallyEqual({ left, right, answer, sense })
		}
	}
}

## The second operand of `+`, `-` or `*` of two `Integer`s, the top at
## `right`: a literal's integer of 32 bits (`checked`'s origins say where
## the top came from) as an immediate of a sum or a difference.
integer_operation : {
	operator : Ast.BinaryOperator,
	right : X86.Mem,
	checked : IndexLowering.Checked,
	depth : U64,
} -> OperatorLowering.IntegerOperation
integer_operation = |{ operator, right, checked, depth }| {
	literal =
		if checked.origins.len() == depth {
			match checked.origins.last() {
				Ok(Literal(number)) if number >= -2147483648.0 and number <= 2147483647.0 =>
					Ok(LoweringBasics.whole_of_literal(number))
				_ => Err(Unknown)
			}
		} else {
			Err(Unknown)
		}
	match (operator, literal) {
		(Add, Ok(whole)) => AddedImmediate(whole)
		(Subtract, Ok(whole)) => TakenImmediate(whole)
		(Add, _) => Added(right)
		(Subtract, _) => Taken(right)
		_ => Multiplied(right)
	}
}

## The statements of an `Integer`'s second operand on `rax`.
integer_operation_items : OperatorLowering.IntegerOperation -> List(Assembly.Statement)
integer_operation_items = |operation|
	match operation {
		AddedImmediate(whole) => [Emit.plus_imm(Rax, whole)]
		TakenImmediate(whole) => [Emit.minus_imm(Rax, whole)]
		Added(right) => [Emit.load(Rcx, right), Emit.plus(Rax, Rcx)]
		Taken(right) => [Emit.load(Rcx, right), Emit.minus(Rax, Rcx)]
		Multiplied(right) => [Emit.load(Rcx, right), Instruction(Imul({ to: Rax, from: Rcx }))]
	}

## A bitwise operator's symbol, for its refusal.
bitwise_symbol : Ast.BinaryOperator -> Str
bitwise_symbol = |operator|
	match operator {
		BitAnd => "&"
		BitOr => "|"
		BitExclusiveOr => "^"
		ShiftLeft => "<<"
		ShiftRight => ">>"
		_ => ">>>"
	}

## A bitwise operand's 32-bit integer, sign-extended, when it is known
## before the program runs: an `Integer` of one value, or a number literal
## (`origin`, IndexLowering's), made so by the interpreter's own rule
## (`ValueRules.word_of`, ECMAScript's ToInt32).
word_constant : LoweringBasics.Kind, IndexLowering.Origin -> Try(I64, [Unknown])
word_constant = |kind, origin|
	match (kind, origin) {
		(Integer({ low, high }), _) if low == high => Ok(low.to_i32_wrap().to_i64())
		(Number, Literal(number)) => Ok(ValueRules.word_of(number).to_i32_wrap().to_i64())
		_ => Err(Unknown)
	}

## `word_made_items` sends a value that isn't a number to `runtime_word_of` by
## `cvttsd2si`'s -2^63 alone, which holds while every tag, shifted into a
## value's top 16 bits, sets every bit of a double's exponent (0x7FF0 and
## up): such bits are an infinity's or a NaN's, never a double below 2^63
## in size.
expect Boxing.first_tag.bitwise_and(0x7FF0) == 0x7FF0 and Boxing.collection_tag <= 0xFFFF

## Whether a bitwise operand's 64 bits, as `rax` or `rcx` holds them, are
## an integer of 0 to 2^31 - 1: a constant so, or an `Integer` whose range
## lies there. (A number made its 32-bit integer in line may hold any 64.)
is_low_word : LoweringBasics.Kind, Try(I64, [Unknown]) -> Bool
is_low_word = |kind, constant|
	match (kind, constant) {
		(_, Ok(word)) => word >= 0
		(Integer({ low, high }), _) => low >= 0 and high <= 2147483647
		_ => False
	}

## A bitwise operator's answer's kind: its `Integer`, or a number in a
## program with a `try`, where a throw lands with every value a value.
word_kind : LoweringBasics.Site, LoweringBasics.Kind -> LoweringBasics.Kind
word_kind = |site, kind|
	if site.context.trying {
		Number
	} else {
		kind
	}

## One side of an ordering of two `Integer`s: its kind, and where its stack
## place came from.
OrderedSide : { kind : LoweringBasics.Kind, origin : IndexLowering.Origin }

## `state` with what `lower <= upper - gap` says, on the way an ordering of
## two `Integer`s holds: the slot `lower` was loaded from holds at most
## `upper`'s most less the gap, and the slot `upper` was loaded from at
## least `lower`'s least and the gap. A range that would be empty is left as
## it was, since that way is never taken.
narrowed_below : LoweringBasics.State,
{
	lower : OrderedSide,
	upper : OrderedSide,
	gap : I64,
} -> LoweringBasics.State
narrowed_below = |state, { lower, upper, gap }| {
	narrowed = |slots, origin, bound|
		match origin {
			Local(slot) =>
				match slots.get(slot) {
					Ok(Ready(Integer(range))) => {
						kept = bound(range)
						if kept.low > kept.high {
							slots
						} else {
							slots.set(
								slot,
								Ready(Integer(kept)),
							) ?? crash "OperatorLowering.narrowed_below: a slot"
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

## `state` with what `one !== other` says, on the way it holds: when one
## side is an `Integer` of a single value `k`, the slot the other side was
## loaded from, an `Integer` whose range ends at `k`, holds a range with
## that end taken off (`[k, hi]` becomes `[k + 1, hi]`, `[lo, k]` becomes
## `[lo, k - 1]`). A value inside a range says nothing a range can hold, so
## that one is left as it was, and so is a range that would be empty, since
## that way is never taken.
narrowed_apart : LoweringBasics.State,
{
	one : OrderedSide,
	other : OrderedSide,
} -> LoweringBasics.State
narrowed_apart = |state, { one, other }| {
	trimmed = |slots, origin, single|
		match (origin, single) {
			(Local(slot), Integer({ low: value, high })) if value == high =>
				match slots.get(slot) {
					Ok(Ready(Integer(range))) => {
						kept =
							if range.low == value {
								{ ..range, low: value + 1 }
							} else if range.high == value {
								{ ..range, high: value - 1 }
							} else {
								range
							}
						if kept.low > kept.high {
							slots
						} else {
							slots.set(
								slot,
								Ready(Integer(kept)),
							) ?? crash "OperatorLowering.narrowed_apart: a slot"
						}
					}
					_ => slots
				}
			_ => slots
		}
	once = trimmed(state.slots, one.origin, other.kind)
	{ ..state, slots: trimmed(once, other.origin, one.kind) }
}

## The signed conditions of an ordering, `===` or `!==` of two `Integer`s:
## where its answer is true, and where it is false.
integer_conditions : Ast.BinaryOperator -> { holds : X86.Condition, fails : X86.Condition }
integer_conditions = |operator|
	match operator {
		Less => { holds: L, fails: Ge }
		LessOrEqual => { holds: Le, fails: G }
		Greater => { holds: G, fails: Le }
		GreaterOrEqual => { holds: Ge, fails: L }
		StrictEqual => { holds: E, fails: Ne }
		_ => { holds: Ne, fails: E }
	}

## The load of an arm's bits into `to`.
arm_load : OperatorLowering.Arm, X86.Register -> X86.Instruction
arm_load = |arm, to|
	match arm {
		Bits(value) => MovRegImm({ to, value })
		Place(from) => MovRegMem({ to, from })
	}

## The size of the divisor on top of the stack, when the straight run says
## it is a number known before the program runs (a literal, or a boxed
## variable `KnownFunctions.held_numbers` holds), and that number is a
## whole one, not 0, of at most 2^53 in size (the header's rule).
known_divisor : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	checked : IndexLowering.Checked,
} -> Try(U64, [Unknown])
known_divisor = |site, { state, checked }| {
	depth = state.stack_kinds.len()
	known =
		if checked.origins.len() != depth {
			Err(Unknown)
		} else {
			match checked.origins.last() {
				Ok(Literal(number)) => Ok(number)
				Ok(Boxed(slot)) =>
					match site.context.numbers.get(slot) {
						Ok(number) => Ok(number)
						Err(_) => Err(Unknown)
					}
				_ => Err(Unknown)
			}
		}
	number = known?
	size = if number < 0.0 {
		-number
	} else {
		number
	}
	if size >= 1.0 and size <= 9007199254740992.0 and size.div_trunc_by(1.0) == size {
		match size.to_u64_try() {
			Ok(whole) => Ok(whole)
			Err(_) => Err(Unknown)
		}
	} else {
		Err(Unknown)
	}
}

## How `%` of an `Integer`, at least 0, by one whose range holds no 0
## (`LoweringBasics.integer_arithmetic` says so) finds its remainder. A
## divisor whose range is one value is a constant of that size (`n % -d` is
## `n % d`): 1 gives 0, a power of two up to 2^31 an `and`, any other the
## magic multiply. Any other divisor takes a 32-bit `div` when both ranges
## fit one (TypedLowering's `fits_div32`), else an `idiv`, whose remainder
## has the dividend's sign, as `%`'s has.
integer_remainder_way : {
	dividend : LoweringBasics.Kind,
	divisor : LoweringBasics.Kind,
} -> OperatorLowering.IntegerRemainder
integer_remainder_way = |{ dividend, divisor }|
	match MagicDivision.constant_size(divisor).map_ok(|size| (size, ConstantDivisor.way_of(size))) {
		Ok((_, One)) => ByOne
		Ok((size, Power(_))) if size <= 2147483648 => Masked((size - 1).to_i64_wrap())
		Ok((size, _)) => Magic(size)
		Err(Unknown) if TypedLowering.fits_div32({ dividend, divisor }) => Divided32
		Err(Unknown) => Divided64
	}

## The statements of `%` of the `Integer` at `left` by the one at `right`,
## the way `integer_remainder_way` chose, the remainder at `left`.
integer_remainder_items : {
	left : X86.Mem,
	right : X86.Mem,
	way : OperatorLowering.IntegerRemainder,
} -> List(Assembly.Statement)
integer_remainder_items = |{ left, right, way }|
	match way {
		ByOne => [Emit.zero(Rax), Emit.store(left, Rax)]
		Masked(mask) => [
			Emit.load(Rax, left),
			Emit.bit_and_imm(Rax, mask),
			Emit.store(left, Rax),
		]
		Magic(size) =>
			[Emit.load(Rcx, left)]
				.concat(MagicDivision.magic_remainder_items({ divisor: size, signed: False }))
				.append(Emit.store(left, Rcx))
		Divided32 => TypedLowering.div32_items({ left, right }).append(Emit.store(left, Rdx))
		Divided64 => [
			Emit.load(Rax, left),
			Instruction(Cqo),
			Emit.load(Rcx, right),
			Instruction(Idiv(Rcx)),
			Emit.store(left, Rdx),
		]
	}

## Whether `fits_div32` takes a dividend from `low` to `high` and a divisor
## from `least` to `most`, for the expects.
fits_ranges : {
	low : I64,
	high : I64,
	least : I64,
	most : I64,
} -> Bool
fits_ranges = |{ low, high, least, most }|
	TypedLowering.fits_div32({
		dividend: Integer({ low, high }),
		divisor: Integer({ low: least, high: most }),
	})

## A dividend and a divisor both at their tops, 2^32 - 1, fit the 32-bit
## divide.
expect fits_ranges({
	low: 0,
	high: 4294967295,
	least: 1,
	most: 4294967295,
})

## A dividend that may be 2^32 doesn't fit.
expect !fits_ranges({
	low: 0,
	high: 4294967296,
	least: 1,
	most: 6,
})

## A dividend that may be -1 doesn't fit.
expect !fits_ranges({
	low: -1,
	high: 100,
	least: 1,
	most: 6,
})

## A divisor that may be 0 doesn't fit.
expect !fits_ranges({
	low: 0,
	high: 100,
	least: 0,
	most: 6,
})

## A negative divisor doesn't fit.
expect !fits_ranges({
	low: 0,
	high: 100,
	least: -6,
	most: -1,
})

## A divisor that may be 2^32 doesn't fit.
expect !fits_ranges({
	low: 0,
	high: 100,
	least: 1,
	most: 4294967296,
})

## `i < n` with `i` any `Integer` and `n` a length: where it holds, `i` is
## at most the length's most less 1, and `n` at least 1 more than `i`'s
## least (floored by `n`'s own 0); `<=` keeps the most; a side not loaded
## from a slot narrows nothing.
expect {
	length = Integer({ low: 0, high: 4294967296 })
	state = { slots: [Ready(LoweringBasics.any_integer), Ready(length)], stack_kinds: [] }
	below = |gap, origin| narrowed_below(
		state,
		{
			lower: { kind: LoweringBasics.any_integer, origin: Local(0) },
			upper: { kind: length, origin },
			gap,
		},
	)
	counter = Ready(Integer({ low: 0 - LoweringBasics.integer_limit, high: 4294967295 }))
	below(1, Local(1)).slots == [counter, Ready(length)]
		and below(0, Other).slots == [
			Ready(Integer({ low: 0 - LoweringBasics.integer_limit, high: 4294967296 })),
			Ready(length),
		]
}

## `i >= 0`, as `0 <= i`: `i` is at least 0 where it holds, its most kept.
expect {
	state = { slots: [Ready(Integer({ low: -2, high: 99 }))], stack_kinds: [] }
	narrowed = narrowed_below(
		state,
		{
			lower: { kind: Integer({ low: 0, high: 0 }), origin: Literal(0.0) },
			upper: { kind: Integer({ low: -2, high: 99 }), origin: Local(0) },
			gap: 0,
		},
	)
	narrowed.slots == [Ready(Integer({ low: 0, high: 99 }))]
}
