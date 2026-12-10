## This module is the one home of what a division or a remainder by a
## constant divisor becomes, for js-x86 and js-to-wasm alike: the divisor's
## size (its distance from 0, `size_of`) and its way (`way_of`): 1, a power
## of two, or any other size. Each backend emits its own code for each way:
## js-x86 a `sar`, an `and` or the magic multiply (MagicDivision.roc),
## js-to-wasm shifts, an `and`, or a division by an `i64.const`
## (wasm/roc/LowerOperators.roc). It is pure, and imports no backend's
## module, so each reads one copy.
import kava.KavaTypes

ConstantDivisor :: [].{

	## A constant divisor's way, by its size: 1, whose quotient is the dividend
	## and whose remainder is 0; a power of two, 2^power, whose quotient is a
	## shift and whose remainder keeps the low bits; or any other size.
	DivisorWay : [One, Power(U8), Other(U64)]

	## The size of a divisor whose range is one value, not 0.
	size_of : { low : I64, high : I64 } -> Try(U64, [Unknown])
	size_of = |{ low, high }|
		if low == high and low > 0 {
			Ok(low.to_u64_wrap())
		} else if low == high and low < 0 {
			Ok((0 - low).to_u64_wrap())
		} else {
			Err(Unknown)
		}

	## The way of a divisor of `size`, at least 1: a power of two's is the
	## count of halvings that bring it to 1.
	way_of : U64 -> ConstantDivisor.DivisorWay
	way_of = |size|
		if size == 1 {
			One
		} else if size.bitwise_and(size - 1) == 0 {
			var $power = 0
			var $left = size
			while $left > 1 {
				$left = $left.shr_wrap(1)
				$power = $power + 1
			}
			Power($power)
		} else {
			Other(size)
		}
}

## A divisor's size is its distance from 0 when its range is one value, and
## there is none for 0 or a range of several values.
expect {
	sizes = [
		ConstantDivisor.size_of({ low: -8, high: -8 }),
		ConstantDivisor.size_of({ low: 7, high: 7 }),
		ConstantDivisor.size_of({ low: 0, high: 0 }),
		ConstantDivisor.size_of({ low: 1, high: 4 }),
	]
	sizes == [
		Ok(8),
		Ok(7),
		Err(Unknown),
		Err(Unknown),
	]
}

## Each size's way: 1, powers of two up to 2^53 with their powers, and
## sizes that are neither.
expect {
	ways = [
		1,
		2,
		4096,
		KavaTypes.exact_double_limit.to_u64_wrap(),
		10,
		3,
	].map(ConstantDivisor.way_of)
	ways == [
		One,
		Power(1),
		Power(12),
		Power(53),
		Other(10),
		Other(3),
	]
}
