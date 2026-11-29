## This module holds `runtime_number_shortest`, the text of a finite number
## that is not an integer of at most 2^53 in size, as JavaScript's
## `String(n)` gives it (ECMAScript's Number::toString): the shortest digits
## that read back as the same number, the closest of them to it, with an
## exponent only below 1e-6 or from 1e21 up.
##
## **It is the interpreter's rule, ported.** js/roc/NumberText.roc takes the
## shortest digits from Roc's `F64.to_str` (Ryu) and places the decimal point
## and the exponent by ECMAScript's four cases; this routine places them by
## the same four cases, and finds the same digits by Burger and Dybvig's
## free-format algorithm ("Printing Floating-Point Numbers Quickly and
## Accurately", 1996), the exact one V8's bignum-dtoa uses where Grisu
## gives up. Both answer the shortest digits inside the number's rounding
## interval, its ends in when the significand is even, and of those the
## closest, a tie to the even digit, as Ryu and V8 do.
##
## **The algorithm, exactly, in big integers.** A number is `f` times 2^`e`.
## Four big integers are set so that `r / s` is the number and `m+ / s` and
## `m- / s` the gaps to the halfway points above and below it (a power of
## two's gap below is half its gap above), then `s` is scaled by 10^`k`, `k`
## the estimate of the number's decimal exponent (`floor(log2 v)` times
## log10 2, by 78913 / 2^18, never too high), and raised while `r + m+`
## reaches `s`. Each digit is then `10 r / s`, the remainder kept, until the
## remainder is within `m-` of the bottom or `m+` of the top.
##
## A big integer is 36 limbs of 32 bits, each in 8 bytes, least first: 1,152
## bits, past the 1,085 the largest (the remainder of a subnormal, times 10)
## takes, so a limb's product with a factor below 2^32 and the carry fit 64
## bits with no `adc` or wide `mul`. They live in the routine's frame on the
## machine's stack, with the digits and the text, and the text is copied to a
## string on the heap at the end.
import Assembly
import Emit
import Heap
import X86

NumberShortest :: [].{

	## The routine: the number's bits in `rax` (finite, not 0), its text's
	## string in `rax`. It changes the registers any routine may.
	label : Str
	label = "runtime_number_shortest"

	## Every statement of the routine and of its big integers' routines.
	items : List(Assembly.Statement)
	items = [
		main_items,
		layout_items,
		zero_items,
		times_items,
		power_items,
		set_items,
		sum_items,
		subtract_items,
		compare_items,
	]
		.join()
}

limbs : I64
limbs = 36

big_size : I64
big_size = limbs * 8

# The frame's places, from `rsp`: the four big integers and a fifth for
# sums, the digits, the text, then single values of 8 bytes.
r_at : I64
r_at = 0

s_at : I64
s_at = big_size

plus_at : I64
plus_at = 2 * big_size

minus_at : I64
minus_at = 3 * big_size

sum_at : I64
sum_at = 4 * big_size

digits_at : I64
digits_at = 5 * big_size

text_at : I64
text_at = digits_at + 32

point_at : I64
point_at = text_at + 48

even_at : I64
even_at = point_at + 8

sign_at : I64
sign_at = even_at + 8

significand_at : I64
significand_at = sign_at + 8

unequal_at : I64
unequal_at = significand_at + 8

low_at : I64
low_at = unequal_at + 8

frame_size : I64
frame_size = low_at + 8

zero_label : Str
zero_label = "runtime_shortest_zero"

times_label : Str
times_label = "runtime_shortest_times"

power_label : Str
power_label = "runtime_shortest_power"

set_label : Str
set_label = "runtime_shortest_set"

sum_label : Str
sum_label = "runtime_shortest_sum"

subtract_label : Str
subtract_label = "runtime_shortest_subtract"

compare_label : Str
compare_label = "runtime_shortest_compare"

## `reg` set to the address of the frame's place `at`.
place : X86.Register, I64 -> Assembly.Statement
place = |reg, at| Emit.lea(reg, Emit.mem(Rsp, at))

## The big integer at `at` times the constant `factor`.
times_constant : I64, I64 -> List(Assembly.Statement)
times_constant = |at, factor| [
	place(Rdi, at),
	Emit.imm(Rsi, factor),
	Emit.call(times_label),
]

## The byte `value` written at `rdi`, which moves past it.
byte_items : I64 -> List(Assembly.Statement)
byte_items = |value| [
	Emit.imm(Rax, value),
	Emit.byte_store(Emit.mem(Rdi, 0), Al),
	Emit.plus_imm(Rdi, 1),
]

## `rcx` bytes copied from `rsi` to `rdi`, both moved past them.
copy : Assembly.Statement
copy = Instruction(RepMovsb)

## `rax` set to what decides the high end (`tc2` in Burger and Dybvig):
## the compare of `r + m+` with `s`, plus 1 when the ends are in, so the
## end is reached exactly when `rax` is above 0.
high_items : List(Assembly.Statement)
high_items = [
	place(Rdi, sum_at),
	place(Rsi, r_at),
	place(Rdx, plus_at),
	Emit.call(sum_label),
	place(Rdi, sum_at),
	place(Rsi, s_at),
	Emit.call(compare_label),
	Emit.load(R8, Emit.mem(Rsp, even_at)),
	Emit.plus(Rax, R8),
]

## The digit in `r11` written as the next of the digits, `r10` their count.
digit_items : List(Assembly.Statement)
digit_items = [
	Emit.lea(Rdx, Emit.mem(R11, 48)),
	Emit.byte_store(Emit.mem_index({ base: Rsp, index: R10, displacement: digits_at }), Dl),
	Emit.plus_imm(R10, 1),
]

## The number taken apart, its big integers set and scaled, and its digits
## made into the frame's digits, their count in `r10`.
main_items : List(Assembly.Statement)
main_items = [
	Emit.mark(NumberShortest.label),
	Emit.minus_imm(Rsp, frame_size),
	Emit.mov(Rcx, Rax),
	Emit.shr(Rcx, 63),
	Emit.store(Emit.mem(Rsp, sign_at), Rcx),
	# The biased exponent in rdx, the stored fraction in rcx.
	Emit.mov(Rdx, Rax),
	Emit.shl(Rdx, 1),
	Emit.shr(Rdx, 53),
	Emit.mov(Rcx, Rax),
	Emit.shl(Rcx, 12),
	Emit.shr(Rcx, 12),
	# r9 is 1 when the gap below is half the gap above: a power of two
	# that isn't the least normal.
	Emit.zero(R9),
	Emit.test(Rdx, Rdx),
	Emit.jcc(E, "runtime_shortest_subnormal"),
	Emit.imm(R8, 0x10000000000000),
	Emit.plus(Rcx, R8),
	Emit.cmp(Rcx, R8),
	Emit.jcc(Ne, "runtime_shortest_normal"),
	Emit.cmp_imm(Rdx, 1),
	Emit.jcc(E, "runtime_shortest_normal"),
	Emit.imm(R9, 1),
	Emit.mark("runtime_shortest_normal"),
	Emit.minus_imm(Rdx, 1075),
	Emit.jmp("runtime_shortest_taken_apart"),
	Emit.mark("runtime_shortest_subnormal"),
	Emit.imm(Rdx, -1074),
	Emit.mark("runtime_shortest_taken_apart"),
	# f in rcx, e in rdx.
	Emit.store(Emit.mem(Rsp, significand_at), Rcx),
	Emit.store(Emit.mem(Rsp, unequal_at), R9),
	Emit.mov(R8, Rcx),
	Emit.bit_and_imm(R8, 1),
	Instruction(AluImm({ operation: Xor, to: R8, value: 1 })),
	Emit.store(Emit.mem(Rsp, even_at), R8),
	# k's estimate: floor((e + floor(log2 f)) * 78913 / 2^18).
	Instruction(Bsr({ to: Rax, from: Rcx })),
	Emit.plus(Rax, Rdx),
	Emit.imm(R8, 78913),
	Instruction(Imul({ to: Rax, from: R8 })),
	Instruction(Shift({ operation: Sar, reg: Rax, count: 18 })),
	Emit.store(Emit.mem(Rsp, point_at), Rax),
	# r10 is e when it is at least 0, else 0; r11 is -e when it is below
	# 0, else 0.
	Emit.zero(R10),
	Emit.zero(R11),
	Emit.test(Rdx, Rdx),
	Emit.jcc(S, "runtime_shortest_negative"),
	Emit.mov(R10, Rdx),
	Emit.jmp("runtime_shortest_signed"),
	Emit.mark("runtime_shortest_negative"),
	Emit.mov(R11, Rdx),
	Instruction(Neg(R11)),
	Emit.mark("runtime_shortest_signed"),
	# r = f * 2^(r10 + 1 + u), s = 2^(r11 + 1 + u), m+ = 2^(r10 + u),
	# m- = 2^r10.
	place(Rdi, r_at),
	Emit.load(Rsi, Emit.mem(Rsp, significand_at)),
	Emit.lea(Rdx, Emit.mem(R10, 1)),
	Emit.load(R9, Emit.mem(Rsp, unequal_at)),
	Emit.plus(Rdx, R9),
	Emit.call(set_label),
	place(Rdi, s_at),
	Emit.imm(Rsi, 1),
	Emit.lea(Rdx, Emit.mem(R11, 1)),
	Emit.load(R9, Emit.mem(Rsp, unequal_at)),
	Emit.plus(Rdx, R9),
	Emit.call(set_label),
	place(Rdi, plus_at),
	Emit.imm(Rsi, 1),
	Emit.mov(Rdx, R10),
	Emit.load(R9, Emit.mem(Rsp, unequal_at)),
	Emit.plus(Rdx, R9),
	Emit.call(set_label),
	place(Rdi, minus_at),
	Emit.imm(Rsi, 1),
	Emit.mov(Rdx, R10),
	Emit.call(set_label),
	# Scaled by 10^k: s when k is at least 0, else r, m+ and m-.
	Emit.load(Rax, Emit.mem(Rsp, point_at)),
	Emit.test(Rax, Rax),
	Emit.jcc(S, "runtime_shortest_scale_up"),
	place(Rdi, s_at),
	Emit.mov(Rsi, Rax),
	Emit.call(power_label),
	Emit.jmp("runtime_shortest_fixup"),
	Emit.mark("runtime_shortest_scale_up"),
	Emit.load(R10, Emit.mem(Rsp, point_at)),
	Instruction(Neg(R10)),
	place(Rdi, r_at),
	Emit.mov(Rsi, R10),
	Emit.call(power_label),
	place(Rdi, plus_at),
	Emit.mov(Rsi, R10),
	Emit.call(power_label),
	place(Rdi, minus_at),
	Emit.mov(Rsi, R10),
	Emit.call(power_label),
	# k raised while r + m+ reaches s: the estimate is never too high.
	Emit.mark("runtime_shortest_fixup"),
]
	.concat(high_items)
	.concat(
		[
			Emit.cmp_imm(Rax, 0),
			Emit.jcc(Le, "runtime_shortest_fixed"),
		],
	)
	.concat(times_constant(s_at, 10))
	.concat(
		[
			Emit.load(Rax, Emit.mem(Rsp, point_at)),
			Emit.plus_imm(Rax, 1),
			Emit.store(Emit.mem(Rsp, point_at), Rax),
			Emit.jmp("runtime_shortest_fixup"),
			Emit.mark("runtime_shortest_fixed"),
			Emit.zero(R10),
			Emit.mark("runtime_shortest_next"),
		],
	)
	.concat(times_constant(r_at, 10))
	.concat(times_constant(plus_at, 10))
	.concat(times_constant(minus_at, 10))
	.concat(
		[
			# The digit in r11: s taken from r while r reaches it.
			Emit.zero(R11),
			Emit.mark("runtime_shortest_divide"),
			place(Rdi, r_at),
			place(Rsi, s_at),
			Emit.call(compare_label),
			Emit.cmp_imm(Rax, 0),
			Emit.jcc(L, "runtime_shortest_divided"),
			place(Rdi, r_at),
			place(Rsi, s_at),
			Emit.call(subtract_label),
			Emit.plus_imm(R11, 1),
			Emit.jmp("runtime_shortest_divide"),
			Emit.mark("runtime_shortest_divided"),
			# The low end (tc1) is reached when the compare of r with m-,
			# less 1 when the ends are in, is below 0.
			place(Rdi, r_at),
			place(Rsi, minus_at),
			Emit.call(compare_label),
			Emit.load(R8, Emit.mem(Rsp, even_at)),
			Emit.minus(Rax, R8),
			Emit.store(Emit.mem(Rsp, low_at), Rax),
		],
	)
	.concat(high_items)
	.concat(
		[
			Emit.load(Rcx, Emit.mem(Rsp, low_at)),
			Emit.cmp_imm(Rcx, 0),
			Emit.jcc(L, "runtime_shortest_low"),
			Emit.cmp_imm(Rax, 0),
			Emit.jcc(G, "runtime_shortest_up"),
		],
	)
	.concat(digit_items)
	.concat(
		[
			Emit.jmp("runtime_shortest_next"),
			Emit.mark("runtime_shortest_low"),
			Emit.cmp_imm(Rax, 0),
			Emit.jcc(Le, "runtime_shortest_down"),
			# Both ends: the closer digit, by 2r against s; a tie to the even
			# digit.
			place(Rdi, sum_at),
			place(Rsi, r_at),
			place(Rdx, r_at),
			Emit.call(sum_label),
			place(Rdi, sum_at),
			place(Rsi, s_at),
			Emit.call(compare_label),
			Emit.cmp_imm(Rax, 0),
			Emit.jcc(L, "runtime_shortest_down"),
			Emit.jcc(G, "runtime_shortest_up"),
			Emit.mov(Rax, R11),
			Emit.bit_and_imm(Rax, 1),
			Emit.jcc(E, "runtime_shortest_down"),
			Emit.mark("runtime_shortest_up"),
			Emit.plus_imm(R11, 1),
			Emit.mark("runtime_shortest_down"),
		],
	)
	.concat(digit_items)

## `rcx` zeros written at `rdi`, which moves past them.
zeros_items : Str -> List(Assembly.Statement)
zeros_items = |name| {
	start = "runtime_shortest_zeros_${name}"
	done = "runtime_shortest_zeros_${name}_done"
	[
		Emit.mark(start),
		Emit.test(Rcx, Rcx),
		Emit.jcc(E, done),
	]
		.concat(byte_items(48))
		.concat(
			[
				Emit.minus_imm(Rcx, 1),
				Emit.jmp(start),
				Emit.mark(done),
			],
		)
}

## The digits (`r10` of them) and the point `k` laid out as ECMAScript's
## Number::toString lays them out, js/roc/NumberText.roc's four cases in
## its order, then copied to a string on the heap.
layout_items : List(Assembly.Statement)
layout_items =
	[
		place(Rdi, text_at),
		Emit.load(Rax, Emit.mem(Rsp, sign_at)),
		Emit.test(Rax, Rax),
		Emit.jcc(E, "runtime_shortest_unsigned"),
	]
		.concat(byte_items(45))
		.concat(
			[
				Emit.mark("runtime_shortest_unsigned"),
				Emit.load(R11, Emit.mem(Rsp, point_at)),
				Emit.cmp_imm(R11, 21),
				Emit.jcc(G, "runtime_shortest_exponent"),
				Emit.cmp(R11, R10),
				Emit.jcc(L, "runtime_shortest_inner"),
				# The digits, then k - n zeros.
				place(Rsi, digits_at),
				Emit.mov(Rcx, R10),
				copy,
				Emit.mov(Rcx, R11),
				Emit.minus(Rcx, R10),
			],
		)
		.concat(zeros_items("whole"))
		.concat(
			[
				Emit.jmp("runtime_shortest_made"),
				Emit.mark("runtime_shortest_inner"),
				Emit.cmp_imm(R11, 0),
				Emit.jcc(Le, "runtime_shortest_small"),
				# k digits, the point, the rest.
				place(Rsi, digits_at),
				Emit.mov(Rcx, R11),
				copy,
			],
		)
		.concat(byte_items(46))
		.concat(
			[
				Emit.mov(Rcx, R10),
				Emit.minus(Rcx, R11),
				copy,
				Emit.jmp("runtime_shortest_made"),
				Emit.mark("runtime_shortest_small"),
				Emit.cmp_imm(R11, -6),
				Emit.jcc(Le, "runtime_shortest_exponent"),
			],
		)
		.concat(byte_items(48))
		.concat(byte_items(46))
		.concat([Emit.mov(Rcx, R11), Instruction(Neg(Rcx))])
		.concat(zeros_items("small"))
		.concat(
			[
				place(Rsi, digits_at),
				Emit.mov(Rcx, R10),
				copy,
				Emit.jmp("runtime_shortest_made"),
				# The first digit, the point and the rest when there are
				# more, `e`, the exponent's sign and its digits.
				Emit.mark("runtime_shortest_exponent"),
				place(Rsi, digits_at),
				Emit.imm(Rcx, 1),
				copy,
				Emit.cmp_imm(R10, 1),
				Emit.jcc(E, "runtime_shortest_one_digit"),
			],
		)
		.concat(byte_items(46))
		.concat(
			[
				Emit.mov(Rcx, R10),
				Emit.minus_imm(Rcx, 1),
				copy,
				Emit.mark("runtime_shortest_one_digit"),
			],
		)
		.concat(byte_items(101))
		.concat(
			[
				Emit.mov(Rax, R11),
				Emit.minus_imm(Rax, 1),
				Emit.imm(Rcx, 43),
				Emit.test(Rax, Rax),
				Emit.jcc(Ns, "runtime_shortest_exponent_sign"),
				Emit.imm(Rcx, 45),
				Instruction(Neg(Rax)),
				Emit.mark("runtime_shortest_exponent_sign"),
				Emit.byte_store(Emit.mem(Rdi, 0), Cl),
				Emit.plus_imm(Rdi, 1),
				Emit.imm(R8, 10),
				Emit.cmp_imm(Rax, 100),
				Emit.jcc(B, "runtime_shortest_below_hundred"),
				Emit.zero(Rdx),
				Emit.imm(R9, 100),
				Instruction(Div(R9)),
				Emit.plus_imm(Rax, 48),
				Emit.byte_store(Emit.mem(Rdi, 0), Al),
				Emit.plus_imm(Rdi, 1),
				Emit.mov(Rax, Rdx),
				Emit.jmp("runtime_shortest_tens"),
				Emit.mark("runtime_shortest_below_hundred"),
				Emit.cmp_imm(Rax, 10),
				Emit.jcc(B, "runtime_shortest_ones"),
				Emit.mark("runtime_shortest_tens"),
				Emit.zero(Rdx),
				Instruction(Div(R8)),
				Emit.plus_imm(Rax, 48),
				Emit.byte_store(Emit.mem(Rdi, 0), Al),
				Emit.plus_imm(Rdi, 1),
				Emit.mov(Rax, Rdx),
				Emit.mark("runtime_shortest_ones"),
				Emit.plus_imm(Rax, 48),
				Emit.byte_store(Emit.mem(Rdi, 0), Al),
				Emit.plus_imm(Rdi, 1),
				# The text copied to a string on the heap.
				Emit.mark("runtime_shortest_made"),
				place(Rsi, text_at),
				Emit.mov(Rdx, Rdi),
				Emit.minus(Rdx, Rsi),
				Emit.lea(Rdi, Emit.mem(Rdx, 8)),
				Emit.call(Heap.allocate(String)),
				Emit.store(Emit.mem(Rax, 0), Rdx),
				Emit.lea(Rdi, Emit.mem(Rax, 8)),
				Emit.mov(Rcx, Rdx),
				copy,
				Emit.plus_imm(Rsp, frame_size),
				Emit.ret,
			],
		)

## The big integer at `rdi` set to 0. It changes `rax`, `rcx` and `rdi`.
zero_items : List(Assembly.Statement)
zero_items = [
	Emit.mark(zero_label),
	Emit.zero(Rax),
	Emit.imm(Rcx, limbs),
	Emit.mark("runtime_shortest_zero_limb"),
	Emit.store(Emit.mem(Rdi, 0), Rax),
	Emit.plus_imm(Rdi, 8),
	Emit.minus_imm(Rcx, 1),
	Emit.jcc(Ne, "runtime_shortest_zero_limb"),
	Emit.ret,
]

## The big integer at `rdi` times `rsi`, below 2^32. It changes `rax`,
## `rcx`, `rdi` and `r8`.
times_items : List(Assembly.Statement)
times_items = [
	Emit.mark(times_label),
	Emit.zero(R8),
	Emit.imm(Rcx, limbs),
	Emit.mark("runtime_shortest_times_limb"),
	Emit.load(Rax, Emit.mem(Rdi, 0)),
	Instruction(Imul({ to: Rax, from: Rsi })),
	Emit.plus(Rax, R8),
	Emit.mov(R8, Rax),
	Emit.shr(R8, 32),
	Instruction(Mov32({ to: Rax, from: Rax })),
	Emit.store(Emit.mem(Rdi, 0), Rax),
	Emit.plus_imm(Rdi, 8),
	Emit.minus_imm(Rcx, 1),
	Emit.jcc(Ne, "runtime_shortest_times_limb"),
	Emit.ret,
]

## The big integer at `rdi` times 10^`rsi`, by 10^9 while it can, then by
## 10. It changes `rsi` and what `times` does.
power_items : List(Assembly.Statement)
power_items = [
	Emit.mark(power_label),
	Emit.cmp_imm(Rsi, 9),
	Emit.jcc(L, "runtime_shortest_power_ones"),
	Emit.save(Rdi),
	Emit.save(Rsi),
	Emit.imm(Rsi, 1000000000),
	Emit.call(times_label),
	Emit.restore(Rsi),
	Emit.restore(Rdi),
	Emit.minus_imm(Rsi, 9),
	Emit.jmp(power_label),
	Emit.mark("runtime_shortest_power_ones"),
	Emit.cmp_imm(Rsi, 0),
	Emit.jcc(Le, "runtime_shortest_power_done"),
	Emit.save(Rdi),
	Emit.save(Rsi),
	Emit.imm(Rsi, 10),
	Emit.call(times_label),
	Emit.restore(Rsi),
	Emit.restore(Rdi),
	Emit.minus_imm(Rsi, 1),
	Emit.jmp("runtime_shortest_power_ones"),
	Emit.mark("runtime_shortest_power_done"),
	Emit.ret,
]

## The big integer at `rdi` set to `rsi` (below 2^64) times 2^`rdx`: its
## two halves stored at the limb `rdx / 32`, then the whole times
## 2^(`rdx` mod 32).
set_items : List(Assembly.Statement)
set_items = [
	Emit.mark(set_label),
	Emit.save(Rdi),
	Emit.save(Rsi),
	Emit.save(Rdx),
	Emit.call(zero_label),
	Emit.restore(Rdx),
	Emit.restore(Rsi),
	Emit.restore(Rdi),
	Emit.mov(Rcx, Rdx),
	Emit.shr(Rcx, 5),
	Emit.shl(Rcx, 3),
	Instruction(Mov32({ to: Rax, from: Rsi })),
	Emit.store(Emit.mem_index({ base: Rdi, index: Rcx, displacement: 0 }), Rax),
	Emit.mov(Rax, Rsi),
	Emit.shr(Rax, 32),
	Emit.store(Emit.mem_index({ base: Rdi, index: Rcx, displacement: 8 }), Rax),
	Emit.mov(Rcx, Rdx),
	Emit.bit_and_imm(Rcx, 31),
	Emit.imm(Rsi, 1),
	Instruction(ShiftCl({ operation: Shl, reg: Rsi })),
	Emit.jmp(times_label),
]

## The big integer at `rdi` set to the sum of those at `rsi` and `rdx`. It
## changes `rax`, `rcx`, `rdx`, `rsi`, `rdi`, `r8` and `r9`.
sum_items : List(Assembly.Statement)
sum_items = [
	Emit.mark(sum_label),
	Emit.zero(R8),
	Emit.imm(Rcx, limbs),
	Emit.mark("runtime_shortest_sum_limb"),
	Emit.load(Rax, Emit.mem(Rsi, 0)),
	Emit.load(R9, Emit.mem(Rdx, 0)),
	Emit.plus(Rax, R9),
	Emit.plus(Rax, R8),
	Emit.mov(R8, Rax),
	Emit.shr(R8, 32),
	Instruction(Mov32({ to: Rax, from: Rax })),
	Emit.store(Emit.mem(Rdi, 0), Rax),
	Emit.plus_imm(Rsi, 8),
	Emit.plus_imm(Rdx, 8),
	Emit.plus_imm(Rdi, 8),
	Emit.minus_imm(Rcx, 1),
	Emit.jcc(Ne, "runtime_shortest_sum_limb"),
	Emit.ret,
]

## The big integer at `rsi` taken from the one at `rdi`, which is at least
## it. It changes `rax`, `rcx`, `rsi`, `rdi`, `r8` and `r9`.
subtract_items : List(Assembly.Statement)
subtract_items = [
	Emit.mark(subtract_label),
	Emit.zero(R8),
	Emit.imm(Rcx, limbs),
	Emit.mark("runtime_shortest_subtract_limb"),
	Emit.load(Rax, Emit.mem(Rdi, 0)),
	Emit.load(R9, Emit.mem(Rsi, 0)),
	Emit.minus(Rax, R9),
	Emit.minus(Rax, R8),
	# The borrow is the difference's sign; its low 32 bits are the limb.
	Emit.mov(R8, Rax),
	Emit.shr(R8, 63),
	Instruction(Mov32({ to: Rax, from: Rax })),
	Emit.store(Emit.mem(Rdi, 0), Rax),
	Emit.plus_imm(Rsi, 8),
	Emit.plus_imm(Rdi, 8),
	Emit.minus_imm(Rcx, 1),
	Emit.jcc(Ne, "runtime_shortest_subtract_limb"),
	Emit.ret,
]

## The big integers at `rdi` and `rsi` compared, from the top limb: `rax`
## is -1, 0 or 1 as the first is below, the same as or above the second.
## It changes `rax`, `rcx` and `r8`.
compare_items : List(Assembly.Statement)
compare_items = [
	Emit.mark(compare_label),
	Emit.imm(Rcx, big_size - 8),
	Emit.mark("runtime_shortest_compare_limb"),
	Emit.load(Rax, Emit.mem_index({ base: Rdi, index: Rcx, displacement: 0 })),
	Emit.load(R8, Emit.mem_index({ base: Rsi, index: Rcx, displacement: 0 })),
	Emit.cmp(Rax, R8),
	Emit.jcc(A, "runtime_shortest_above"),
	Emit.jcc(B, "runtime_shortest_below"),
	Emit.minus_imm(Rcx, 8),
	Emit.jcc(Ns, "runtime_shortest_compare_limb"),
	Emit.zero(Rax),
	Emit.ret,
	Emit.mark("runtime_shortest_above"),
	Emit.imm(Rax, 1),
	Emit.ret,
	Emit.mark("runtime_shortest_below"),
	Emit.imm(Rax, -1),
	Emit.ret,
]
