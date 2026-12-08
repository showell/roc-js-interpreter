## This module is the one home of whether an integer quotient's range is
## tested, for js-x86 and js-to-wasm alike: `divTrunc(a, b)` and
## `divFloor(a, b)` of two integers (x86/INTEGERS.md, §3). A quotient's size
## is at most its dividend's, the floor's too, since the divisor's size is at
## least 1 past the zero test. So the quotient leaves the trap's range only
## where the dividend's sizes reach past it: an i32's -2^31 by -1. js-x86
## gives the dividend's range from its state (TypedLowering's
## `integer_quotient_items`); js-to-wasm, which reads no range, gives
## `any_integer`, every `Integer`'s, so an i64's quotient is never tested
## there and an i32's always is. It is pure, and imports no backend's
## module, so each reads one copy.
import IntegerSlots

QuotientRange :: [].{

	## Every `Integer`'s range, both backends': a typed integer's value lies
	## within ±(2^53 - 1), each write past it trapped.
	any_integer : IntegerSlots.TypeRange
	any_integer = { low: -9007199254740991, high: 9007199254740991 }

	## The largest size, distance from 0, of any whole number of `range`, held
	## to the signed 64-bit range (2^63 - 1 for -2^63): the bound on its
	## quotient's size.
	size_bound : IntegerSlots.TypeRange -> I64
	size_bound = |{ low, high }| {
		most = 9223372036854775807
		largest = I128.max(0 - low.to_i128(), high.to_i128())
		I128.min(largest, most).to_i64_wrap()
	}

	## Whether a quotient of a dividend of `dividend` is tested against the
	## trap's range `trap`: where a size the dividend may have lies outside it.
	is_tested :
		{ dividend : IntegerSlots.TypeRange, trap : IntegerSlots.TypeRange } -> Bool
	is_tested = |{ dividend, trap }| {
		bound = QuotientRange.size_bound(dividend)
		0 - bound < trap.low or bound > trap.high
	}
}

## An i64's quotient of any integer is never tested: its size is at most
## 2^53 - 1, the trap's edge.
expect {
	every = QuotientRange.any_integer
	!QuotientRange.is_tested({ dividend: every, trap: every })
}

## An i32's quotient of any integer is tested (the near miss): -2^31 by -1
## is 2^31, past i32's 2^31 - 1, and an i32's dividend is no smaller here.
expect {
	i32 = { low: -2147483648, high: 2147483647 }
	QuotientRange.is_tested({ dividend: QuotientRange.any_integer, trap: i32 })
}

## An i32's quotient of an i32 is tested: -2^31's size passes the high edge.
expect {
	i32 = { low: -2147483648, high: 2147483647 }
	QuotientRange.is_tested({ dividend: i32, trap: i32 })
}

## An i32's quotient of a dividend above -2^31 is not: its sizes all fit.
expect {
	i32 = { low: -2147483648, high: 2147483647 }
	!QuotientRange.is_tested({ dividend: { low: -2147483647, high: 2147483647 }, trap: i32 })
}

## A size past 2^63 - 1 (-2^63's) is held to it.
expect QuotientRange.size_bound({ low: -9223372036854775808, high: 0 }) == 9223372036854775807
