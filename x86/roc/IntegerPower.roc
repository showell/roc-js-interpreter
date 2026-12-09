## This module is the one home of how KavaScript's integer `**` is computed,
## for js-x86 and js-to-wasm alike (kava/LANGUAGE.md, 2.2): Roc's
## `signed_pow_try` (Roc's Builtin.roc), by squaring and multiplying. It
## holds the algorithm's decisions as data each backend emits its own code
## for: a negative exponent's answer by its base (`negative_bases`), and the
## loop's steps in their order (`loop_steps`). `power` runs those same steps
## on Roc's integers, so the expects below hold the shape the backends read
## to Roc's answers, and kava's checked mode (`$kava_pow` in
## KavaTypingEdits.helpers) is its JavaScript twin. It is pure, and imports
## no backend's module, so each reads one copy.

IntegerPower :: [].{

	## A negative exponent's answer by the base: 1 for a base of 1, 1 or -1
	## by the exponent's parity for a base of -1, and a trap for any other,
	## where Roc's `pow` crashes.
	NegativeWay : [One, ByParity, Traps]

	## The bases a negative exponent doesn't trap for, each with its way, in
	## the order a backend tests them; every other base `Traps`.
	negative_bases : List({ base : I64, way : IntegerPower.NegativeWay })
	negative_bases = [{ base: 1, way: One }, { base: -1, way: ByParity }]

	## One step of the loop, which starts with the result 1 and an exponent
	## of at least 0: `Done` ends it when the exponent is 0; `MultiplyIfOdd`
	## multiplies the result by the base when the exponent is odd, the
	## product's range tested; `Halve` halves the exponent; `Square` squares
	## the base, its range tested; `Again` goes back to the first step. The
	## base is squared only while bits of the exponent remain (the second
	## `Done`), so a power that fits never traps on a square it didn't need.
	LoopStep : [Done, MultiplyIfOdd, Halve, Square, Again]

	## The loop's steps, in the order each backend emits them.
	loop_steps : List(IntegerPower.LoopStep)
	loop_steps = [Done, MultiplyIfOdd, Halve, Done, Square, Again]

	## `base ** exponent` within `range` by `negative_bases` and `loop_steps`:
	## `Err(Overflow)` where a product leaves the range, `Err(Negative)`
	## where a negative exponent traps.
	power : {
		base : I64,
		exponent : I64,
		range : { low : I64, high : I64 },
	} -> Try(I64, [Overflow, Negative])
	power = |{ base, exponent, range }| {
		if exponent < 0 {
			listed = IntegerPower.negative_bases.find_first(|case| case.base == base)
			return match listed.map_ok(|case| case.way) ?? Traps {
				One => Ok(1)
				ByParity => if exponent % 2 == 0 {
					Ok(1)
				} else {
					Ok(-1)
				}
				Traps => Err(Negative)
			}
		}
		fits = |value| value >= range.low.to_i128() and value <= range.high.to_i128()
		var $result = 1
		var $base = base.to_i128()
		var $exponent = exponent
		var $at = 0
		var $done = False
		while !$done {
			step = IntegerPower.loop_steps.get($at) ?? Again
			$at = $at + 1
			match step {
				Done => if $exponent == 0 {
					$done = True
				}
				MultiplyIfOdd => if $exponent % 2 != 0 {
					$result = $result * $base
					if !fits($result) {
						return Err(Overflow)
					}
				}
				Halve => {
					$exponent = $exponent // 2
				}
				Square => {
					$base = $base * $base
					if !fits($base) {
						return Err(Overflow)
					}
				}
				Again => {
					$at = 0
				}
			}
		}
		Ok($result.to_i64_wrap())
	}
}

## i32's boundaries from both sides: 2^30 fits and 2^31 traps; -2^31 fits
## and -2^33 traps; 46340^2 fits; exponents 0 and 1; and a power that fits
## past a square it never makes (2^31 - 1 isn't a power, so (-2)^31, whose
## last square would be 2^32).
expect {
	i32 = { low: -2147483648, high: 2147483647 }
	powers = [
		IntegerPower.power({
			base: 2,
			exponent: 30,
			range: i32,
		}),
		IntegerPower.power({
			base: 2,
			exponent: 31,
			range: i32,
		}),
		IntegerPower.power({
			base: -2,
			exponent: 31,
			range: i32,
		}),
		IntegerPower.power({
			base: -2,
			exponent: 33,
			range: i32,
		}),
		IntegerPower.power({
			base: 46340,
			exponent: 2,
			range: i32,
		}),
		IntegerPower.power({
			base: 5,
			exponent: 0,
			range: i32,
		}),
		IntegerPower.power({
			base: 0,
			exponent: 0,
			range: i32,
		}),
		IntegerPower.power({
			base: 7,
			exponent: 1,
			range: i32,
		}),
	]
	powers == [
		Ok(1073741824),
		Err(Overflow),
		Ok(-2147483648),
		Err(Overflow),
		Ok(2147395600),
		Ok(1),
		Ok(1),
		Ok(7),
	]
}

## i64's checked range, 2^53 - 1 each side: 2^52 fits and 2^53 traps; and
## the negative exponents by base.
expect {
	i64 = { low: -9007199254740991, high: 9007199254740991 }
	powers = [
		IntegerPower.power({
			base: 2,
			exponent: 52,
			range: i64,
		}),
		IntegerPower.power({
			base: 2,
			exponent: 53,
			range: i64,
		}),
		IntegerPower.power({
			base: -3,
			exponent: 33,
			range: i64,
		}),
		IntegerPower.power({
			base: 1,
			exponent: -7,
			range: i64,
		}),
		IntegerPower.power({
			base: -1,
			exponent: -3,
			range: i64,
		}),
		IntegerPower.power({
			base: -1,
			exponent: -4,
			range: i64,
		}),
		IntegerPower.power({
			base: 2,
			exponent: -1,
			range: i64,
		}),
		IntegerPower.power({
			base: 0,
			exponent: -1,
			range: i64,
		}),
	]
	powers == [
		Ok(4503599627370496),
		Err(Overflow),
		Ok(-5559060566555523),
		Ok(1),
		Ok(-1),
		Ok(1),
		Err(Negative),
		Err(Negative),
	]
}
