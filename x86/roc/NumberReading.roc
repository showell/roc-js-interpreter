## This module reads numbers out of text, for `Number(s)`, `parseInt(s)`,
## `parseInt(s, radix)` and `isNaN(x)`, each with a deliberately scoped
## meaning: the forms whose answer is exact here are compiled, text that is
## no number at all gives NaN, and any other valid form stops the program
## with a line saying it is not compiled yet, rather than guess.
##
## **`Number` of a string** (`runtime_number_of_text`) trims JavaScript's
## whitespace (in ASCII, a space or a tab to a carriage return), then reads
## an optional sign and 1 to 15 decimal digits, which a double holds
## exactly. Empty text, or text of only whitespace, is 0, as node has it.
## Any other text is held to JavaScript's StringNumericLiteral grammar by a
## recognizer that converts nothing: text it matches (a fraction, an
## exponent, `0x`, `0o` and `0b`, `Infinity`, more than 15 digits) stops,
## and text it doesn't is NaN.
##
## **`parseInt`** (`runtime_parse_int`) trims the whitespace before, reads
## an optional sign, takes a `0x` or `0X` as radix 16 when the radix is
## absent, 0 or 16, and reads the longest run of digits the radix allows.
## No digits is NaN, and so is a radix outside 2 to 36 other than 0. A run
## whose value passes 2^53 stops, since node's answer there is rounded.
##
## **`isNaN`** (`runtime_is_nan`) is `Number` of its argument, then NaN's
## test, `x != x`.
##
## Each routine changes only the registers a runtime routine may (`rax`,
## `rcx`, `rdx`, `rsi`, `rdi`, `r8` to `r11`, `xmm0` and `xmm1`).
import kava.KavaTypes
import Assembly
import Boxing
import Emit
import Runtime
import RuntimeBuilders
import X86

NumberReading :: [].{

	## The number of the string `rdi`, in `rax` (the header).
	number_of_text : Str
	number_of_text = "runtime_number_of_text"

	## The number of the value `rdi`, in `rax`: a number as it is, a string
	## by `number_of_text`, `undefined`, `null` and a boolean by
	## `Runtime.to_number`; any other value stops.
	number_of_value : Str
	number_of_value = "runtime_number_of_value"

	## The registers every routine here may change (the header), the one
	## home of that list: a caller keeps each it reads after the call.
	changed_registers : List(X86.Register)
	changed_registers = [Rax, Rcx, Rdx, Rsi, Rdi, R8, R9, R10, R11]

	## The statements that make the value in `reg`, given for a place, a
	## number as node makes one (`number_of_value`: a number as it is, a
	## string by its digits, `undefined`, `null` and a boolean), keeping the
	## registers `kept` across the call. Every other register of
	## `changed_registers` but `reg` holds no value after them, and nor do
	## `xmm0` and `xmm1`: a caller keeps each it reads later, or writes it
	## again (`runtime_index_of`'s r9).
	place_number_items : X86.Register, List(X86.Register) -> List(Assembly.Statement)
	place_number_items = |reg, kept| {
		# Only a register the reader may change needs saving.
		changed = NumberReading.changed_registers.map(X86.register_index)
		saved = kept.keep_if(|held| changed.contains(X86.register_index(held)))
		[
			saved.map(|held| Emit.save(held)),
			[Emit.mov(Rdi, reg), Emit.call(NumberReading.number_of_value)],
			saved.fold([], |restores, held| [Emit.restore(held)].concat(restores)),
			[Emit.mov(reg, Rax)],
		].join()
	}

	## `parseInt` of the value `rdi` with the radix `rsi` (`undefined` when
	## none is given), in `rax` (the header).
	parse_integer : Str
	parse_integer = "runtime_parse_int"

	## `isNaN` of the value `rdi`, a boolean's bits in `rax`.
	not_a_number_test : Str
	not_a_number_test = "runtime_is_nan"

	## The routines, laid down with Runtime's.
	items : List(Assembly.Statement)
	items = [
		text_number_items,
		value_number_items,
		parse_integer_items,
		not_a_number_test_items,
	].join()

	## The texts the routines stop with, each under its label.
	texts : List((Str, Str))
	texts = [
		(
			"runtime_text_number_of_text",
			Str.concat(
				"x86: `Number` of this text is not compiled yet:",
				" only whole numbers of up to 15 digits are\n",
			),
		),
		(
			"runtime_text_number_of_value",
			"x86: `Number` of an array, an object or a function is not compiled yet\n",
		),
		(
			"runtime_text_parse_int_text",
			"x86: `parseInt` of a value that is not a string is not compiled yet\n",
		),
		(
			"runtime_text_parse_int_radix",
			"x86: `parseInt` with a radix that is not a number below 2^63 is not compiled yet\n",
		),
		(
			"runtime_text_parse_int_past",
			"x86: `parseInt` of digits whose value passes 2^53 is not compiled yet\n",
		),
	]
}

## The bits of NaN, as `NaN` is written.
not_a_number_bits : I64
not_a_number_bits = 0x7FF8000000000000

## The 8 bytes of `Infinity`, read as one little-endian word.
infinity_word : I64
infinity_word = 0x7974696E69666E49

## The byte at the cursor `rsi` of the string `r10` (unboxed), in `reg`.
byte_at : X86.Register, I64 -> Assembly.Statement
byte_at = |reg, past| Emit.byte_load(
	reg,
	Emit.mem_index({
		base: R10,
		index: Rsi,
		displacement: 8 + past,
	}),
)

## `reg` or-ed with 0x20: an ASCII letter made lower case.
lower_case_statement : X86.Register -> Assembly.Statement
lower_case_statement = |reg| Instruction(
	AluImm({
		operation: Or,
		to: reg,
		value: 0x20,
	}),
)

## The statements that jump to `label` unless the byte in `rax` is
## JavaScript's whitespace in ASCII: a space, or a tab to a carriage return.
## They change `rax`.
unless_space_statements : Str -> List(Assembly.Statement)
unless_space_statements = |label| [
	Emit.cmp_imm(Rax, 32),
	Emit.jcc(E, "${label}_space"),
	Emit.minus_imm(Rax, 9),
	Emit.cmp_imm(Rax, 5),
	Emit.jcc(Ae, label),
	Emit.mark("${label}_space"),
]

## The statements that move the cursor `rsi` past the whitespace that
## starts the string `r10` (unboxed), whose end is `r9`, jumping to `empty`
## when nothing else is left; their labels are under `routine`'s. They
## change `rax`.
leading_space_statements : { routine : Str, empty : Str } -> List(Assembly.Statement)
leading_space_statements = |{ routine, empty }| {
	label = "${routine}_lead"
	[
		[
			Emit.mark("${label}_byte"),
			Emit.cmp(Rsi, R9),
			Emit.jcc(Ae, empty),
			byte_at(Rax, 0),
		],
		unless_space_statements("${label}_done"),
		[
			Emit.plus_imm(Rsi, 1),
			Emit.jmp("${label}_byte"),
			Emit.mark("${label}_done"),
		],
	].join()
}

## The statements that move the cursor `rsi` past a `+` or a `-`, `rdx`
## set to 1 for a `-` and 0 otherwise. The cursor is before the end. They
## change `rax`.
sign_statements : Str -> List(Assembly.Statement)
sign_statements = |label| [
	Emit.zero(Rdx),
	byte_at(Rax, 0),
	Emit.cmp_imm(Rax, '+'),
	Emit.jcc(E, "${label}_past"),
	Emit.cmp_imm(Rax, '-'),
	Emit.jcc(Ne, "${label}_done"),
	Emit.imm(Rdx, 1),
	Emit.mark("${label}_past"),
	Emit.plus_imm(Rsi, 1),
	Emit.mark("${label}_done"),
]

## The statements that move the cursor `rsi` past a run of decimal digits,
## before the end `r9`, adding their count to `r11`. They change `rax`.
digit_run_statements : Str -> List(Assembly.Statement)
digit_run_statements = |label| [
	Emit.mark("${label}_byte"),
	Emit.cmp(Rsi, R9),
	Emit.jcc(Ae, "${label}_done"),
	byte_at(Rax, 0),
	Emit.minus_imm(Rax, '0'),
	Emit.cmp_imm(Rax, 10),
	Emit.jcc(Ae, "${label}_done"),
	Emit.plus_imm(R11, 1),
	Emit.plus_imm(Rsi, 1),
	Emit.jmp("${label}_byte"),
	Emit.mark("${label}_done"),
]

## The whole number `rax` made a double's bits in `rax`, its sign `rdx` (1
## for a minus) put on it, so `-0` keeps its sign; then the return.
signed_double_return_statements : List(Assembly.Statement)
signed_double_return_statements = [
	Instruction(Cvtsi2sd({ to: Xmm0, from: Rax })),
	Instruction(MovqFromXmm({ to: Rax, from: Xmm0 })),
	Emit.shl(Rdx, 63),
	Instruction(
		Alu({
			operation: Or,
			to: Rax,
			from: Rdx,
		}),
	),
	Emit.ret,
]

## `runtime_number_of_text`. `r10` is the string (unboxed), `rsi` the
## cursor and `r9` the end, each end's whitespace trimmed first; `r8` keeps
## where the trimmed text starts, for the recognizer. The fast way reads a
## sign and up to 15 digits into `rax`, counted in `r11`; anything else is
## the recognizer's (`numeric_literal_items`).
text_number_items : List(Assembly.Statement)
text_number_items = {
	start = NumberReading.number_of_text
	[
		[Emit.mark(start), Emit.mov(R10, Rdi)],
		RuntimeBuilders.unboxed_items(R10),
		[Emit.load(R9, Emit.mem(R10, 0)), Emit.zero(Rsi)],
		leading_space_statements({
			routine: NumberReading.number_of_text,
			empty: "${start}_empty",
		}),
		# A byte that isn't whitespace lies before the end, so this walk
		# stops there.
		[
			Emit.mark("${start}_trail_byte"),
			Emit.byte_load(
				Rax,
				Emit.mem_index({
					base: R10,
					index: R9,
					displacement: 7,
				}),
			),
		],
		unless_space_statements("${start}_trailed"),
		[
			Emit.minus_imm(R9, 1),
			Emit.jmp("${start}_trail_byte"),
			Emit.mark("${start}_trailed"),
			Emit.mov(R8, Rsi),
		],
		sign_statements("${start}_sign"),
		[
			Emit.zero(Rax),
			Emit.zero(R11),
			Emit.mark("${start}_digit"),
			Emit.cmp(Rsi, R9),
			Emit.jcc(Ae, "${start}_digits_done"),
			byte_at(Rcx, 0),
			Emit.minus_imm(Rcx, '0'),
			Emit.cmp_imm(Rcx, 10),
			Emit.jcc(Ae, "${start}_other"),
			Emit.plus_imm(R11, 1),
			Emit.cmp_imm(R11, 15),
			Emit.jcc(A, "${start}_other"),
			# rax * 10 + the digit: rax * 5, doubled.
			Emit.lea(
				Rax,
				Based({
					base: Rax,
					index: Scaled({ reg: Rax, scale: Times4 }),
					displacement: 0,
				}),
			),
			Emit.plus(Rax, Rax),
			Emit.plus(Rax, Rcx),
			Emit.plus_imm(Rsi, 1),
			Emit.jmp("${start}_digit"),
			Emit.mark("${start}_digits_done"),
			Emit.test(R11, R11),
			Emit.jcc(E, "${start}_other"),
		],
		signed_double_return_statements,
		[
			Emit.mark("${start}_empty"),
			Emit.zero(Rax),
			Emit.ret,
			Emit.mark("${start}_other"),
			Emit.mov(Rsi, R8),
		],
		numeric_literal_items,
	].join()
}

## The recognizer of JavaScript's StringNumericLiteral, on the trimmed text
## from the cursor `rsi` to the end `r9` of the string `r10`: a
## NonDecimalIntegerLiteral (`0x`, `0o` or `0b`, no sign, a digit or more of
## its radix), or a sign then `Infinity`, or a sign then digits with an
## optional fraction, at least one digit in all, then an optional exponent
## of a sign and a digit or more. Text it matches stops the program (the
## fast way took every form compiled); text it doesn't is NaN.
numeric_literal_items : List(Assembly.Statement)
numeric_literal_items = {
	at = "runtime_number_text"
	valid = "${at}_valid"
	not_a_number = "${at}_nan"
	# A run of digits of a radix of 2, 8 or 16 to the end, at least one.
	radix_run = |{ label, digit }| [
		[
			Emit.mark(label),
			Emit.plus_imm(Rsi, 2),
			Emit.mark("${label}_byte"),
			Emit.cmp(Rsi, R9),
			Emit.jcc(Ae, valid),
			byte_at(Rax, 0),
		],
		digit,
		[Emit.plus_imm(Rsi, 1), Emit.jmp("${label}_byte")],
	].join()
	below = |limit| [
		Emit.minus_imm(Rax, '0'),
		Emit.cmp_imm(Rax, limit),
		Emit.jcc(Ae, not_a_number),
	]
	hex_digit = [
		Emit.mov(Rcx, Rax),
		Emit.minus_imm(Rcx, '0'),
		Emit.cmp_imm(Rcx, 10),
		Emit.jcc(B, "${at}_hex_digit"),
		lower_case_statement(Rax),
		Emit.minus_imm(Rax, 'a'),
		Emit.cmp_imm(Rax, 6),
		Emit.jcc(Ae, not_a_number),
		Emit.mark("${at}_hex_digit"),
	]
	[
		[
			# A prefix needs 3 bytes at least: `0`, its letter and a digit.
			Emit.mov(Rcx, R9),
			Emit.minus(Rcx, Rsi),
			Emit.cmp_imm(Rcx, 3),
			Emit.jcc(B, "${at}_decimal"),
			byte_at(Rax, 0),
			Emit.cmp_imm(Rax, '0'),
			Emit.jcc(Ne, "${at}_decimal"),
			byte_at(Rax, 1),
			lower_case_statement(Rax),
			Emit.cmp_imm(Rax, 'x'),
			Emit.jcc(E, "${at}_hex"),
			Emit.cmp_imm(Rax, 'o'),
			Emit.jcc(E, "${at}_octal"),
			Emit.cmp_imm(Rax, 'b'),
			Emit.jcc(E, "${at}_binary"),
			Emit.jmp("${at}_decimal"),
		],
		radix_run({ label: "${at}_hex", digit: hex_digit }),
		radix_run({ label: "${at}_octal", digit: below(8) }),
		radix_run({ label: "${at}_binary", digit: below(2) }),
		[Emit.mark("${at}_decimal")],
		sign_statements("${at}_sign"),
		[
			Emit.mov(Rcx, R9),
			Emit.minus(Rcx, Rsi),
			Emit.cmp_imm(Rcx, 8),
			Emit.jcc(Ne, "${at}_digits"),
			Emit.load(
				Rax,
				Emit.mem_index({
					base: R10,
					index: Rsi,
					displacement: 8,
				}),
			),
			Emit.imm(Rcx, infinity_word),
			Emit.cmp(Rax, Rcx),
			Emit.jcc(E, valid),
			Emit.mark("${at}_digits"),
			Emit.zero(R11),
		],
		digit_run_statements("${at}_whole"),
		[
			Emit.cmp(Rsi, R9),
			Emit.jcc(Ae, "${at}_mantissa"),
			byte_at(Rax, 0),
			Emit.cmp_imm(Rax, '.'),
			Emit.jcc(Ne, "${at}_mantissa"),
			Emit.plus_imm(Rsi, 1),
		],
		digit_run_statements("${at}_fraction"),
		[
			Emit.mark("${at}_mantissa"),
			Emit.test(R11, R11),
			Emit.jcc(E, not_a_number),
			Emit.cmp(Rsi, R9),
			Emit.jcc(Ae, valid),
			byte_at(Rax, 0),
			lower_case_statement(Rax),
			Emit.cmp_imm(Rax, 'e'),
			Emit.jcc(Ne, not_a_number),
			Emit.plus_imm(Rsi, 1),
			Emit.cmp(Rsi, R9),
			Emit.jcc(Ae, not_a_number),
		],
		sign_statements("${at}_exponent_sign"),
		[Emit.zero(R11)],
		digit_run_statements("${at}_exponent"),
		[
			Emit.test(R11, R11),
			Emit.jcc(E, not_a_number),
			Emit.cmp(Rsi, R9),
			Emit.jcc(Ne, not_a_number),
			Emit.mark(valid),
		],
		RuntimeBuilders.stopping_items("runtime_text_number_of_text"),
		[
			Emit.mark(not_a_number),
			Emit.imm(Rax, not_a_number_bits),
			Emit.ret,
		],
	].join()
}

## `runtime_number_of_value`, by the value's tag.
value_number_items : List(Assembly.Statement)
value_number_items = {
	start = NumberReading.number_of_value
	[
		[Emit.mark(start)],
		RuntimeBuilders.unless_number_items({ reg: Rdi, label: "${start}_other" }),
		[
			Emit.mov(Rax, Rdi),
			Emit.ret,
			Emit.mark("${start}_other"),
			Emit.cmp_imm(Rcx, Boxing.string_tag),
			Emit.jcc(E, NumberReading.number_of_text),
			Emit.cmp_imm(Rcx, Boxing.first_tag),
			Emit.jcc(E, Runtime.to_number),
			Emit.mark("${start}_stop"),
		],
		RuntimeBuilders.stopping_items("runtime_text_number_of_value"),
	].join()
}

## `runtime_parse_int`. The radix is taken into `r8` first, as ToInt32 has
## it (0 for `undefined`, NaN and the infinities); then `r10` is the string
## (unboxed), `rsi` the cursor and `r9` the end, as in `Number`'s routine.
## `r11` says whether a `0x` may set the radix, then counts the digits; the
## value is built in `rax`.
parse_integer_items : List(Assembly.Statement)
parse_integer_items = {
	start = NumberReading.parse_integer
	not_a_number = "${start}_nan"
	[
		[Emit.mark(start), Emit.mov(R8, Rsi)],
		RuntimeBuilders.unless_string_items({ reg: Rdi, label: "${start}_not_text" }),
		[
			Emit.imm(Rcx, Boxing.undefined_bits),
			Emit.cmp(R8, Rcx),
			Emit.jcc(E, "${start}_radix_zero"),
		],
		RuntimeBuilders.unless_number_items({ reg: R8, label: "${start}_bad_radix" }),
		[
			Emit.to_xmm(Xmm0, R8),
			Instruction(Cvttsd2si({ to: R8, from: Xmm0 })),
			Emit.imm(Rcx, 1),
			Emit.shl(Rcx, 63),
			Emit.cmp(R8, Rcx),
			Emit.jcc(Ne, "${start}_radix_wrapped"),
			# The one answer `cvttsd2si` gives past 2^63: NaN and the
			# infinities, whose difference from themselves is NaN, are 0.
			Emit.double_copy(Xmm1, Xmm0),
			Emit.double_difference(Xmm1, Xmm1),
			Instruction(Ucomisd({ left: Xmm1, right: Xmm1 })),
			Emit.jcc(Np, "${start}_bad_radix"),
			Emit.mark("${start}_radix_zero"),
			Emit.zero(R8),
			Emit.jmp("${start}_radix_done"),
			Emit.mark("${start}_radix_wrapped"),
			Instruction(Movsxd({ to: R8, from: R8 })),
			Emit.mark("${start}_radix_done"),
			Emit.mov(R10, Rdi),
		],
		RuntimeBuilders.unboxed_items(R10),
		[Emit.load(R9, Emit.mem(R10, 0)), Emit.zero(Rsi)],
		leading_space_statements({ routine: NumberReading.parse_integer, empty: not_a_number }),
		sign_statements("${start}_sign"),
		[
			# Radix 0 is 10, with a `0x` read; any other outside 2 to 36 is
			# NaN; only 16 reads a `0x`.
			Emit.imm(R11, 1),
			Emit.test(R8, R8),
			Emit.jcc(Ne, "${start}_radix_given"),
			Emit.imm(R8, 10),
			Emit.jmp("${start}_prefix"),
			Emit.mark("${start}_radix_given"),
			Emit.cmp_imm(R8, 2),
			Emit.jcc(L, not_a_number),
			Emit.cmp_imm(R8, 36),
			Emit.jcc(G, not_a_number),
			Emit.cmp_imm(R8, 16),
			Emit.jcc(E, "${start}_prefix"),
			Emit.zero(R11),
			Emit.mark("${start}_prefix"),
			Emit.test(R11, R11),
			Emit.jcc(E, "${start}_digits"),
			Emit.mov(Rcx, R9),
			Emit.minus(Rcx, Rsi),
			Emit.cmp_imm(Rcx, 2),
			Emit.jcc(B, "${start}_digits"),
			byte_at(Rax, 0),
			Emit.cmp_imm(Rax, '0'),
			Emit.jcc(Ne, "${start}_digits"),
			byte_at(Rax, 1),
			lower_case_statement(Rax),
			Emit.cmp_imm(Rax, 'x'),
			Emit.jcc(Ne, "${start}_digits"),
			Emit.plus_imm(Rsi, 2),
			Emit.imm(R8, 16),
			Emit.mark("${start}_digits"),
			Emit.zero(Rax),
			Emit.zero(R11),
			Emit.mark("${start}_digit"),
			Emit.cmp(Rsi, R9),
			Emit.jcc(Ae, "${start}_done"),
			byte_at(Rcx, 0),
			# A digit's value: `0` to `9`, then a letter of either case from
			# 10; any other byte is past every radix.
			Emit.cmp_imm(Rcx, '9'),
			Emit.jcc(A, "${start}_letter"),
			Emit.minus_imm(Rcx, '0'),
			Emit.jmp("${start}_valued"),
			Emit.mark("${start}_letter"),
			lower_case_statement(Rcx),
			Emit.cmp_imm(Rcx, 'a'),
			Emit.jcc(B, "${start}_done"),
			Emit.minus_imm(Rcx, 'a' - 10),
			Emit.mark("${start}_valued"),
			# Unsigned: a byte below `0` is a huge value, past the radix.
			Emit.cmp(Rcx, R8),
			Emit.jcc(Ae, "${start}_done"),
			Instruction(Imul({ to: Rax, from: R8 })),
			Emit.plus(Rax, Rcx),
			Emit.plus_imm(R11, 1),
			Emit.plus_imm(Rsi, 1),
			# At most 2^53 before a digit, so the product stays far below 2^63.
			Emit.imm(Rcx, KavaTypes.exact_double_limit),
			Emit.cmp(Rax, Rcx),
			Emit.jcc(A, "${start}_past"),
			Emit.jmp("${start}_digit"),
			Emit.mark("${start}_done"),
			Emit.test(R11, R11),
			Emit.jcc(E, not_a_number),
		],
		signed_double_return_statements,
		[
			Emit.mark(not_a_number),
			Emit.imm(Rax, not_a_number_bits),
			Emit.ret,
		],
		[Emit.mark("${start}_not_text")],
		RuntimeBuilders.stopping_items("runtime_text_parse_int_text"),
		[Emit.mark("${start}_bad_radix")],
		RuntimeBuilders.stopping_items("runtime_text_parse_int_radix"),
		[Emit.mark("${start}_past")],
		RuntimeBuilders.stopping_items("runtime_text_parse_int_past"),
	].join()
}

## `runtime_is_nan`: `Number` of the value, then NaN's test.
not_a_number_test_items : List(Assembly.Statement)
not_a_number_test_items = [
	Emit.mark(NumberReading.not_a_number_test),
	Emit.call(NumberReading.number_of_value),
	Emit.to_xmm(Xmm0, Rax),
	Instruction(Ucomisd({ left: Xmm0, right: Xmm0 })),
	Emit.imm(Rax, Boxing.false_bits),
	Emit.jcc(Np, "${NumberReading.not_a_number_test}_done"),
	Emit.imm(Rax, Boxing.true_bits),
	Emit.mark("${NumberReading.not_a_number_test}_done"),
	Emit.ret,
]
