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
## `high_product` makes the high half of a 64-by-64 product from 32-bit
## halves.
##
## **Two changes from the JDK, for JavaScript.** Java writes at least two
## digits, so its shorter candidate (one digit fewer) is tried only from
## 100 up, and a subnormal below 3 * 2^-1074 is scaled by 10 first; here
## the shorter candidate is tried from 10 up and nothing is scaled, so
## 5e-324 is `5e-324` as node writes it, not Java's `4.9E-324`. An integer
## below 2^53 takes the JDK's fast path: its digits are the integer's.
##
## **Its twin.** js-x86 writes only integers up to 2^53 (x86/roc/Runtime.roc,
## its number routine), stopping on the rest; this routine writes every double,
## so it is the one to port when js-x86 writes them all.
##
## The routines, each plain Roc data as Strings.roc's are, given the module's
## places for them: `number_text(x, at)` writes x's text at `at` and
## answers its count of bytes (at most 25); `layout(digits, exponent, at)`
## writes digits * 10^exponent by the language's layout;
## `shortest(binary_exponent, significand)` gives the digits of significand *
## 2^binary_exponent and leaves their decimal exponent in memory;
## `rounded_product` and `high_product` are its arithmetic.
import NumberTable
import Wasm

NumberText :: [].{

	## Where the routines are: their function indexes, and the addresses of
	## what they read and write in memory.
	Places : {
		high_product : U64,
		rounded_product : U64,
		shortest : U64,
		layout : U64,
		# The `i32` word `shortest` leaves its decimal exponent in.
		exponent : U64,
		# The end of 24 bytes `layout` writes digits into, last first.
		digits_end : U64,
		# The bytes "NaN-Infinity-0": NaN at 0, -Infinity at 3, -0 at 12.
		texts : U64,
		# The table's first entry.
		table : U64,
	}

	## A routine's locals past its parameters, and its body.
	Body : { locals : List(Wasm.ValueType), instructions : List(Wasm.Instruction) }

	## The table's bytes as memory holds them: each entry's high word then
	## its low word, eight bytes each, least significant first.
	table_bytes : List(U8)
	table_bytes = {
		var $bytes = []
		for entry in NumberTable.entries {
			$bytes = $bytes.concat(word_bytes(entry.0)).concat(word_bytes(entry.1))
		}
		$bytes
	}

	## The special numbers' texts, as `Places.texts` lays them out.
	texts : List(U8)
	texts = "NaN-Infinity-0".to_utf8()

	## `number_text(x : f64, at : i32) -> i32`.
	number_text : NumberText.Places -> NumberText.Body
	number_text = |places| {
		locals: [I64, I32, I64, I32, I32, I64, I64, I32],
		instructions: number_text_instructions(places),
	}

	## `layout(digits : i64, exponent : i32, at : i32) -> i32`.
	layout : NumberText.Places -> NumberText.Body
	layout = |places| { locals: List.repeat(I32, 6), instructions: layout_instructions(places) }

	## `shortest(binary_exponent : i32, significand : i64) -> i64`, the
	## decimal exponent left at `Places.exponent`.
	shortest : NumberText.Places -> NumberText.Body
	shortest = |places| {
		locals: [I64, I64, I64, I64, I32, I32]
			.concat(List.repeat(I64, 9))
			.concat([I32, I32, I32, I64]),
		instructions: shortest_instructions(places),
	}

	## `rounded_product(high : i64, low : i64, bound : i64) -> i64`.
	rounded_product : NumberText.Places -> NumberText.Body
	rounded_product = |places| {
		locals: List.repeat(I64, 4),
		instructions: rounded_product_instructions(places.high_product),
	}

	## `high_product(left : i64, right : i64) -> i64`, the high 64 bits of left * right,
	## unsigned.
	high_product : NumberText.Body
	high_product = { locals: List.repeat(I64, 7), instructions: high_product_instructions }
}

## A word's eight bytes, least significant first.
word_bytes : U64 -> List(U8)
word_bytes = |word| {
	var $bytes = []
	var $left = word
	for _ in 0..<8 {
		$bytes = $bytes.append(($left % 256).to_u8_wrap())
		$left = $left // 256
	}
	$bytes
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

## A byte, an `i32` word, and the two words of a table entry.
byte_place : Wasm.MemoryArgument
byte_place = { align: 0, offset: 0 }

word_place : Wasm.MemoryArgument
word_place = { align: 2, offset: 0 }

high_word_place : Wasm.MemoryArgument
high_word_place = { align: 3, offset: 0 }

low_word_place : Wasm.MemoryArgument
low_word_place = { align: 3, offset: 8 }

## The address, an `i32` constant.
address_instructions : U64 -> List(Wasm.Instruction)
address_instructions = |address| [I32Const(address.to_i32_wrap())]

high_product_instructions : List(Wasm.Instruction)
high_product_instructions = {
	left = 0
	right = 1
	a_low = 2
	a_high = 3
	b_low = 4
	b_high = 5
	cross_low = 6
	cross_high = 7
	middle_sum = 8
	[
		LocalGet(left),
		I64Const(low_32),
		I64And,
		LocalSet(a_low),
	]
		.concat([
			LocalGet(left),
			I64Const(32),
			I64ShrU,
			LocalSet(a_high),
		])
		.concat([
			LocalGet(right),
			I64Const(low_32),
			I64And,
			LocalSet(b_low),
		])
		.concat([
			LocalGet(right),
			I64Const(32),
			I64ShrU,
			LocalSet(b_high),
		])
		.concat([
			LocalGet(a_low),
			LocalGet(b_high),
			I64Mul,
			LocalSet(cross_low),
		])
		.concat([
			LocalGet(a_high),
			LocalGet(b_low),
			I64Mul,
			LocalSet(cross_high),
		])
		.concat([
			LocalGet(a_low),
			LocalGet(b_low),
			I64Mul,
			I64Const(32),
			I64ShrU,
		])
		.concat([
			LocalGet(cross_low),
			I64Const(low_32),
			I64And,
			I64Add,
		])
		.concat([
			LocalGet(cross_high),
			I64Const(low_32),
			I64And,
			I64Add,
			LocalSet(middle_sum),
		])
		.concat([LocalGet(a_high), LocalGet(b_high), I64Mul])
		.concat([
			LocalGet(cross_low),
			I64Const(32),
			I64ShrU,
			I64Add,
		])
		.concat([
			LocalGet(cross_high),
			I64Const(32),
			I64ShrU,
			I64Add,
		])
		.concat([
			LocalGet(middle_sum),
			I64Const(32),
			I64ShrU,
			I64Add,
		])
}

## The JDK's `rop`: g * bound / 2^127, rounded to odd, of the table's
## g = high 2^63 + low.
rounded_product_instructions : U64 -> List(Wasm.Instruction)
rounded_product_instructions = |high_product| {
	high = 0
	low = 1
	bound = 2
	low_product = 3
	cross = 4
	high_half = 5
	sum = 6
	[
		LocalGet(low),
		LocalGet(bound),
		Call(high_product),
		LocalSet(low_product),
	]
		.concat([
			LocalGet(high),
			LocalGet(bound),
			I64Mul,
			LocalSet(cross),
		])
		.concat([
			LocalGet(high),
			LocalGet(bound),
			Call(high_product),
			LocalSet(high_half),
		])
		.concat([
			LocalGet(cross),
			I64Const(1),
			I64ShrU,
			LocalGet(low_product),
			I64Add,
			LocalSet(sum),
		])
		.concat([
			LocalGet(high_half),
			LocalGet(sum),
			I64Const(63),
			I64ShrU,
			I64Add,
		])
		.concat([
			LocalGet(sum),
			I64Const(low_63),
			I64And,
			I64Const(low_63),
			I64Add,
		])
		.concat([I64Const(63), I64ShrU, I64Or])
}

## The locals of `shortest`, past its parameters `binary_exponent` (0) and
## `significand` (1).
odd : U64
odd = 2

middle : U64
middle = 3

lower : U64
lower = 4

upper : U64
upper = 5

decimal_exponent : U64
decimal_exponent = 6

shift : U64
shift = 7

table_high : U64
table_high = 8

table_low : U64
table_low = 9

scaled_middle : U64
scaled_middle = 10

scaled_lower : U64
scaled_lower = 11

scaled_upper : U64
scaled_upper = 12

digits : U64
digits = 13

shorter_below : U64
shorter_below = 14

shorter_above : U64
shorter_above = 15

digits_above : U64
digits_above = 16

below_inside : U64
below_inside = 17

above_inside : U64
above_inside = 18

entry_address : U64
entry_address = 19

distance : U64
distance = 20

## A bound scaled by the table's entry into `into`.
scaled_instructions : {
	places : NumberText.Places,
	bound : U64,
	into : U64,
} -> List(Wasm.Instruction)
scaled_instructions = |{ places, bound, into }|
	[
		LocalGet(table_high),
		LocalGet(table_low),
		LocalGet(bound),
	]
		.concat([LocalGet(shift), I64ExtendI32U, I64Shl])
		.concat([Call(places.rounded_product), LocalSet(into)])

## Whether the candidates in the locals `below` and `above` lie in the
## rounding interval, into `below_inside` and `above_inside`.
tested_instructions : U64, U64 -> List(Wasm.Instruction)
tested_instructions = |below, above|
	[LocalGet(scaled_lower), LocalGet(odd), I64Add]
		.concat([
			LocalGet(below),
			I64Const(2),
			I64Shl,
			I64LeU,
			LocalSet(below_inside),
		])
		.concat([
			LocalGet(above),
			I64Const(2),
			I64Shl,
			LocalGet(odd),
			I64Add,
		])
		.concat([LocalGet(scaled_upper), I64LeU, LocalSet(above_inside)])

## The one candidate inside the interval returned, when only one is.
chosen_instructions : U64, U64 -> List(Wasm.Instruction)
chosen_instructions = |below, above|
	[
		LocalGet(below_inside),
		LocalGet(above_inside),
		I32Ne,
		If(Empty),
	]
		.concat([
			LocalGet(below),
			LocalGet(above),
			LocalGet(below_inside),
			Select,
			Return,
			End,
		])

## The decimal exponent, from the binary one: floor(log10(2^q)), or
## floor(log10(3/4 2^q)) when the significand is the hidden bit alone and the
## interval below is half as wide.
decimal_exponent_instructions : List(Wasm.Instruction)
decimal_exponent_instructions = {
	binary_exponent = 0
	significand = 1
	[LocalGet(significand), I64Const(hidden_bit), I64Ne]
		.concat([
			LocalGet(binary_exponent),
			I32Const(-1074),
			I32Eq,
			I32Or,
			If(Empty),
		])
		.concat([
			LocalGet(middle),
			I64Const(2),
			I64Sub,
			LocalSet(lower),
		])
		.concat([
			LocalGet(binary_exponent),
			I64ExtendI32S,
			I64Const(log10_pow2),
			I64Mul,
		])
		.concat([
			I64Const(41),
			I64ShrS,
			I32WrapI64,
			LocalSet(decimal_exponent),
			Else,
		])
		.concat([
			LocalGet(middle),
			I64Const(1),
			I64Sub,
			LocalSet(lower),
		])
		.concat([
			LocalGet(binary_exponent),
			I64ExtendI32S,
			I64Const(log10_pow2),
			I64Mul,
		])
		.concat([
			I64Const(log10_three_quarters),
			I64Sub,
			I64Const(41),
			I64ShrS,
		])
		.concat([I32WrapI64, LocalSet(decimal_exponent), End])
}

## The JDK's `toDecimal(q, c, 0)`: the decimal digits of significand *
## 2^binary_exponent, as an integer, with their exponent stored at
## `Places.exponent`.
shortest_instructions : NumberText.Places -> List(Wasm.Instruction)
shortest_instructions = |places| {
	binary_exponent = 0
	significand = 1
	starts = [
		LocalGet(significand),
		I64Const(1),
		I64And,
		LocalSet(odd),
	]
		.concat([
			LocalGet(significand),
			I64Const(2),
			I64Shl,
			LocalTee(middle),
		])
		.concat([I64Const(2), I64Add, LocalSet(upper)])
		.concat(decimal_exponent_instructions)
	shifts = [
		LocalGet(binary_exponent),
		I32Const(0),
		LocalGet(decimal_exponent),
		I32Sub,
	]
		.concat([
			I64ExtendI32S,
			I64Const(log2_pow10),
			I64Mul,
			I64Const(38),
			I64ShrS,
		])
		.concat([
			I32WrapI64,
			I32Add,
			I32Const(2),
			I32Add,
			LocalSet(shift),
		])
	entries = address_instructions(places.table)
		.concat([
			LocalGet(decimal_exponent),
			I32Const(324),
			I32Add,
			I32Const(16),
			I32Mul,
		])
		.concat([
			I32Add,
			LocalTee(entry_address),
			I64Load(high_word_place),
			LocalSet(table_high),
		])
		.concat([
			LocalGet(entry_address),
			I64Load(low_word_place),
			LocalSet(table_low),
		])
	scaled = scaled_instructions({ places, bound: middle, into: scaled_middle })
		.concat(scaled_instructions({ places, bound: lower, into: scaled_lower }))
		.concat(scaled_instructions({ places, bound: upper, into: scaled_upper }))
	split = [
		LocalGet(scaled_middle),
		I64Const(2),
		I64ShrU,
		LocalSet(digits),
	]
		.concat(address_instructions(places.exponent))
		.concat([LocalGet(decimal_exponent), I32Store(word_place)])
	shorter = [
		LocalGet(digits),
		I64Const(10),
		I64GeU,
		If(Empty),
		I64Const(10),
	]
		.concat([
			LocalGet(digits),
			I64Const(tenth),
			Call(places.high_product),
			I64Mul,
		])
		.concat([
			LocalTee(shorter_below),
			I64Const(10),
			I64Add,
			LocalSet(shorter_above),
		])
		.concat(tested_instructions(shorter_below, shorter_above))
		.concat(chosen_instructions(shorter_below, shorter_above))
		.concat([End])
	same_length = [
		LocalGet(digits),
		I64Const(1),
		I64Add,
		LocalSet(digits_above),
	]
		.concat(tested_instructions(digits, digits_above))
		.concat(chosen_instructions(digits, digits_above))
	# Both lie in it: the closer, and the even one on a tie.
	closer = [
		LocalGet(scaled_middle),
		LocalGet(digits),
		LocalGet(digits_above),
		I64Add,
	]
		.concat([
			I64Const(1),
			I64Shl,
			I64Sub,
			LocalSet(distance),
		])
		.concat([LocalGet(digits), LocalGet(digits_above)])
		.concat([
			LocalGet(distance),
			I64Const(0),
			I64LtS,
			LocalGet(distance),
			I64Eqz,
		])
		.concat([
			LocalGet(digits),
			I64Const(1),
			I64And,
			I64Eqz,
			I32And,
			I32Or,
			Select,
		])
	starts
		.concat(shifts)
		.concat(entries)
		.concat(scaled)
		.concat(split)
		.concat(shorter)
		.concat(same_length)
		.concat(closer)
}

## The code that writes the byte `byte` at the local `position` and moves it past.
put_byte_instructions : U64, U8 -> List(Wasm.Instruction)
put_byte_instructions = |position, byte|
	[
		LocalGet(position),
		I32Const(byte.to_i32()),
		I32Store8(byte_place),
	]
		.concat([
			LocalGet(position),
			I32Const(1),
			I32Add,
			LocalSet(position),
		])

## The code that writes the digit `digit_instructions` leave (an `i32` from
## 0 to 9) at `position` and moves it past.
put_digit_instructions : U64, List(Wasm.Instruction) -> List(Wasm.Instruction)
put_digit_instructions = |position, digit_instructions|
	[LocalGet(position)]
		.concat(digit_instructions)
		.concat([I32Const('0'), I32Add, I32Store8(byte_place)])
		.concat([
			LocalGet(position),
			I32Const(1),
			I32Add,
			LocalSet(position),
		])

## A copy's place, where its bytes come from and how many: the code that
## leaves each.
Copy : {
	position : U64,
	source_instructions : List(Wasm.Instruction),
	count_instructions : List(Wasm.Instruction),
}

## The code that copies a count of bytes from a source to `position` and moves it
## past.
put_copy_instructions : Copy -> List(Wasm.Instruction)
put_copy_instructions = |{ position, source_instructions, count_instructions }|
	[LocalGet(position)]
		.concat(source_instructions)
		.concat(count_instructions)
		.concat([MemoryCopy, LocalGet(position)])
		.concat(count_instructions)
		.concat([I32Add, LocalSet(position)])

## The code that writes as many zeros as `count_instructions` leave at
## `position`, counting down `left`.
put_zeros_instructions : {
	position : U64,
	left : U64,
},
List(Wasm.Instruction) -> List(Wasm.Instruction)
put_zeros_instructions = |{ position, left }, count_instructions|
	count_instructions
		.concat([
			LocalSet(left),
			Block(Empty),
			Loop(Empty),
		])
		.concat([
			LocalGet(left),
			I32Const(0),
			I32LeS,
			BrIf(1),
		])
		.concat(put_byte_instructions(position, '0'))
		.concat([
			LocalGet(left),
			I32Const(1),
			I32Sub,
			LocalSet(left),
			Br(0),
			End,
			End,
		])

## The locals of `layout`, past its parameters `digits` (0), `exponent` (1)
## and `start` (2).
layout_position : U64
layout_position = 3

first_digit : U64
first_digit = 4

digit_count : U64
digit_count = 5

point : U64
point = 6

zeros_left : U64
zeros_left = 7

shown_exponent : U64
shown_exponent = 8

## The digits and the point's place: the trailing zeros taken into the
## exponent, the digits written last first, and the point's place after the
## first digit counted from the exponent.
layout_digits_instructions : NumberText.Places -> List(Wasm.Instruction)
layout_digits_instructions = |places| {
	layout_digits = 0
	exponent = 1
	start = 2
	trimmed = [
		Block(Empty),
		Loop(Empty),
		LocalGet(layout_digits),
		I64Const(10),
		I64RemU,
	]
		.concat([I64Eqz, I32Eqz, BrIf(1)])
		.concat([
			LocalGet(layout_digits),
			I64Const(10),
			I64DivU,
			LocalSet(layout_digits),
		])
		.concat([
			LocalGet(exponent),
			I32Const(1),
			I32Add,
			LocalSet(exponent),
			Br(0),
			End,
			End,
		])
	written = address_instructions(places.digits_end)
		.concat([LocalSet(first_digit), Loop(Empty)])
		.concat([
			LocalGet(first_digit),
			I32Const(1),
			I32Sub,
			LocalTee(first_digit),
		])
		.concat([
			LocalGet(layout_digits),
			I64Const(10),
			I64RemU,
			I32WrapI64,
		])
		.concat([I32Const('0'), I32Add, I32Store8(byte_place)])
		.concat([
			LocalGet(layout_digits),
			I64Const(10),
			I64DivU,
			LocalTee(layout_digits),
		])
		.concat([
			LocalGet(digit_count),
			I32Const(1),
			I32Add,
			LocalSet(digit_count),
		])
		.concat([
			I64Const(0),
			I64Ne,
			BrIf(0),
			End,
		])
	trimmed
		.concat(written)
		.concat([
			LocalGet(exponent),
			LocalGet(digit_count),
			I32Add,
			LocalSet(point),
		])
		.concat([LocalGet(start), LocalSet(layout_position)])
}

## The exponent form: the first digit, the rest after a point, then `e`,
## the sign and the exponent's digits.
exponent_form_instructions : List(Wasm.Instruction)
exponent_form_instructions = {
	position = layout_position
	rest = put_byte_instructions(position, '.')
		.concat(
			put_copy_instructions({
				position,
				source_instructions: [LocalGet(first_digit), I32Const(1), I32Add],
				count_instructions: [LocalGet(digit_count), I32Const(1), I32Sub],
			}),
		)
	signed = put_byte_instructions(position, 'e')
		.concat([
			LocalGet(point),
			I32Const(1),
			I32Sub,
			LocalTee(shown_exponent),
		])
		.concat([I32Const(0), I32LtS, If(Empty)])
		.concat(put_byte_instructions(position, '-'))
		.concat([
			I32Const(0),
			LocalGet(shown_exponent),
			I32Sub,
			LocalSet(shown_exponent),
			Else,
		])
		.concat(put_byte_instructions(position, '+'))
		.concat([End])
	hundreds = [
		LocalGet(shown_exponent),
		I32Const(100),
		I32GeS,
		If(Empty),
	]
		.concat(
			put_digit_instructions(position, [LocalGet(shown_exponent), I32Const(100), I32DivU]),
		)
		.concat([End])
	tens = [
		LocalGet(shown_exponent),
		I32Const(10),
		I32GeS,
		If(Empty),
	]
		.concat(
			put_digit_instructions(
				position,
				[
					LocalGet(shown_exponent),
					I32Const(10),
					I32DivU,
					I32Const(10),
					I32RemU,
				],
			),
		)
		.concat([End])
	put_copy_instructions({
		position,
		source_instructions: [LocalGet(first_digit)],
		count_instructions: [I32Const(1)],
	})
		.concat([
			LocalGet(digit_count),
			I32Const(1),
			I32GtS,
			If(Empty),
		])
		.concat(rest)
		.concat([End])
		.concat(signed)
		.concat(hundreds)
		.concat(tens)
		.concat(put_digit_instructions(position, [LocalGet(shown_exponent), I32Const(10), I32RemU]))
}

## `layout(digits, exponent, start)`: digits * 10^exponent written at
## `start` by the language's rules, its count of bytes the answer. The
## digits are not 0.
layout_instructions : NumberText.Places -> List(Wasm.Instruction)
layout_instructions = |places| {
	position = layout_position
	start = 2
	zeros = { position, left: zeros_left }
	integer = [LocalGet(digit_count), LocalGet(point), I32LeS]
		.concat([
			LocalGet(point),
			I32Const(21),
			I32LeS,
			I32And,
			If(Empty),
		])
		.concat(
			put_copy_instructions({
				position,
				source_instructions: [LocalGet(first_digit)],
				count_instructions: [LocalGet(digit_count)],
			}),
		)
		.concat(put_zeros_instructions(zeros, [LocalGet(point), LocalGet(digit_count), I32Sub]))
		.concat([Else])
	pointed = [LocalGet(point), I32Const(0), I32GtS]
		.concat([
			LocalGet(point),
			I32Const(21),
			I32LeS,
			I32And,
			If(Empty),
		])
		.concat(
			put_copy_instructions({
				position,
				source_instructions: [LocalGet(first_digit)],
				count_instructions: [LocalGet(point)],
			}),
		)
		.concat(put_byte_instructions(position, '.'))
		.concat(
			put_copy_instructions({
				position,
				source_instructions: [LocalGet(first_digit), LocalGet(point), I32Add],
				count_instructions: [LocalGet(digit_count), LocalGet(point), I32Sub],
			}),
		)
		.concat([Else])
	small = [LocalGet(point), I32Const(-6), I32GtS]
		.concat([
			LocalGet(point),
			I32Const(0),
			I32LeS,
			I32And,
			If(Empty),
		])
		.concat(put_byte_instructions(position, '0'))
		.concat(put_byte_instructions(position, '.'))
		.concat(put_zeros_instructions(zeros, [I32Const(0), LocalGet(point), I32Sub]))
		.concat(
			put_copy_instructions({
				position,
				source_instructions: [LocalGet(first_digit)],
				count_instructions: [LocalGet(digit_count)],
			}),
		)
		.concat([Else])
	layout_digits_instructions(places)
		.concat(integer)
		.concat(pointed)
		.concat(small)
		.concat(exponent_form_instructions)
		.concat([End, End, End])
		.concat([LocalGet(position), LocalGet(start), I32Sub])
}

## The text at `offset` in the special texts, of `count` bytes, written at
## `start` and returned when the test the code leaves is nonzero.
special_instructions : NumberText.Places, { offset : U64, count : I32 } -> List(Wasm.Instruction)
special_instructions = |places, { offset, count }|
	[If(Empty), LocalGet(1)]
		.concat(address_instructions(places.texts + offset))
		.concat([
			I32Const(count),
			MemoryCopy,
			I32Const(count),
			Return,
			End,
		])

## The locals of `number_text`, past its parameters `x` (0) and `start` (1).
bits : U64
bits = 2

text_position : U64
text_position = 3

fraction : U64
fraction = 4

biased : U64
biased = 5

right_shift : U64
right_shift = 6

text_significand : U64
text_significand = 7

text_digits : U64
text_digits = 8

text_exponent : U64
text_exponent = 9

## The digits by `shortest`, of the binary exponent and significand the code
## leaves, and the decimal exponent it stored.
shortest_called_instructions : NumberText.Places -> List(Wasm.Instruction)
shortest_called_instructions = |places|
	[Call(places.shortest), LocalSet(text_digits)]
		.concat(address_instructions(places.exponent))
		.concat([I32Load(word_place), LocalSet(text_exponent)])

## The digits of a normal double: by the fast path for an integer below
## 2^53, else by `shortest`.
normal_digits_instructions : NumberText.Places -> List(Wasm.Instruction)
normal_digits_instructions = |places|
	[
		I32Const(1075),
		LocalGet(biased),
		I32Sub,
		LocalSet(right_shift),
	]
		.concat([
			LocalGet(fraction),
			I64Const(hidden_bit),
			I64Or,
			LocalSet(text_significand),
		])
		.concat([
			LocalGet(text_significand),
			LocalGet(right_shift),
			I64ExtendI32U,
			I64ShrU,
		])
		.concat([
			LocalSet(text_digits),
			LocalGet(right_shift),
			I32Const(0),
			I32GtS,
		])
		.concat([
			LocalGet(right_shift),
			I32Const(53),
			I32LtS,
			I32And,
		])
		.concat([
			LocalGet(text_digits),
			LocalGet(right_shift),
			I64ExtendI32U,
			I64Shl,
		])
		.concat([
			LocalGet(text_significand),
			I64Eq,
			I32And,
			If(Empty),
		])
		.concat([I32Const(0), LocalSet(text_exponent), Else])
		.concat([
			I32Const(0),
			LocalGet(right_shift),
			I32Sub,
			LocalGet(text_significand),
		])
		.concat(shortest_called_instructions(places))
		.concat([End])

## `number_text(x, start)`: the special numbers by their texts, a sign, then
## the digits by the fast path or `shortest`, laid out by `layout`.
number_text_instructions : NumberText.Places -> List(Wasm.Instruction)
number_text_instructions = |places| {
	x = 0
	start = 1
	specials = [LocalGet(x), LocalGet(x), F64Ne]
		.concat(special_instructions(places, { offset: 0, count: 3 }))
		.concat([
			LocalGet(x),
			I64ReinterpretF64,
			I64Const(infinity_bits),
			I64Eq,
		])
		.concat(special_instructions(places, { offset: 4, count: 8 }))
		.concat([
			LocalGet(x),
			I64ReinterpretF64,
			I64Const(negative_infinity_bits),
			I64Eq,
		])
		.concat(special_instructions(places, { offset: 3, count: 9 }))
		.concat([LocalGet(x), F64Const(0.0), F64Eq])
		.concat(special_instructions(places, { offset: 13, count: 1 }))
	signed = [
		LocalGet(start),
		LocalSet(text_position),
		LocalGet(x),
		F64Const(0.0),
		F64Lt,
		If(Empty),
	]
		.concat(put_byte_instructions(text_position, '-'))
		.concat([End])
	split = [
		LocalGet(x),
		I64ReinterpretF64,
		I64Const(low_63),
		I64And,
		LocalTee(bits),
	]
		.concat([
			I64Const(hidden_bit - 1),
			I64And,
			LocalSet(fraction),
		])
		.concat([
			LocalGet(bits),
			I64Const(52),
			I64ShrU,
			I32WrapI64,
			LocalSet(biased),
		])
	digits_found = [
		LocalGet(biased),
		I32Eqz,
		If(Empty),
		I32Const(-1074),
		LocalGet(fraction),
	]
		.concat(shortest_called_instructions(places))
		.concat([Else])
		.concat(normal_digits_instructions(places))
		.concat([End])
	laid_out = [LocalGet(text_position), LocalGet(start), I32Sub]
		.concat([
			LocalGet(text_digits),
			LocalGet(text_exponent),
			LocalGet(text_position),
		])
		.concat([Call(places.layout), I32Add])
	specials
		.concat(signed)
		.concat(split)
		.concat(digits_found)
		.concat(laid_out)
}

# The table's first entry is the JDK's high word for 10^324.
expect {
	first = NumberTable.entries.first() ?? crash "an entry"
	first.0 == 0x4F0CEDC95A718DD4 and NumberTable.entries.len() == 617
}

# The table's bytes: 16 an entry.
expect NumberText.table_bytes.len() == 617 * 16

# A word's bytes are least significant first.
expect word_bytes(0x0102) == [2, 1, 0, 0, 0, 0, 0, 0]
