## This module keeps a function's busiest places of the frame in registers.
## The lowering moves every value through the frame, an instruction at a
## time, so a loop's variables and the bytecode's stack places are stored
## and loaded back again and again, each load waiting for its store.
## `promote_statements` takes one function's statements and renames each of
## its four busiest places at `rbp` to a register of its own (`r9`, `r10`,
## `r11`, which no lowered instruction uses, only the runtime's routines,
## and `rbx`, which only a function that captures cells uses, for its
## closure record): a load of the place becomes a move from the register, a
## store a move to it.
##
## **THE RULE, KEPT CONSERVATIVE.** A place is renamed only when every
## instruction that names it is one of the four plain moves (`mov` to or
## from a general register, `movsd` to or from an xmm register), with no
## index, so nothing takes its address or reads a byte of it. A function is
## renamed only when it has a loop, or calls no function of the program (a
## leaf, such as the Nibble machine's `step`, whose few loads and stores of
## its places outnumber the saves), so recursive fib, which has neither,
## pays nothing for it; when nothing in it names `rbp` but as such a place's base;
## and a spare register the function names itself (`rbx` in a function that
## captures cells) is left to it, the places going to the others. The caller
## (`Lowering.code_walk`) renames nothing in a program with a `try`: a throw
## a handler catches would skip the restores below, and the handler's
## function would carry on with its caller's registers spoiled. With no
## `try`, a throw ends the program, and so does every way out of a function
## but its `ret`.
##
## **LOOP-CARRIED PLACES FIRST.** The places renamed are chosen by how
## many plain moves name them, but a place an innermost loop carries from
## one time round to the next comes before any that it doesn't
## (`loop_carried`): between a label and a jump back to it, with no other
## loop inside, a place whose first plain move is a load and which is also
## stored there, such as a counter or a carry. (An outer loop's are left to
## the counts: they would take the inner loop's registers, which the fourteen
## race's `main` showed.) Its
## store and the next time round's load are a chain through memory that
## the loop waits on and Forwarding can't take out, since it forgets at the
## loop's label; a bytecode stack place, named more often, is stored before
## it is loaded each time round, and Forwarding already makes most of its
## loads register moves. In the fib race's addInto this keeps `i` and
## `carry` in registers, with the two busiest stack places.
##
## **PLACES OF DOUBLES IN XMM REGISTERS.** A place most of whose plain
## moves are `movsd`s (the lowering copies a number through `xmm0`) holds a
## double, and goes to one of the twelve spare xmm registers,
## `InstructionTable.spare_xmm_registers` (`xmm4` to `xmm15`), which neither
## the lowering nor the runtime's routines name; so does a place the general
## registers had no room for that holds a double some of the time. A call
## changes no spare xmm register (`InstructionTable.xmm_spoiled`), so none is
## stored around one: the function saves the ones it uses below its frame
## and puts them back, as it does its general ones.
##
## **WHAT THE FRAME STILL HOLDS.** Around an instruction that spoils a
## register holding a place, as InstructionTable.roc's form of it says
## (`implicit`'s writes, `InstructionTable.form_of`), that register is
## stored to its place before and loaded back after. A call (a routine of
## the runtime, a function of the program, through a value too) spoils all
## four, by the calling convention (`calling`), so the callee may use them
## freely and a routine that reads the frame through a call (none does)
## would still see it; `syscall` spoils `r11` alone, so only its place is
## stored and loaded around one. (Every `syscall` today is in a routine of
## the runtime, which is never renamed.) The function saves the registers
## it uses below its frame at its entries and puts them back before its
## `ret`, so a routine of the runtime
## that holds one across a call of the program's code (a callback) gets it
## back as it was.
import Assembly
import InstructionTable
import Moves
import RuntimeCode
import X86

Registers :: [].{

	## One function's statements, its busiest places at `rbp` kept in
	## registers, with its frame of `frame_bytes` made room below for the
	## registers it saves; the statements as they are when the rule above
	## keeps it from renaming any.
	promote_statements : {
		statements : List(Assembly.Statement),
		frame_bytes : U64,
		worth_renaming : Bool,
		cold : Set(Str),
	} -> List(Assembly.Statement)
	promote_statements = |{ statements, frame_bytes, worth_renaming, cold }| {
		if !worth_renaming {
			return statements
		}
		var $counts = Dict.empty()
		var $barred = []
		# The spare registers the function names itself, which it keeps.
		var $named_spares = []
		var $named_units = 0
		for statement in statements {
			match statement {
				Instruction(instruction) => {
					named_here = registers_named(instruction).keep_if(is_spare)
					$named_spares = $named_spares.concat(named_here)
					$named_units = U32.bitwise_or($named_units, units_named(instruction))
					match plain_place(instruction) {
						Ok(displacement) => {
							$counts = $counts.insert(displacement, {})
						}
						Err(NotPlain) =>
							for mem in mems_named(instruction) {
								match mem {
									Based({ base: Rbp, index: _, displacement }) => {
										$barred = $barred.append(displacement)
									}
									_ => {}
								}
							}
					}
					names_frame = direct_registers(instruction).any(is_frame_pointer)
					if names_frame and !is_frame_making(instruction) {
						return statements
					}
				}
				_ => {}
			}
		}
		same = |one, other| X86.register_index(one) == X86.register_index(other)
		free = spare_registers.drop_if(|spare| $named_spares.any(|named| same(named, spare)))
		free_xmm = InstructionTable.spare_xmm_registers.drop_if(
			|xmm| U32.bitwise_and($named_units, Moves.xmm_bit(xmm)) != 0,
		)
		hot = hot_statements(statements, cold)
		counted = hot_counts(hot)
		carried = loop_carried(hot)
		eligible =
			$counts
				.keys()
				.keep_if(
					|displacement| hot_count(
						counted,
						displacement,
					).all >= 4 and displacement < 0 and !$barred.contains(displacement),
				)
				.sort_with(|one, other| busier(counted, { carried, one, other }))
		of_doubles = |displacement| is_double_place(hot_count(counted, displacement))
		generals = eligible.drop_if(of_doubles)
		chosen =
			generals
				.take_first(free.len())
				.map_with_index(
					|displacement, at| {
						register =
							free.get(at)
								?? crash "Registers.promote_statements: a spare register"
						{ displacement, register }
					},
				)
		# A place the general registers had no room for, which holds a double
		# some of the time, comes after the places of doubles.
		overflow = generals.drop_first(free.len()).keep_if(
			|displacement| hot_count(counted, displacement).doubles > 0,
		)
		doubles =
			eligible
				.keep_if(of_doubles)
				.concat(overflow)
				.take_first(free_xmm.len())
				.map_with_index(
					|displacement, at| {
						xmm =
							free_xmm.get(at)
								?? crash "Registers.promote_statements: a spare xmm register"
						{ displacement, xmm }
					},
				)
		if chosen.is_empty() and doubles.is_empty() {
			return statements
		}
		save_at = |at| place((0 - frame_bytes.to_i32_wrap()) - 8 * (at.to_i32_wrap() + 1))
		saves =
			chosen
				.map_with_index(
					|{ displacement: _, register }, at| {
						save = save_at(at)
						{
							store: Assembly.Statement.Instruction(
								MovMemReg({ to: save, from: register }),
							),
							load: Assembly.Statement.Instruction(
								MovRegMem({ to: register, from: save }),
							),
						}
					},
				)
				.concat(
					doubles.map_with_index(
						|{ displacement: _, xmm }, at| {
							save = save_at(chosen.len() + at)
							{
								store: Assembly.Statement.Instruction(
									MovsdStore({ to: save, from: xmm }),
								),
								load: Assembly.Statement.Instruction(
									MovsdLoad({ to: xmm, from: save }),
								),
							}
						},
					),
				)
		held = { chosen, doubles }
		var $out = List.with_capacity(statements.len())
		var $after_frame_pointer = False
		for statement in statements {
			made_frame = $after_frame_pointer
			$after_frame_pointer = match statement {
				Instruction(MovRegReg({ to: Rbp, from: Rsp })) => True
				_ => False
			}
			match statement {
				Instruction(AluImm({ operation: Sub, to: Rsp, value })) if made_frame => {
					grown = AluImm({
						operation: Sub,
						to: Rsp,
						value: value + 8 * saves.len().to_i32_wrap(),
					})
					$out = $out.append(Instruction(grown)).concat(saves.map(|save| save.store))
				}
				Instruction(MovRegReg({ to: Rsp, from: Rbp })) => {
					$out = $out.concat(saves.map(|save| save.load)).append(statement)
				}
				CallTo(_) => {
					kept = spills(InstructionTable.form_of(Call(0)), held)
					$out = $out.concat(kept_around_statements(statement, kept))
				}
				Instruction(instruction) => {
					renamed = Instruction(rename_place(instruction, held))
					kept = spills(InstructionTable.form_of(instruction), held)
					$out = $out.concat(kept_around_statements(renamed, kept))
				}
				_ => {
					$out = $out.append(statement)
				}
			}
		}
		$out
	}
}

## The places a function keeps in registers: `chosen` in general ones,
## `doubles` in xmm ones.
Promoted : {
	chosen : List({ displacement : I32, register : X86.Register }),
	doubles : List({ displacement : I32, xmm : X86.Xmm }),
}

## How many plain moves name each place in the hot statements, and how many
## of them are `movsd`s.
Counts : { all : U64, doubles : U64 }

## Each place's `Counts` in the statements.
hot_counts : List(Assembly.Statement) -> Dict(I32, Counts)
hot_counts = |statements| {
	var $counted = Dict.empty()
	for statement in statements {
		match statement {
			Instruction(instruction) =>
				match plain_place(instruction) {
					Ok(displacement) => {
						before = $counted.get(displacement) ?? { all: 0, doubles: 0 }
						moved = match instruction {
							MovsdLoad(_) | MovsdStore(_) => 1
							_ => 0
						}
						$counted = $counted.insert(
							displacement,
							{ all: before.all + 1, doubles: before.doubles + moved },
						)
					}
					Err(NotPlain) => {}
				}
			_ => {}
		}
	}
	$counted
}

## Whether a place holds a double more often than not, by its plain moves:
## most of them are `movsd`s, so an xmm register holds it with fewer `movq`s
## than a general one would.
is_double_place : Counts -> Bool
is_double_place = |{ all, doubles }| doubles * 2 > all

## Which of two places comes first for a register: one an innermost loop
## carries before one it doesn't, then the busier.
busier : Dict(I32, Counts),
{
	carried : Set(I32),
	one : I32,
	other : I32,
} -> [Before, After, Same]
busier = |counted, { carried, one, other }| {
	one_carried = carried.contains(one)
	other_carried = carried.contains(other)
	one_count = hot_count(counted, one).all
	other_count = hot_count(counted, other).all
	if one_carried and !other_carried {
		Before
	} else if other_carried and !one_carried {
		After
	} else if one_count > other_count {
		Before
	} else if one_count < other_count {
		After
	} else {
		Same
	}
}

## The registers an instruction names, as `Moves.accesses`' bits; none for
## one `accesses` can't say (a call names no xmm register).
units_named : X86.Instruction -> U32
units_named = |instruction|
	match Moves.accesses(instruction) {
		Ok({ reads, writes }) => U32.bitwise_or(reads, writes)
		Err(Opaque) => 0
	}

## The promoted places whose registers the form writes besides its operands
## (`implicit`, and `InstructionTable.xmm_spoiled` for the xmm ones): those
## it spoils, each as its store before and its load after.
spills : InstructionTable.Form,
Promoted -> List(
	{ store : Assembly.Statement, load : Assembly.Statement },
)
spills = |form, { chosen, doubles }| {
	general = spoiled_places(form, chosen).map(
		|{ displacement, register }| {
			store: Assembly.Statement.Instruction(
				MovMemReg({ to: place(displacement), from: register }),
			),
			load: Assembly.Statement.Instruction(
				MovRegMem({ to: register, from: place(displacement) }),
			),
		},
	)
	written = InstructionTable.xmm_spoiled(form)
	in_xmm = doubles
		.keep_if(
			|
				{ displacement: _, xmm },
			| written.any(|one| X86.xmm_index(one) == X86.xmm_index(xmm)),
		)
		.map(
			|{ displacement, xmm }| {
				store: Assembly.Statement.Instruction(
					MovsdStore({ to: place(displacement), from: xmm }),
				),
				load: Assembly.Statement.Instruction(
					MovsdLoad({ to: xmm, from: place(displacement) }),
				),
			},
		)
	general.concat(in_xmm)
}

## The chosen places whose registers the form writes besides its operands
## (`implicit`): those it spoils.
spoiled_places : InstructionTable.Form,
List(
	{ displacement : I32, register : X86.Register },
) -> List({ displacement : I32, register : X86.Register })
spoiled_places = |form, chosen|
	chosen.keep_if(
		|{ displacement: _, register }|
			form.implicit.writes.any(
				|written| X86.register_index(written) == X86.register_index(register),
			),
	)

## The statement with each spoiled place's register stored to the place
## before it and loaded back after.
kept_around_statements : Assembly.Statement,
List(
	{ store : Assembly.Statement, load : Assembly.Statement },
) -> List(Assembly.Statement)
kept_around_statements = |statement, places|
	places.map(|kept| kept.store).append(statement).concat(places.map(|kept| kept.load))

## The statements but those of the places in `cold` (a versioned loop's
## generic copy, which runs only once a guard or a side exit sends it there),
## each place's statements running from its label to the next place's.
## Only these are counted, and only their loops' places are carried, so a
## versioned loop's fast copy takes the registers its generic copy would
## otherwise share. The renaming itself covers every statement.
hot_statements : List(Assembly.Statement), Set(Str) -> List(Assembly.Statement)
hot_statements = |statements, cold| {
	if cold.is_empty() {
		return statements
	}
	var $out = List.with_capacity(statements.len())
	var $cold = False
	for statement in statements {
		match statement {
			Mark(label) if is_place_mark(label) => {
				$cold = cold.contains(label)
			}
			_ => {}
		}
		if !$cold {
			$out = $out.append(statement)
		}
	}
	$out
}

## How many plain moves name a place in the hot statements: none for a
## place only cold code names.
hot_count : Dict(I32, Counts), I32 -> Counts
hot_count = |counted, displacement|
	match counted.get(displacement) {
		Ok(count) => count
		Err(_) => { all: 0, doubles: 0 }
	}

## Whether a label is a bytecode instruction's own place, `code_<f>_<n>`,
## with no piece after it.
is_place_mark : Str -> Bool
is_place_mark = |label| {
	parts = label.split_on("_")
	match parts {
		["code", code_text, place_text] =>
			U64.from_str(code_text).is_ok() and U64.from_str(place_text).is_ok()
		_ => False
	}
}

## The places an innermost loop carries from one time round to the next:
## between a label and a jump back to it, with no other loop inside, a place
## whose first plain move there is a load, and which is also stored there.
## Its store and its load the next time round are a chain through memory
## that no forwarding inside one time round removes, so it is kept in a
## register before any busier place. An outer loop's are left to the
## counts: what it carries round moves once a time round of its inner loop,
## and would take an inner loop's registers.
loop_carried : List(Assembly.Statement) -> Set(I32)
loop_carried = |statements| {
	var $marks = Dict.empty()
	var $loops = []
	var $at = 0
	for statement in statements {
		at = $at
		$at = $at + 1
		match statement {
			Mark(label) => {
				$marks = $marks.insert(label, at)
			}
			JmpTo(label) | JccTo({ condition: _, label }) =>
				match $marks.get(label) {
					Ok(head) => {
						$loops = $loops.append({ head, back: at })
					}
					Err(_) => {}
				}
			_ => {}
		}
	}
	holds = |outer, inner| outer.head < inner.head and inner.back < outer.back
	innermost = $loops.drop_if(|outer| $loops.any(|inner| holds(outer, inner)))
	var $carried = Set.empty()
	for { head, back } in innermost {
		body_statements = statements.sublist({ start: head, len: back - head })
		$carried = $carried.union(carried_between(body_statements))
	}
	$carried
}

## The places of a loop's body, in order, that are loaded before they are
## first stored, and stored too.
carried_between : List(Assembly.Statement) -> Set(I32)
carried_between = |body_statements| {
	var $loaded_first = Set.empty()
	var $stored = Set.empty()
	for statement in body_statements {
		match statement {
			Instruction(instruction) =>
				match plain_place(instruction) {
					Ok(displacement) =>
						match instruction {
							MovMemReg(_) | MovsdStore(_) => {
								$stored = $stored.insert(displacement)
							}
							_ =>
								if !$stored.contains(displacement) {
									$loaded_first = $loaded_first.insert(displacement)
								}
						}
					Err(NotPlain) => {}
				}
			_ => {}
		}
	}
	$loaded_first.intersection($stored)
}

## The registers a function's places may be kept in.
spare_registers : List(X86.Register)
spare_registers = [R9, R10, R11, Rbx]

## Whether a register is one of the spare ones.
is_spare : X86.Register -> Bool
is_spare = |register|
	spare_registers.any(|one| X86.register_index(one) == X86.register_index(register))

## Whether a register is `rbp`, the frame's.
is_frame_pointer : X86.Register -> Bool
is_frame_pointer = |register| X86.register_index(register) == X86.register_index(Rbp)

## Whether `promoted` makes of `statements` the code of `expected`, for the
## expects.
promotes_to : List(Assembly.Statement), List(Assembly.Statement) -> Bool
promotes_to = |statements, expected|
	Assembly.assemble(
		Registers.promote_statements({
			statements,
			frame_bytes: 16,
			worth_renaming: True,
			cold: Set.empty(),
		}),
	)
		== Assembly.assemble(expected)

## The place at `displacement` from `rbp`.
place : I32 -> X86.Mem
place = |displacement| Based({ base: Rbp, index: NoIndex, displacement })

## The instructions that make a frame and take it down, which name `rbp` as
## a register and are left as they are.
is_frame_making : X86.Instruction -> Bool
is_frame_making = |instruction|
	match instruction {
		Push(Rbp) | Pop(Rbp) => True
		MovRegReg({ to: Rbp, from: Rsp }) | MovRegReg({ to: Rsp, from: Rbp }) => True
		_ => False
	}

## The displacement of the place at `rbp` that one of the four plain moves
## loads or stores.
plain_place : X86.Instruction -> Try(I32, [NotPlain])
plain_place = |instruction|
	match instruction {
		MovRegMem(
			{ to: _, from: Based({ base: Rbp, index: NoIndex, displacement }) },
		) => Ok(displacement)
		MovMemReg(
			{ to: Based({ base: Rbp, index: NoIndex, displacement }), from: _ },
		) => Ok(displacement)
		MovsdLoad(
			{ to: _, from: Based({ base: Rbp, index: NoIndex, displacement }) },
		) => Ok(displacement)
		MovsdStore(
			{ to: Based({ base: Rbp, index: NoIndex, displacement }), from: _ },
		) => Ok(displacement)
		_ => Err(NotPlain)
	}

## The instruction with each plain move of a held place made a move to or
## from its register.
rename_place : X86.Instruction, Promoted -> X86.Instruction
rename_place = |instruction, { chosen, doubles }|
	match plain_place(instruction) {
		Ok(displacement) =>
			match chosen.find_first(|pick| pick.displacement == displacement) {
				Ok({ displacement: _, register }) =>
					match instruction {
						MovRegMem({ to, from: _ }) => MovRegReg({ to, from: register })
						MovMemReg({ to: _, from }) => MovRegReg({ to: register, from })
						MovsdLoad({ to, from: _ }) => MovqToXmm({ to, from: register })
						MovsdStore({ to: _, from }) => MovqFromXmm({ to: register, from })
						_ => instruction
					}
				Err(_) =>
					match doubles.find_first(|pick| pick.displacement == displacement) {
						Ok({ displacement: _, xmm }) =>
							match instruction {
								MovRegMem({ to, from: _ }) => MovqFromXmm({ to, from: xmm })
								MovMemReg({ to: _, from }) => MovqToXmm({ to: xmm, from })
								MovsdLoad({ to, from: _ }) => MovsdRegReg({ to, from: xmm })
								MovsdStore({ to: _, from }) => MovsdRegReg({ to: xmm, from })
								_ => instruction
							}
						Err(_) => instruction
					}
			}
		Err(NotPlain) => instruction
	}

## The memory operands an instruction names.
mems_named : X86.Instruction -> List(X86.Mem)
mems_named = |instruction|
	match instruction {
		MovRegMem({ to: _, from }) | Lea({ to: _, from }) | MovzxByteLoad({ to: _, from }) => [from]
		MovsdLoad({ to: _, from }) | SseMem({ operation: _, to: _, from }) => [from]
		MovMemReg({ to, from: _ })
		| MovByteStore({ to, from: _ })
		| MovsdStore({ to, from: _ }) => [to]
		_ => []
	}

## The general registers an instruction names, its memory operands' bases
## and indexes among them. (`RepMovsb`, `Div`, `Cqo` and the like name
## others by their nature, none of them `rbp` or a spare one.)
registers_named : X86.Instruction -> List(X86.Register)
registers_named = |instruction| {
	based = mems_named(instruction).join_map(
		|mem|
			match mem {
				Based(
					{
						base,
						index: Scaled({ reg, scale: _ }),
						displacement: _,
					},
				) => [base, reg]
				Based({ base, index: NoIndex, displacement: _ }) => [base]
				Rip(_) => []
			},
	)
	direct_registers(instruction).concat(based)
}

## The general registers an instruction names as operands of their own, not
## as a memory operand's base or index.
direct_registers : X86.Instruction -> List(X86.Register)
direct_registers = |instruction|
	match instruction {
		MovRegReg({ to, from }) | Alu({ operation: _, to, from }) | Imul({ to, from }) => [to, from]
		Bsr({ to, from }) | Movsxd({ to, from }) | Mov32({ to, from }) => [to, from]
		Cmov({ condition: _, to, from }) => [to, from]
		MovRegImm({ to, value: _ }) | AluImm({ operation: _, to, value: _ }) => [to]
		MovRegMem({ to, from: _ }) | Lea({ to, from: _ }) | MovzxByteLoad({ to, from: _ }) => [to]
		MovMemReg({ to: _, from }) => [from]
		MovzxByte({ to, from: _ })
		| Cvttsd2si({ to, from: _ })
		| Cvttsd2si32({ to, from: _ })
		| MovqFromXmm({ to, from: _ }) => [to]
		Cvtsi2sd({ to: _, from })
		| Cvtsi2sd32({ to: _, from })
		| MovqToXmm({ to: _, from }) => [from]
		Div(register) | Div32(register) | Idiv(register) | ImulWide(register) => [register]
		Neg(register) | Not(register) => [register]
		Push(register) | Pop(register) | CallReg(register) => [register]
		Test({ left, right }) => [left, right]
		Shift({ operation: _, reg, count: _ }) | ShiftCl({ operation: _, reg }) => [reg]
		_ => []
	}

expect {
	# A loop's place loaded and stored often is kept in r9, spilled around a
	# call, and r9 is saved below the frame and put back before the `ret`.
	slot = place(-8)
	body = [
		Assembly.Statement.Instruction(Push(Rbp)),
		Instruction(MovRegReg({ to: Rbp, from: Rsp })),
		Instruction(
			AluImm({
				operation: Sub,
				to: Rsp,
				value: 16,
			}),
		),
		Instruction(MovMemReg({ to: slot, from: Rax })),
		Instruction(MovRegMem({ to: Rcx, from: slot })),
		Instruction(MovsdLoad({ to: Xmm0, from: slot })),
		Instruction(MovsdStore({ to: slot, from: Xmm0 })),
		CallTo("routine"),
		Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
		Instruction(Ret),
	]
	save = place(-24)
	expected = [
		Assembly.Statement.Instruction(Push(Rbp)),
		Instruction(MovRegReg({ to: Rbp, from: Rsp })),
		Instruction(
			AluImm({
				operation: Sub,
				to: Rsp,
				value: 24,
			}),
		),
		Instruction(MovMemReg({ to: save, from: R9 })),
		Instruction(MovRegReg({ to: R9, from: Rax })),
		Instruction(MovRegReg({ to: Rcx, from: R9 })),
		Instruction(MovqToXmm({ to: Xmm0, from: R9 })),
		Instruction(MovqFromXmm({ to: R9, from: Xmm0 })),
		Instruction(MovMemReg({ to: slot, from: R9 })),
		CallTo("routine"),
		Instruction(MovRegMem({ to: R9, from: slot })),
		Instruction(MovRegMem({ to: R9, from: save })),
		Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
		Instruction(Ret),
	]
	promotes_to(body, expected)
}

expect {
	# A place moved by `movsd`s is kept in xmm4, saved below the frame by a
	# `movsd` and put back before the `ret`, and kept across a call, which
	# changes no spare xmm register (InstructionTable.xmm_spoiled).
	slot = place(-8)
	frame = [
		Assembly.Statement.Instruction(Push(Rbp)),
		Instruction(MovRegReg({ to: Rbp, from: Rsp })),
	]
	exit = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
		Instruction(Ret),
	]
	body = frame
		.concat([
			Instruction(
				AluImm({
					operation: Sub,
					to: Rsp,
					value: 16,
				}),
			),
			Instruction(MovsdStore({ to: slot, from: Xmm0 })),
			Instruction(MovsdLoad({ to: Xmm1, from: slot })),
			Instruction(MovsdLoad({ to: Xmm0, from: slot })),
			Instruction(MovsdStore({ to: slot, from: Xmm1 })),
			CallTo("routine"),
		])
		.concat(exit)
	save = place(-24)
	expected = frame
		.concat([
			Instruction(
				AluImm({
					operation: Sub,
					to: Rsp,
					value: 24,
				}),
			),
			Instruction(MovsdStore({ to: save, from: Xmm4 })),
			Instruction(MovsdRegReg({ to: Xmm4, from: Xmm0 })),
			Instruction(MovsdRegReg({ to: Xmm1, from: Xmm4 })),
			Instruction(MovsdRegReg({ to: Xmm0, from: Xmm4 })),
			Instruction(MovsdRegReg({ to: Xmm4, from: Xmm1 })),
			CallTo("routine"),
			Instruction(MovsdLoad({ to: Xmm4, from: save })),
		])
		.concat(exit)
	promotes_to(body, expected)
}

# InstructionTable's forms against the rule: no form reads a spare
# register or `rbp` besides its operands, or writes `rbp`, so what spoils a
# place's register is an implicit write, which `kept_around_statements`
# covers; and a call, either form, spoils all four, by the convention.
expect InstructionTable.forms.all(
	|form|
		!form.implicit.reads.any(|one| is_spare(one) or is_frame_pointer(one))
			and !form.implicit.writes.any(is_frame_pointer),
)
expect [Call(0), CallReg(Rax)].all(
	|call| spoiled_places(
		InstructionTable.form_of(call),
		spare_registers.map(|register| { displacement: 0, register }),
	).len()
		== spare_registers.len(),
)

# The runtime's routines name no spare xmm register, so a place kept in
# one is never spoiled by a routine (InstructionTable.xmm_spoiled), but to
# keep it: the collector pushes every xmm register through `rax` and pops
# each back.
expect RuntimeCode.items.all(
	|statement|
		match statement {
			Instruction(MovqFromXmm({ to: Rax, from: _ }))
			| Instruction(MovqToXmm({ to: _, from: Rax })) => True
			Instruction(instruction) => InstructionTable.spare_xmm_registers.all(
				|xmm| U32.bitwise_and(units_named(instruction), Moves.xmm_bit(xmm)) == 0,
			)
			_ => True
		},
)

# No routine reads an xmm register a call left (Moves' `read_before_call`):
# after each call in the runtime, and from the start of each routine a call
# names, each working xmm register is written before it is read, along the
# straight run that follows. (`cvtsi2sd` and a `movsd` between registers
# merge into their destination's upper half, which no code reads, so they
# write it. The routines that keep every register read each one only to put
# it back.)
expect {
	statements = RuntimeCode.items
	var $called = Set.empty()
	for statement in statements {
		match statement {
			CallTo(label) => {
				$called = $called.insert(label)
			}
			_ => {}
		}
	}
	var $starts = []
	for (statement, at) in statements.map_with_index(|statement, at| (statement, at)) {
		match statement {
			CallTo(_) | Instruction(Call(_)) | Instruction(CallReg(_)) => {
				$starts = $starts.append(at + 1)
			}
			Mark(label) if $called.contains(label) and !keepers.contains(label) => {
				$starts = $starts.append(at + 1)
			}
			_ => {}
		}
	}
	$starts.all(|start| !working_xmm_read_first(statements.drop_first(start)))
}

expect {
	# Three places in registers around a `syscall`: only r11's is stored
	# before it and loaded back after, since `syscall` spoils r11 alone.
	load = |displacement| Assembly.Statement.Instruction(
		MovRegMem({ to: Rcx, from: place(displacement) }),
	)
	body = [-8, -16, -24].join_map(|displacement| List.repeat(load(displacement), 4))
	statements = [
		Assembly.Statement.Instruction(Push(Rbp)),
		Instruction(MovRegReg({ to: Rbp, from: Rsp })),
		Instruction(
			AluImm({
				operation: Sub,
				to: Rsp,
				value: 32,
			}),
		),
	]
		.concat(body)
		.append(Instruction(Syscall))
		.concat([
			Instruction(MovRegReg({ to: Rsp, from: Rbp })),
			Instruction(Pop(Rbp)),
			Instruction(Ret),
		])
	promoted = Registers.promote_statements({
		statements,
		frame_bytes: 32,
		worth_renaming: True,
		cold: Set.empty(),
	})
	# The plain moves of the frame's places left (the saves lie below it).
	var $kept = []
	for statement in promoted {
		match statement {
			Instruction(
				MovMemReg({ to: Based({ base: Rbp, index: NoIndex, displacement }), from }),
			) if displacement > -32 => {
				$kept = $kept.append(X86.register_index(from))
			}
			Instruction(
				MovRegMem({ to, from: Based({ base: Rbp, index: NoIndex, displacement }) }),
			) if displacement > -32 => {
				$kept = $kept.append(X86.register_index(to))
			}
			_ => {}
		}
	}
	$kept == [X86.register_index(R11), X86.register_index(R11)]
}

expect {
	# A place whose address is taken stays in the frame, and so does every
	# place of a function with no loop.
	slot = place(-8)
	body = [
		Assembly.Statement.Instruction(MovMemReg({ to: slot, from: Rax })),
		Instruction(MovRegMem({ to: Rcx, from: slot })),
		Instruction(MovRegMem({ to: Rcx, from: slot })),
		Instruction(MovRegMem({ to: Rcx, from: slot })),
		Instruction(Lea({ to: Rdi, from: slot })),
	]
	unlooped = body.drop_last(1)
	kept = Assembly.assemble(
		Registers.promote_statements({
			statements: unlooped,
			frame_bytes: 16,
			worth_renaming: False,
			cold: Set.empty(),
		}),
	)
	promotes_to(body, body) and kept == Assembly.assemble(unlooped)
}

expect {
	# Only a versioned loop's hot copy is counted when the four spare
	# registers are given out. Its generic copy (the place `code_0_2`, which
	# is cold) loads its one place more often than the hot copy loads any of
	# its four, yet the hot copy's four places get the registers, and every
	# load of the cold place stays in the frame. Counting the cold copy too
	# would give its place a register and leave one of the hot ones out.
	load = |displacement| Assembly.Statement.Instruction(
		MovRegMem({ to: Rcx, from: place(displacement) }),
	)
	hot = [-8, -16, -24, -32].join_map(|displacement| List.repeat(load(displacement), 4))
	generic = List.repeat(load(-40), 6)
	entry = [
		Assembly.Statement.Instruction(Push(Rbp)),
		Instruction(MovRegReg({ to: Rbp, from: Rsp })),
		Instruction(
			AluImm({
				operation: Sub,
				to: Rsp,
				value: 64,
			}),
		),
		Mark("code_0_1"),
	]
	exit = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
		Instruction(Ret),
	]
	statements = entry.concat(hot).append(Mark("code_0_2")).concat(generic).concat(exit)
	promoted = Registers.promote_statements({
		statements,
		frame_bytes: 64,
		worth_renaming: True,
		cold: Set.empty().insert("code_0_2"),
	})
	# The places of the frame that plain moves still name (the registers'
	# saves lie below the frame's 64 bytes).
	var $in_frame = []
	for statement in promoted {
		match statement {
			Instruction(instruction) =>
				match plain_place(instruction) {
					Ok(displacement) if displacement > -64 => {
						$in_frame = $in_frame.append(displacement)
					}
					_ => {}
				}
			_ => {}
		}
	}
	$in_frame == List.repeat(-40, 6)
}

## Whether a working xmm register (`InstructionTable.working_xmm_registers`)
## is read before it is written in the statements' first straight run, up to
## a label, a jump, a call or a `ret`.
working_xmm_read_first : List(Assembly.Statement) -> Bool
working_xmm_read_first = |statements| {
	working = InstructionTable.working_xmm_registers.map(Moves.xmm_bit)
	var $written = 0
	for statement in statements {
		match statement {
			Instruction(Call(_)) | Instruction(CallReg(_)) | Instruction(Ret) => return False
			Instruction(Cvtsi2sd({ to, from: _ })) | Instruction(Cvtsi2sd32({ to, from: _ })) => {
				$written = U32.bitwise_or($written, Moves.xmm_bit(to))
			}
			Instruction(MovsdRegReg({ to, from })) if U32.bitwise_and(
				$written,
				Moves.xmm_bit(from),
			) != 0 => {
				$written = U32.bitwise_or($written, Moves.xmm_bit(to))
			}
			Instruction(instruction) =>
				match Moves.accesses(instruction) {
					Ok({ reads, writes }) => {
						if working.any(
							|bit| U32.bitwise_and(reads, bit) != 0 and U32.bitwise_and(
								$written,
								bit,
							) == 0,
						) {
							return True
						}
						$written = U32.bitwise_or($written, writes)
					}
					Err(Opaque) => {}
				}
			_ => return False
		}
	}
	False
}

## The routines that keep every register, reading each only to put it back.
keepers : Set(Str)
keepers = Set.from_list(["runtime_gc_collect", "runtime_keep_item_kind"])
