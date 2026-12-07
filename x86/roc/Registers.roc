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
##
## **PER-LOOP HOMES (`regions_of`).** An innermost loop's busiest places get
## registers for the loop's run besides the function-wide four: any of
## `region_registers` (r9, r10, r11, rbx, rdi, rsi, r8) that no instruction
## of the loop names, as an operand or implicitly (`span_units`). Each place
## has a home outside the loop (its function-wide register, or the frame)
## and one inside: a place the loop chooses gets a register, its own
## function-wide one first; a place whose function-wide register the loop
## gives to another place is in the frame inside; every other place keeps
## its home. A register the loop takes that is no place's function-wide
## home is *foreign*: whatever it holds is saved in a slot of its own below
## the frame and put back at each way out, so no register the loop takes
## loses a value anyone reads after, whatever the lowering's conventions.
## **ONE RULE AT EACH SEAM**, all stores first, then all loads, each a plain
## `mov` (no flags touched, so a seam may sit between a compare and a later
## jump of its chain): at the way in, store each outside register of a
## place whose homes differ and that is live at the head, store each foreign
## register to its slot, and load each inside register of a place whose
## homes differ and that is live at the head; at a way out to `L`, store
## each inside register of a place whose homes differ, that the loop writes
## and that is live at `L`, then load each outside register of a place
## whose homes differ and that is live at `L`, and each foreign register from
## its slot. A way out to a stop moves nothing: a stop reads no place and
## no register but its declared argument, and never comes back. Liveness is
## FrameValues', read on the statements before any renaming, where every
## place is in the frame.
##
## **WHICH LOOPS: AN ALLOW-LIST (`region_at`).** A head group (a run of
## labels, the head among them) and the span to the furthest jump back to
## any of them, a `jmp`: one span a head, so a `continue`'s shorter jump is
## inside it. No other loop's head inside it. Each statement in it an
## instruction whose registers `span_units` knows (no call, `syscall`,
## `ret`, raw jump, `push`, `pop`, nor `rsp` or `rbp` as an operand), a
## label, a jump, a conditional jump or a `lea` of a label. Each jump out
## of it to a label the function marks, or to a stop (`stops`, the
## lowering's). No label in it named from outside the function
## (`outside`), its address taken, or jumped to from outside it, but the
## head group's: a jump from outside to one of those goes to the loop's
## entry label (`entry_label`), whose seam runs before the head, as falling
## in does. No slow way's ends on either side of the span's edge, and no
## jump whose label gets a seam just before a slow way (ColdPaths reads that
## `jmp` as the slow way's `jmp done`). The way-out seams are laid in line
## right after the jump back, the one for the label marked just after it
## first, falling into it (LoopRotation finds the head's label there), each
## other one ending in its jump; a jump to a head label from a seam goes to
## that loop's entry label. Code outside the loops is as it was.
import Assembly
import FrameValues
import InstructionTable
import Moves
import Runtime
import RuntimeBuilders
import X86

Registers :: [].{

	## One function's statements, its busiest places at `rbp` kept in
	## registers, with its frame of `frame_bytes` made room below for the
	## registers it saves; the statements as they are when the rule above
	## keeps it from renaming any.
	promote_statements : {
		statements : List(Assembly.Statement),
		frame_bytes : U64,
		slot_bytes : U64,
		worth_renaming : Bool,
		stops : Str -> Bool,
	} -> List(Assembly.Statement)
	promote_statements = |{ statements, frame_bytes, slot_bytes, worth_renaming, stops }| {
		choice = Registers.choice_of({ statements, slot_bytes, worth_renaming })
		# An expect's statements are a whole program's one function: nothing
		# else names a label of theirs.
		Registers.promoted_with(statements, { frame_bytes, stops, outside: |_| False, choice })
	}

	## What Registers weighed of one function's places and what it chose
	## (`choice_of`), for js-x86's `registers` mode (`text_of`).
	Choice : {
		## Why nothing was renamed, or `Weighed`.
		outcome : [Weighed, NotWorth, FrameRule],

		## Each place at `rbp` a plain move names, with what weighed it.
		places : List(Registers.Considered),

		## The spare registers the function names itself, which it keeps.
		named_spares : List(X86.Register),
		chosen : List({ displacement : I32, register : X86.Register }),
	}

	## A place at `rbp` that plain moves name: how many (`count`), the loop
	## depth of each, its weight by those depths, its carried bonus, whether
	## it is a slot (not a bytecode stack place) and whether some other
	## access bars it.
	Considered : {
		displacement : I32,
		count : U64,
		depths : List(U64),
		weight : U64,
		bonus : U64,
		slot : Bool,
		barred : Bool,

		## Where it ranks (`places_ranked`): its weight and bonus, raised for a
		## carried place just past every place it outranks.
		rank : U64,
	}

	## The places the rule above weighs in one function and the four it
	## chooses (fewer when the function names a spare register itself).
	choice_of : {
		statements : List(Assembly.Statement),
		slot_bytes : U64,
		worth_renaming : Bool,
	} -> Registers.Choice
	choice_of = |{ statements, slot_bytes, worth_renaming }| {
		if !worth_renaming {
			return { outcome: NotWorth, places: [], named_spares: [], chosen: [] }
		}
		if !FrameValues.frame_made_at_entries(statements) {
			return { outcome: FrameRule, places: [], named_spares: [], chosen: [] }
		}
		var $depths_of = Dict.empty()
		var $barred = []
		var $named_spares = []
		depths = loop_depths(statements)
		var $counted_at = 0
		for statement in statements {
			depth =
				depths.get($counted_at)
					?? crash "Registers.choice_of: a statement's depth"
			$counted_at = $counted_at + 1
			match statement {
				Instruction(instruction) => {
					named_here = registers_named(instruction).keep_if(is_spare)
					$named_spares = $named_spares.concat(named_here)
					match plain_place(instruction) {
						Ok(displacement) => {
							$depths_of = $depths_of.insert(
								displacement,
								match $depths_of.get(displacement) {
									Ok(before) => before.append(depth)
									Err(_) => [depth]
								},
							)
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
				}
				_ => {}
			}
		}
		same = |one, other| X86.register_index(one) == X86.register_index(other)
		named_here = $named_spares
		named_spares = spare_registers.keep_if(|spare| named_here.any(|named| same(named, spare)))
		free = spare_registers.drop_if(|spare| named_spares.any(|named| same(named, spare)))
		carried = loop_carried(statements, depths)
		lowest = 0 - slot_bytes.to_i32_wrap()
		barred = $barred
		weighed =
			$depths_of
				.to_list()
				.map(
					|(displacement, place_depths)| {
						displacement,
						count: place_depths.len(),
						depths: place_depths,
						weight: place_depths.fold(0, |sum, depth| sum + depth_weight(depth)),
						bonus: match carried.get(displacement) {
							Ok(depth) => depth_weight(depth) // 2
							Err(_) => 0
						},
						slot: displacement < 0 and displacement >= lowest,
						barred: barred.contains(displacement),
						rank: 0,
					},
				)
		considered = places_ranked(weighed, carried).sort_with(weight_order)
		chosen =
			considered
				.keep_if(may_be_chosen)
				.take_first(free.len())
				.map_with_index(
					|place, at| {
						register =
							free.get(at)
								?? crash "Registers.choice_of: a spare register"
						{ displacement: place.displacement, register }
					},
				)
		{
			outcome: Weighed,
			places: considered,
			named_spares,
			chosen,
		}
	}

	## A function's choice as text, for js-x86's `registers` mode: a line for
	## the function (`registers <label>: <outcome>`, the four chosen and the
	## spare registers it names itself), then a line a place, heaviest
	## first: its displacement, `count=`, `depths=` (how many of its moves
	## at each loop depth, `d<depth>x<moves>`), `weight=`, `bonus=`, and
	## `slot`, `stack` or `barred`, with its register when chosen.
	text_of : Str, Registers.Choice -> Str
	text_of = |label, { outcome, places, named_spares, chosen }| {
		outcome_word = match outcome {
			Weighed => "weighed"
			NotWorth => "not-worth-renaming"
			FrameRule => "frame-rule"
		}
		chosen_word = |{ displacement, register }|
			"${register_word(register)}=${displacement.to_str()}"
		chosen_words = chosen.map(chosen_word)
		kept_words = named_spares.map(register_word)
		chosen_text = Str.join_with(chosen_words, ",")
		kept_text = Str.join_with(kept_words, ",")
		kept = "named-by-the-function=[${kept_text}]"
		var $text = "registers ${label}: ${outcome_word} chosen=[${chosen_text}] ${kept}\n"
		for place in places {
			kind =
				if place.barred {
					"barred"
				} else if place.slot {
					"slot"
				} else {
					"stack"
				}
			held = match chosen.find_first(|pick| pick.displacement == place.displacement) {
				Ok(pick) => " ${register_word(pick.register)}"
				Err(_) => ""
			}
			depths = depths_text(place.depths)
			counted = "count=${place.count.to_str()} depths=${depths}"
			weight = "weight=${place.weight.to_str()}"
			weighed = "${weight} bonus=${place.bonus.to_str()} rank=${place.rank.to_str()}"
			at = place.displacement.to_str()
			$text = $text.concat("  ${at} ${counted} ${weighed} ${kind}${held}\n")
		}
		$text
	}

	## The statements with each chosen place renamed to its register, and each
	## loop that `regions_of` allows given homes of its own, as the header
	## says. `outside` says which labels are named from outside the function.
	promoted_with : List(Assembly.Statement),
	{
		frame_bytes : U64,
		stops : Str -> Bool,
		outside : Str -> Bool,
		choice : Registers.Choice,
	} -> List(Assembly.Statement)
	promoted_with = |statements, { frame_bytes, stops, outside, choice }| {
		chosen = choice.chosen
		weighed = match choice.outcome {
			Weighed => True
			_ => False
		}
		if !weighed or (chosen.is_empty() and backward_jumps(statements).is_empty()) {
			return statements
		}
		saved = chosen.map_with_index(
			|{ displacement: _, register }, at| {
				save = place((0 - frame_bytes.to_i32_wrap()) - 8 * (at.to_i32_wrap() + 1))
				{ register, save }
			},
		)
		live_after = FrameValues.live_sets_after(statements, stops)
		regions = regions_of(
			statements,
			{
				chosen,
				barred: choice.places.keep_if(|one| one.barred).map(|one| one.displacement),
				slots: choice.places.keep_if(|one| one.slot).map(|one| one.displacement),
				live_after,
				stops,
				outside,
				framed: frame_room_made(statements),
				foreign_base: (0 - frame_bytes.to_i32_wrap()) - 8 * saved.len().to_i32_wrap(),
			},
		)
		if chosen.is_empty() and regions.is_empty() {
			return statements
		}
		foreign_slots =
			if regions.any(|region| !region.foreign.is_empty()) {
				region_registers.len()
			} else {
				0
			}
		var $entries = Dict.empty()
		for region in regions {
			if !region.entry.is_empty() {
				for label in region.head_labels {
					$entries = $entries.insert(label, region.entry_label)
				}
			}
		}
		entries = $entries
		# A jump from outside a loop to its head goes to its entry label.
		resolved = |label| entries.get(label) ?? label
		var $out = List.with_capacity(statements.len())
		var $after_frame_pointer = False
		var $at = 0
		var $next = 0
		for statement in statements {
			at = $at
			live = live_after.get(at) ?? crash "Registers.promote_statements: live places"
			$at = $at + 1
			region = match regions.get($next) {
				Ok(one) if one.start <= at => Ok(one)
				_ => Err(OutsideLoops)
			}
			homes = match region {
				Ok(one) => one.homes
				Err(_) => chosen
			}
			match region {
				Ok(one) if one.start == at => {
					if !one.entry.is_empty() {
						$out = $out.append(Mark(one.entry_label)).concat(one.entry)
					}
				}
				_ => {}
			}
			# A jump inside a loop to its own labels stays; one out of it goes
			# to its seam, or where a jump from outside would.
			jumped = |label|
				match region {
					Ok(one) =>
						if one.labels.contains(label) {
							label
						} else {
							match one.stubs.find_first(|stub| stub.target == label) {
								Ok(stub) => stub.label
								Err(_) => resolved(label)
							}
						}
					Err(_) => resolved(label)
				}
			kept_live = |places| places.keep_if(
				|pick| FrameValues.may_be_live(live, pick.displacement),
			)
			made_frame = $after_frame_pointer
			$after_frame_pointer = match statement {
				Instruction(MovRegReg({ to: Rbp, from: Rsp })) => True
				_ => False
			}
			match statement {
				Instruction(AluImm({ operation: Sub, to: Rsp, value })) if made_frame => {
					room = 8 * (saved.len() + foreign_slots).to_i32_wrap()
					$out =
						$out
							.append(
								Instruction(
									AluImm({
										operation: Sub,
										to: Rsp,
										value: value + room,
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
				CallTo(label) => {
					places =
						if Runtime.keeps_spare_registers(label) {
							[]
						} else {
							kept_live(spoiled_places(InstructionTable.form_of(Call(0)), homes))
						}
					$out = $out.concat(kept_around_statements(statement, places))
				}
				Instruction(instruction) => {
					renamed = Instruction(rename_place(instruction, homes))
					places = kept_live(
						spoiled_places(InstructionTable.form_of(instruction), homes),
					)
					$out = $out.concat(kept_around_statements(renamed, places))
				}
				JmpTo(label) => {
					$out = $out.append(JmpTo(jumped(label)))
				}
				JccTo({ condition, label }) => {
					$out = $out.append(JccTo({ condition, label: jumped(label) }))
				}
				_ => {
					$out = $out.append(statement)
				}
			}
			match region {
				Ok(one) if one.back == at => {
					$out = $out.concat(stub_statements(one.stubs, resolved))
					$next = $next + 1
				}
				_ => {}
			}
		}
		$out
	}

}

## A loop given homes of its own (`regions_of`): its head group's first
## place (`start`), its jump back's (`back`), the head group's labels, every
## label it marks (`labels`), each place's register inside it (`homes`),
## its entry label and seam, its way-out seams (the one that falls first),
## and the registers it takes that are no place's function-wide home.
Region : {
	start : U64,
	back : U64,
	head_labels : List(Str),
	labels : Set(Str),
	homes : List({ displacement : I32, register : X86.Register }),
	entry_label : Str,
	entry : List(Assembly.Statement),
	stubs : List(Stub),
	foreign : List(X86.Register),
}

## A way-out seam: where the way out went (`target`), the seam's label, its
## moves, and whether it falls into what follows the jump back (`falls`).
Stub : { target : Str, label : Str, moves : List(Assembly.Statement), falls : Bool }

## The registers a loop's places may be kept in, the function-wide four
## first; the order also places each foreign register's slot.
region_registers : List(X86.Register)
region_registers = [R9, R10, R11, Rbx, Rdi, Rsi, R8]

## A general register's bit, as Moves' `accesses` sets it.
register_unit : X86.Register -> U32
register_unit = |register| U32.shl_wrap(1, X86.register_index(register))

## The bits of a list of general registers.
units_of_registers : List(X86.Register) -> U32
units_of_registers = |registers|
	registers.fold(0, |units, register| U32.bitwise_or(units, register_unit(register)))

## Whether two general registers are one.
same_register : X86.Register, X86.Register -> Bool
same_register = |one, other| X86.register_index(one) == X86.register_index(other)

## **THE REGISTERS A LOOP'S INSTRUCTION TOUCHES**, as bits, or `Refused`:
## what Moves' `accesses` says it reads and writes (byte registers as their
## whole ones), with what InstructionTable's form says it reads and writes
## besides its operands. Of the instructions `accesses` can't describe,
## only those whose registers are their operand and their form's implicit
## ones pass (`imul r`, `div`, `idiv`, `cqo`, `rep movsb`); a call, a
## `syscall`, a `ret` and a raw jump don't. Nor does any instruction that
## names `rsp` or `rbp` as an operand, or pushes or pops.
span_units : X86.Instruction -> Try(U32, [Refused])
span_units = |instruction| {
	form = InstructionTable.form_of(instruction)
	implicit = units_of_registers(form.implicit.reads.concat(form.implicit.writes))
	stack = direct_registers(instruction).any(|one| same_register(one, Rsp) or same_register(one, Rbp))
	pushed = match instruction {
		Push(_) | Pop(_) => True
		_ => False
	}
	if stack or pushed {
		return Err(Refused)
	}
	match Moves.accesses(instruction) {
		Ok({ reads, writes }) => Ok(U32.bitwise_or(U32.bitwise_or(reads, writes), implicit))
		Err(Opaque) =>
			match instruction {
				ImulWide(_) | Div(_) | Idiv(_) | Cqo | RepMovsb =>
					Ok(U32.bitwise_or(units_of_registers(direct_registers(instruction)), implicit))
				_ => Err(Refused)
			}
	}
}

## Whether the function makes room for its frame at each entry (`sub rsp`
## right after `mov rbp, rsp`), where the foreign registers' slots go.
frame_room_made : List(Assembly.Statement) -> Bool
frame_room_made = |statements| {
	var $made = True
	var $at = 0
	while $at < statements.len() {
		match statements.get($at) {
			Ok(Instruction(MovRegReg({ to: Rbp, from: Rsp }))) =>
				match statements.get($at + 1) {
					Ok(Instruction(AluImm({ operation: Sub, to: Rsp, value: _ }))) => {}
					_ => {
						$made = False
					}
				}
			_ => {}
		}
		$at = $at + 1
	}
	$made
}

## The first place of the run of labels that holds `at`.
group_start : List(Assembly.Statement), U64 -> U64
group_start = |statements, at| {
	var $start = at
	while $start > 0 and is_mark(statements.get($start - 1)) {
		$start = $start - 1
	}
	$start
}

## The last place of the run of labels that starts at `start`.
group_end : List(Assembly.Statement), U64 -> U64
group_end = |statements, start| {
	var $end = start
	while is_mark(statements.get($end + 1)) {
		$end = $end + 1
	}
	$end
}

## Whether a statement is a label (`Mark` or `SlowMark`).
is_mark : Try(Assembly.Statement, [OutOfBounds]) -> Bool
is_mark = |statement|
	match statement {
		Ok(Mark(_)) | Ok(SlowMark(_)) => True
		_ => False
	}

## Whether the first statement from `at` that isn't a label starts a slow
## way: a `jmp` just before is that slow way's `jmp done` (ColdPaths).
before_slow_way : List(Assembly.Statement), U64 -> Bool
before_slow_way = |statements, at| {
	var $at = at
	while is_mark(statements.get($at)) {
		match statements.get($at) {
			Ok(SlowMark(_)) => return True
			_ => {}
		}
		$at = $at + 1
	}
	False
}

## What the statements name, found once a function: the place of each
## label, the places of the jumps to each, the labels whose address is
## taken or that a call names, and for each label the slow ways that end at
## it (their `SlowMark`s' places).
Naming : {
	marks : Dict(Str, U64),
	jumpers : Dict(Str, List(U64)),
	addressed : Set(Str),
	slow_ends : Dict(Str, List(U64)),
}

## The statements' `Naming`.
naming_of : List(Assembly.Statement) -> Naming
naming_of = |statements| {
	var $marks = Dict.empty()
	var $jumpers = Dict.empty()
	var $addressed = Set.empty()
	var $slow_ends = Dict.empty()
	var $at = 0
	while $at < statements.len() {
		at = $at
		statement = statements.get(at) ?? crash "Registers.naming_of: a statement"
		$at = $at + 1
		match statement {
			Mark(label) => {
				$marks = $marks.insert(label, at)
			}
			SlowMark({ label, done }) => {
				$marks = $marks.insert(label, at)
				$slow_ends = $slow_ends.insert(
					done,
					match $slow_ends.get(done) {
						Ok(before) => before.append(at)
						Err(_) => [at]
					},
				)
			}
			JmpTo(label) | JccTo({ condition: _, label }) => {
				$jumpers = $jumpers.insert(
					label,
					match $jumpers.get(label) {
						Ok(before) => before.append(at)
						Err(_) => [at]
					},
				)
			}
			CallTo(label) | LeaTo({ to: _, label }) | Distance(label) => {
				$addressed = $addressed.insert(label)
			}
			_ => {}
		}
	}
	{ marks: $marks, jumpers: $jumpers, addressed: $addressed, slow_ends: $slow_ends }
}

## What `regions_of` is told of a function besides its statements: its
## function-wide homes (`chosen`), the places some access bars, the
## variables' and kept places (`slots`, not the bytecode's stack places,
## whose traffic FrameValues and Moves take out), the places live after
## each statement, its stops, which labels are named from
## outside it, whether it makes room for its frame, and where the foreign
## registers' slots start.
RegionContext : {
	chosen : List({ displacement : I32, register : X86.Register }),
	barred : List(I32),
	slots : List(I32),
	live_after : List(FrameValues.Live),
	stops : Str -> Bool,
	outside : Str -> Bool,
	framed : Bool,
	foreign_base : I32,
}

## The loops of a function the header's allow-list takes, each with its
## homes and seams, in order. Innermost loops' spans never overlap, and
## each is walked once, so this is linear in the function's statements.
regions_of : List(Assembly.Statement), RegionContext -> List(Region)
regions_of = |statements, context| {
	loops = backward_jumps(statements)
	if loops.is_empty() {
		return []
	}
	naming = naming_of(statements)
	var $furthest = Dict.empty()
	for { head, back } in loops {
		start = group_start(statements, head)
		$furthest = $furthest.insert(
			start,
			match $furthest.get(start) {
				Ok(before) => U64.max(before, back)
				Err(_) => back
			},
		)
	}
	spans = $furthest.to_list().sort_with(
		|(one, _), (other, _)|
			if one < other {
				Before
			} else if one > other {
				After
			} else {
				Same
			},
	)
	var $regions = []
	for (start, back) in spans {
		end = group_end(statements, start)
		innermost = !loops.any(|one| one.head > end and one.head <= back)
		if innermost {
			match region_at(statements, { start, end, back, naming, context }) {
				Ok(region) => {
					$regions = $regions.append(region)
				}
				Err(NotHomed) => {}
			}
		}
	}
	$regions
}

## One loop's region, or `NotHomed` when the header's allow-list refuses it
## or it would change nothing.
region_at : List(Assembly.Statement),
{
	start : U64,
	end : U64,
	back : U64,
	naming : Naming,
	context : RegionContext,
} -> Try(Region, [NotHomed])
region_at = |statements, { start, end, back, naming, context }| {
	outside = context.outside
	stops = context.stops
	within = |at| at >= start and at <= back
	inside = |label|
		match naming.marks.get(label) {
			Ok(at) => within(at)
			Err(_) => False
		}
	jumpers = |label| naming.jumpers.get(label) ?? []
	var $head_labels = []
	for at in start..<(end + 1) {
		match statements.get(at) {
			Ok(Mark(label)) => {
				$head_labels = $head_labels.append(label)
			}
			_ => return Err(NotHomed)
		}
	}
	head_labels = $head_labels
	head = head_labels.first() ?? crash "Registers.region_at: a head label"
	backs_home = match statements.get(back) {
		Ok(JmpTo(label)) => head_labels.contains(label)
		_ => False
	}
	if !backs_home or before_slow_way(statements, end + 1) or before_slow_way(statements, back + 1) {
		return Err(NotHomed)
	}
	for label in head_labels {
		if outside(label) or naming.addressed.contains(label) {
			return Err(NotHomed)
		}
		# A slow way that ends at the head would be moved to jump there.
		if naming.slow_ends.contains(label) {
			return Err(NotHomed)
		}
		# A jump from outside to the head is sent to the entry label, so it
		# mustn't be a slow way's `jmp done`.
		for at in jumpers(label) {
			if !within(at) and before_slow_way(statements, at + 1) {
				return Err(NotHomed)
			}
		}
	}
	var $used = 0
	var $counts = Dict.empty()
	var $written = Set.empty()
	var $exits = []
	var $labels = Set.from_list(head_labels)
	var $at = end + 1
	while $at <= back {
		at = $at
		statement = statements.get(at) ?? crash "Registers.region_at: a statement"
		$at = $at + 1
		match statement {
			Instruction(instruction) => {
				match span_units(instruction) {
					Ok(units) => {
						$used = U32.bitwise_or($used, units)
					}
					Err(Refused) => return Err(NotHomed)
				}
				match plain_place(instruction) {
					Ok(displacement) => {
						$counts = $counts.insert(displacement, ($counts.get(displacement) ?? 0) + 1)
						match instruction {
							MovMemReg(_) | MovsdStore(_) => {
								$written = $written.insert(displacement)
							}
							_ => {}
						}
					}
					Err(NotPlain) => {}
				}
			}
			Mark(label) | SlowMark({ label, done: _ }) => {
				named_outside = outside(label) or naming.addressed.contains(label)
				entered = jumpers(label).any(|from| !within(from))
				ends_outside = (naming.slow_ends.get(label) ?? []).any(|from| !within(from))
				if named_outside or entered or ends_outside {
					return Err(NotHomed)
				}
				$labels = $labels.insert(label)
				match statement {
					SlowMark({ label: _, done }) if !inside(done) => return Err(NotHomed)
					_ => {}
				}
			}
			JmpTo(label) | JccTo({ condition: _, label }) =>
				if inside(label) or stops(label) {
					{}
				} else if naming.marks.contains(label) {
					if !$exits.contains(label) {
						$exits = $exits.append(label)
					}
					match statement {
						JmpTo(_) if before_slow_way(statements, at + 1) => return Err(NotHomed)
						_ => {}
					}
				} else {
					return Err(NotHomed)
				}
			LeaTo({ to, label: _ }) => {
				# A stop's text, loaded just before the jump to the stop, which
				# never comes back: the register's home is lost to no one.
				to_stop = match statements.get(at + 1) {
					Ok(JmpTo(next)) => stops(next)
					_ => False
				}
				if !to_stop {
					$used = U32.bitwise_or($used, register_unit(to))
				}
			}
			CallTo(_) | Data(_) | Distance(_) => return Err(NotHomed)
		}
	}
	used = $used
	pool = region_registers.keep_if(|register| U32.bitwise_and(used, register_unit(register)) == 0)
	chosen = context.chosen
	outside_of = |displacement|
		chosen.find_first(|home| home.displacement == displacement).map_ok(|home| home.register)
	carried = carried_between(statements.sublist({ start: end + 1, len: back - end }))
	ranked =
		$counts
			.to_list()
			.keep_if(
				|(displacement, count)|
					count >= 2
						and displacement < 0
						and context.slots.contains(displacement)
						and !context.barred.contains(displacement),
			)
			.sort_with(
				|(one, one_count), (other, other_count)| {
					one_carried = carried.contains(one)
					other_carried = carried.contains(other)
					if one_carried and !other_carried {
						Before
					} else if other_carried and !one_carried {
						After
					} else if one_count > other_count {
						Before
					} else if one_count < other_count {
						After
					} else if one > other {
						Before
					} else if one < other {
						After
					} else {
						Same
					}
				},
			)
			.map(|(displacement, _)| displacement)
	# Each chosen place keeps its function-wide register when it may; the
	# rest take the free ones, those that are no place's home first.
	in_pool = |register| pool.any(|one| same_register(one, register))
	var $assigned = []
	for displacement in ranked {
		match outside_of(displacement) {
			Ok(register) if in_pool(register) => {
				$assigned = $assigned.append({ displacement, register })
			}
			_ => {}
		}
	}
	outside_registers = chosen.map(|home| home.register)
	is_outside_register = |register| outside_registers.any(|one| same_register(one, register))
	# A function-wide home whose place the loop moves stays its place's: a
	# place displaced into the frame costs more than a home gained (most
	# are the bytecode's stack places, whose traffic only a register takes
	# out). One the loop never names may be taken.
	counts = $counts
	moved_here = |register|
		chosen.any(|home| same_register(home.register, register) and counts.contains(home.displacement))
	free_order = pool.drop_if(is_outside_register).concat(
		pool.keep_if(|register| is_outside_register(register) and !moved_here(register)),
	)
	for displacement in ranked {
		if !$assigned.any(|home| home.displacement == displacement) {
			taken = $assigned
			match free_order.find_first(|one| !taken.any(|home| same_register(home.register, one))) {
				Ok(register) => {
					$assigned = $assigned.append({ displacement, register })
				}
				Err(_) => {}
			}
		}
	}
	assigned = $assigned
	kept = chosen.keep_if(
		|home|
			!assigned.any(
				|one| one.displacement == home.displacement or same_register(one.register, home.register),
			),
	)
	homes = assigned.concat(kept)
	inside_of = |displacement|
		homes.find_first(|home| home.displacement == displacement).map_ok(|home| home.register)
	differs = |displacement|
		match (inside_of(displacement), outside_of(displacement)) {
			(Ok(one), Ok(other)) => !same_register(one, other)
			(Err(_), Err(_)) => False
			_ => True
		}
	moved =
		assigned
			.map(|home| home.displacement)
			.concat(chosen.map(|home| home.displacement).drop_if(|one| ranked.contains(one)))
			.keep_if(differs)
	foreign = assigned.map(|home| home.register).drop_if(is_outside_register)
	if moved.is_empty() or (!foreign.is_empty() and !context.framed) {
		return Err(NotHomed)
	}
	slot = |register| {
		numbered = region_registers.map_with_index(|one, at| { register: one, at })
		at = numbered.find_first(|one| same_register(one.register, register))
			.map_ok(|one| one.at)
			?? crash "Registers.region_at: a foreign register's slot"
		place(context.foreign_base - 8 * (at.to_i32_wrap() + 1))
	}
	live_at = |at| context.live_after.get(at) ?? crash "Registers.region_at: live places"
	stores_from = |pick, keep|
		moved.keep_if(keep).join_map(
			|displacement|
				match pick(displacement) {
					Ok(register) => [Assembly.Statement.Instruction(MovMemReg({ to: place(displacement), from: register }))]
					Err(_) => []
				},
		)
	loads_into = |pick, keep|
		moved.keep_if(keep).join_map(
			|displacement|
				match pick(displacement) {
					Ok(register) => [Assembly.Statement.Instruction(MovRegMem({ to: register, from: place(displacement) }))]
					Err(_) => []
				},
		)
	head_live = live_at(end)
	live_at_head = |displacement| FrameValues.may_be_live(head_live, displacement)
	saves = foreign.map(|register| Assembly.Statement.Instruction(MovMemReg({ to: slot(register), from: register })))
	restores = foreign.map(|register| Assembly.Statement.Instruction(MovRegMem({ to: register, from: slot(register) })))
	entry = [
		stores_from(outside_of, live_at_head),
		saves,
		loads_into(inside_of, live_at_head),
	].join()
	written = $written
	falling = |label|
		match naming.marks.get(label) {
			Ok(at) => at > back and at <= group_end(statements, back + 1) and is_mark(statements.get(back + 1))
			Err(_) => False
		}
	stubs =
		$exits
			.map(
				|target| {
					target_at = naming.marks.get(target) ?? crash "Registers.region_at: an exit's label"
					target_live = live_at(target_at)
					live_there = |displacement| FrameValues.may_be_live(target_live, displacement)
					moves = [
						stores_from(inside_of, |displacement| written.contains(displacement) and live_there(displacement)),
						loads_into(outside_of, live_there),
						restores,
					].join()
					{ target, label: "${head}_homes_${target}", moves, falls: falling(target) }
				},
			)
			.drop_if(|stub| stub.moves.is_empty())
	# The stub that falls into what follows the jump back first.
	ordered = stubs.keep_if(|stub| stub.falls).take_first(1).concat(
		stubs.drop_if(|stub| stub.falls).concat(stubs.keep_if(|stub| stub.falls).drop_first(1)),
	)
	Ok({
		start,
		back,
		head_labels,
		labels: $labels,
		homes,
		entry_label: "${head}_homes",
		entry,
		stubs: ordered,
		foreign,
	})
}

## A loop's way-out seams, laid right after its jump back: the first falls
## into what follows when it is the only one and falls there, and every
## other ends in its jump, to the label's loop's entry when the label is a
## head (`resolved`).
stub_statements : List(Stub), (Str -> Str) -> List(Assembly.Statement)
stub_statements = |stubs, resolved| {
	count = stubs.len()
	stubs
		.map_with_index(
			|stub, at| {
				last_falls = at + 1 == count and at == 0 and stub.falls
				ending =
					if last_falls {
						[]
					} else {
						[Assembly.Statement.JmpTo(resolved(stub.target))]
					}
				[[Assembly.Statement.Mark(stub.label)], stub.moves, ending].join()
			},
		)
		.join()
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

## The places an innermost loop carries from one time round to the next:
## between a label and a jump back to it, with no other loop inside, a place
## whose first plain move there is a load, and which is also stored there.
## Its store and its load the next time round are a chain through memory
## that no forwarding inside one time round removes, so it is kept in a
## register before any busier place no deeper (`places_ranked`). An outer
## loop's are left to the counts: what it carries round moves once a time round of
## its inner loop, and would take an inner loop's registers. Each carried
## place with the depth of the deepest loop that carries it.
loop_carried : List(Assembly.Statement), List(U64) -> Dict(I32, U64)
loop_carried = |statements, depths| {
	loops = backward_jumps(statements)
	holds = |outer, inner| outer.head < inner.head and inner.back < outer.back
	innermost = loops.drop_if(|outer| loops.any(|inner| holds(outer, inner)))
	var $carried = Dict.empty()
	for { head, back } in innermost {
		body_statements = statements.sublist({ start: head, len: back - head })
		head_depth = depths.get(head) ?? crash "Registers.loop_carried: a loop head's depth"
		for displacement in carried_between(body_statements) {
			$carried = $carried.insert(
				displacement,
				match $carried.get(displacement) {
					Ok(before) => U64.max(before, head_depth)
					Err(_) => head_depth
				},
			)
		}
	}
	$carried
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

## What one plain move of a place weighs at a loop depth: 8 times what it
## weighs one loop out, so an innermost loop's places come before those its
## loops hold outside it, to four loops deep.
depth_weight : U64 -> U64
depth_weight = |depth| {
	var $weight = 1
	for _ in 0..<U64.min(depth, 4) {
		$weight = $weight * 8
	}
	$weight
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
		slot_bytes: 16,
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

## The instruction with each plain move of a chosen place made a move to or
## from its register.
rename_place : X86.Instruction,
List(
	{ displacement : I32, register : X86.Register },
) -> X86.Instruction
rename_place = |instruction, chosen| {
	held = |displacement|
		chosen
			.find_first(|pick| pick.displacement == displacement)
			.map_ok(|pick| pick.register)
	match plain_place(instruction).map_ok(held) {
		Ok(Ok(register)) =>
			match instruction {
				MovRegMem({ to, from: _ }) => MovRegReg({ to, from: register })
				MovMemReg({ to: _, from }) => MovRegReg({ to: register, from })
				MovsdLoad({ to, from: _ }) => MovqToXmm({ to, from: register })
				MovsdStore({ to: _, from }) => MovqFromXmm({ to: register, from })
				_ => instruction
			}
		_ => instruction
	}
}

## The memory operands an instruction names.
mems_named : X86.Instruction -> List(X86.Mem)
mems_named = |instruction|
	match instruction {
		MovRegMem({ to: _, from }) | Lea({ to: _, from }) | MovzxByteLoad({ to: _, from }) => [from]
		MovsdLoad({ to: _, from }) => [from]
		AluMem({ operation: _, to: _, from }) | ImulMem({ to: _, from }) => [from]
		CmpMemReg({ left, right: _ })
		| CmpMemImm({ left, value: _ })
		| CmpByteMemImm({ left, value: _ })
		| TestMem({ left, right: _ }) => [left]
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
		AluMem({ operation: _, to, from: _ }) | ImulMem({ to, from: _ }) => [to]
		CmpMemReg({ left: _, right }) | TestMem({ left: _, right }) => [right]
		Shift({ operation: _, reg, count: _ }) | ShiftCl({ operation: _, reg }) => [reg]
		_ => []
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
	|call| spoiled_places(
		InstructionTable.form_of(call),
		spare_registers.map(|register| { displacement: 0, register }),
	).len()
		== spare_registers.len(),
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
		slot_bytes: 32,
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
			slot_bytes: 16,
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
	# Each copy's loop then gives its place left in the frame a register of
	# its own (`regions_of`), loaded once before the loop's head.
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
		slot_bytes: 64,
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
	$in_frame == [-56, -32]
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
			slot_bytes: 16,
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
		slot_bytes: 48,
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

## Whether a place may get a register: four moves or more, below `rbp`
## (not an argument) and named by plain moves alone.
may_be_chosen : Registers.Considered -> Bool
may_be_chosen = |one| one.count >= 4 and one.displacement < 0 and !one.barred

## **CARRIED FIRST, BUT ONLY AGAINST PLACES NO DEEPER.** The places, each
## with its rank: its weight and bonus; for a place a loop carries
## (`carried`, its loop's depth), at least one more than the weight of
## every place that may be chosen, isn't carried, and has no move deeper
## than that loop. So a counter carried by a depth-1 loop comes before
## every busier place of depth 1 or less, and a busier place with moves at
## depth 2 stays ahead of it, by weight. The rank is one number a place, so
## the order is a total one.
places_ranked : List(Registers.Considered), Dict(I32, U64) -> List(Registers.Considered)
places_ranked = |places, carried| {
	others = places.keep_if(|one| may_be_chosen(one) and !carried.contains(one.displacement))
	places.map(
		|one| {
			own = one.weight + one.bonus
			rank = match carried.get(one.displacement) {
				Ok(depth) => {
					shallower = others.keep_if(|other| other.depths.all(|moved| moved <= depth))
					U64.max(own, shallower.fold(0, |most, other| U64.max(most, other.weight + 1)))
				}
				Err(_) => own
			}
			{ ..one, rank }
		},
	)
}

## A counter a depth-1 loop carries ranks before places no deeper, but not
## before a depth-2 loop's busier places: four of those, loaded four times
## each, take the four registers, and the counter stays in the frame.
expect {
	load = |displacement| Assembly.Statement.Instruction(
		MovRegMem({ to: Rcx, from: place(displacement) }),
	)
	store = |displacement| Assembly.Statement.Instruction(
		MovMemReg({ to: place(displacement), from: Rcx }),
	)
	statements = [
		[
			Assembly.Statement.Instruction(Push(Rbp)),
			Instruction(MovRegReg({ to: Rbp, from: Rsp })),
			Instruction(
				AluImm({
					operation: Sub,
					to: Rsp,
					value: 48,
				}),
			),
		],
		[
			Mark("counted"),
			load(-8),
			store(-8),
			JccTo({ condition: E, label: "counted" }),
		],
		[Mark("outer"), Mark("inner")],
		[-16, -24, -32, -40].join_map(|displacement| List.repeat(load(displacement), 4)),
		[JccTo({ condition: E, label: "inner" }), JmpTo("outer")],
		[
			Instruction(MovRegReg({ to: Rsp, from: Rbp })),
			Instruction(Pop(Rbp)),
			Instruction(Ret),
		],
	].join()
	promoted = Registers.promote_statements({
		statements,
		frame_bytes: 48,
		slot_bytes: 48,
		worth_renaming: True,
		stops: is_declared_stop,
	})
	var $in_frame = Set.empty()
	for statement in promoted {
		match statement {
			Instruction(instruction) =>
				match plain_place(instruction) {
					Ok(displacement) if displacement > -48 => {
						$in_frame = $in_frame.insert(displacement)
					}
					_ => {}
				}
			_ => {}
		}
	}
	$in_frame == Set.from_list([-8])
}

## Highest rank first; between equals, heaviest first, weight and bonus
## together; then the place nearer `rbp` first.
weight_order : Registers.Considered, Registers.Considered -> [Before, Same, After]
weight_order = |one, other| {
	one_weight = one.weight + one.bonus
	other_weight = other.weight + other.bonus
	if one.rank > other.rank {
		Before
	} else if one.rank < other.rank {
		After
	} else if one_weight > other_weight {
		Before
	} else if one_weight < other_weight {
		After
	} else if one.displacement > other.displacement {
		Before
	} else if one.displacement < other.displacement {
		After
	} else {
		Same
	}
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

## How many moves at each loop depth, `d<depth>x<moves>`, deepest first.
depths_text : List(U64) -> Str
depths_text = |depths| {
	deepest = depths.fold(0, |most, depth| U64.max(most, depth))
	var $words = []
	var $depth = deepest + 1
	while $depth > 0 {
		$depth = $depth - 1
		at = $depth
		moves = depths.count_if(|one| one == at)
		if moves > 0 {
			$words = $words.append("d${at.to_str()}x${moves.to_str()}")
		}
	}
	Str.join_with($words, ",")
}
