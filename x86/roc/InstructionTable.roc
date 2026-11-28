## This module is the x86-64 instruction table: one record, a `Form`, for each
## instruction form X86.roc encodes, as data. A form says its mnemonic, its
## operands, the flags it writes and reads, and its encoding's shape: the
## mandatory prefix, REX.W, the opcode bytes, the ModRM byte and the
## immediate. Nothing here drives the encoder yet. The expects hold the table
## to the code instead: for each form, `X86.instruction_bytes` of a sample
## instruction has exactly the shape the table gives it (`fits`).
##
## A form is one encoding, not one constructor of `X86.Instruction`: `Alu`
## is six forms, one an operation, and `MovRegImm` is two, `mov r64, imm32`
## and `movabs r64, imm64`, chosen by the value. The forms that take a
## condition (`jcc`, `setcc`, `cmovcc`) are one form each, the condition's
## code added to the opcode's last byte.
##
## The table is the first slice of the instruction table; LLVM's TableGen
## files are an oracle for it, never a dependency.
import X86

InstructionTable :: [].{
	Form : {
		mnemonic : Str,
		operands : List(InstructionTable.OperandForm),
		writes : List(InstructionTable.Flag),
		reads : InstructionTable.FlagReads,
		encoding : InstructionTable.Shape,
	}

	## An operand as the manual's tables name it: `r64`, `xmm`, `m64`,
	## `imm8`. `Address` is `lea`'s memory operand, which is never read.
	## `ClCount` is the shift count in `cl`. A register an instruction uses
	## without naming it (`div`'s rdx:rax, `rep movsb`'s rcx, rsi and rdi)
	## is not an operand here.
	OperandForm : [
		Register64,
		Register32,
		Register8,
		Xmm,
		Memory64,
		Memory8,
		Address,
		Immediate8,
		Immediate32,
		Immediate64,
		Rel32,
		ClCount,
	]

	## The flags of RFLAGS the table speaks of: the six status flags and the
	## direction flag, which `rep movsb` reads.
	Flag : [Carry, Parity, Adjust, Zero, Sign, Overflow, Direction]

	## The flags a form reads: a fixed list, or those its condition names
	## (`jcc`, `setcc`, `cmovcc`).
	FlagReads : [Reads(List(InstructionTable.Flag)), ByCondition]

	## An encoding's shape, in the order of its bytes: the mandatory prefix,
	## a REX byte (there when it says anything, and REX.W as `rex_w` says),
	## the opcode, the ModRM byte with any SIB and displacement, and the
	## immediate. `opcode_adds` says what the opcode's last byte carries: a
	## register's low three bits (`push`, `pop`, `movabs`) or a condition's
	## code (`jcc`, `setcc`, `cmovcc`). `modrm`'s `Digit` is an opcode's
	## /digit, its reg field; `RegisterField` is /r, a register there.
	Shape : {
		prefix : List(U8),
		rex_w : [W0, W1],
		opcode : List(U8),
		opcode_adds : [Nothing, RegisterLow3, Condition],
		modrm : [NoModRm, RegisterField, Digit(U8)],
		immediate : [NoImmediate, Imm8, Imm32, Imm64, Rel32],
	}

	## Every form X86.roc encodes, in the order of `X86.Instruction`.
	forms : List(InstructionTable.Form)
	forms = [
		plain({ mnemonic: "mov", operands: [Register64, Register64], encoding: by_register([0x89]) }),
		plain({ mnemonic: "mov", operands: [Register64, Immediate32], encoding: { ..by_digit([0xC7], 0), immediate: Imm32 } }),
		plain({
			mnemonic: "movabs",
			operands: [Register64, Immediate64],
			encoding: { ..opcode_only([0xB8]), opcode_adds: RegisterLow3, immediate: Imm64 },
		}),
		plain({ mnemonic: "mov", operands: [Register64, Memory64], encoding: by_register([0x8B]) }),
		plain({ mnemonic: "mov", operands: [Memory64, Register64], encoding: by_register([0x89]) }),
		plain({ mnemonic: "lea", operands: [Register64, Address], encoding: by_register([0x8D]) }),
	]
		.concat(alu_forms)
		.concat([
			flagging({ mnemonic: "imul", operands: [Register64, Register64], encoding: by_register([0x0F, 0xAF]) }),
			flagging({ mnemonic: "bsr", operands: [Register64, Register64], encoding: by_register([0x0F, 0xBD]) }),
			flagging({ mnemonic: "imul", operands: [Register64], encoding: by_digit([0xF7], 5) }),
			flagging({ mnemonic: "div", operands: [Register64], encoding: by_digit([0xF7], 6) }),
			flagging({ mnemonic: "idiv", operands: [Register64], encoding: by_digit([0xF7], 7) }),
			flagging({ mnemonic: "div", operands: [Register32], encoding: { ..by_digit([0xF7], 6), rex_w: W0 } }),
			plain({ mnemonic: "cqo", operands: [], encoding: opcode_only([0x99]) }),
			flagging({ mnemonic: "neg", operands: [Register64], encoding: by_digit([0xF7], 3) }),
			{
				mnemonic: "setcc",
				operands: [Register8],
				writes: [],
				reads: ByCondition,
				encoding: { ..by_digit([0x0F, 0x90], 0), rex_w: W0, opcode_adds: Condition },
			},
			plain({ mnemonic: "movzx", operands: [Register64, Register8], encoding: by_register([0x0F, 0xB6]) }),
			plain({ mnemonic: "mov", operands: [Memory8, Register8], encoding: { ..by_register([0x88]), rex_w: W0 } }),
			plain({ mnemonic: "movzx", operands: [Register64, Memory8], encoding: by_register([0x0F, 0xB6]) }),
			{
				mnemonic: "rep movsb",
				operands: [],
				writes: [],
				reads: Reads([Direction]),
				encoding: { ..opcode_only([0xA4]), prefix: [0xF3], rex_w: W0 },
			},
			flagging({ mnemonic: "test", operands: [Register64, Register64], encoding: by_register([0x85]) }),
		])
		.concat(shift_forms)
		.concat([
			plain({ mnemonic: "movsxd", operands: [Register64, Register32], encoding: by_register([0x63]) }),
			plain({ mnemonic: "mov", operands: [Register32, Register32], encoding: { ..by_register([0x89]), rex_w: W0 } }),
			plain({ mnemonic: "not", operands: [Register64], encoding: by_digit([0xF7], 2) }),
			plain({
				mnemonic: "push",
				operands: [Register64],
				encoding: { ..opcode_only([0x50]), rex_w: W0, opcode_adds: RegisterLow3 },
			}),
			plain({
				mnemonic: "pop",
				operands: [Register64],
				encoding: { ..opcode_only([0x58]), rex_w: W0, opcode_adds: RegisterLow3 },
			}),
			plain({ mnemonic: "jmp", operands: [Rel32], encoding: relative([0xE9]) }),
			{
				mnemonic: "jcc",
				operands: [Rel32],
				writes: [],
				reads: ByCondition,
				encoding: { ..relative([0x0F, 0x80]), opcode_adds: Condition },
			},
			plain({ mnemonic: "call", operands: [Rel32], encoding: relative([0xE8]) }),
			plain({ mnemonic: "call", operands: [Register64], encoding: { ..by_digit([0xFF], 2), rex_w: W0 } }),
			plain({ mnemonic: "ret", operands: [], encoding: { ..opcode_only([0xC3]), rex_w: W0 } }),
			plain({ mnemonic: "syscall", operands: [], encoding: { ..opcode_only([0x0F, 0x05]), rex_w: W0 } }),
			plain({ mnemonic: "movsd", operands: [Xmm, Xmm], encoding: sse2([0xF2], [0x0F, 0x10]) }),
			{
				mnemonic: "cmovcc",
				operands: [Register64, Register64],
				writes: [],
				reads: ByCondition,
				encoding: { ..by_register([0x0F, 0x40]), opcode_adds: Condition },
			},
			plain({ mnemonic: "movsd", operands: [Xmm, Memory64], encoding: sse2([0xF2], [0x0F, 0x10]) }),
			plain({ mnemonic: "movsd", operands: [Memory64, Xmm], encoding: sse2([0xF2], [0x0F, 0x11]) }),
			plain({ mnemonic: "addsd", operands: [Xmm, Xmm], encoding: sse2([0xF2], [0x0F, 0x58]) }),
			plain({ mnemonic: "subsd", operands: [Xmm, Xmm], encoding: sse2([0xF2], [0x0F, 0x5C]) }),
			plain({ mnemonic: "mulsd", operands: [Xmm, Xmm], encoding: sse2([0xF2], [0x0F, 0x59]) }),
			plain({ mnemonic: "divsd", operands: [Xmm, Xmm], encoding: sse2([0xF2], [0x0F, 0x5E]) }),
			plain({ mnemonic: "sqrtsd", operands: [Xmm, Xmm], encoding: sse2([0xF2], [0x0F, 0x51]) }),
			# ucomisd sets ZF, PF and CF and clears OF, SF and AF.
			flagging({ mnemonic: "ucomisd", operands: [Xmm, Xmm], encoding: sse2([0x66], [0x0F, 0x2E]) }),
			plain({ mnemonic: "cvtsi2sd", operands: [Xmm, Register64], encoding: { ..sse2([0xF2], [0x0F, 0x2A]), rex_w: W1 } }),
			plain({ mnemonic: "cvttsd2si", operands: [Register64, Xmm], encoding: { ..sse2([0xF2], [0x0F, 0x2C]), rex_w: W1 } }),
			plain({ mnemonic: "cvtsi2sd", operands: [Xmm, Register32], encoding: sse2([0xF2], [0x0F, 0x2A]) }),
			plain({ mnemonic: "cvttsd2si", operands: [Register32, Xmm], encoding: sse2([0xF2], [0x0F, 0x2C]) }),
			plain({ mnemonic: "movq", operands: [Xmm, Register64], encoding: { ..sse2([0x66], [0x0F, 0x6E]), rex_w: W1 } }),
			plain({ mnemonic: "movq", operands: [Register64, Xmm], encoding: { ..sse2([0x66], [0x0F, 0x7E]), rex_w: W1 } }),
		])

	## A form's name as the manual writes it, `add r64, imm8`: its mnemonic,
	## then its operands. No two forms share one.
	name : InstructionTable.Form -> Str
	name = |form| {
		operands = Str.join_with(form.operands.map(operand_text), ", ")
		if operands.is_empty() {
			form.mnemonic
		} else {
			"${form.mnemonic} ${operands}"
		}
	}

	## Whether `bytes` are exactly one instruction of `form`'s shape: its
	## prefix, a REX byte whose W bit is `rex_w`'s, its opcode (the last byte
	## plus what `opcode_adds` says), a ModRM byte with its /digit, its SIB
	## and its displacement, register-direct exactly when no operand is in
	## memory, then an immediate of the form's size, and nothing after.
	fits : InstructionTable.Form, List(U8) -> Bool
	fits = |form, bytes| {
		encoding = form.encoding
		prefix_size = encoding.prefix.len()
		after_prefix = bytes.drop_first(prefix_size)
		first = after_prefix.get(0) ?? 0
		has_rex = first >= 0x40 and first <= 0x4F
		rex_byte = if has_rex { first } else { 0x40 }
		rex_size = if has_rex { 1 } else { 0 }
		wide_ok = match encoding.rex_w {
			W1 => rex_byte.bitwise_and(8) == 8
			W0 => rex_byte.bitwise_and(8) == 0
		}
		at_opcode = after_prefix.drop_first(rex_size)
		opcode_size = encoding.opcode.len()
		opcode_ok = opcode_fits({ encoding, got: at_opcode.take_first(opcode_size) })
		after_opcode = at_opcode.drop_first(opcode_size)
		addressing_size = match encoding.modrm {
			NoModRm => Ok(0)
			RegisterField => modrm_size({ form, bytes: after_opcode, digit: NoDigit })
			Digit(digit) => modrm_size({ form, bytes: after_opcode, digit: Is(digit) })
		}
		match addressing_size {
			Ok(size) => {
				whole = prefix_size + rex_size + opcode_size + size + immediate_size(encoding.immediate)
				bytes.take_first(prefix_size) == encoding.prefix and wide_ok and opcode_ok and bytes.len() == whole
			}
			Err(_) => False
		}
	}

	expect {
		names = InstructionTable.forms.map(InstructionTable.name)
		names.len() == 71 and names.all(|one| names.count_if(|other| other == one) == 1)
	}

	# Each form held to the bytes X86.roc makes for one sample of it.
	expect agrees("mov r64, r64", MovRegReg({ to: R8, from: Rax }))
	expect agrees("mov r64, imm32", MovRegImm({ to: R15, value: -1 }))
	expect agrees("movabs r64, imm64", MovRegImm({ to: R10, value: 0x123456789 }))
	expect agrees("mov r64, m64", MovRegMem({ to: Rax, from: at_base(R12, 8) }))
	expect agrees("mov m64, r64", MovMemReg({ to: at_base(Rdi, -8), from: Rsi }))
	expect agrees("lea r64, m", Lea({ to: Rsi, from: Rip(16) }))
	expect agrees("add r64, r64", Alu({ operation: Add, to: Rax, from: Rbx }))
	expect agrees("or r64, r64", Alu({ operation: Or, to: Rax, from: Rcx }))
	expect agrees("and r64, r64", Alu({ operation: And, to: Rax, from: Rcx }))
	expect agrees("sub r64, r64", Alu({ operation: Sub, to: Rcx, from: Rdx }))
	expect agrees("xor r64, r64", Alu({ operation: Xor, to: Rdi, from: Rdi }))
	expect agrees("cmp r64, r64", Alu({ operation: Cmp, to: R8, from: R9 }))
	expect agrees("add r64, imm8", AluImm({ operation: Add, to: Rsp, value: 8 }))
	expect agrees("or r64, imm8", AluImm({ operation: Or, to: Rdx, value: 1 }))
	expect agrees("and r64, imm8", AluImm({ operation: And, to: R9, value: 127 }))
	expect agrees("sub r64, imm8", AluImm({ operation: Sub, to: Rsp, value: -128 }))
	expect agrees("xor r64, imm8", AluImm({ operation: Xor, to: Rbx, value: -1 }))
	expect agrees("cmp r64, imm8", AluImm({ operation: Cmp, to: Rax, value: -1 }))
	expect agrees("add r64, imm32", AluImm({ operation: Add, to: Rax, value: 128 }))
	expect agrees("or r64, imm32", AluImm({ operation: Or, to: Rdx, value: 128 }))
	expect agrees("and r64, imm32", AluImm({ operation: And, to: R11, value: 0x7FFFFFFF }))
	expect agrees("sub r64, imm32", AluImm({ operation: Sub, to: Rsp, value: 4096 }))
	expect agrees("xor r64, imm32", AluImm({ operation: Xor, to: Rbx, value: -129 }))
	expect agrees("cmp r64, imm32", AluImm({ operation: Cmp, to: R14, value: 1000 }))
	expect agrees("imul r64, r64", Imul({ to: R8, from: R15 }))
	expect agrees("bsr r64, r64", Bsr({ to: R9, from: Rax }))
	expect agrees("imul r64", ImulWide(R8))
	expect agrees("div r64", Div(Rcx))
	expect agrees("idiv r64", Idiv(R9))
	expect agrees("div r32", Div32(R9))
	expect agrees("cqo", Cqo)
	expect agrees("neg r64", Neg(R11))
	expect agrees("setcc r8", Setcc({ condition: Np, to: Cl }))
	expect agrees("movzx r64, r8", MovzxByte({ to: R8, from: Dl }))
	expect agrees("mov m8, r8", MovByteStore({ to: at_base(Rsp, 8), from: Al }))
	expect agrees("movzx r64, m8", MovzxByteLoad({ to: Rdx, from: at_index(Rsi, R8, 8) }))
	expect agrees("rep movsb", RepMovsb)
	expect agrees("test r64, r64", Test({ left: R12, right: Rcx }))
	expect agrees("shl r64, imm8", Shift({ operation: Shl, reg: Rax, count: 3 }))
	expect agrees("shr r64, imm8", Shift({ operation: Shr, reg: Rcx, count: 48 }))
	expect agrees("sar r64, imm8", Shift({ operation: Sar, reg: R11, count: 63 }))
	expect agrees("shl r64, cl", ShiftCl({ operation: Shl, reg: Rax }))
	expect agrees("shr r64, cl", ShiftCl({ operation: Shr, reg: R10 }))
	expect agrees("sar r64, cl", ShiftCl({ operation: Sar, reg: Rax }))
	expect agrees("movsxd r64, r32", Movsxd({ to: Rdx, from: R11 }))
	expect agrees("mov r32, r32", Mov32({ to: R9, from: R10 }))
	expect agrees("not r64", Not(R11))
	expect agrees("push r64", Push(R12))
	expect agrees("pop r64", Pop(Rbp))
	expect agrees("jmp rel32", Jmp(-5))
	expect agrees("jcc rel32", Jcc({ condition: G, offset: -6 }))
	expect agrees("call rel32", Call(0))
	expect agrees("call r64", CallReg(R11))
	expect agrees("ret", Ret)
	expect agrees("syscall", Syscall)
	expect agrees("movsd xmm, xmm", MovsdRegReg({ to: Xmm8, from: Xmm1 }))
	expect agrees("cmovcc r64, r64", Cmov({ condition: A, to: R9, from: R10 }))
	expect agrees("movsd xmm, m64", MovsdLoad({ to: Xmm0, from: at_base(Rbp, 0) }))
	expect agrees("movsd m64, xmm", MovsdStore({ to: at_base(Rbx, 200), from: Xmm9 }))
	expect agrees("addsd xmm, xmm", Sse({ operation: Addsd, to: Xmm0, from: Xmm1 }))
	expect agrees("subsd xmm, xmm", Sse({ operation: Subsd, to: Xmm0, from: Xmm1 }))
	expect agrees("mulsd xmm, xmm", Sse({ operation: Mulsd, to: Xmm3, from: Xmm4 }))
	expect agrees("divsd xmm, xmm", Sse({ operation: Divsd, to: Xmm2, from: Xmm15 }))
	expect agrees("sqrtsd xmm, xmm", Sse({ operation: Sqrtsd, to: Xmm1, from: Xmm8 }))
	expect agrees("ucomisd xmm, xmm", Ucomisd({ left: Xmm0, right: Xmm1 }))
	expect agrees("cvtsi2sd xmm, r64", Cvtsi2sd({ to: Xmm9, from: R10 }))
	expect agrees("cvttsd2si r64, xmm", Cvttsd2si({ to: Rax, from: Xmm0 }))
	expect agrees("cvtsi2sd xmm, r32", Cvtsi2sd32({ to: Xmm1, from: Rcx }))
	expect agrees("cvttsd2si r32, xmm", Cvttsd2si32({ to: Rcx, from: Xmm0 }))
	expect agrees("movq xmm, r64", MovqToXmm({ to: Xmm0, from: Rax }))
	expect agrees("movq r64, xmm", MovqFromXmm({ to: R9, from: Xmm10 }))

	# The check refuses bytes of another shape: a missing REX.W, another
	# /digit, a register where memory belongs, a short immediate.
	expect !agrees("div r64", Div32(Rcx))
	expect !agrees("neg r64", Not(Rax))
	expect !agrees("mov r64, m64", MovRegReg({ to: Rax, from: Rbx }))
	expect !agrees("add r64, imm32", AluImm({ operation: Add, to: Rax, value: 1 }))
}

## The six status flags, which every flag-setting form here may write: those
## the manual leaves undefined after it (`imul`'s SF, `div`'s all six) and
## those a shift by `cl` of 0 leaves alone are written too, as far as anything
## that reads them can tell.
status_flags : List(InstructionTable.Flag)
status_flags = [Carry, Parity, Adjust, Zero, Sign, Overflow]

## A form that neither writes nor reads a flag.
plain : {
	mnemonic : Str,
	operands : List(InstructionTable.OperandForm),
	encoding : InstructionTable.Shape,
} -> InstructionTable.Form
plain = |{ mnemonic, operands, encoding }| {
	mnemonic,
	operands,
	writes: [],
	reads: Reads([]),
	encoding,
}

## A form that writes the six status flags and reads none.
flagging : {
	mnemonic : Str,
	operands : List(InstructionTable.OperandForm),
	encoding : InstructionTable.Shape,
} -> InstructionTable.Form
flagging = |{ mnemonic, operands, encoding }| {
	mnemonic,
	operands,
	writes: status_flags,
	reads: Reads([]),
	encoding,
}

## An opcode alone, REX.W set, as `cqo`'s; the others change what they need.
opcode_only : List(U8) -> InstructionTable.Shape
opcode_only = |opcode| {
	prefix: [],
	rex_w: W1,
	opcode,
	opcode_adds: Nothing,
	modrm: NoModRm,
	immediate: NoImmediate,
}

## `opcode /r`, REX.W set.
by_register : List(U8) -> InstructionTable.Shape
by_register = |opcode| { ..opcode_only(opcode), modrm: RegisterField }

## `opcode /digit`, REX.W set.
by_digit : List(U8), U8 -> InstructionTable.Shape
by_digit = |opcode, digit| { ..opcode_only(opcode), modrm: Digit(digit) }

## A jump or a call: the opcode and a rel32.
relative : List(U8) -> InstructionTable.Shape
relative = |opcode| { ..opcode_only(opcode), rex_w: W0, immediate: Rel32 }

## An SSE2 form between doubles: a mandatory prefix, `opcode /r`, no REX.W.
sse2 : List(U8), List(U8) -> InstructionTable.Shape
sse2 = |prefix, opcode| { ..by_register(opcode), prefix, rex_w: W0 }

## The ALU's six operations, each between two registers (`/r`, its opcode
## its /digit times eight plus one), and with an immediate of 8 bits (`83
## /digit`) or 32 (`81 /digit`).
alu_forms : List(InstructionTable.Form)
alu_forms = {
	operations = [("add", 0), ("or", 1), ("and", 4), ("sub", 5), ("xor", 6), ("cmp", 7)]
	registers = operations.map(|(mnemonic, digit)| flagging({ mnemonic, operands: [Register64, Register64], encoding: by_register([digit * 8 + 1]) }))
	bytes = operations.map(|(mnemonic, digit)| flagging({ mnemonic, operands: [Register64, Immediate8], encoding: { ..by_digit([0x83], digit), immediate: Imm8 } }))
	words = operations.map(|(mnemonic, digit)| flagging({ mnemonic, operands: [Register64, Immediate32], encoding: { ..by_digit([0x81], digit), immediate: Imm32 } }))
	registers.concat(bytes).concat(words)
}

## The three shifts, by an immediate (`c1 /digit ib`) and by `cl` (`d3
## /digit`).
shift_forms : List(InstructionTable.Form)
shift_forms = {
	operations = [("shl", 4), ("shr", 5), ("sar", 7)]
	by_count = operations.map(|(mnemonic, digit)| flagging({ mnemonic, operands: [Register64, Immediate8], encoding: { ..by_digit([0xC1], digit), immediate: Imm8 } }))
	by_cl = operations.map(|(mnemonic, digit)| flagging({ mnemonic, operands: [Register64, ClCount], encoding: by_digit([0xD3], digit) }))
	by_count.concat(by_cl)
}

operand_text : InstructionTable.OperandForm -> Str
operand_text = |operand|
	match operand {
		Register64 => "r64"
		Register32 => "r32"
		Register8 => "r8"
		Xmm => "xmm"
		Memory64 => "m64"
		Memory8 => "m8"
		Address => "m"
		Immediate8 => "imm8"
		Immediate32 => "imm32"
		Immediate64 => "imm64"
		Rel32 => "rel32"
		ClCount => "cl"
	}

is_memory : InstructionTable.OperandForm -> Bool
is_memory = |operand|
	match operand {
		Memory64 => True
		Memory8 => True
		Address => True
		_ => False
	}

immediate_size : [NoImmediate, Imm8, Imm32, Imm64, Rel32] -> U64
immediate_size = |immediate|
	match immediate {
		NoImmediate => 0
		Imm8 => 1
		Imm32 => 4
		Imm64 => 8
		Rel32 => 4
	}

## Whether the opcode bytes are the encoding's: all but the last exactly, and
## the last its own plus at most 7 (a register's low bits) or 15 (a
## condition's code), as `opcode_adds` says.
opcode_fits : { encoding : InstructionTable.Shape, got : List(U8) } -> Bool
opcode_fits = |{ encoding, got }| {
	size = encoding.opcode.len()
	if size == 0 or got.len() != size {
		False
	} else {
		leading_ok = got.take_first(size - 1) == encoding.opcode.take_first(size - 1)
		want = encoding.opcode.get(size - 1) ?? 0
		last = got.get(size - 1) ?? 0
		most = match encoding.opcode_adds {
			Nothing => 0
			RegisterLow3 => 7
			Condition => 15
		}
		leading_ok and last >= want and last - want <= most
	}
}

## The size of the ModRM byte with its SIB and displacement, when its mode
## agrees with the form's operands (register-direct exactly when none is in
## memory) and its reg field is the /digit asked for.
modrm_size : {
	form : InstructionTable.Form,
	bytes : List(U8),
	digit : [NoDigit, Is(U8)],
} -> Try(U64, [Mismatch])
modrm_size = |{ form, bytes, digit }| {
	byte = bytes.get(0) ?? 0
	mode = byte.div_trunc_by(64)
	reg = byte.div_trunc_by(8).bitwise_and(7)
	rm = byte.bitwise_and(7)
	digit_ok = match digit {
		NoDigit => True
		Is(wanted) => reg == wanted
	}
	in_memory = form.operands.any(is_memory)
	if bytes.is_empty() or !digit_ok or (mode == 3) == in_memory {
		Err(Mismatch)
	} else if mode == 3 {
		Ok(1)
	} else {
		sib_size = if rm == 4 { 1 } else { 0 }
		sib_base = (bytes.get(1) ?? 0).bitwise_and(7)
		displacement_size =
			if mode == 1 {
				1
			} else if mode == 2 {
				4
			} else if rm == 5 or (rm == 4 and sib_base == 5) {
				4
			} else {
				0
			}
		Ok(1 + sib_size + displacement_size)
	}
}

## Whether the form named `form_name` fits the bytes X86.roc makes for
## `instruction`, for the expects.
agrees : Str, X86.Instruction -> Bool
agrees = |form_name, instruction| {
	form = InstructionTable.forms.find_first(|one| InstructionTable.name(one) == form_name) ?? crash "InstructionTable.agrees: no form ${form_name}"
	InstructionTable.fits(form, X86.instruction_bytes(instruction))
}

at_base : X86.Register, I32 -> X86.Mem
at_base = |base, displacement| Based({ base, index: NoIndex, displacement })

at_index : X86.Register, X86.Register, I32 -> X86.Mem
at_index = |base, index, displacement| Based({
	base,
	index: Scaled({ reg: index, scale: Times1 }),
	displacement,
})
