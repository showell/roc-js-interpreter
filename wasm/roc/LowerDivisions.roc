## This module is the wasm lowering's pairing of divisions (wasm/roc/Lower.roc):
## a `divTrunc(a, b)` or `divFloor(a, b)` and an `a % b` of the same two
## `Integer` locals, one after the other on every path, found in a code's
## bytecode before it is lowered (`paired_divisions`). The lowering makes the
## first one's truncated quotient into a local of the pair's, and the second
## reads it, so the two take one `i64.div_s` between them
## (LowerOperators.roc's `integer_division_instructions` and
## `integer_remainder_instructions`): the remainder is `a - q * b`, which
## takes the dividend's sign as `rem_s` does, and exact, since |q * b| is at
## most |a|.
##
## **The pair holds the same two values at both ends.** Each end's operands
## are two `LoadLocal`s of `Integer` slots straight before it, the same two
## slots in the same order; no jump lands anywhere from the first end's
## operands to the second end (so every path to the second runs the first),
## and nothing between them writes either slot (SlotEffects.roc's
## allow-list; an instruction it doesn't name pairs nothing in the code).
##
## **The traps stay where they were.** A division tests its divisor for 0
## before it divides, whichever end it is. When the division comes first,
## the remainder's own zero trap can't fire (the division's fired on that
## divisor), and the remainder needs no zero test. When the remainder comes
## first, it makes the quotient only where its divisor isn't 0, and the
## division keeps its test, so a 0 traps at the division as it did.
## `i64.div_s` traps on -2^63 / -1, where `rem_s` gives 0; an `Integer` is
## within ±(2^53 - 1), so no pair meets it.

import js.Bytecode
import js.Compile
import js.Parser
import SlotEffects
import LowerLoops
import LowerTypes

LowerDivisions :: [].{

	## The pairs of a code's bytecode, each the place of its first end and of
	## its second (the `Call` of `divTrunc` or `divFloor`, or the `%`'s
	## `Binary`). One walk over the places, holding the last end met as the
	## one a later end may pair with; a landing, a write of either slot, or a
	## pair made lets it go.
	paired_divisions : List(Bytecode.Op), Set(U64) -> List({ first : U64, second : U64 })
	paired_divisions = |ops, integer_slots| {
		landings = Set.from_list(LowerLoops.jump_targets(ops))
		var $open = Err(NoEnd)
		var $found = []
		var $at = 0
		count = ops.len()
		while $at < count {
			effect = match SlotEffects.of(LowerTypes.item_at(ops, $at)) {
				Ok(found) => found
				# An instruction SlotEffects.roc doesn't name: nothing is paired.
				Err(Unnamed) => return []
			}
			written = match $open {
				Ok(open) => [open.dividend, open.divisor].any(|slot| effect.writes.contains(slot))
				Err(NoEnd) => False
			}
			if landings.contains($at) or written {
				$open = Err(NoEnd)
			}
			match end_at(ops, { at: $at, integer_slots, landings }) {
				Ok(end) =>
					match $open {
						Ok(open) if open.dividend == end.dividend
							and open.divisor == end.divisor
							and open.divides != end.divides => {
							$found = $found.append({ first: open.at, second: $at })
							$open = Err(NoEnd)
						}
						_ => {
							$open = Ok(end)
						}
					}
				Err(NoEnd) => {}
			}
			$at = $at + 1
		}
		$found
	}
}

## An end of a pair at `at`: a division (`divTrunc` or `divFloor` of two) or
## a `%`, its two operands `LoadLocal`s of `Integer` slots straight before
## it, with no jump landing on the second operand or on the end.
end_at :
	List(Bytecode.Op),
	{
		at : U64,
		integer_slots : Set(U64),
		landings : Set(U64),
	} -> Try(
		{
			at : U64,
			dividend : U64,
			divisor : U64,
			divides : Bool,
		},
		[NoEnd],
	)
end_at = |ops, { at, integer_slots, landings }| {
	divides = match ops.get(at) {
		Ok(Binary(Remainder, _)) => False
		Ok(Call({ count: 2, .. })) if at >= 3 =>
			match ops.get(at - 3) {
				Ok(MissingName({ name, .. })) if name == "divTrunc" or name == "divFloor" => True
				_ => return Err(NoEnd)
			}
		_ => return Err(NoEnd)
	}
	if at < 2 or landings.contains(at) or landings.contains(at - 1) {
		return Err(NoEnd)
	}
	match (ops.get(at - 2), ops.get(at - 1)) {
		(Ok(LoadLocal(dividend)), Ok(LoadLocal(divisor)))
		if integer_slots.contains(dividend) and integer_slots.contains(divisor) =>
			Ok({ at, dividend, divisor, divides })
		_ => Err(NoEnd)
	}
}

## A division and a `%` of the same two locals pair in either order, and so
## does `divFloor`; a write of an operand between, the operands crossed, two
## divisions, and an `if` whose arm holds the division pair nothing.
expect {
	pairs = |text| {
		tree = Parser.program_of(text, Core) ?? crash "LowerDivisions: a program that parses"
		program = Compile.program(tree) ?? crash "LowerDivisions: a program that compiles"
		all = Set.from_list([0, 1, 2, 3, 4, 5, 6, 7])
		program.codes.join_map(|code| LowerDivisions.paired_divisions(code.ops, all)).len()
	}
	forward = pairs("function f(a,b){const q=divTrunc(a,b);const r=a%b;return q+r}")
	reverse = pairs("function f(a,b){const r=a%b;const q=divTrunc(a,b);return q+r}")
	floored = pairs("function f(a,b){const q=divFloor(a,b);const r=a%b;return q+r}")
	written = pairs("function f(a,b){const q=divTrunc(a,b);a=a+1;const r=a%b;return q+r}")
	crossed = pairs("function f(a,b){const q=divTrunc(a,b);const r=b%a;return q+r}")
	divisions = pairs("function f(a,b){const q=divTrunc(a,b);const r=divFloor(a,b);return q+r}")
	branched = pairs("function f(a,b,c){let q=0;if(c)q=divTrunc(a,b);const r=a%b;return q+r}")
	paired = forward == 1 and reverse == 1 and floored == 1
	paired and written == 0 and crossed == 0 and divisions == 0 and branched == 0
}
