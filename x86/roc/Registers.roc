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
## pays nothing for it; when its frame follows FrameValues' frame rule
## (`FrameValues.frame_made_at_entries`: made at its entries, taken down
## before `pop rbp`, `rbp` otherwise only a memory operand's base);
## and a spare register the function names itself (`rbx` in a function that
## captures cells) is left to it, the places going to the others. The caller
## (`Lowering.code_walk`) renames nothing in a program with a `try`: a throw
## a handler catches would skip the restores below, and the handler's
## function would carry on with its caller's registers spoiled. With no
## `try`, a throw ends the program, and so does every way out of a function
## but its `ret`.
##
## **WEIGHED BY LOOP DEPTH.** Each plain move of a place weighs 8 times
## more for each loop that holds it (`loop_depths`, `depth_weight`), so an
## innermost loop's places come before those named often outside it. A
## bytecode stack place competes with the slots: FrameValues and Forwarding
## leave much of its traffic in an inner loop (the squares race measured
## 59.6 instructions a step with slots alone, 55.9 with stack places too).
## `slot_bytes` tells the two apart for `text_of` alone.
## **THE RULE: places an innermost loop carries come first, against places
## no deeper than its loop, and the rest rank by their moves weighed by loop
## depth.** A carried place
## (`loop_carried`): between a label and a jump back to it, with no other
## loop inside, a place whose first plain move is a load and which is also
## stored there, such as a counter or a carry. Its store and the next time
## round's load are a chain through memory that the loop waits on and
## Forwarding can't take out, since it forgets at the loop's label; a bonus
## of half a move lost nibble's step its two counters (6.6% more
## instructions), so it is a rank (`places_ranked`): a carried place comes
## before every place whose moves are all at its loop's depth or
## shallower, but a place with moves in a deeper loop keeps its rank by
## weight, so a cold counter a depth-1 loop carries can't take a depth-2
## loop's busy place's register. Between equal ranks the heavier comes
## first (the bonus, half a move at the loop's depth, counted in). In the
## fib race's addInto this keeps `i` and `carry` in registers. **THE KNOWN
## LIMIT:** depth is static and can't see how often a function is called:
## nibble's code_2 runs its depth-0 code on every call, so a stack place
## with 31 moves there beats one with moves in its loops at run time, but
## the weights pick the loop's (0.62% more instructions than raw counts).
## Call frequency from counted runs is the next step.
##
## **EVERY COPY OF A VERSIONED LOOP COUNTS.** A versioned loop's fast copy
## names slots of its own (Versioning.roc), so its places and its generic
## copy's compete for the four registers. Which copy runs is the guard's to
## say, at run time, and the lowering doesn't know it: in the squares race
## the guard fails every time and only the generic copy runs; in another
## program the fast copy may run every time. So every statement is counted,
## and the innermost loops of both copies carry places, each with its
## bonus, so a copy's loop-carried place can come before the other copy's
## busier one. Only code known
## never to run could be left out of the counts, and the lowering marks
## none.
##
## **WHAT THE FRAME STILL HOLDS.** Around an instruction that spoils a
## register holding a place, as InstructionTable.roc's form of it says
## (`implicit`'s writes, `InstructionTable.form_of`), that register is
## stored to its place before and loaded back after, when the place is live
## after it (`FrameValues.live_sets_after`: some way from there loads the
## place before storing it; a call loads none of the frame, and a jump to a
## stop loads nothing). A place that isn't live there holds nothing anyone
## reads, so its register is neither stored nor loaded: in a versioned
## loop's generic copy, the fast copy's places are dead around every call.
## A call (a routine of
## the runtime, a function of the program, through a value too) spoils all
## four, by the calling convention (`calling`), so the callee may use them
## freely, but a routine of the runtime that keeps them
## (`Runtime.keeps_spare_registers`: `runtime_new_object`, which every
## object literal calls) spoils none; `syscall` spoils `r11` alone, so only its place is
## stored and loaded around one. (Every `syscall` today is in a routine of
## the runtime, which is never renamed.) The function saves the registers
## it uses below its frame at its entries and puts them back before its
## `ret`, so a routine of the runtime
## that holds one across a call of the program's code (a callback) gets it
## back as it was.
import Assembly
import FrameValues
import InstructionTable
import Runtime
import Webs
import RuntimeBuilders
import X86

Registers :: [].{

	## One function's statements, its values at `rbp` kept in registers as
	## Webs colors them, with its frame of `frame_bytes` made room below for
	## the registers it saves; the statements as they are when the rule
	## above keeps it from renaming any.
	promote_statements : {
		statements : List(Assembly.Statement),
		frame_bytes : U64,
		worth_renaming : Bool,
		stops : Str -> Bool,
	} -> List(Assembly.Statement)
	promote_statements = |{ statements, frame_bytes, worth_renaming, stops }| {
		choice = Registers.choice_of({ statements, worth_renaming, stops })
		Registers.promoted_with(statements, { frame_bytes, answer: choice.answer })
	}

	## What Registers prepared of one function and what Webs colored
	## (`choice_of`), for js-x86's `registers` mode (`text_of`).
	Choice : {
		## Why nothing was renamed, or `Weighed`.
		outcome : [Weighed, NotWorth, FrameRule],

		## The spare registers the function names itself, which it keeps.
		named_spares : List(X86.Register),
		answer : Webs.Answer,
	}

	## The facts Webs reads, prepared from one function's statements (the
	## spare registers it doesn't name itself, the places an access other
	## than a plain move names, the live sets, the reaching stores, the loop
	## depths, the innermost loops and what each statement spoils), and
	## Webs' answer for them.
	choice_of : {
		statements : List(Assembly.Statement),
		worth_renaming : Bool,
		stops : Str -> Bool,
	} -> Registers.Choice
	choice_of = |{ statements, worth_renaming, stops }| {
		nothing = { moves: Dict.empty(), around: Dict.empty(), registers: [], colored: [] }
		if !worth_renaming {
			return { outcome: NotWorth, named_spares: [], answer: nothing }
		}
		if !FrameValues.frame_made_at_entries(statements) {
			return { outcome: FrameRule, named_spares: [], answer: nothing }
		}
		var $barred = Set.empty()
		var $named_spares = []
		for statement in statements {
			match statement {
				Instruction(instruction) => {
					$named_spares = $named_spares.concat(registers_named(instruction).keep_if(is_spare))
					match plain_place(instruction) {
						Ok(_) => {}
						Err(NotPlain) =>
							for mem in InstructionTable.operands_of(instruction).mems {
								match mem {
									Based({ base: Rbp, index: _, displacement }) => {
										$barred = $barred.insert(displacement)
									}
									_ => {}
								}
							}
					}
				}
				_ => {}
			}
		}
		named_here = $named_spares
		named_spares = spare_registers.keep_if(|spare| named_here.any(|named| same_register(named, spare)))
		free = spare_registers.drop_if(|spare| named_spares.any(|named| same_register(named, spare)))
		loops = backward_jumps(statements)
		holds = |outer, inner| outer.head < inner.head and inner.back < outer.back
		innermost = loops.drop_if(|outer| loops.any(|inner| holds(outer, inner)))
		spoiled_by = |written| free.keep_if(|register| written.any(|one| same_register(one, register)))
		spoils = statements.map(
			|statement|
				match statement {
					CallTo(label) =>
						if Runtime.keeps_spare_registers(label) {
							[]
						} else {
							spoiled_by(InstructionTable.form_of(Call(0)).implicit.writes)
						}
					Instruction(instruction) => spoiled_by(InstructionTable.form_of(instruction).implicit.writes)
					_ => []
				},
		)
		answer = Webs.colored({
			statements,
			live: FrameValues.live_sets_after(statements, stops),
			reaching: FrameValues.reaching_before(statements),
			depths: loop_depths(statements),
			innermost,
			free,
			barred: $barred,
			spoils,
		})
		{ outcome: Weighed, named_spares, answer }
	}

	## A function's choice as text, for js-x86's `registers` mode: a line for
	## the function (`registers <label>: <outcome>`, each colored web as
	## `register=displacement` and the spare registers it names itself),
	## then a line a colored web: its place, register, weight and moves.
	text_of : Str, Registers.Choice -> Str
	text_of = |label, { outcome, named_spares, answer }| {
		outcome_word = match outcome {
			Weighed => "weighed"
			NotWorth => "not-worth-renaming"
			FrameRule => "frame-rule"
		}
		chosen_words = answer.colored.map(|web| "${register_word(web.register)}=${web.displacement.to_str()}")
		chosen_text = Str.join_with(chosen_words, ",")
		kept_text = Str.join_with(named_spares.map(register_word), ",")
		var $text = "registers ${label}: ${outcome_word} chosen=[${chosen_text}] named-by-the-function=[${kept_text}]\n"
		for web in answer.colored {
			at = web.displacement.to_str()
			$text = $text.concat("  ${at} ${register_word(web.register)} weight=${web.weight.to_str()} moves=${web.moves.to_str()}\n")
		}
		$text
	}

	## The statements with each colored web's moves made moves of its
	## register, its places stored and loaded back around each statement
	## that spoils its register while it is live (Webs' `around`), and the
	## registers it uses saved below the frame at its entries and put back
	## before its `ret`.
	promoted_with : List(Assembly.Statement), { frame_bytes : U64, answer : Webs.Answer } -> List(Assembly.Statement)
	promoted_with = |statements, { frame_bytes, answer }| {
		if answer.registers.is_empty() {
			return statements
		}
		saved = answer.registers.map_with_index(
			|register, at| {
				save = place((0 - frame_bytes.to_i32_wrap()) - 8 * (at.to_i32_wrap() + 1))
				{ register, save }
			},
		)
		var $out = List.with_capacity(statements.len())
		var $after_frame_pointer = False
		var $at = 0
		for statement in statements {
			at = $at
			$at = $at + 1
			around = answer.around.get(at) ?? []
			made_frame = $after_frame_pointer
			$after_frame_pointer = match statement {
				Instruction(MovRegReg({ to: Rbp, from: Rsp })) => True
				_ => False
			}
			match statement {
				Instruction(AluImm({ operation: Sub, to: Rsp, value })) if made_frame => {
					$out =
						$out
							.append(
								Instruction(
									AluImm({
										operation: Sub,
										to: Rsp,
										value: value + 8 * saved.len().to_i32_wrap(),
									}),
								),
							)
							.concat(
								saved.map(
									|{ register, save }| Instruction(
										MovMemReg({ to: save, from: register }),
									),
								),
							)
				}
				Instruction(MovRegReg({ to: Rsp, from: Rbp })) => {
					$out =
						$out
							.concat(
								saved.map(
									|{ register, save }| Instruction(
										MovRegMem({ to: register, from: save }),
									),
								),
							)
							.append(statement)
				}
				CallTo(_) => {
					$out = $out.concat(kept_around_statements(statement, around))
				}
				Instruction(instruction) => {
					renamed = match answer.moves.get(at) {
						Ok(register) => Instruction(renamed_to(instruction, register))
						Err(_) => statement
					}
					$out = $out.concat(kept_around_statements(renamed, around))
				}
				_ => {
					$out = $out.append(statement)
				}
			}
		}
		$out
	}
}

## The statement with each spoiled place's register stored to the place
## before it and loaded back after.
kept_around_statements : Assembly.Statement,
List(
	{ displacement : I32, register : X86.Register },
) -> List(Assembly.Statement)
kept_around_statements = |statement, places| {
	spills = places.map(
		|{ displacement, register }| Assembly.Statement.Instruction(
			MovMemReg({ to: place(displacement), from: register }),
		),
	)
	reloads = places.map(
		|{ displacement, register }| Assembly.Statement.Instruction(
			MovRegMem({ to: register, from: place(displacement) }),
		),
	)
	spills.append(statement).concat(reloads)
}

## Each jump back to a label behind it, as the label's place (`head`) and
## the jump's (`back`).
backward_jumps : List(Assembly.Statement) -> List({ head : U64, back : U64 })
backward_jumps = |statements| {
	var $marks = Dict.empty()
	var $loops = []
	var $at = 0
	for statement in statements {
		at = $at
		$at = $at + 1
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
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
	$loops
}

## **ACCESSES WEIGHED BY LOOP DEPTH.** Each statement's depth: how many
## loops hold it, a loop being a label and the furthest jump back to it (a
## `continue`'s shorter jump to the same label is the same loop).
loop_depths : List(Assembly.Statement) -> List(U64)
loop_depths = |statements| {
	var $furthest = Dict.empty()
	for { head, back } in backward_jumps(statements) {
		$furthest = $furthest.insert(
			head,
			match $furthest.get(head) {
				Ok(before) => U64.max(before, back)
				Err(_) => back
			},
		)
	}
	# How many loops start at each place, and how many end just before it.
	var $starts = List.repeat(0, statements.len() + 1)
	var $ends = List.repeat(0, statements.len() + 1)
	for (head, back) in $furthest.to_list() {
		starting = $starts.get(head) ?? crash "Registers.loop_depths: a head"
		$starts = $starts.set(head, starting + 1) ?? crash "Registers.loop_depths: a head"
		ending = $ends.get(back + 1) ?? crash "Registers.loop_depths: past a back"
		$ends = $ends.set(back + 1, ending + 1) ?? crash "Registers.loop_depths: past a back"
	}
	var $depths = List.with_capacity(statements.len())
	var $depth = 0
	for at in 0..<statements.len() {
		starting = $starts.get(at) ?? crash "Registers.loop_depths: a place's starts"
		ending = $ends.get(at) ?? crash "Registers.loop_depths: a place's ends"
		$depth = $depth + starting - ending
		$depths = $depths.append($depth)
	}
	$depths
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

## Whether a label is one of the runtime's declared stops, for the expects.
## The lowering's `stops` also holds each label over a `stopping_items`
## (RuntimeBuilders' `stop_labels`); these expects' statements jump to no
## stop of either kind, so the two answer alike for them.
is_declared_stop : Str -> Bool
is_declared_stop = |label| RuntimeBuilders.stop_routines.contains(label)

## Whether `promoted` makes of `statements` the code of `expected`, for the
## expects. Both are assembled beside a `routine` their calls name, so
## neither stops at an unknown label, which would make any two equal.
promotes_to : List(Assembly.Statement), List(Assembly.Statement) -> Bool
promotes_to = |statements, expected| {
	routine = [Assembly.Statement.Mark("routine"), Instruction(Ret)]
	promoted = Registers.promote_statements({
		statements,
		frame_bytes: 16,
		worth_renaming: True,
		stops: is_declared_stop,
	})
	made = Assembly.assemble(promoted.concat(routine))
	made.is_ok() and made == Assembly.assemble(expected.concat(routine))
}

## The place at `displacement` from `rbp`.
place : I32 -> X86.Mem
place = |displacement| Based({ base: Rbp, index: NoIndex, displacement })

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

## A plain move of a place made a move to or from `register`, which holds
## the place's value there.
renamed_to : X86.Instruction, X86.Register -> X86.Instruction
renamed_to = |instruction, register|
	match instruction {
		MovRegMem({ to, from: _ }) => MovRegReg({ to, from: register })
		MovMemReg({ to: _, from }) => MovRegReg({ to: register, from })
		MovsdLoad({ to, from: _ }) => MovqToXmm({ to, from: register })
		MovsdStore({ to: _, from }) => MovqFromXmm({ to: register, from })
		_ => instruction
	}

## Whether two general registers are one.
same_register : X86.Register, X86.Register -> Bool
same_register = |one, other| X86.register_index(one) == X86.register_index(other)

## The general registers an instruction names as operands, its memory
## operands' bases and indexes among them, from InstructionTable's
## `operands_of`. (What it uses by its nature, `div`'s rdx:rax and the like,
## is its form's `implicit`, none of it `rbp` or a spare register but a
## call's, which Registers spills around.)
registers_named : X86.Instruction -> List(X86.Register)
registers_named = |instruction| {
	operands = InstructionTable.operands_of(instruction)
	general = |unit|
		match unit {
			General(register) => [register]
			Xmm(_) => []
		}
	based = operands.mems.join_map(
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
	operands.reads.concat(operands.writes).join_map(general).concat(based)
}

## A loop's busiest place is kept in r9, spilled around a call.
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
		Instruction(MovRegMem({ to: Rcx, from: slot })),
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
		Instruction(MovRegReg({ to: Rcx, from: R9 })),
		Instruction(MovRegMem({ to: R9, from: save })),
		Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
		Instruction(Ret),
	]
	promotes_to(body, expected)
}

## A place not live after a call: its register is neither stored nor loaded
## around it.
expect {
	# The place is stored before the call and never loaded after it (the
	# function returns), so nothing reads what the call spoils.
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
		Instruction(MovRegMem({ to: Rdx, from: slot })),
		Instruction(MovMemReg({ to: slot, from: Rcx })),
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
		Instruction(MovRegReg({ to: Rdx, from: R9 })),
		Instruction(MovRegReg({ to: R9, from: Rcx })),
		CallTo("routine"),
		Instruction(MovRegMem({ to: R9, from: save })),
		Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
		Instruction(Ret),
	]
	promotes_to(body, expected)
}

## InstructionTable's forms against the rule: no form reads a spare
## register or `rbp` besides its operands, or writes `rbp`, so what spoils a
## place's register is an implicit write, which `kept_around_statements` covers.
expect InstructionTable.forms.all(
	|form|
		!form.implicit.reads.any(|one| is_spare(one) or is_frame_pointer(one))
			and !form.implicit.writes.any(is_frame_pointer),
)

## A call, either form, spoils all four spare registers, by the convention.
expect [Call(0), CallReg(Rax)].all(
	|call| spare_registers.all(
		|spare| InstructionTable.form_of(call).implicit.writes.any(|written| same_register(written, spare)),
	),
)

## Around a `syscall`, only r11's place is stored and loaded back.
expect {
	# Three places in registers around a `syscall`: only r11's is stored
	# before it and loaded back after, since `syscall` spoils r11 alone.
	load = |displacement| Assembly.Statement.Instruction(
		MovRegMem({ to: Rcx, from: place(displacement) }),
	)
	body = [-8, -16, -24].join_map(|displacement| List.repeat(load(displacement), 4))
	entry = [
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
	# Each place loaded once more after it, so each is live there.
	after = [-8, -16, -24].map(load)
	exit = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
		Instruction(Ret),
	]
	statements = [
		entry,
		body,
		[Instruction(Syscall)],
		after,
		exit,
	].join()
	promoted = Registers.promote_statements({
		statements,
		frame_bytes: 32,
		worth_renaming: True,
		stops: is_declared_stop,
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

## A place whose address is taken stays in the frame.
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
			stops: is_declared_stop,
		}),
	)
	promotes_to(body, body) and kept == Assembly.assemble(unlooped)
}

## Both copies of a versioned loop count, each copy's loop-carried place first.
expect {
	# A versioned loop's fast copy (from `code_0_1`) and its generic copy
	# (from `code_0_2`), each an innermost loop that carries one place of its
	# own (-48 and -8: loaded, then stored, then jumped back to). The generic
	# copy also loads three busier places (-16, -24 and -32, 7, 6 and 5
	# times), and the fast copy one (-56, 4 times). The generic copy's
	# carried place and its two busiest get registers, which counting the
	# fast copy alone gave none of. The near miss: the fast copy keeps its
	# carried place's register, though the generic copy's -32 is busier (5
	# moves to its 4): the rank decides, a carried place before any other.
	load = |displacement| Assembly.Statement.Instruction(
		MovRegMem({ to: Rcx, from: place(displacement) }),
	)
	store = |displacement| Assembly.Statement.Instruction(
		MovMemReg({ to: place(displacement), from: Rcx }),
	)
	carrying = |head, displacement|
		[
			[Assembly.Statement.Mark(head)],
			List.repeat(load(displacement), 3),
			[store(displacement)],
		].join()
	fast = [
		carrying("code_0_1", -48),
		List.repeat(load(-56), 4),
		[JmpTo("code_0_1")],
	].join()
	generic = [
		carrying("code_0_2", -8),
		List.repeat(load(-16), 7),
		List.repeat(load(-24), 6),
		List.repeat(load(-32), 5),
		[JmpTo("code_0_2")],
	].join()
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
	]
	exit = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
		Instruction(Ret),
	]
	statements = [entry, fast, generic, exit].join()
	promoted = Registers.promote_statements({
		statements,
		frame_bytes: 64,
		worth_renaming: True,
		stops: is_declared_stop,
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
	$in_frame == List.repeat(-56, 4).concat(List.repeat(-32, 5))
}

## Registers renames only a function whose frame follows FrameValues' frame
## rule: a second `push rbp` a jump can reach (a new frame base mid-body)
## keeps every place in the frame, while a place's address taken still
## passes the rule and is barred here.
expect {
	load = |displacement| Assembly.Statement.Instruction(
		MovRegMem({ to: Rcx, from: place(displacement) }),
	)
	prologue = [
		Assembly.Statement.Instruction(Push(Rbp)),
		Instruction(MovRegReg({ to: Rbp, from: Rsp })),
	]
	epilogue = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
		Instruction(Ret),
	]
	loads = List.repeat(load(-8), 5)
	reentered = [
		prologue,
		loads,
		[JccTo({ condition: E, label: "second" }), Mark("second")],
		prologue,
		epilogue,
	].join()
	addressed = [
		prologue,
		loads,
		[Instruction(Lea({ to: Rdi, from: place(-16) }))],
		epilogue,
	].join()
	promote = |statements|
		Registers.promote_statements({
			statements,
			frame_bytes: 16,
			worth_renaming: True,
			stops: is_declared_stop,
		})
	made = |statements| Assembly.assemble(statements)
	made(reentered).is_ok()
		and made(promote(reentered)) == made(reentered)
		and FrameValues.frame_made_at_entries(addressed)
		and made(promote(addressed)) != made(addressed)
}

## The innermost loop's carried place comes first, then by weight: a
## place it carries in a load and a store gets a register, then a bytecode
## stack place it loads 20 times and two of five slots it loads four times
## each (the nearest `rbp` first among equals), ahead of the other three
## and a slot it loads once.
expect {
	load = |displacement| Assembly.Statement.Instruction(
		MovRegMem({ to: Rcx, from: place(displacement) }),
	)
	store = |displacement| Assembly.Statement.Instruction(
		MovMemReg({ to: place(displacement), from: Rcx }),
	)
	framed = [
		Assembly.Statement.Instruction(Push(Rbp)),
		Instruction(MovRegReg({ to: Rbp, from: Rsp })),
		Instruction(
			AluImm({
				operation: Sub,
				to: Rsp,
				value: 64,
			}),
		),
	]
	inner = [
		[Assembly.Statement.Mark("inner")],
		[-8, -16, -24, -32].join_map(|displacement| List.repeat(load(displacement), 4)),
		[load(-40)],
		List.repeat(load(-56), 20),
		[load(-48), store(-48)],
		[JccTo({ condition: E, label: "inner" })],
	].join()
	statements = [
		framed,
		List.repeat(load(-48), 2),
		[Mark("outer")],
		List.repeat(load(-40), 3),
		inner,
		[JmpTo("outer")],
		[
			Instruction(MovRegReg({ to: Rsp, from: Rbp })),
			Instruction(Pop(Rbp)),
			Instruction(Ret),
		],
	].join()
	promoted = Registers.promote_statements({
		statements,
		frame_bytes: 64,
		worth_renaming: True,
		stops: is_declared_stop,
	})
	var $in_frame = Set.empty()
	for statement in promoted {
		match statement {
			Instruction(instruction) =>
				match plain_place(instruction) {
					Ok(displacement) if displacement > -72 => {
						$in_frame = $in_frame.insert(displacement)
					}
					_ => {}
				}
			_ => {}
		}
	}
	$in_frame == Set.from_list([-24, -32, -40])
}

## A general register's name, for `text_of`.
register_word : X86.Register -> Str
register_word = |register| {
	words = [
		"rax",
		"rcx",
		"rdx",
		"rbx",
		"rsp",
		"rbp",
		"rsi",
		"rdi",
		"r8",
		"r9",
		"r10",
		"r11",
		"r12",
		"r13",
		"r14",
		"r15",
	]
	number = X86.register_index(register).to_u64()
	words.get(number) ?? crash "Registers.register_word: a register's number"
}

