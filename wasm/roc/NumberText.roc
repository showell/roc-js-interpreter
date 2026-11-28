## This module is the runtime's number-to-text, a double written exactly as
## JavaScript's Number::toString (radix 10) writes it: the shortest digits
## that read back as the same double, the closest of those to it and the
## even one on a tie, then the language's layout (ECMA-262, "Number::
## toString"): an integer's digits and its zeros up to 21 digits, a decimal
## point inside them, "0.000..." down to 1e-6, and past those the exponent
## form, `1e+21`, `1.5e-7`. NaN, `Infinity` and `-Infinity` are their own
## texts, and -0 is "0"; console.log's `-0` is wasm/roc/Printing.roc's.
##
## **The digits are Raffaello Giulietti's Schubfach** ("The Schubfach way to
## render doubles", 2020; its implementation is OpenJDK's
## DoubleToDecimal.toDecimal). It is chosen for being exact on every double
## with fixed-width arithmetic alone: one table of 617 rounded-up 126-bit
## powers of ten (wasm/roc/NumberTable.roc, written by wasm/number_table.mjs),
## three 64-by-128-bit products, and no loop and no fallback, where Grisu
## needs a bignum fallback and Dragon4 bignums throughout; Ryu is as exact
## but has two tables and more cases. wasm has no 128-bit product, so
## `mul_high` makes the high half of a 64-by-64 product from 32-bit halves.
##
## **Two changes from the JDK, for JavaScript.** Java writes at least two
## digits, so its shorter candidate (one digit fewer) is tried only from
## s >= 100, and a subnormal below 3 * 2^-1074 is scaled by 10 first; here
## the shorter candidate is tried from s >= 10 and nothing is scaled, so
## 5e-324 is `5e-324` as node writes it, not Java's `4.9E-324`. An integer
## below 2^53 takes the JDK's fast path: its digits are the integer's.
##
## **Its twin.** js-x86 writes only integers up to 2^53 (x86/roc/Runtime.roc,
## `number_items`), stopping on the rest; this routine writes every double,
## so it is the one to port when js-x86 writes them all.
##
## The routines, each plain Roc data as Strings.roc's are, given the module's
## places for them: `number_text(x, at)` writes x's text at `at` and
## answers its count of bytes (at most 25); `layout(f, e, at)` writes
## f * 10^e by the language's layout; `shortest(q, c)` gives the digits of
## c * 2^q and leaves their exponent in memory; `rop` and `mul_high` are its
## arithmetic.
import Code
import NumberTable
import Wasm

NumberText :: [].{

	## Where the routines are: their function indexes, and the addresses of
	## what they read and write in memory.
	Places : {
		mul_high : U64,
		rop : U64,
		shortest : U64,
		layout : U64,
		# The `i32` word `shortest` leaves its exponent in.
		exponent : U64,
		# The end of 24 bytes `layout` writes digits into, last first.
		digits_end : U64,
		# The bytes "NaN-Infinity-0": NaN at 0, -Infinity at 3, -0 at 12.
		texts : U64,
		# The table's first entry.
		table : U64,
	}

	## The table's bytes as memory holds them: each entry's g1 then g0, eight
	## bytes each, least significant first.
	table_bytes : List(U8)
	table_bytes = {
		var $out = []
		for entry in NumberTable.entries {
			$out = $out.concat(word_bytes(entry.0)).concat(word_bytes(entry.1))
		}
		$out
	}

	## The special numbers' texts, as `Places.texts` lays them out.
	texts : List(U8)
	texts = "NaN-Infinity-0".to_utf8()

	## `number_text(x : f64, at : i32) -> i32`.
	number_text : NumberText.Places -> { locals : List(Wasm.ValueType), instructions : List(Wasm.Instruction) }
	number_text = |places| {
		{ locals: [I64, I32, I64, I32, I32, I64, I64, I32], instructions: number_text_instructions(places) }
	}

	## `layout(f : i64, e : i32, at : i32) -> i32`.
	layout : NumberText.Places -> { locals : List(Wasm.ValueType), instructions : List(Wasm.Instruction) }
	layout = |places| {
		{ locals: [I32, I32, I32, I32, I32, I32], instructions: layout_instructions(places) }
	}

	## `shortest(q : i32, c : i64) -> i64`, the exponent left at `exponent`.
	shortest : NumberText.Places -> { locals : List(Wasm.ValueType), instructions : List(Wasm.Instruction) }
	shortest = |places| {
		locals = [I64, I64, I64, I64, I32, I32, I64, I64, I64, I64, I64, I64, I64, I64, I64, I32, I32, I32, I64]
		{ locals, instructions: shortest_instructions(places) }
	}

	## `rop(g1 : i64, g0 : i64, cp : i64) -> i64`.
	rop : NumberText.Places -> { locals : List(Wasm.ValueType), instructions : List(Wasm.Instruction) }
	rop = |places| {
		{ locals: [I64, I64, I64, I64], instructions: rop_instructions(places.mul_high) }
	}

	## `mul_high(a : i64, b : i64) -> i64`, the high 64 bits of a * b, unsigned.
	mul_high : { locals : List(Wasm.ValueType), instructions : List(Wasm.Instruction) }
	mul_high = { locals: [I64, I64, I64, I64, I64, I64, I64], instructions: mul_high_instructions }
}

## A word's eight bytes, least significant first.
word_bytes : U64 -> List(U8)
word_bytes = |word| {
	var $out = []
	var $left = word
	for _ in 0..<8 {
		$out = $out.append(($left % 256).to_u8_wrap())
		$left = $left // 256
	}
	$out
}

low_32 : I64
low_32 = 0xFFFFFFFF

low_63 : I64
low_63 = 0x7FFFFFFFFFFFFFFF

## The bits of Infinity and -Infinity (0xFFF0000000000000, -2^52).
infinity_bits : I64
infinity_bits = 0x7FF0000000000000

negative_infinity_bits : I64
negative_infinity_bits = -0x10000000000000

## The double's significand's hidden bit, 2^52.
hidden_bit : I64
hidden_bit = 0x10000000000000

## floor(log10(2^q)) is (q * 661971961083) >> 41 for |q| up to 1100, and
## floor(log10(3/4 * 2^q)) the same less 274743187321; floor(log2(10^k)) is
## (k * 913124641741) >> 38 for |k| up to 400: the JDK's MathUtils.
log10_pow2 : I64
log10_pow2 = 661971961083

log10_three_quarters : I64
log10_three_quarters = 274743187321

log2_pow10 : I64
log2_pow10 = 913124641741

## floor(s / 10) is the high half of s * this, for s below 2^63.
tenth : I64
tenth = 1844674407370955168

mul_high_instructions : List(Wasm.Instruction)
mul_high_instructions = {
	a = 0
	b = 1
	a_low = 2
	a_high = 3
	b_low = 4
	b_high = 5
	cross_low = 6
	cross_high = 7
	middle = 8
	m32 = Code.i64(low_32)
	Code.seq([
		Code.set(a_low, Code.op(Code.get(a), m32, I64And)),
		Code.set(a_high, Code.op(Code.get(a), Code.i64(32), I64ShrU)),
		Code.set(b_low, Code.op(Code.get(b), m32, I64And)),
		Code.set(b_high, Code.op(Code.get(b), Code.i64(32), I64ShrU)),
		Code.set(cross_low, Code.op(Code.get(a_low), Code.get(b_high), I64Mul)),
		Code.set(cross_high, Code.op(Code.get(a_high), Code.get(b_low), I64Mul)),
		Code.set(
			middle,
			Code.seq([
				Code.op(Code.op(Code.get(a_low), Code.get(b_low), I64Mul), Code.i64(32), I64ShrU),
				Code.op(Code.get(cross_low), m32, I64And),
				[I64Add],
				Code.op(Code.get(cross_high), m32, I64And),
				[I64Add],
			]),
		),
		Code.op(Code.get(a_high), Code.get(b_high), I64Mul),
		Code.op(Code.get(cross_low), Code.i64(32), I64ShrU),
		[I64Add],
		Code.op(Code.get(cross_high), Code.i64(32), I64ShrU),
		[I64Add],
		Code.op(Code.get(middle), Code.i64(32), I64ShrU),
		[I64Add],
	])
}

## The JDK's `rop`: g * cp / 2^127, rounded to odd, of g = g1 2^63 + g0.
rop_instructions : U64 -> List(Wasm.Instruction)
rop_instructions = |mul_high| {
	g1 = 0
	g0 = 1
	cp = 2
	x1 = 3
	y0 = 4
	y1 = 5
	z = 6
	Code.seq([
		Code.set(x1, Code.call(mul_high, [Code.get(g0), Code.get(cp)])),
		Code.set(y0, Code.op(Code.get(g1), Code.get(cp), I64Mul)),
		Code.set(y1, Code.call(mul_high, [Code.get(g1), Code.get(cp)])),
		Code.set(z, Code.op(Code.op(Code.get(y0), Code.i64(1), I64ShrU), Code.get(x1), I64Add)),
		Code.op(Code.get(y1), Code.op(Code.get(z), Code.i64(63), I64ShrU), I64Add),
		Code.op(
			Code.op(Code.op(Code.get(z), Code.i64(low_63), I64And), Code.i64(low_63), I64Add),
			Code.i64(63),
			I64ShrU,
		),
		[I64Or],
	])
}

## The JDK's `toDecimal(q, c, 0)`: the decimal digits of c * 2^q, as an
## integer, with their exponent stored at `exponent`.
shortest_instructions : NumberText.Places -> List(Wasm.Instruction)
shortest_instructions = |places| {
	q = 0
	c = 1
	out = 2
	cb = 3
	cbl = 4
	cbr = 5
	k = 6
	h = 7
	g1 = 8
	g0 = 9
	vb = 10
	vbl = 11
	vbr = 12
	s = 13
	sp10 = 14
	tp10 = 15
	t = 16
	uin = 17
	win = 18
	entry = 19
	cmp = 20
	q64 = Code.un(Code.get(q), I64ExtendI32S)
	scaled = |bound| Code.call(places.rop, [Code.get(g1), Code.get(g0), Code.op(Code.get(bound), Code.un(Code.get(h), I64ExtendI32U), I64Shl)])
	exponent_stored = |offset| Code.store32(Code.at(places.exponent), Code.op(Code.get(k), Code.i32(offset), I32Add))
	# Whether the candidates `low` and `high` (their 4-scaled forms) lie in
	# the rounding interval, into `uin` and `win`.
	tested = |low, high|
		Code.seq([
			Code.set(uin, Code.op(Code.op(Code.get(vbl), Code.get(out), I64Add), Code.op(low, Code.i64(2), I64Shl), I64LeU)),
			Code.set(win, Code.op(Code.op(Code.op(high, Code.i64(2), I64Shl), Code.get(out), I64Add), Code.get(vbr), I64LeU)),
		])
	one_in = |low, high| Code.when(Code.op(Code.get(uin), Code.get(win), I32Ne), Code.ret(Code.seq([low, high, Code.get(uin), [Select]])))
	Code.seq([
		Code.set(out, Code.op(Code.get(c), Code.i64(1), I64And)),
		Code.set(cb, Code.op(Code.get(c), Code.i64(2), I64Shl)),
		Code.set(cbr, Code.op(Code.get(cb), Code.i64(2), I64Add)),
		Code.choose(
			Code.op(
				Code.op(Code.get(c), Code.i64(hidden_bit), I64Ne),
				Code.op(Code.get(q), Code.i32(-1074), I32Eq),
				I32Or,
			),
			Code.seq([
				Code.set(cbl, Code.op(Code.get(cb), Code.i64(2), I64Sub)),
				Code.set(k, Code.un(Code.op(Code.op(q64, Code.i64(log10_pow2), I64Mul), Code.i64(41), I64ShrS), I32WrapI64)),
			]),
			Code.seq([
				Code.set(cbl, Code.op(Code.get(cb), Code.i64(1), I64Sub)),
				Code.set(
					k,
					Code.un(
						Code.op(
							Code.op(Code.op(q64, Code.i64(log10_pow2), I64Mul), Code.i64(log10_three_quarters), I64Sub),
							Code.i64(41),
							I64ShrS,
						),
						I32WrapI64,
					),
				),
			]),
		),
		Code.set(
			h,
			Code.seq([
				Code.get(q),
				Code.un(
					Code.op(
						Code.op(Code.un(Code.op(Code.i32(0), Code.get(k), I32Sub), I64ExtendI32S), Code.i64(log2_pow10), I64Mul),
						Code.i64(38),
						I64ShrS,
					),
					I32WrapI64,
				),
				[I32Add],
				Code.i32(2),
				[I32Add],
			]),
		),
		Code.set(
			entry,
			Code.op(
				Code.at(places.table),
				Code.op(Code.op(Code.get(k), Code.i32(324), I32Add), Code.i32(16), I32Mul),
				I32Add,
			),
		),
		Code.set(g1, Code.load64(Code.get(entry), 0)),
		Code.set(g0, Code.load64(Code.get(entry), 8)),
		Code.set(vb, scaled(cb)),
		Code.set(vbl, scaled(cbl)),
		Code.set(vbr, scaled(cbr)),
		Code.set(s, Code.op(Code.get(vb), Code.i64(2), I64ShrU)),
		exponent_stored(0),
		Code.when(
			Code.op(Code.get(s), Code.i64(10), I64GeU),
			Code.seq([
				Code.set(sp10, Code.op(Code.i64(10), Code.call(places.mul_high, [Code.get(s), Code.i64(tenth)]), I64Mul)),
				Code.set(tp10, Code.op(Code.get(sp10), Code.i64(10), I64Add)),
				tested(Code.get(sp10), Code.get(tp10)),
				one_in(Code.get(sp10), Code.get(tp10)),
			]),
		),
		Code.set(t, Code.op(Code.get(s), Code.i64(1), I64Add)),
		tested(Code.get(s), Code.get(t)),
		one_in(Code.get(s), Code.get(t)),
		# Both lie in it: the closer, and the even one on a tie.
		Code.set(cmp, Code.op(Code.get(vb), Code.op(Code.op(Code.get(s), Code.get(t), I64Add), Code.i64(1), I64Shl), I64Sub)),
		Code.get(s),
		Code.get(t),
		Code.op(
			Code.op(Code.get(cmp), Code.i64(0), I64LtS),
			Code.op(
				Code.un(Code.get(cmp), I64Eqz),
				Code.un(Code.op(Code.get(s), Code.i64(1), I64And), I64Eqz),
				I32And,
			),
			I32Or,
		),
		[Select],
	])
}

## The code that writes a byte at `pos` and moves it past.
put : U64, List(Wasm.Instruction) -> List(Wasm.Instruction)
put = |pos, byte|
	Code.seq([
		Code.store8(Code.get(pos), byte),
		Code.set(pos, Code.op(Code.get(pos), Code.i32(1), I32Add)),
	])

## The code that copies `count` bytes from `from` to `pos` and moves it past.
put_copy : U64, List(Wasm.Instruction), List(Wasm.Instruction) -> List(Wasm.Instruction)
put_copy = |pos, from, count|
	Code.seq([
		Code.get(pos),
		from,
		count,
		[MemoryCopy],
		Code.set(pos, Code.op(Code.get(pos), count, I32Add)),
	])

## The code that writes `count` zeros at `pos`, counting down `left`.
put_zeros : { pos : U64, left : U64 }, List(Wasm.Instruction) -> List(Wasm.Instruction)
put_zeros = |{ pos, left }, count|
	Code.seq([
		Code.set(left, count),
		Code.repeat_while(
			Code.op(Code.get(left), Code.i32(0), I32GtS),
			Code.seq([
				put(pos, Code.i32('0')),
				Code.set(left, Code.op(Code.get(left), Code.i32(1), I32Sub)),
			]),
		),
	])

## A digit's byte, from an `i32` from 0 to 9.
digit : List(Wasm.Instruction) -> List(Wasm.Instruction)
digit = |value| Code.op(value, Code.i32('0'), I32Add)

## `layout(f, e, at)`: f * 10^e written at `at` by the language's rules,
## its count of bytes the answer. f is not 0.
layout_instructions : NumberText.Places -> List(Wasm.Instruction)
layout_instructions = |places| {
	f = 0
	e = 1
	start = 2
	pos = 3
	d = 4
	k = 5
	n = 6
	left = 7
	ex = 8
	zeros = |count| put_zeros({ pos, left }, count)
	between = |value, low, high|
		Code.op(Code.op(value, Code.i32(low), I32GtS), Code.op(value, Code.i32(high), I32LeS), I32And)
	ten = Code.i64(10)
	exponent_form = Code.seq([
		put_copy(pos, Code.get(d), Code.i32(1)),
		Code.when(
			Code.op(Code.get(k), Code.i32(1), I32GtS),
			Code.seq([
				put(pos, Code.i32('.')),
				put_copy(pos, Code.op(Code.get(d), Code.i32(1), I32Add), Code.op(Code.get(k), Code.i32(1), I32Sub)),
			]),
		),
		put(pos, Code.i32('e')),
		Code.set(ex, Code.op(Code.get(n), Code.i32(1), I32Sub)),
		Code.choose(
			Code.op(Code.get(ex), Code.i32(0), I32LtS),
			Code.seq([put(pos, Code.i32('-')), Code.set(ex, Code.op(Code.i32(0), Code.get(ex), I32Sub))]),
			put(pos, Code.i32('+')),
		),
		Code.when(Code.op(Code.get(ex), Code.i32(100), I32GeS), put(pos, digit(Code.op(Code.get(ex), Code.i32(100), I32DivU)))),
		Code.when(
			Code.op(Code.get(ex), Code.i32(10), I32GeS),
			put(pos, digit(Code.op(Code.op(Code.get(ex), Code.i32(10), I32DivU), Code.i32(10), I32RemU))),
		),
		put(pos, digit(Code.op(Code.get(ex), Code.i32(10), I32RemU))),
	])
	Code.seq([
		Code.repeat_while(
			Code.un(Code.op(Code.get(f), ten, I64RemU), I64Eqz),
			Code.seq([
				Code.set(f, Code.op(Code.get(f), ten, I64DivU)),
				Code.set(e, Code.op(Code.get(e), Code.i32(1), I32Add)),
			]),
		),
		Code.set(d, Code.at(places.digits_end)),
		[Loop(Empty)],
		Code.set(d, Code.op(Code.get(d), Code.i32(1), I32Sub)),
		Code.store8(Code.get(d), digit(Code.un(Code.op(Code.get(f), ten, I64RemU), I32WrapI64))),
		Code.set(f, Code.op(Code.get(f), ten, I64DivU)),
		Code.set(k, Code.op(Code.get(k), Code.i32(1), I32Add)),
		Code.op(Code.get(f), Code.i64(0), I64Ne),
		[BrIf(0), End],
		Code.set(n, Code.op(Code.get(e), Code.get(k), I32Add)),
		Code.set(pos, Code.get(start)),
		Code.choose(
			Code.op(Code.op(Code.get(k), Code.get(n), I32LeS), Code.op(Code.get(n), Code.i32(21), I32LeS), I32And),
			Code.seq([put_copy(pos, Code.get(d), Code.get(k)), zeros(Code.op(Code.get(n), Code.get(k), I32Sub))]),
			Code.choose(
				between(Code.get(n), 0, 21),
				Code.seq([
					put_copy(pos, Code.get(d), Code.get(n)),
					put(pos, Code.i32('.')),
					put_copy(pos, Code.op(Code.get(d), Code.get(n), I32Add), Code.op(Code.get(k), Code.get(n), I32Sub)),
				]),
				Code.choose(
					between(Code.get(n), -6, 0),
					Code.seq([
						put(pos, Code.i32('0')),
						put(pos, Code.i32('.')),
						zeros(Code.op(Code.i32(0), Code.get(n), I32Sub)),
						put_copy(pos, Code.get(d), Code.get(k)),
					]),
					exponent_form,
				),
			),
		),
		Code.op(Code.get(pos), Code.get(start), I32Sub),
	])
}

## `number_text(x, at)`: the special numbers by their texts, a sign, then
## the digits by the fast path or `shortest`, laid out by `layout`.
number_text_instructions : NumberText.Places -> List(Wasm.Instruction)
number_text_instructions = |places| {
	x = 0
	start = 1
	bits = 2
	pos = 3
	fraction = 4
	biased = 5
	mq = 6
	c = 7
	f = 8
	e = 9
	copied = |offset, count|
		Code.ret(
			Code.seq([
				Code.get(start),
				Code.at(places.texts + offset),
				Code.i32(count),
				[MemoryCopy],
				Code.i32(count),
			]),
		)
	exponent_read = Code.set(e, Code.load32(Code.at(places.exponent)))
	Code.seq([
		Code.when(Code.op(Code.get(x), Code.get(x), F64Ne), copied(0, 3)),
		Code.when(Code.op(Code.un(Code.get(x), I64ReinterpretF64), Code.i64(infinity_bits), I64Eq), copied(4, 8)),
		Code.when(Code.op(Code.un(Code.get(x), I64ReinterpretF64), Code.i64(negative_infinity_bits), I64Eq), copied(3, 9)),
		Code.when(Code.op(Code.get(x), Code.f64(0.0), F64Eq), copied(13, 1)),
		Code.set(pos, Code.get(start)),
		Code.when(Code.op(Code.get(x), Code.f64(0.0), F64Lt), put(pos, Code.i32('-'))),
		Code.set(bits, Code.op(Code.un(Code.get(x), I64ReinterpretF64), Code.i64(low_63), I64And)),
		Code.set(fraction, Code.op(Code.get(bits), Code.i64(hidden_bit - 1), I64And)),
		Code.set(biased, Code.un(Code.op(Code.get(bits), Code.i64(52), I64ShrU), I32WrapI64)),
		Code.choose(
			Code.un(Code.get(biased), I32Eqz),
			Code.seq([
				Code.set(f, Code.call(places.shortest, [Code.i32(-1074), Code.get(fraction)])),
				exponent_read,
			]),
			Code.seq([
				Code.set(mq, Code.op(Code.i32(1075), Code.get(biased), I32Sub)),
				Code.set(c, Code.op(Code.get(fraction), Code.i64(hidden_bit), I64Or)),
				Code.set(f, Code.op(Code.get(c), Code.un(Code.get(mq), I64ExtendI32U), I64ShrU)),
				Code.choose(
					Code.seq([
						Code.op(Code.get(mq), Code.i32(0), I32GtS),
						Code.op(Code.get(mq), Code.i32(53), I32LtS),
						[I32And],
						Code.op(Code.op(Code.get(f), Code.un(Code.get(mq), I64ExtendI32U), I64Shl), Code.get(c), I64Eq),
						[I32And],
					]),
					Code.set(e, Code.i32(0)),
					Code.seq([
						Code.set(f, Code.call(places.shortest, [Code.op(Code.i32(0), Code.get(mq), I32Sub), Code.get(c)])),
						exponent_read,
					]),
				),
			]),
		),
		Code.op(Code.get(pos), Code.get(start), I32Sub),
		Code.call(places.layout, [Code.get(f), Code.get(e), Code.get(pos)]),
		[I32Add],
	])
}

# The table's first entry is the JDK's g1 for 10^324.
expect {
	first = NumberTable.entries.first() ?? crash "an entry"
	first.0 == 0x4F0CEDC95A718DD4 and NumberTable.entries.len() == 617
}

# The table's bytes: 16 an entry.
expect NumberText.table_bytes.len() == 617 * 16

# A word's bytes are least significant first.
expect word_bytes(0x0102) == [2, 1, 0, 0, 0, 0, 0, 0]
