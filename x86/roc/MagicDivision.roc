## This module is the one home of division by a constant with a multiply
## (Hacker's Delight, chapter 10): the quotient of a signed 64-bit integer
## by a whole number of at least 2 is the high half of its product with a
## magic multiplier, shifted, plus 1 for a negative dividend
## (`remainder_magic`), and the remainder is the dividend less the quotient
## times the divisor. OperatorLowering takes it for `%` of a number and an
## `Integer` and for `Math.floor(a / b)`; TypedLowering for `%` and
## `divTrunc` of a typed integer by a constant. An `idiv` takes 40 to 90
## cycles on the box's processors, and a multiply 3.
##
## The expects hold each sequence to Roc's own truncating division, over
## divisors of both signs (1, 2, 3, 7, 10, 100, powers of two, and large
## ones) and dividends at 0, ±1, ±(2^53 - 1) and either side of each
## divisor's multiples.
import Assembly
import Emit
import LoweringBasics

MagicDivision :: [].{

	## The size of an `Integer` divisor whose range is one value, not 0.
	constant_size : LoweringBasics.Kind -> Try(U64, [Unknown])
	constant_size = |kind|
		match kind {
			Integer({ low, high }) if low == high and low > 0 => Ok(low.to_u64_wrap())
			Integer({ low, high }) if low == high and low < 0 => Ok((0 - low).to_u64_wrap())
			_ => Err(Unknown)
		}

	## Whether a size is a power of two.
	is_power_of_two : U64 -> Bool
	is_power_of_two = |size| size > 0 and size.bitwise_and(size - 1) == 0

	## The power of two a size that is one is: 16 is 2^4.
	power_of : U64 -> U8
	power_of = |size| {
		var $power = 0
		var $left = size
		while $left > 1 {
			$left = $left.shr_wrap(1)
			$power = $power + 1
		}
		$power
	}

	## The quotient of the integer in `rcx` by `divisor`, at least 2, rounded
	## toward 0, in `rdx`, by the magic multiply (`remainder_magic`; `rax`
	## taken). A dividend known to be at least 0 (`signed` false) leaves out
	## the 1 a negative one adds.
	magic_quotient_items : { divisor : U64, signed : Bool } -> List(Assembly.Statement)
	magic_quotient_items = |{ divisor, signed }| {
		{ multiplier, shift } = remainder_magic(divisor)
		added =
			if multiplier < 0 {
				[Emit.plus(Rdx, Rcx)]
			} else {
				[]
			}
		shifted =
			if shift > 0 {
				[
					Instruction(
						Shift({
							operation: Sar,
							reg: Rdx,
							count: shift,
						}),
					),
				]
			} else {
				[]
			}
		rounded =
			if signed {
				[
					Emit.mov(Rax, Rcx),
					Emit.shr(Rax, 63),
					Emit.plus(Rdx, Rax),
				]
			} else {
				[]
			}
		[Emit.imm(Rax, multiplier), Instruction(ImulWide(Rcx))]
			.concat(added)
			.concat(shifted)
			.concat(rounded)
	}

	## The remainder of the integer in `rcx` by `divisor`, at least 2, in
	## `rcx`: the dividend less its quotient (`magic_quotient_items`) times the
	## divisor, so it has the dividend's sign (`rax` and `rdx` taken).
	magic_remainder_items : { divisor : U64, signed : Bool } -> List(Assembly.Statement)
	magic_remainder_items = |{ divisor, signed }|
		magic_quotient_items({ divisor, signed }).concat([
			Emit.imm(Rax, divisor.to_i64_wrap()),
			Instruction(Imul({ to: Rdx, from: Rax })),
			Emit.minus(Rcx, Rdx),
		])

	## The quotient of `dividend` by the constant `divisor`, not 0, rounded
	## toward 0, as the typed lowering makes it: the dividend itself for a
	## divisor of size 1, else `magic_quotient_items`' (a dividend that may be
	## negative, `signed`), negated for a negative divisor; for the expects.
	typed_quotient : I64, I64 -> I64
	typed_quotient = |dividend, divisor| {
		size = if divisor < 0 {
			(0 - divisor).to_u64_wrap()
		} else {
			divisor.to_u64_wrap()
		}
		quotient =
			if size == 1 {
				dividend
			} else {
				magic_quotient(dividend, size)
			}
		if divisor < 0 {
			0 - quotient
		} else {
			quotient
		}
	}

	## The remainder of `dividend` by the constant `divisor`, not 0, as the
	## typed lowering makes it: 0 for a divisor of size 1, else
	## `magic_remainder_items`' (signed); for the expects.
	typed_remainder : I64, I64 -> I64
	typed_remainder = |dividend, divisor| {
		size = if divisor < 0 {
			(0 - divisor).to_u64_wrap()
		} else {
			divisor.to_u64_wrap()
		}
		if size == 1 {
			0
		} else {
			dividend - magic_quotient(dividend, size) * size.to_i64_wrap()
		}
	}
}

## The multiplier and shift that divide a signed 64-bit integer by
## `divisor`, at least 2, with a multiply (Hacker's Delight, figure 10-1,
## for a positive divisor): the quotient of a dividend is the high half of
## the dividend times `multiplier`, plus the dividend when `multiplier` is
## negative, shifted right by `shift`, plus 1 when the dividend is
## negative.
RemainderMagic : { multiplier : I64, shift : U8 }

## The search of figure 10-1, its names made words: `limit` is the largest
## dividend below 2^63 whose remainder is `divisor - 1` (the book's `anc`),
## and the power of two grows from 2^63 until 2^power over `divisor`,
## rounded up, is close enough to the exact reciprocal for every dividend
## up to `limit`. Each quotient and its rest is kept as the power grows (the
## book's `q1`, `r1` of `limit`, `q2`, `r2` of `divisor`), and the
## multiplier is the divisor's quotient plus 1.
remainder_magic : U64 -> RemainderMagic
remainder_magic = |divisor| {
	two_to_63 : U64
	two_to_63 = 9223372036854775808
	limit = two_to_63 - 1 - two_to_63 % divisor
	var $power = 63
	var $limit_quotient = two_to_63 // limit
	var $limit_rest = two_to_63 - $limit_quotient * limit
	var $divisor_quotient = two_to_63 // divisor
	var $divisor_rest = two_to_63 - $divisor_quotient * divisor
	var $going = True
	while $going {
		$power = $power + 1
		$limit_quotient = $limit_quotient.shl_wrap(1)
		$limit_rest = $limit_rest.shl_wrap(1)
		if $limit_rest >= limit {
			$limit_quotient = $limit_quotient.plus_wrap(1)
			$limit_rest = $limit_rest - limit
		}
		$divisor_quotient = $divisor_quotient.shl_wrap(1)
		$divisor_rest = $divisor_rest.shl_wrap(1)
		if $divisor_rest >= divisor {
			$divisor_quotient = $divisor_quotient.plus_wrap(1)
			$divisor_rest = $divisor_rest - divisor
		}
		gap = divisor - $divisor_rest
		$going = $limit_quotient < gap or ($limit_quotient == gap and $limit_rest == 0)
	}
	multiplier = $divisor_quotient.plus_wrap(1).to_i64_wrap()
	shift = ($power - 64).to_u8_wrap()
	{ multiplier, shift }
}

## `dividend` over `divisor`, rounded down, as an arithmetic shift rounds.
floor_quotient : I128, I128 -> I128
floor_quotient = |dividend, divisor| {
	rest = ((dividend % divisor) + divisor) % divisor
	(dividend - rest) // divisor
}

## `dividend` over `divisor`, at least 2, rounded toward 0, as
## `magic_quotient_items`' instructions work it out (signed), for the
## expects.
magic_quotient : I64, U64 -> I64
magic_quotient = |dividend, divisor| {
	{ multiplier, shift } = remainder_magic(divisor)
	two_to_64 : I128
	two_to_64 = 18446744073709551616
	wide = dividend.to_i128()
	high = floor_quotient(wide * multiplier.to_i128(), two_to_64)
	added = if multiplier < 0 {
		high + wide
	} else {
		high
	}
	shifted = floor_quotient(added, ((1).to_i128()).shl_wrap(shift))
	quotient = if dividend < 0 {
		shifted + 1
	} else {
		shifted
	}
	quotient.to_i64_wrap()
}

## The magic remainder is the truncating one for every divisor the tests
## use, the race's among them, over dividends of both signs up to 2^63 in
## size.
expect {
	divisors = [
		2,
		3,
		7,
		10,
		500,
		10000,
		50000,
		2147483647,
		1000000007,
		1099511627776,
		9007199254740991,
		9007199254740992,
	]
	dividends = [
		0,
		1,
		-1,
		2,
		-2,
		6,
		-6,
		7,
		-7,
		13,
		-13,
		2147483646,
		2147483647,
		-2147483648,
		4294967296,
		103723447396417,
		9007199254740991,
		9007199254740992,
		-9007199254740992,
		9007199254740993,
		4611686018427387904,
		9223372036854775807,
		-9223372036854775807,
	]
	is_truncating = |divisor, dividend| {
		truncated = dividend % divisor.to_i64_wrap()
		quotient = magic_quotient(dividend, divisor).to_i128()
		made = (dividend.to_i128() - quotient * divisor.to_i128()).to_i64_wrap()
		made == truncated
	}
	divisors.all(|divisor| dividends.all(|dividend| is_truncating(divisor, dividend)))
}

## The typed lowering's quotient and remainder by a constant are Roc's
## truncating `//` and `%`, an `idiv`'s, for divisors of both signs (1, 2,
## 3, 7, 10, 100, powers of two up to 2^52, and large ones up to 2^53 - 1)
## and every dividend an i64 holds near 0, at its edges, and either side of
## the divisor's first two multiples.
expect {
	most = 9007199254740991
	sizes = [
		1,
		2,
		3,
		7,
		10,
		100,
		4,
		8,
		1024,
		65536,
		4294967296,
		4503599627370496,
		2147483647,
		1000000007,
		most,
	]
	divisors = sizes.concat(sizes.map(|size| 0 - size))
	edges = |divisor| {
		size = I64.abs(divisor)
		around = [
			size - 1,
			size,
			size + 1,
			size + size - 1,
			size + size + 1,
		]
		inside = around.drop_if(|n| n > most)
		List.join([
			[
				0,
				1,
				-1,
				most,
				0 - most,
			],
			inside,
			inside.map(|n| 0 - n),
		])
	}
	holds = |divisor|
		edges(divisor).all(
			|dividend|
				MagicDivision.typed_quotient(dividend, divisor) == dividend // divisor
					and MagicDivision.typed_remainder(dividend, divisor) == dividend % divisor,
		)
	divisors.all(holds)
}
