## This module takes out the register moves the lowered code doesn't need.
## The lowering moves each value through a register of its own choosing
## (`rax` for most), so a value read from the frame into one of
## Registers' spare registers is `mov rax, [rbp-48]` then `mov r9, rax`, and
## a sum stored back is `mov rax, r9`, the store, and `mov r9, rax` again.
## `trim_moves` walks the whole program twice, the runtime's routines too
## (RuntimePosts walks the runtime once, when js-x86 is built, and hands a
## program's walks what it found read at the runtime's labels), and does
## six things, each of which leaves what every register the code reads
## holds as it was:
##
## - **A copy between two registers that already hold one value is
##   dropped** (`copies_dropped`, forward): after `mov r9, rax`, a
##   `mov rax, r9` or a second `mov r9, rax` copies nothing.
## - **A read of a copy reads its source** (`reads_forwarded`, in
##   `copies_dropped`): after `mov r11, r9`, with neither written since,
##   `cmp r11, [rbp-16]` is `cmp r9, [rbp-16]` and `mov rax, r11` is
##   `mov rax, r9`, so the copy, read no more, is dropped as dead (below).
##   A read so made reads the value it read before, so the rewrite holds
##   along a straight run and past a conditional jump to the way that falls
##   through, as what is known of copies does; whether the copy itself may
##   go is the dead-move rule's, which reads what every jump's label reads,
##   a declared stop's declared registers included. Only reads are
##   rewritten: an operand an instruction also writes (`add r11, 1`) keeps
##   its register, and so does every copy of `rsp` or `rbp`.
## - **A WHOLE NUMBER MADE ONCE: a `cvttsd2si` into a register that already
##   holds what it would make is dropped** (`copies_dropped` too): after
##   `cvttsd2si rcx, xmm0`, with neither written since, a second one of
##   `xmm0`, or of a register known to hold `xmm0`'s value, makes nothing
##   new. So `x[i] + y[i]` makes `i` an integer once.
## - **A move into a register nothing reads before it is written again is
##   dropped** (`dead_dropped`, backward): `mov r9, rax` then `mov r9, rcx`.
##   So is a conversion between a general and an xmm register
##   (`is_conversion`): a push's answer, its length made a double, that the
##   program drops goes with the moves that carried it.
## - **A move through a register nothing reads after is joined into
##   one** (`dead_dropped` too): `mov rax, [rbp-48]` then `mov r9, rax`
##   becomes `mov r9, [rbp-48]`, when `rax` is written before it is read
##   again. So is a move into an operation's source (`mov rcx, rbx` then
##   `add rax, rcx` is `add rax, rbx`; an immediate moved in is the
##   operation's immediate) or into a compare's first, which it doesn't
##   write.
## - **A load of the frame read once is its user's memory operand**
##   (`frame_load_folded`, in `dead_dropped`): `mov rax, [rbp-16]` then
##   `cmp r11, rax` is `cmp r11, [rbp-16]`, when nothing reads `rax` after
##   and the compare reads it once. The memory forms are `add`, `or`, `and`,
##   `sub`, `xor` and `cmp` from memory, `cmp` and `test` with the memory
##   first, and `imul` from memory. A load sinks to a user up to
##   `fold_window` kept instructions on, past instructions that don't name
##   its register, store nothing and can't fault (`frame_load_sunk`).
## - **A register stepped through another is stepped in place**
##   (`stepped_in_place`): `mov rax, r9`, `add rax, 1`, `mov r9, rax` is
##   `add r9, 1`, when nothing reads `rax` after, as an integer counter's
##   step lowers.
##
## **THE RULE, KEPT CONSERVATIVE.** What a register holds is known to be
## unread by walking backward over the instructions `accesses` names every
## register of, as read or written (an operand of memory reads its base and
## index), and over jumps: a jump reads what its label reads, and a
## conditional jump that and what the way it falls to reads.
## `settled_labels` finds what each label reads by walking the program
## backward again until no label's set grows. A declared stop
## (`RuntimeBuilders.stop_declarations`) reads only what it declares, its
## argument and the runtime's registers, though its code calls: it never
## comes back, so nothing after it reads a register. A label no stop
## declares reads what the walk finds read at it, no more. A `lea` of a label is
## the `lea` it assembles to (`Assembly.lea_of_label`): it writes its
## register and reads none. Any other instruction (a call,
## a `ret`, a `syscall`, a 64-bit divide, `rep movsb`) and any other statement (a
## call of a label, data) reads every register, and so does
## a label whose address is taken (by a call, a `lea` or a distance), even
## a stop's, so
## nothing is taken out that a way the walk can't follow may read. Two moves
## are joined only with no label a statement names between them (the
## lowering marks every instruction's place, and a label nothing names is
## passed by, as Forwarding passes it), and a copy is known only along a
## straight run, which goes on past a conditional jump (it writes no
## register, so the way that falls through holds what was known before
## it). Lowering runs Jumps before this, so the labels Jumps leaves unnamed
## (an item read's `done`, once its `jmp done` is gone) end no straight
## run. `rsp` and `rbp` are always read. Only plain moves are
## joined, and only they and the conversions are taken out: into a general
## or an xmm register, from a
## register, an immediate, an address (`lea`) or a place at `rbp`; a load
## from anywhere else stays, so no load that could fault is lost. No store
## to memory is taken out, so the frame holds what it held before. The
## upper half of an xmm register is never read by the lowered code (every
## operation on doubles is scalar), so a `movq` into one counts as a copy
## of the whole.
import Assembly
import InstructionTable
import RuntimeBuilders
import X86

Moves :: [].{

	## The statements with the moves the rule above finds unneeded taken out
	## or joined.
	trim_moves : List(Assembly.Statement) -> List(Assembly.Statement)
	trim_moves = |statements| Moves.trim_moves_named(statements, Assembly.named_labels(statements))

	## `trim_moves` with the labels that end a straight run given: every label
	## the statements name, found once by the caller for the passes it runs
	## after the same Jumps (`RuntimePosts.posts_of_whole`).
	trim_moves_named : List(Assembly.Statement), Set(Str) -> List(Assembly.Statement)
	trim_moves_named = |statements, named|
		Moves.trim_moves_beside(statements, { named, beside: alone }).trimmed

	## `trim_moves` of statements that run beside others the walks don't
	## see (RuntimePosts): `named` is every label the whole names (or more),
	## and `beside` what the walks take of the others' labels: those whose
	## address is taken, and what is read at each of the rest in each of the
	## two backward walks. It gives the trimmed statements and what each walk
	## found read at the labels these statements mark.
	trim_moves_beside : List(Assembly.Statement),
	{ named : Set(Str), beside : Moves.Beside } -> {
		trimmed : List(Assembly.Statement),
		reads : List(Dict(Str, U32)),
	}
	trim_moves_beside = |statements, { named, beside }| {
		first = dead_dropped(copies_dropped(statements, named), { named, beside, walk: 0 })
		second = dead_dropped(copies_dropped(first.kept, named), { named, beside, walk: 1 })
		{ trimmed: second.kept, reads: [first.reads, second.reads] }
	}

	## What the backward walks take of labels other statements mark:
	## `addressed`, those whose address is taken there, and `reads`, what is
	## read at each of the rest, in each walk.
	Beside : { addressed : Set(Str), reads : List(Dict(Str, U32)) }

	## The registers an instruction reads and writes, as bits (`Access`), or
	## `Opaque` for one that may read or write any: `register_accesses`.
	accesses : X86.Instruction -> Try(Access, [Opaque])
	accesses = |instruction| register_accesses(instruction)

	## **EACH STOP'S DECLARED READS HELD TO ITS CODE**, as an allow-list: from
	## each declared stop's label (`RuntimeBuilders.stop_declarations`), the
	## ways its code takes, its jumps and the routines it calls followed,
	## every register an instruction reads before the stop's own code has
	## written it must be one the stop declares, one of the runtime's
	## registers, `rsp` or `rbp`; `Undeclared` names the first stop and
	## register that isn't. What `syscall` reads (`rax`, `rdi`, `rsi`, `rdx`)
	## counts as read, but the exit (`mov rax, 231` just before the
	## `syscall`, or with one instruction between that doesn't write `rax`,
	## and no label between: `is_exit`) reads only `rax` and `rdi` and ends
	## its way; `xor r, r` reads nothing. A routine called starts with what
	## every call of it has written, and after a call only what the callee
	## writes on every way to its `ret` counts as written
	## (`callee_written`), so the check fails closed: a stop that reads `r9`
	## after a callee that leaves it alone is held to `r9`. One read is
	## allowed by name (`merge_read_allowed`). An instruction the access
	## table can't describe is `Unread`.
	declared_reads_checked : List(Assembly.Statement) -> Try(
		{},
		[Undeclared({ stop : Str, register : U8 }), Unread({ stop : Str, at : U64 })],
	)
	declared_reads_checked = |statements| {
		var $places = Dict.empty()
		var $at = 0
		for statement in statements {
			match statement {
				Mark(label) | SlowMark({ label, done: _ }) => {
					$places = $places.insert(label, $at)
				}
				_ => {}
			}
			$at = $at + 1
		}
		places = $places
		for { label, reads } in RuntimeBuilders.stop_declarations {
			allowed = both(units_of(reads.concat(RuntimeBuilders.runtime_registers)), frame_units)
			# A stop these statements don't mark has no code here to hold
			# (`RuntimeBuilders.stops_checked` holds that the runtime marks each).
			match places.get(label) {
				Ok(entry) => reads_walked(statements, { stop: label, entry, allowed, places })?
				Err(_) => {}
			}
		}
		Ok({})
	}

	## Whether an instruction is known to write no memory: one `accesses`
	## names that stores nothing (InstructionTable's `operands_of`). Any other
	## may. Forwarding and the folds read it.
	stores_nothing : X86.Instruction -> Bool
	stores_nothing = |instruction|
		!reads_every_register(instruction) and !InstructionTable.operands_of(instruction).stores

	## **REGISTERS READ AFTER**, a prepared fact for Sinking: after each
	## statement, the registers some way from there reads before writing
	## them, by the walk `dead_dropped` makes, labels settled, as bits.
	reads_after : List(Assembly.Statement) -> List(U32)
	reads_after = |statements| {
		labels = settled_labels(
			statements,
			{
				named: Assembly.named_labels(statements),
				beside: alone,
				walk: 0,
			},
		)
		var $backward = List.with_capacity(statements.len())
		var $read = every_unit
		var $at = statements.len()
		while $at > 0 {
			$at = $at - 1
			statement = statements.get($at) ?? crash "Moves.reads_after: a statement"
			$backward = $backward.append($read)
			$read = match statement {
				Mark(_) | SlowMark(_) => $read
				Instruction(instruction) => read_before(instruction, $read)
				_ => read_before_flow(statement, { after: $read, labels })
			}
		}
		var $running = List.with_capacity($backward.len())
		var $back = $backward.len()
		while $back > 0 {
			$back = $back - 1
			$running = $running.append($backward.get($back) ?? crash "Moves.reads_after: a set")
		}
		$running
	}

	## **REGISTERS BUSY**, a prepared fact for Webs: at each statement, the
	## general registers it writes (`written`) and those read after it
	## before being written (`read_after`) (by the walk `dead_dropped` makes, labels
	## settled), as bits, no way falling off the function's end (every way
	## out is a `ret` or a jump). A call reads every register but rsi and rdi, and
	## of those the ones written since the call before it (the lowering
	## writes a call's arguments before it); a `ret` reads only
	## the answer, since a register the function uses besides it is restored
	## before the `ret` (Registers); data, and any instruction Moves reads as
	## reading every register, read every register.
	busy_sets : List(Assembly.Statement) -> List({ read_after : U32, written : U32 })
	busy_sets = |statements| {
		named = Assembly.named_labels(statements)
		# Its own settling below finds what is read at each label; none
		# other is needed first.
		base = unsettled_labels(statements, { named, beside: alone, walk: 0 })
		arguments = both(general_unit(Rsi), general_unit(Rdi))
		others = U32.bitwise_xor(arguments, every_unit)
		written_by = |statement|
			match statement {
				Instruction(instruction) => table_access(instruction).writes
				Mark(_) | SlowMark(_) | JmpTo(_) | JccTo(_) => 0
				LeaTo({ to, label: _ }) => general_unit(to)
				_ => every_unit
			}
		# A call reads every register but rsi and rdi, and of those the ones
		# some way to it has written since a call that didn't keep them
		# (`RuntimeBuilders.argument_keepers`): a forward walk along the
		# jumps, met at each label as the union of what reaches it, so a
		# value written before a branch counts at a call on either way.
		# What each statement writes, and of that rsi and rdi, found once for
		# every round of the walk.
		written = statements.map(written_by)
		arguments_written = written.map(|bits| U32.bitwise_and(bits, arguments))
		# Each named label starts with nothing reaching it.
		var $at_label = Dict.empty()
		for label in named {
			$at_label = $at_label.insert(label, 0)
		}
		var $call_reads = Dict.empty()
		var $flowed = False
		while !$flowed {
			$flowed = True
			var $state = 0
			var $falls = True
			var $forward = 0
			for statement in statements {
				match statement {
					Mark(label) | SlowMark({ label, done: _ }) => {
						fell = if $falls {
							$state
						} else {
							0
						}
						$state =
							if base.addressed.contains(label) {
								arguments
							} else if named.contains(label) {
								both(
									fell,
									$at_label.get(label) ?? crash "Moves.busy_sets: a named label",
								)
							} else {
								fell
							}
						$falls = True
					}
					CallTo(label) => {
						$call_reads = $call_reads.insert($forward, both(others, $state))
						kept = RuntimeBuilders.argument_keepers.keep_if(
							|keeper|
								match keeper.label {
									Exactly(exact) => label == exact
									StartingWith(start) => label.starts_with(start)
								},
						)
						$state = U32.bitwise_and(
							$state,
							kept.fold(0, |bits, keeper| both(bits, units_of(keeper.keeps))),
						)
						$falls = True
					}
					JmpTo(label) | JccTo({ condition: _, label }) => {
						now = both(
							$at_label.get(label) ?? crash "Moves.busy_sets: a jump's label",
							$state,
						)
						if $at_label.get(label) != Ok(now) {
							$at_label = $at_label.insert(label, now)
							$flowed = False
						}
						$falls = match statement {
							JmpTo(_) => False
							_ => True
						}
					}
					Instruction(Ret) | Instruction(Jmp(_)) => {
						$falls = False
					}
					_ => {
						here = arguments_written.get($forward) ?? crash "Moves.busy_sets: writes"
						$state = both($state, here)
						$falls = True
					}
				}
				$forward = $forward + 1
			}
		}
		call_reads = $call_reads
		# What each statement reads before it, given what is read after it,
		# found once for every round of the backward walk: all of it (a label),
		# what it passes on (`PassedOn`), or a set of its own; a jump's depends
		# on the labels.
		reads_before = statements.map_with_index(
			|statement, at|
				match statement {
					Mark(_) | SlowMark(_) => Passes
					Instruction(Ret) => Reads(both(general_unit(Rax), frame_units))
					# A divide or `rep movsb` reads what the table says: its fault ends
					# the program, which reads no register after.
					Instruction(Div(_)) | Instruction(Idiv(_)) | Instruction(RepMovsb) =>
						match statement {
							Instruction(instruction) => {
								access = table_access(instruction)
								PassesOn(passed_on(access))
							}
							_ => Passes
						}
					Instruction(instruction) =>
						match register_accesses(instruction) {
							Ok(access) => PassesOn(passed_on(access))
							Err(Opaque) => Reads(every_unit)
						}
					CallTo(_) => Reads(call_reads.get(at) ?? every_unit)
					_ => Flows
				},
		)
		read_from = |statement, at, after, labels|
			match reads_before.get(at) {
				Ok(Passes) => after
				Ok(Reads(bits)) => bits
				Ok(PassesOn(passed)) => read_through(passed, after)
				_ => read_before_flow(statement, { after, labels })
			}
		var $labels = base
		var $settled = False
		while !$settled {
			$settled = True
			var $read = frame_units
			var $at = statements.len()
			while $at > 0 {
				$at = $at - 1
				statement = statements.get($at) ?? crash "Moves.busy_sets: a statement"
				match statement {
					Mark(label) | SlowMark({ label, done: _ }) => {
						walked = !is_addressed($labels, label) and !stop_units.contains(label)
						if named.contains(label) and walked {
							known = label_reads($labels, label)
							now = both(known, $read)
							if now != known {
								$labels = { ..$labels, reads: $labels.reads.insert(label, now) }
								$settled = False
							}
						}
					}
					_ => {}
				}
				$read = read_from(statement, $at, $read, $labels)
			}
		}
		labels = $labels
		var $busy = []
		var $read = frame_units
		var $at = statements.len()
		while $at > 0 {
			$at = $at - 1
			statement = statements.get($at) ?? crash "Moves.busy_sets: a statement"
			$busy = $busy.append({
				read_after: $read,
				written: written.get($at) ?? crash "Moves.busy_sets: writes",
			})
			$read = read_from(statement, $at, $read, labels)
		}
		# Found last first: put in running order.
		var $running = List.with_capacity($busy.len())
		var $back = $busy.len()
		while $back > 0 {
			$back = $back - 1
			$running = $running.append($busy.get($back) ?? crash "Moves.busy_sets: a set")
		}
		$running
	}

	## A general register's bit in an `Access`.
	register_bit : X86.Register -> U32
	register_bit = |register| general_unit(register)

	## An xmm register's bit in an `Access`.
	xmm_bit : X86.Xmm -> U32
	xmm_bit = |xmm| xmm_unit(xmm)

	## Whether an instruction can't fault: InstructionTable's `faults_of`
	## says, a load faulting only off the frame (a place at `rbp` never
	## does). LoopRotation, Sinking and the folds read it.
	never_faults : X86.Instruction -> Bool
	never_faults = |instruction|
		match InstructionTable.faults_of(instruction) {
			Never => True
			WhereItLoads => InstructionTable.operands_of(instruction).mems.all(in_frame)
			May => False
		}
}

## The registers an instruction reads and writes, as bits: a general
## register's number is its bit, an xmm register's 16 more.
Access : { reads : U32, writes : U32 }

## Every register, as bits.
every_unit : U32
every_unit = 0xFFFFFFFF

## `rsp` and `rbp`, which are always read.
frame_units : U32
frame_units = U32.bitwise_or(general_unit(Rsp), general_unit(Rbp))

## A general register's bit.
general_unit : X86.Register -> U32
general_unit = |register| U32.shl_wrap(1, X86.register_index(register))

## An xmm register's bit.
xmm_unit : X86.Xmm -> U32
xmm_unit = |xmm| U32.shl_wrap(1, 16 + X86.xmm_index(xmm))

## The registers a memory operand reads: its base and its index.
mem_units : X86.Mem -> U32
mem_units = |mem|
	match mem {
		Based({ base, index: NoIndex, displacement: _ }) => general_unit(base)
		Based(
			{
				base,
				index: Scaled({ reg, scale: _ }),
				displacement: _,
			},
		) =>
			U32.bitwise_or(general_unit(base), general_unit(reg))
		Rip(_) => 0
	}

## Both sets of bits.
both : U32, U32 -> U32
both = |one, other| U32.bitwise_or(one, other)

## Whether an operation is a compare, which writes no register.
is_compare : X86.AluOperation -> Bool
is_compare = |operation|
	match operation {
		Cmp => True
		_ => False
	}

## The registers an instruction reads and writes, from InstructionTable's
## `operands_of` and its form's `implicit`, the one home of those facts;
## `Opaque` for those Moves reads as reading every register
## (`reads_every_register`).
register_accesses : X86.Instruction -> Try(Access, [Opaque])
register_accesses = |instruction|
	if reads_every_register(instruction) {
		Err(Opaque)
	} else {
		Ok(table_access(instruction))
	}

## The registers an instruction's operands, memory operands and form's
## `implicit` read and write, from InstructionTable: what it does on the
## way that falls through.
table_access : X86.Instruction -> Access
table_access = |instruction| {
	operands = InstructionTable.operands_of(instruction)
	implicit = InstructionTable.form_of(instruction).implicit
	unit_bit = |unit|
		match unit {
			General(register) => general_unit(register)
			Xmm(xmm) => xmm_unit(xmm)
		}
	units = |list| list.fold(0, |bits, unit| both(bits, unit_bit(unit)))
	generals = |list| list.fold(0, |bits, register| both(bits, general_unit(register)))
	based = operands.mems.fold(0, |bits, mem| both(bits, mem_units(mem)))
	{
		reads: both(both(units(operands.reads), based), generals(implicit.reads)),
		writes: both(units(operands.writes), generals(implicit.writes)),
	}
}

## The instructions Moves takes to read every register: those that leave
## the straight run (a jump, a call, a `ret`, a `syscall`) and those it
## doesn't follow (a 64-bit divide, `rep movsb`).
reads_every_register : X86.Instruction -> Bool
reads_every_register = |instruction|
	match instruction {
		Jmp(_) | Jcc(_) | Call(_) | CallReg(_) | Ret | Syscall => True
		Div(_) | Idiv(_) | RepMovsb => True
		_ => False
	}

## Whether a memory operand is a place at `rbp`, which a load never faults on.
in_frame : X86.Mem -> Bool
in_frame = |mem|
	match mem {
		Based(
			{ base, index: NoIndex, displacement: _ },
		) => X86.register_index(base) == X86.register_index(Rbp)
		_ => False
	}

## Whether an instruction is a plain move into a register, which may be
## taken out when nothing reads what it writes.
is_plain_move : X86.Instruction -> Bool
is_plain_move = |instruction|
	match instruction {
		MovRegReg(_) | MovRegImm(_) | Lea(_) => True
		MovqToXmm(_) | MovqFromXmm(_) | MovsdRegReg(_) => True
		MovRegMem({ to: _, from }) => in_frame(from)
		MovsdLoad({ to: _, from }) => in_frame(from)
		_ => False
	}

## Whether an instruction is a conversion between a general and an xmm
## register, which may be taken out when nothing reads what it writes, as a
## plain move is: it writes its one register and no flag, and never faults
## (a conversion's inexact or invalid answer is a masked exception, the
## answer as it is).
is_conversion : X86.Instruction -> Bool
is_conversion = |instruction|
	match instruction {
		Cvtsi2sd(_) | Cvttsd2si(_) | Cvtsi2sd32(_) | Cvttsd2si32(_) => True
		_ => False
	}

## What an instruction does to the registers read past it, by its access:
## it lets through those it doesn't write, and adds those it reads and the
## frame's. The read rule's one home.
PassedOn : { let_through : U32, added : U32 }

## An access's `PassedOn`.
passed_on : Access -> PassedOn
passed_on = |{ reads, writes }| {
	let_through: U32.bitwise_xor(writes, every_unit),
	added: both(reads, frame_units),
}

## The registers read before a statement that passes on `passed`, given
## those read after it.
read_through : PassedOn, U32 -> U32
read_through = |{ let_through, added }, after| both(U32.bitwise_and(after, let_through), added)

## The registers read before an instruction, given those read after it.
read_before : X86.Instruction, U32 -> U32
read_before = |instruction, after|
	match register_accesses(instruction) {
		Ok(access) => read_through(passed_on(access), after)
		Err(Opaque) => every_unit
	}

## One move into the register `through` and the move out of it after,
## joined into one move, when nothing reads `through` after the second;
## `Apart` when the two aren't such a pair.
one_move_of : X86.Instruction,
{
	next : X86.Instruction,
	after : U32,
} -> Try(X86.Instruction, [Apart])
one_move_of = |first, { next, after }| {
	through = match first {
		MovRegReg({ to, from: _ }) | MovRegImm({ to, value: _ }) | MovRegMem({ to, from: _ }) => to
		Lea({ to, from: _ }) | MovqFromXmm({ to, from: _ }) => to
		_ => return Err(Apart)
	}
	through_unit = general_unit(through)
	if U32.bitwise_and(
		after,
		through_unit,
	) != 0 or through_unit == general_unit(Rsp) or through_unit == general_unit(Rbp) {
		return Err(Apart)
	}
	reads_through = |register| X86.register_index(register) == X86.register_index(through)
	match (first, next) {
		(MovRegReg({ to: _, from: source }), MovRegReg({ to, from })) if reads_through(from) =>
			Ok(MovRegReg({ to, from: source }))
		(MovRegImm({ to: _, value }), MovRegReg({ to, from })) if reads_through(from) =>
			Ok(MovRegImm({ to, value }))
		(MovRegMem({ to: _, from: place }), MovRegReg({ to, from })) if reads_through(from) =>
			Ok(MovRegMem({ to, from: place }))
		(Lea({ to: _, from: place }), MovRegReg({ to, from })) if reads_through(from) =>
			Ok(Lea({ to, from: place }))
		(MovqFromXmm({ to: _, from: source }), MovRegReg({ to, from })) if reads_through(from) =>
			Ok(MovqFromXmm({ to, from: source }))
		(MovRegReg({ to: _, from: source }), MovMemReg({ to, from }))
		if reads_through(from) and U32.bitwise_and(mem_units(to), through_unit) == 0 =>
			Ok(MovMemReg({ to, from: source }))
		(MovRegReg({ to: _, from: source }), MovqToXmm({ to, from })) if reads_through(from) =>
			Ok(MovqToXmm({ to, from: source }))
		# An operation's source read through the register: from the source
		# itself, or as an immediate.
		(MovRegReg({ to: _, from: source }), Alu({ operation, to, from }))
		if reads_through(from) and !reads_through(to) =>
			Ok(Alu({ operation, to, from: source }))
		(MovRegReg({ to: _, from: source }), Imul({ to, from }))
		if reads_through(from) and !reads_through(to) =>
			Ok(Imul({ to, from: source }))
		(MovRegImm({ to: _, value }), Alu({ operation, to, from }))
		if reads_through(from) and !reads_through(to) and fits_i32(value) =>
			Ok(AluImm({ operation, to, value: value.to_i32_wrap() }))
		# A compare writes neither register, so its first may be read
		# through one too.
		(MovRegReg({ to: _, from: source }), Alu({ operation: Cmp, to, from }))
		if reads_through(to) and !reads_through(from) =>
			Ok(Alu({ operation: Cmp, to: source, from }))
		# A load of the frame read once, as the memory operand of its user.
		(MovRegMem({ to: _, from: place }), _) if in_frame(place) =>
			frame_load_folded(place, { user: next, through })
		_ => Err(Apart)
	}
}

## **A LOAD OF THE FRAME FOLDED INTO ITS USER.** `mov t, [rbp+d]` then a
## user that reads `t` once, as the operand a memory form takes, is that
## memory form (`add rax, [rbp+d]`, `cmp [rbp+d], rdx`); the caller holds
## that nothing reads `t` after the user and that nothing between them
## touches `t`, stores, faults or is a place another way reaches. A load of
## the frame never faults, so no trap moves. Each memory form writes the
## flags its register form writes (InstructionTable's expect), and `t`'s
## move out of the frame is the only thing that goes.
frame_load_folded : X86.Mem,
{
	user : X86.Instruction,
	through : X86.Register,
} -> Try(X86.Instruction, [Apart])
frame_load_folded = |place, { user, through }| {
	is_through = |register| X86.register_index(register) == X86.register_index(through)
	match user {
		Alu({ operation, to, from }) if is_through(from) and !is_through(to) =>
			Ok(AluMem({ operation, to, from: place }))
		Alu({ operation: Cmp, to, from }) if is_through(to) and !is_through(from) =>
			Ok(CmpMemReg({ left: place, right: from }))
		AluImm(
			{ operation: Cmp, to, value },
		) if is_through(to) => Ok(CmpMemImm({ left: place, value }))
		Imul({ to, from }) if is_through(from) and !is_through(to) => Ok(
			ImulMem({ to, from: place }),
		)
		MovRegReg({ to, from }) if is_through(from) and !is_through(to) =>
			Ok(MovRegMem({ to, from: place }))
		Test({ left, right }) if is_through(left) and !is_through(right) =>
			Ok(TestMem({ left: place, right }))
		Test({ left, right }) if is_through(right) and !is_through(left) =>
			Ok(TestMem({ left: place, right: left }))
		_ => Err(Apart)
	}
}

## The most kept instructions after a load of the frame that its user may
## be among: squares' farthest user is the second, and the bound keeps each
## load's look ahead short.
fold_window : U64
fold_window = 4

## A load of the frame sunk to its user among the instructions kept after it
## (`followers`, nearest first), and folded there (`frame_load_folded`): the
## user's place in the window and what it becomes. The rule: the user is the
## first that names the load's register and nothing reads that register
## after it; each one before it names neither that register nor `rsp` or
## `rbp` as written, writes no memory (`Moves.stores_nothing`) and can't
## fault (`never_faults`), so no store to the place, no trap and no other
## way comes between. The window holds a straight run only: a label a
## statement names, a jump or a call ends it.
frame_load_sunk : X86.Instruction,
List(
	{
		next : X86.Instruction,
		after : U32,
		at : U64,
	},
) -> Try({ place : U64, made : X86.Instruction }, [Apart])
frame_load_sunk = |load, followers| {
	(through, from) = match load {
		MovRegMem({ to, from: mem }) if in_frame(mem) => (to, mem)
		_ => return Err(Apart)
	}
	unit = general_unit(through)
	if U32.bitwise_and(unit, frame_units) != 0 {
		return Err(Apart)
	}
	var $place = 0
	for entry in followers {
		{ reads, writes } = match register_accesses(entry.next) {
			Ok(access) => access
			Err(Opaque) => return Err(Apart)
		}
		if U32.bitwise_and(both(reads, writes), unit) != 0 {
			if U32.bitwise_and(entry.after, unit) != 0 {
				return Err(Apart)
			}
			made = frame_load_folded(from, { user: entry.next, through })?
			return Ok({ place: $place, made })
		}
		passes = Moves.stores_nothing(entry.next) and Moves.never_faults(entry.next)
		if !passes or U32.bitwise_and(writes, frame_units) != 0 {
			return Err(Apart)
		}
		$place = $place + 1
	}
	Err(Apart)
}

## Whether an immediate fits an instruction's sign-extended 32 bits.
fits_i32 : I64 -> Bool
fits_i32 = |value| value >= -2147483648 and value <= 2147483647

## The statements, walked backward, with each plain move whose register
## nothing reads after taken out, and each pair `one_move_of` joins made one.
dead_dropped : List(Assembly.Statement),
{
	named : Set(Str),
	beside : Moves.Beside,
	walk : U64,
} -> { kept : List(Assembly.Statement), reads : Dict(Str, U32) }
dead_dropped = |statements, { named, beside, walk }| {
	labels = settled_labels(statements, { named, beside, walk })
	var $kept = List.with_capacity(statements.len())
	var $read = every_unit
	# The instructions kept just after this one in a straight run, nearest
	# first, at most `fold_window`, each with what is read after it and its
	# place in `$kept`.
	var $window = []
	# A while loop, last statement first, not a `for` over a range, whose
	# every step cost the dev build thousands of instructions on this hot
	# walk.
	var $at = statements.len()
	while $at > 0 {
		$at = $at - 1
		statement = statements.get($at) ?? crash "Moves.dead_dropped: a statement"
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) if !named.contains(label) => {
				$kept = $kept.append(statement)
			}
			Mark(_) | SlowMark(_) => {
				$kept = $kept.append(statement)
				$window = []
			}
			Instruction(instruction) => {
				nearest = $window.get(0)
				stepped = match (nearest, $window.get(1)) {
					(Ok(following), Ok(last)) => stepped_in_place(
						instruction,
						{
							following: { next: following.next, after: following.after },
							last: { next: last.next, after: last.after },
						},
					)
					_ => Err(Apart)
				}
				joining = match (nearest, stepped) {
					(_, Ok(_)) => Err(Apart)
					(Ok(following), _) => one_move_of(
						instruction,
						{ next: following.next, after: following.after },
					).map_ok(|made| { made, after: following.after })
					(Err(_), _) => Err(Apart)
				}
				folding = match (stepped, joining) {
					(Err(_), Err(_)) => frame_load_sunk(instruction, $window)
					_ => Err(Apart)
				}
				match (stepped, joining, folding) {
					(Ok({ made, after }), _, _) => {
						# The operation and the move back, kept already, go.
						$kept = drop_last_instruction(drop_last_instruction($kept))
						$kept = $kept.append(Instruction(made))
						$window = [
							{
								next: made,
								after,
								at: $kept.len() - 1,
							},
						]
						$read = read_before(made, after)
					}
					(_, Ok({ made, after }), _) => {
						$kept = drop_last_instruction($kept).append(Instruction(made))
						$window = [
							{
								next: made,
								after,
								at: $kept.len() - 1,
							},
						].concat($window.drop_first(1))
						$read = read_before(made, after)
					}
					(_, _, Ok({ place, made })) => {
						# The load goes; its user, kept already, takes its place.
						user = $window.get(place) ?? crash "Moves.dead_dropped: a user"
						folded = $kept.set(user.at, Instruction(made))
						$kept = folded ?? crash "Moves.dead_dropped: a place"
						window_folded = $window.set(place, { ..user, next: made })
						$window = window_folded ?? crash "Moves.dead_dropped: a user"
						$read = read_before(instruction, $read)
					}
					_ => {
						unread = match register_accesses(instruction) {
							Ok({ reads: _, writes }) =>
								(is_plain_move(instruction) or is_conversion(instruction))
									and U32.bitwise_and(writes, $read) == 0
							Err(Opaque) => False
						}
						if !unread {
							$kept = $kept.append(statement)
							$window = [
								{
									next: instruction,
									after: $read,
									at: $kept.len() - 1,
								},
							]
								.concat($window)
								.take_first(fold_window)
							$read = read_before(instruction, $read)
						}
					}
				}
			}
			_ => {
				$kept = $kept.append(statement)
				$window = []
				$read = read_before_flow(statement, { after: $read, labels })
			}
		}
	}
	{ kept: reverse_statements($kept), reads: labels.reads }
}

## Nothing beside: the whole program is walked.
alone : Moves.Beside
alone = { addressed: Set.empty(), reads: [Dict.empty(), Dict.empty()] }

## A register stepped in place through another, `mov t, s`, an operation on
## `t` and `mov s, t`, made the one operation on `s`, when nothing reads `t`
## after the last (`last.after`) and the operation's source isn't `t`:
## `mov rax, r9; add rax, 1; mov r9, rax` is `add r9, 1`. The flags are the
## operation's either way.
stepped_in_place : X86.Instruction,
{
	following : { next : X86.Instruction, after : U32 },
	last : { next : X86.Instruction, after : U32 },
} -> Try({ made : X86.Instruction, after : U32 }, [Apart])
stepped_in_place = |first, { following, last }| {
	(through, source) = match first {
		MovRegReg({ to, from }) => (to, from)
		_ => return Err(Apart)
	}
	same = |one, other| X86.register_index(one) == X86.register_index(other)
	moved_back = match last.next {
		MovRegReg({ to, from }) => same(to, source) and same(from, through)
		_ => False
	}
	unread = U32.bitwise_and(last.after, general_unit(through)) == 0
	if !moved_back or !unread or same(through, source) or same(through, Rsp) or same(through, Rbp) {
		return Err(Apart)
	}
	made = match following.next {
		Alu(
			{ operation, to, from },
		) if !is_compare(operation) and same(to, through) and !same(from, through) =>
			Ok(Alu({ operation, to: source, from }))
		AluImm({ operation, to, value }) if !is_compare(operation) and same(to, through) =>
			Ok(AluImm({ operation, to: source, value }))
		_ => Err(Apart)
	}?
	Ok({ made, after: last.after })
}

## What a backward walk knows of the labels: those a statement names; those
## among them whose address is taken, named by a call, a `lea` or a distance, where any
## register may be read; and what is read at each of the others, which only
## jumps reach; and what the walk takes of the labels others mark (`Beside`).
Labels : {
	named : Set(Str),
	addressed : Set(Str),
	reads : Dict(Str, U32),
	outside_addressed : Set(Str),
	outside : Dict(Str, U32),
	marked : Set(Str),
}

## The labels a call, a `lea` or a distance names.
addressed_labels : List(Assembly.Statement) -> Set(Str)
addressed_labels = |statements| {
	var $addressed = Set.empty()
	for statement in statements {
		match statement {
			CallTo(label) | Distance(label) | LeaTo({ to: _, label }) => {
				$addressed = $addressed.insert(label)
			}
			_ => {}
		}
	}
	$addressed
}

## Every label the statements mark.
marked_labels : List(Assembly.Statement) -> Set(Str)
marked_labels = |statements| {
	var $marked = Set.empty()
	for statement in statements {
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
				$marked = $marked.insert(label)
			}
			_ => {}
		}
	}
	$marked
}

## The registers read at a label: every one at a label whose address is
## taken, else what a declared stop declares (`stop_units`), else what the
## walk has found so far (none, before it has passed the label).
label_reads : Labels, Str -> U32
label_reads = |labels, label|
	if is_addressed(labels, label) {
		every_unit
	} else {
		match stop_units.get(label) {
			Ok(units) => units
			Err(_) =>
				match labels.reads.get(label) {
					Ok(reads) => reads
					Err(_) if labels.marked.contains(label) => 0
					Err(_) =>
						match labels.outside.get(label) {
							Ok(reads) => reads
							Err(_) => 0
						}
				}
		}
	}

## What a jump to each declared stop reads, as bits: what it declares
## (`RuntimeBuilders.stop_declarations`), the runtime's registers, and `rsp`
## and `rbp`, which are always read. A label not declared there isn't in it,
## so a walk finds its reads.
stop_units : Dict(Str, U32)
stop_units = {
	var $units = Dict.empty()
	for { label, reads } in RuntimeBuilders.stop_declarations {
		bits = both(units_of(reads.concat(RuntimeBuilders.runtime_registers)), frame_units)
		$units = $units.insert(label, bits)
	}
	$units
}

## Whether a label's address is taken, here or beside.
is_addressed : Labels, Str -> Bool
is_addressed = |
	labels,
	label,
| labels.addressed.contains(label) or labels.outside_addressed.contains(label)

## The registers read before a statement that is neither an instruction nor
## a label, given those read after it: a jump's are its label's, a
## conditional jump's both, a `lea` of a label its instruction's, and every
## one before anything else (a call, data, a distance).
read_before_flow : Assembly.Statement, { after : U32, labels : Labels } -> U32
read_before_flow = |statement, { after, labels }|
	match statement {
		JmpTo(label) => label_reads(labels, label)
		JccTo({ condition: _, label }) => both(after, label_reads(labels, label))
		LeaTo({ to, label: _ }) => read_before(Assembly.lea_of_label(to), after)
		_ => every_unit
	}

## The labels as a walk starts them, before any is settled: nothing yet
## found read at any.
unsettled_labels : List(Assembly.Statement),
{
	named : Set(Str),
	beside : Moves.Beside,
	walk : U64,
} -> Labels
unsettled_labels = |statements, { named, beside, walk }| {
	named,
	addressed: addressed_labels(statements),
	reads: Dict.empty(),
	outside_addressed: beside.addressed,
	outside: beside.reads.get(walk) ?? Dict.empty(),
	marked: if beside.reads.all(|reads| reads.is_empty()) {
		Set.empty()
	} else {
		marked_labels(statements)
	},
}

## What is read at each label only jumps reach, found by walking the
## statements backward again until no label's set grows: each set only
## grows, and a walk that grows none has found them all.
settled_labels : List(Assembly.Statement),
{
	named : Set(Str),
	beside : Moves.Beside,
	walk : U64,
} -> Labels
settled_labels = |statements, { named, beside, walk }| {
	var $labels = unsettled_labels(statements, { named, beside, walk })
	for _ in 0..<statements.len() {
		var $read = every_unit
		var $grown = False
		# A while loop, last statement first, not a `for` over a range, whose
		# every step cost the dev build thousands of instructions on this hot
		# walk.
		var $at = statements.len()
		while $at > 0 {
			$at = $at - 1
			statement = statements.get($at) ?? crash "Moves.settled_labels: a statement"
			match statement {
				Mark(label) | SlowMark({ label, done: _ }) => {
					walked = !is_addressed($labels, label) and !stop_units.contains(label)
					if named.contains(label) and walked {
						known = label_reads($labels, label)
						now = both(known, $read)
						if now != known {
							$labels = { ..$labels, reads: $labels.reads.insert(label, now) }
							$grown = True
						}
					}
				}
				Instruction(instruction) => {
					$read = read_before(instruction, $read)
				}
				_ => {
					$read = read_before_flow(statement, { after: $read, labels: $labels })
				}
			}
		}
		if !$grown {
			return $labels
		}
	}
	crash "Moves.settled_labels: what is read at the labels never settled"
}

## The statements in the other order, by a while loop from the last: a
## `for` over a range cost the dev build thousands of instructions a step.
reverse_statements : List(Assembly.Statement) -> List(Assembly.Statement)
reverse_statements = |statements| {
	var $out = List.with_capacity(statements.len())
	var $at = statements.len()
	while $at > 0 {
		$at = $at - 1
		statement = statements.get($at) ?? crash "Moves.reverse_statements: a statement"
		$out = $out.append(statement)
	}
	$out
}

## The backward walk's kept statements with the last instruction taken off,
## and any unnamed labels after it (kept later in the reversed list) kept.
drop_last_instruction : List(Assembly.Statement) -> List(Assembly.Statement)
drop_last_instruction = |kept| {
	# `kept` is read only before `$rest` takes it, so `$rest` is its one
	# owner and each `drop_last` is in place: a read of `kept` after would
	# copy the walk's statements on every join.
	walk = kept.len() + 1
	var $marks = []
	var $rest = kept
	for _ in 0..<walk {
		match $rest.last() {
			Ok(Instruction(_)) => {
				return $rest.drop_last(1).concat(reverse_statements($marks))
			}
			Ok(other) => {
				$marks = $marks.append(other)
				$rest = $rest.drop_last(1)
			}
			Err(_) => {
				return reverse_statements($marks)
			}
		}
	}
	crash "Moves.drop_last_instruction: the walk ends at an instruction or the start"
}

## A copy from one whole register to another, by their units' numbers (an
## xmm register's 16 more).
copy_of : X86.Instruction -> Try({ to : U8, from : U8 }, [NotCopy])
copy_of = |instruction|
	match instruction {
		MovRegReg({ to, from }) => Ok({
			to: X86.register_index(to),
			from: X86.register_index(from),
		})
		MovqToXmm({ to, from }) => Ok({
			to: 16 + X86.xmm_index(to),
			from: X86.register_index(from),
		})
		MovqFromXmm({ to, from }) => Ok({
			to: X86.register_index(to),
			from: 16 + X86.xmm_index(from),
		})
		_ => Err(NotCopy)
	}

## Two registers known to hold one value.
Same : { one : U8, other : U8 }

## Whether two registers are known to hold one value.
is_known_same : List(Same), Same -> Bool
is_known_same = |sames, { one, other }| {
	pairs = |same| same.one == one and same.other == other
	sames.any(|same| pairs(same) or pairs({ one: same.other, other: same.one }))
}

## What is known with the registers `written` (as bits) written.
without_written : List(Same), U32 -> List(Same)
without_written = |sames, written|
	sames.drop_if(
		|same| U32.bitwise_and(
			written,
			both(U32.shl_wrap(1, same.one), U32.shl_wrap(1, same.other)),
		) != 0,
	)

## A whole number made of a double (`cvttsd2si`): the general register
## `to` holds the integer part of the xmm register `from`, by their units'
## numbers.
Truncated : { to : U8, from : U8 }

## What is known with the registers `written` (as bits) written.
truncations_without : List(Truncated), U32 -> List(Truncated)
truncations_without = |truncations, written|
	truncations.drop_if(
		|truncated| U32.bitwise_and(
			written,
			both(U32.shl_wrap(1, truncated.to), U32.shl_wrap(1, truncated.from)),
		) != 0,
	)

## A `cvttsd2si` whose register already holds what it would make: the same
## register made of the same xmm register, or of one known to hold its value.
is_known_truncation : { truncations : List(Truncated), sames : List(Same) }, X86.Instruction -> Bool
is_known_truncation = |{ truncations, sames }, instruction|
	match instruction {
		Cvttsd2si({ to, from }) => {
			to_unit = X86.register_index(to)
			from_unit = 16 + X86.xmm_index(from)
			same_source = |source| {
				known = is_known_same(sames, { one: source, other: from_unit })
				source == from_unit or known
			}
			truncations.any(|truncated| truncated.to == to_unit and same_source(truncated.from))
		}
		_ => False
	}

## The truncation an instruction makes, if it is a `cvttsd2si`.
truncation_made : X86.Instruction -> List(Truncated)
truncation_made = |instruction|
	match instruction {
		Cvttsd2si({ to, from }) => [{ to: X86.register_index(to), from: 16 + X86.xmm_index(from) }]
		_ => []
	}

## The statements, walked forward, with each copy between two registers
## known to hold one value taken out, and each `cvttsd2si` into a register
## that already holds what it would make. What is known holds along a
## straight run and past a conditional jump, which writes no register, to
## the way that falls through.
copies_dropped : List(Assembly.Statement), Set(Str) -> List(Assembly.Statement)
copies_dropped = |statements, named| {
	var $kept = List.with_capacity(statements.len())
	var $sames = []
	var $truncations = []
	var $copies = []
	for statement in statements {
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) if !named.contains(label) => {
				$kept = $kept.append(statement)
			}
			JccTo(_) => {
				$kept = $kept.append(statement)
			}
			Instruction(given) => {
				instruction = reads_forwarded(given, $copies)
				$copies = copies_after($copies, instruction)
				match (copy_of(instruction), register_accesses(instruction)) {
					(Ok({ to, from }), _) =>
						if to == from or is_known_same($sames, { one: to, other: from }) {
							{}
						} else {
							$truncations = truncations_without($truncations, U32.shl_wrap(1, to))
							kept_sames = without_written($sames, U32.shl_wrap(1, to))
							$sames =
								kept_sames
									.keep_if(|same| same.one == from or same.other == from)
									.map(
										|same| {
											one: to,
											other: if same.one == from {
												same.other
											} else {
												same.one
											},
										},
									)
									.concat(kept_sames)
									.append({ one: to, other: from })
							$kept = $kept.append(Instruction(instruction))
						}
					(Err(NotCopy), Ok({ reads: _, writes })) => {
						known = { truncations: $truncations, sames: $sames }
						if !is_known_truncation(known, instruction) {
							$sames = without_written($sames, writes)
							made = truncation_made(instruction)
							$truncations = truncations_without($truncations, writes).concat(made)
							$kept = $kept.append(Instruction(instruction))
						}
					}
					(Err(NotCopy), Err(Opaque)) => {
						$sames = []
						$truncations = []
						$kept = $kept.append(Instruction(instruction))
					}
				}
			}
			_ => {
				$sames = []
				$truncations = []
				$copies = []
				$kept = $kept.append(statement)
			}
		}
	}
	$kept
}

## A general register a copy made (`mov copy, source`), known to hold its
## source's value while neither is written.
Copied : { copy : X86.Register, source : X86.Register }

## The copies known after an instruction: those of a register it writes, or
## from one, forgotten (all of them after one `accesses` can't describe),
## and the copy it makes, of one general register into another, neither
## `rsp` nor `rbp`, known.
copies_after : List(Copied), X86.Instruction -> List(Copied)
copies_after = |copies, instruction| {
	written = match register_accesses(instruction) {
		Ok({ reads: _, writes }) => writes
		Err(Opaque) => every_unit
	}
	touched = |copied| both(general_unit(copied.copy), general_unit(copied.source))
	kept = copies.drop_if(|copied| U32.bitwise_and(touched(copied), written) != 0)
	match instruction {
		MovRegReg({ to, from }) => {
			plain = U32.bitwise_and(both(general_unit(to), general_unit(from)), frame_units) == 0
			if plain and X86.register_index(to) != X86.register_index(from) {
				kept.append({ copy: to, source: from })
			} else {
				kept
			}
		}
		_ => kept
	}
}

## The register a read of `register` reads instead: the source of the copy
## that made it, when one is known, else itself.
forwarded_register : List(Copied), X86.Register -> X86.Register
forwarded_register = |copies, register| {
	index = X86.register_index(register)
	match copies.find_first(|copied| X86.register_index(copied.copy) == index) {
		Ok(copied) => copied.source
		Err(_) => register
	}
}

## A memory operand with its base and index read through `forwarded_register`.
forwarded_mem : List(Copied), X86.Mem -> X86.Mem
forwarded_mem = |copies, mem|
	match mem {
		Based({ base, index: NoIndex, displacement }) => Based({
			base: forwarded_register(copies, base),
			index: NoIndex,
			displacement,
		})
		Based(
			{
				base,
				index: Scaled({ reg, scale }),
				displacement,
			},
		) => Based({
			base: forwarded_register(copies, base),
			index: Scaled({ reg: forwarded_register(copies, reg), scale }),
			displacement,
		})
		Rip(_) => mem
	}

## **AN INSTRUCTION'S READS OF COPIES MADE READS OF THEIR SOURCES**, as an
## allow-list of operands only read: a move's source, a memory operand's base
## and index, an operation's source (not when it is the destination too,
## which it also writes), a compare's and a test's both. Any other operand,
## and any instruction not listed, is left as it was.
reads_forwarded : X86.Instruction, List(Copied) -> X86.Instruction
reads_forwarded = |instruction, copies| {
	if copies.is_empty() {
		return instruction
	}
	reg = |register| forwarded_register(copies, register)
	mem = |place| forwarded_mem(copies, place)
	apart = |one, other| X86.register_index(one) != X86.register_index(other)
	match instruction {
		MovRegReg({ to, from }) => MovRegReg({ to, from: reg(from) })
		MovMemReg({ to, from }) => MovMemReg({ to: mem(to), from: reg(from) })
		MovRegMem({ to, from }) => MovRegMem({ to, from: mem(from) })
		MovzxByteLoad({ to, from }) => MovzxByteLoad({ to, from: mem(from) })
		Lea({ to, from }) => Lea({ to, from: mem(from) })
		Alu({ operation: Cmp, to, from }) => Alu({
			operation: Cmp,
			to: reg(to),
			from: reg(from),
		})
		Alu({ operation, to, from }) if apart(to, from) => Alu({ operation, to, from: reg(from) })
		AluImm({ operation: Cmp, to, value }) => AluImm({
			operation: Cmp,
			to: reg(to),
			value,
		})
		AluMem({ operation: Cmp, to, from }) => AluMem({
			operation: Cmp,
			to: reg(to),
			from: mem(from),
		})
		AluMem({ operation, to, from }) => AluMem({ operation, to, from: mem(from) })
		Imul({ to, from }) if apart(to, from) => Imul({ to, from: reg(from) })
		ImulMem({ to, from }) => ImulMem({ to, from: mem(from) })
		CmpMemReg({ left, right }) => CmpMemReg({ left: mem(left), right: reg(right) })
		CmpMemImm({ left, value }) => CmpMemImm({ left: mem(left), value })
		CmpByteMemImm({ left, value }) => CmpByteMemImm({ left: mem(left), value })
		TestMem({ left, right }) => TestMem({ left: mem(left), right: reg(right) })
		Test({ left, right }) => Test({ left: reg(left), right: reg(right) })
		_ => instruction
	}
}

## Whether `trim_moves` makes of `statements` the code of `expected`, for
## the expects.
trims_to : List(Assembly.Statement), List(Assembly.Statement) -> Bool
trims_to = |statements, expected|
	Assembly.assemble(Moves.trim_moves(statements)) == Assembly.assemble(expected)

## The frame's place at `displacement`, for the expects.
slot : I32 -> X86.Mem
slot = |displacement| Based({ base: Rbp, index: NoIndex, displacement })

## A load through rax into r9, rax written again after: one load into r9.
expect {
	trims_to(
		[
			Instruction(MovRegMem({ to: Rax, from: slot(-8) })),
			Instruction(MovRegReg({ to: R9, from: Rax })),
			Instruction(MovRegMem({ to: Rax, from: slot(-16) })),
			Instruction(MovMemReg({ to: slot(-24), from: Rax })),
			Instruction(MovMemReg({ to: slot(-32), from: R9 })),
			Instruction(Ret),
		],
		[
			Instruction(MovRegMem({ to: R9, from: slot(-8) })),
			Instruction(MovRegMem({ to: Rax, from: slot(-16) })),
			Instruction(MovMemReg({ to: slot(-24), from: Rax })),
			Instruction(MovMemReg({ to: slot(-32), from: R9 })),
			Instruction(Ret),
		],
	)
}

## A copy back of a register that holds the value already goes, and a move
## overwritten before it is read goes.
expect {
	trims_to(
		[
			Instruction(MovRegReg({ to: R9, from: Rax })),
			Instruction(MovMemReg({ to: slot(-8), from: Rax })),
			Instruction(MovRegReg({ to: Rax, from: R9 })),
			Instruction(MovRegImm({ to: R10, value: 1 })),
			Instruction(MovRegImm({ to: R10, value: 2 })),
			Instruction(Ret),
		],
		[
			Instruction(MovRegReg({ to: R9, from: Rax })),
			Instruction(MovMemReg({ to: slot(-8), from: Rax })),
			Instruction(MovRegImm({ to: R10, value: 2 })),
			Instruction(Ret),
		],
	)
}

## A length made a double and back that nothing reads goes, each conversion
## and move of it; a conversion whose answer is read stays.
expect {
	dropped = [
		Assembly.Statement.Instruction(Cvtsi2sd({ to: Xmm0, from: Rcx })),
		Instruction(MovqFromXmm({ to: R11, from: Xmm0 })),
		Instruction(MovqToXmm({ to: Xmm0, from: R11 })),
		Instruction(Cvttsd2si({ to: Rax, from: Xmm0 })),
		Instruction(MovRegImm({ to: Rax, value: 0 })),
		Instruction(MovRegImm({ to: R11, value: 0 })),
		Instruction(MovqToXmm({ to: Xmm0, from: Rcx })),
		Instruction(Ret),
	]
	read = [
		Assembly.Statement.Instruction(Cvtsi2sd({ to: Xmm0, from: Rcx })),
		Instruction(Cvttsd2si({ to: Rax, from: Xmm0 })),
		Instruction(MovMemReg({ to: slot(-8), from: Rax })),
		Instruction(MovRegImm({ to: Rax, value: 0 })),
		Instruction(MovqToXmm({ to: Xmm0, from: Rcx })),
		Instruction(Ret),
	]
	trims_to(dropped, dropped.drop_first(4))
		and trims_to(read, read)
}

## A second `cvttsd2si` of the same value into the same register goes, past
## a conditional jump, which writes no register; with that register written
## between, it stays.
expect {
	head = [
		Assembly.Statement.Instruction(MovqToXmm({ to: Xmm0, from: R9 })),
		Instruction(Cvttsd2si({ to: Rcx, from: Xmm0 })),
		JccTo({ condition: Ae, label: "out" }),
		Instruction(MovRegReg({ to: Rax, from: R9 })),
		Instruction(MovqToXmm({ to: Xmm1, from: Rax })),
	]
	tail = [
		Assembly.Statement.Instruction(MovMemReg({ to: slot(-8), from: Rcx })),
		Instruction(Ret),
		Mark("out"),
		Instruction(Ret),
	]
	again = Assembly.Statement.Instruction(Cvttsd2si({ to: Rcx, from: Xmm1 }))
	stepped = Instruction(
		AluImm({
			operation: Add,
			to: Rcx,
			value: 1,
		}),
	)
	spoiled = head.append(stepped).append(again).concat(tail)
	trims_to(head.append(again).concat(tail), head.concat(tail)) and trims_to(spoiled, spoiled)
}

## A jump reads what its label reads: `rax`, read at the loop's top, stays
## though the way that falls through writes it again, and `rcx`, read on
## neither way, goes.
expect {
	trims_to(
		[
			Mark("top"),
			Instruction(MovMemReg({ to: slot(-16), from: Rax })),
			Instruction(MovRegImm({ to: Rax, value: 1 })),
			Instruction(MovRegImm({ to: Rcx, value: 2 })),
			JccTo({ condition: E, label: "top" }),
			Instruction(MovRegImm({ to: Rax, value: 3 })),
			JmpTo("top"),
		],
		[
			Mark("top"),
			Instruction(MovMemReg({ to: slot(-16), from: Rax })),
			Instruction(MovRegImm({ to: Rax, value: 1 })),
			JccTo({ condition: E, label: "top" }),
			Instruction(MovRegImm({ to: Rax, value: 3 })),
			JmpTo("top"),
		],
	)
}

## A load of the frame read once, by the next instruction, is that
## instruction's memory operand: `add`, `cmp` either way, `cmp` with an
## immediate, `imul` and `test`, `rax` written after each.
expect {
	folded = |user, made|
		trims_to(
			[
				Instruction(MovRegMem({ to: Rax, from: slot(-16) })),
				Instruction(user),
				Instruction(MovRegImm({ to: Rax, value: 0 })),
				Instruction(Ret),
			],
			[
				Instruction(made),
				Instruction(MovRegImm({ to: Rax, value: 0 })),
				Instruction(Ret),
			],
		)
	folded(
		Alu({
			operation: Add,
			to: R9,
			from: Rax,
		}),
		AluMem({
			operation: Add,
			to: R9,
			from: slot(-16),
		}),
	)
		and folded(
			Alu({
				operation: Cmp,
				to: R11,
				from: Rax,
			}),
			AluMem({
				operation: Cmp,
				to: R11,
				from: slot(-16),
			}),
		)
		and folded(
			Alu({
				operation: Cmp,
				to: Rax,
				from: Rdx,
			}),
			CmpMemReg({ left: slot(-16), right: Rdx }),
		)
		and folded(
			AluImm({
				operation: Cmp,
				to: Rax,
				value: 7,
			}),
			CmpMemImm({ left: slot(-16), value: 7 }),
		)
		and folded(Imul({ to: Rcx, from: Rax }), ImulMem({ to: Rcx, from: slot(-16) }))
		and folded(Test({ left: Rax, right: R9 }), TestMem({ left: slot(-16), right: R9 }))
		and folded(Test({ left: R9, right: Rax }), TestMem({ left: slot(-16), right: R9 }))
}

## The plants: no fold when the register is read after its user, when the
## user reads it twice or writes it, when the load is not of the frame, or
## when a label a jump names stands between the load and its user.
expect {
	kept = |body| trims_to(body, body)
	load = Assembly.Statement.Instruction(MovRegMem({ to: Rax, from: slot(-16) }))
	elsewhere = Assembly.Statement.Instruction(
		MovRegMem({
			to: Rax,
			from: Based({
				base: Rdi,
				index: NoIndex,
				displacement: 0,
			}),
		}),
	)
	add_into = Assembly.Statement.Instruction(
		Alu({
			operation: Add,
			to: R9,
			from: Rax,
		}),
	)
	reset = Assembly.Statement.Instruction(MovRegImm({ to: Rax, value: 0 }))
	stored_r9 = Assembly.Statement.Instruction(MovMemReg({ to: slot(-8), from: R9 }))
	read_after = [
		load,
		add_into,
		Instruction(MovMemReg({ to: slot(-8), from: Rax })),
		Instruction(Ret),
	]
	twice = [
		load,
		Instruction(
			Alu({
				operation: Add,
				to: Rax,
				from: Rax,
			}),
		),
		stored_r9,
		Instruction(MovMemReg({ to: slot(-24), from: Rax })),
		reset,
		Instruction(Ret),
	]
	written = [
		load,
		Instruction(
			Alu({
				operation: Add,
				to: Rax,
				from: R9,
			}),
		),
		Instruction(MovMemReg({ to: slot(-24), from: Rax })),
		reset,
		Instruction(Ret),
	]
	not_frame = [
		elsewhere,
		add_into,
		stored_r9,
		reset,
		Instruction(Ret),
	]
	labelled = [
		load,
		Mark("again"),
		add_into,
		stored_r9,
		reset,
		JmpTo("again"),
	]
	kept(read_after) and kept(twice) and kept(written) and kept(not_frame) and kept(labelled)
}

## A load of the frame sinks past instructions that don't name its register
## to its user, up to `fold_window` instructions on: with three between it
## folds, with four (a use past the window) it stays.
expect {
	load = Assembly.Statement.Instruction(MovRegMem({ to: Rax, from: slot(-16) }))
	user = Assembly.Statement.Instruction(
		Alu({
			operation: Add,
			to: R9,
			from: Rax,
		}),
	)
	made = Assembly.Statement.Instruction(
		AluMem({
			operation: Add,
			to: R9,
			from: slot(-16),
		}),
	)
	ending = [Instruction(MovRegImm({ to: Rax, value: 0 })), Instruction(Ret)]
	between = |count| List.repeat(
		Assembly.Statement.Instruction(
			AluImm({
				operation: Add,
				to: R10,
				value: 1,
			}),
		),
		count,
	)
	three = [[load], between(3), [user], ending].join()
	four = [[load], between(4), [user], ending].join()
	trims_to(three, [between(3), [made], ending].join()) and trims_to(four, four)
}

## A `mov rcx, rbx` into `imul`'s source is `imul` of `rbx`, and the load
## of `rbx` from the frame then sinks past `mov rax, r11` into it, as
## squares' `(left + side) * width` lowers.
expect {
	trims_to(
		[
			Instruction(MovRegMem({ to: Rbx, from: slot(-16) })),
			Instruction(MovRegReg({ to: Rax, from: R11 })),
			Instruction(MovRegReg({ to: Rcx, from: Rbx })),
			Instruction(Imul({ to: Rax, from: Rcx })),
			Instruction(MovRegImm({ to: Rcx, value: 1 })),
			Instruction(MovRegImm({ to: Rbx, value: 2 })),
			Instruction(Ret),
		],
		[
			Instruction(MovRegReg({ to: Rax, from: R11 })),
			Instruction(ImulMem({ to: Rax, from: slot(-16) })),
			Instruction(MovRegImm({ to: Rcx, value: 1 })),
			Instruction(MovRegImm({ to: Rbx, value: 2 })),
			Instruction(Ret),
		],
	)
}

## The plants for the window: no load sinks past a store to its place or to
## anywhere else, a conditional jump, a label a jump names, a call, a 64-bit
## divide (which Moves can't describe), or a 32-bit divide, which writes no
## memory but may fault (`never_faults`).
expect {
	load = Assembly.Statement.Instruction(MovRegMem({ to: R11, from: slot(-16) }))
	user = Assembly.Statement.Instruction(
		Alu({
			operation: Add,
			to: R9,
			from: R11,
		}),
	)
	ending = [
		Instruction(MovRegImm({ to: R11, value: 0 })),
		Instruction(Ret),
		Mark("out"),
		Instruction(Ret),
	]
	kept = |between| {
		body = [[load], between, [user], ending].join()
		trims_to(body, body)
	}
	elsewhere = Based({
		base: Rdi,
		index: NoIndex,
		displacement: 0,
	})
	kept([Instruction(MovMemReg({ to: slot(-16), from: R10 }))])
		and kept([Instruction(MovMemReg({ to: elsewhere, from: R10 }))])
		and kept([JccTo({ condition: E, label: "out" })])
		and kept([Mark("again"), JccTo({ condition: E, label: "again" })])
		and kept([CallTo("out")])
		and kept([Instruction(Idiv(Rcx))])
		and kept([Instruction(Div32(Rcx))])
}

## A call and a `ret` read every register: nothing before them goes.
expect {
	body = [
		Assembly.Statement.Instruction(MovRegImm({ to: Rcx, value: 1 })),
		CallTo("routine"),
		Instruction(MovRegImm({ to: Rdx, value: 1 })),
		Instruction(Ret),
		Mark("routine"),
		Instruction(Ret),
	]
	trims_to(body, body)
}

## A load from anywhere but the frame stays, though nothing reads it.
expect {
	body = [
		Assembly.Statement.Instruction(
			MovRegMem({
				to: Rax,
				from: Based({
					base: Rdi,
					index: NoIndex,
					displacement: 0,
				}),
			}),
		),
		Instruction(MovRegImm({ to: Rax, value: 1 })),
		Instruction(Ret),
	]
	trims_to(body, body)
}

## A jump to a declared stop reads only what the stop declares: before
## `lea rsi, text; jmp runtime_kava_trap` a move into `r11` or `r9` goes;
## before the heap's block stop, which reads `r9`, the move into `r9` stays.
## The same code at a label not declared keeps both, and so does a declared
## stop whose address is taken.
expect {
	moved = [
		Assembly.Statement.Instruction(MovRegReg({ to: R11, from: Rax })),
		Instruction(MovRegReg({ to: R9, from: Rax })),
	]
	stopping = |label, kept|
		[
			kept,
			[
				LeaTo({ to: Rsi, label: "text" }),
				JmpTo(label),
				Mark(label),
				Instruction(Syscall),
				Mark("text"),
				Data([0]),
			],
		].join()
	trap = RuntimeBuilders.kava_trap
	block = RuntimeBuilders.heap_block_stop
	r9_kept = moved.drop_first(1)
	addressed = stopping(trap, moved).concat([LeaTo({ to: Rax, label: trap })])
	trims_to(stopping(trap, moved), stopping(trap, []))
		and trims_to(stopping(block, moved), stopping(block, r9_kept))
		and trims_to(stopping("quit", moved), stopping("quit", moved))
		and trims_to(addressed, addressed)
}

## The registers, as bits.
units_of : List(X86.Register) -> U32
units_of = |registers| registers.fold(0, |bits, register| both(bits, general_unit(register)))

## What a call is taken to leave written when the walk can't follow its
## callee (one already on the way to this call, as a routine that calls
## itself is, or one that never returns): `rax`, which it returns, and the
## xmm registers, which no routine keeps. No other register counts.
call_unknown_written : U32
call_unknown_written = both(general_unit(Rax), U32.shl_wrap(0xFFFF, 16))

## One statement's step in a forward walk (`reads_walked`,
## `callee_written`), given the registers every way to it has written:
## `Goes` with what it reads and its ways, the places it goes on to, each with what is
## written there; `Returns` for a `ret`; `Unknown` for what the access table
## can't describe (an opaque instruction, data, a distance).
WalkStep : [
	Goes({ reads : U32, ways : List((U64, U32)) }),
	Returns,
	Unknown,
]

## A forward walk's step (`WalkStep`). A call goes on after it with what the
## callee writes on every way to its `ret` (`callee_written`), or
## `call_unknown_written` for a callee in `visiting`; with `enters`, it goes
## into the callee too, so the callee's reads are held as well.
step_of : List(Assembly.Statement),
{
	at : U64,
	known : U32,
	places : Dict(Str, U64),
	visiting : Set(Str),
	enters : Bool,
} -> WalkStep
step_of = |statements, { at, known, places, visiting, enters }| {
	statement = statements.get(at) ?? crash "Moves.step_of: a way past the code's end"
	to = |label| places.get(label) ?? crash "Moves.step_of: a label no statement marks"
	on = |reads, written| Goes({ reads, ways: [(at + 1, both(known, written))] })
	match statement {
		Mark(_) | SlowMark(_) => on(0, 0)
		Instruction(Ret) => Returns
		Instruction(Syscall) =>
			if is_exit(statements, at) {
				Goes({ reads: units_of([Rax, Rdi]), ways: [] })
			} else {
				on(units_of([Rax, Rdi, Rsi, Rdx]), units_of([Rax, Rcx, R11]))
			}
		# `xor r, r` zeroes `r`, reading nothing.
		Instruction(
			Alu({ operation: Xor, to: zeroed, from }),
		) if X86.register_index(zeroed) == X86.register_index(from) => on(0, general_unit(zeroed))
		Instruction(instruction) =>
			match register_accesses(instruction) {
				Ok({ reads, writes }) => on(reads, writes)
				Err(Opaque) => Unknown
			}
		JmpTo(label) => Goes({ reads: 0, ways: [(to(label), known)] })
		JccTo({ condition: _, label }) => {
			Goes({ reads: 0, ways: [(to(label), known), (at + 1, known)] })
		}
		CallTo(label) => {
			entry = to(label)
			written =
				if visiting.contains(label) {
					call_unknown_written
				} else {
					callee_written(statements, { entry, places, visiting: visiting.insert(label) })
				}
			returned = (at + 1, both(known, written))
			Goes({
				reads: 0,
				ways: if enters {
					[(entry, known), returned]
				} else {
					[returned]
				},
			})
		}
		LeaTo({ to: register, label: _ }) => on(0, general_unit(register))
		Data(_) | Distance(_) => Unknown
	}
}

## The registers a routine from `entry` writes on every way to its `ret`: a
## forward walk from nothing written, met at each `ret`. A way the walk
## can't describe (`Unknown`) counts only what it wrote before, and a
## routine no way of which returns writes `call_unknown_written`. A call
## within it goes on with its own callee's (`step_of`), not into it.
callee_written : List(Assembly.Statement),
{
	entry : U64,
	places : Dict(Str, U64),
	visiting : Set(Str),
} -> U32
callee_written = |statements, { entry, places, visiting }| {
	var $written = Dict.empty()
	var $work = [(entry, 0)]
	var $returned = every_unit
	var $returns = False
	while !$work.is_empty() {
		(at, arriving) = $work.last() ?? crash "Moves.callee_written: a place"
		$work = $work.drop_last(1)
		known = match $written.get(at) {
			Ok(before) => U32.bitwise_and(before, arriving)
			Err(_) => arriving
		}
		if $written.get(at) != Ok(known) {
			$written = $written.insert(at, known)
			step = step_of(
				statements,
				{
					at,
					known,
					places,
					visiting,
					enters: False,
				},
			)
			match step {
				Goes({ reads: _, ways }) => {
					$work = $work.concat(ways)
				}
				Returns | Unknown => {
					$returned = U32.bitwise_and($returned, known)
					$returns = True
				}
			}
		}
	}
	if $returns {
		$returned
	} else {
		call_unknown_written
	}
}

## Whether the `syscall` at `at` is the exit: `mov rax, 231` just before it,
## or before the one instruction just before it, which doesn't write `rax`.
## A label between (a place another jump can reach) makes it no exit.
is_exit : List(Assembly.Statement), U64 -> Bool
is_exit = |statements, at| {
	sets_exit = |back|
		if at < back {
			False
		} else {
			match statements.get(at - back) {
				Ok(Instruction(MovRegImm({ to: Rax, value: 231 }))) => True
				_ => False
			}
		}
	keeps_rax =
		if at < 1 {
			False
		} else {
			match statements.get(at - 1) {
				Ok(Instruction(instruction)) =>
					match register_accesses(instruction) {
						Ok({ reads: _, writes }) => U32.bitwise_and(writes, general_unit(Rax)) == 0
						Err(Opaque) => False
					}
				_ => False
			}
		}
	sets_exit(1) or (keeps_rax and sets_exit(2))
}

## **ONE READ ALLOWED BY NAME.** `cvtsi2sd` writes only an xmm register's
## lower half and keeps its upper half, so the access table counts it as
## reading the register it writes. In `runtime_heap_block_item` (Heap's
## `block_check_items`), an Int32 array's item's round trip converts into
## `xmm1`, which no way to the heap check's stop has written, and reads back
## only the lower half (`movq rsi, xmm1`), so the upper half it keeps is never
## read. That one read, by a `cvtsi2sd` into `xmm1` in the straight run that
## label starts, is allowed; every other read is held to the rule.
merge_read_allowed : List(Assembly.Statement), U64 -> U32
merge_read_allowed = |statements, at| {
	merging = match statements.get(at) {
		Ok(Instruction(Cvtsi2sd32({ to, from: _ }))) => X86.xmm_index(to) == X86.xmm_index(Xmm1)
		_ => False
	}
	if !merging {
		return 0
	}
	var $back = at
	while $back > 0 {
		$back = $back - 1
		match statements.get($back) {
			Ok(Mark(label)) | Ok(SlowMark({ label, done: _ })) =>
				return if label == "runtime_heap_block_item" {
					xmm_unit(Xmm1)
				} else {
					0
				}
			_ => {}
		}
	}
	0
}

## One stop's ways from `entry` walked forward (`declared_reads_checked`):
## at each statement, the registers every way to it has written; a read of
## one unwritten and not `allowed` is `Undeclared`. The walk goes into each
## routine called and on after the call with what the callee writes on every
## way to its `ret` (`step_of`).
reads_walked : List(Assembly.Statement),
{
	stop : Str,
	entry : U64,
	allowed : U32,
	places : Dict(Str, U64),
} -> Try({}, [Undeclared({ stop : Str, register : U8 }), Unread({ stop : Str, at : U64 })])
reads_walked = |statements, { stop, entry, allowed, places }| {
	var $written = Dict.empty()
	var $work = [(entry, 0)]
	while !$work.is_empty() {
		(at, arriving) = $work.last() ?? crash "Moves.reads_walked: a place"
		$work = $work.drop_last(1)
		known = match $written.get(at) {
			Ok(before) => U32.bitwise_and(before, arriving)
			Err(_) => arriving
		}
		if $written.get(at) != Ok(known) {
			$written = $written.insert(at, known)
			step = step_of(
				statements,
				{
					at,
					known,
					places,
					visiting: Set.empty(),
					enters: True,
				},
			)
			match step {
				Goes({ reads, ways }) => {
					held = both(both(known, allowed), merge_read_allowed(statements, at))
					missing = U32.bitwise_and(reads, U32.bitwise_xor(held, every_unit))
					if missing != 0 {
						var $register = 0
						while U32.bitwise_and(missing, U32.shl_wrap(1, $register)) == 0 {
							$register = $register + 1
						}
						return Err(Undeclared({ stop, register: $register }))
					}
					$work = $work.concat(ways)
				}
				Returns => {}
				Unknown => return Err(Unread({ stop, at }))
			}
		}
	}
	Ok({})
}

## A stop that reads a register it doesn't declare is refused: the kava
## trap's code reading `r9` (the plant), against the same code reading
## `rsi`, which it declares; and a stop that writes `r9` before reading it
## passes.
expect {
	trap = RuntimeBuilders.kava_trap
	routine = |body|
		[
			[Assembly.Statement.Mark(trap)],
			body,
			[
				Instruction(MovRegImm({ to: Rax, value: 231 })),
				Instruction(MovRegImm({ to: Rdi, value: 1 })),
				Instruction(Syscall),
			],
		].join()
	reading = |register| [Assembly.Statement.Instruction(MovRegReg({ to: Rdx, from: register }))]
	zeroed = Assembly.Statement.Instruction(MovRegImm({ to: R9, value: 0 }))
	written_first = [zeroed].concat(reading(R9))
	r9 = X86.register_index(R9)
	planted = Moves.declared_reads_checked(routine(reading(R9)))
	planted == Err(Undeclared({ stop: trap, register: r9 }))
		and Moves.declared_reads_checked(routine(reading(Rsi))) == Ok({})
		and Moves.declared_reads_checked(routine(written_first)) == Ok({})
}

## A call leaves written only what its callee writes on every way to its
## `ret`: the kava trap reading `r9` after a call of a routine that writes
## `rcx` and `rax` but not `r9` is refused (the plant), and passes when the
## routine writes `r9` on both its ways.
expect {
	trap = RuntimeBuilders.kava_trap
	calling = |callee_body|
		[
			[Assembly.Statement.Mark(trap), CallTo("callee")],
			[
				Instruction(MovRegReg({ to: Rdx, from: R9 })),
				Instruction(MovRegImm({ to: Rax, value: 231 })),
				Instruction(MovRegImm({ to: Rdi, value: 1 })),
				Instruction(Syscall),
				Mark("callee"),
			],
			callee_body,
			[Instruction(Ret)],
		].join()
	written = |register| Assembly.Statement.Instruction(MovRegImm({ to: register, value: 0 }))
	both_ways = |last|
		[
			JccTo({ condition: E, label: "other" }),
			written(Rcx),
			last,
			Instruction(Ret),
			Mark("other"),
			written(R9),
		]
	r9 = X86.register_index(R9)
	refused = Err(Undeclared({ stop: trap, register: r9 }))
	one_way = calling(both_ways(written(Rax)))
	every_way = calling(both_ways(written(R9)))
	planted = Moves.declared_reads_checked(calling([written(Rcx), written(Rax)]))
	planted == refused
		and Moves.declared_reads_checked(one_way) == refused
		and Moves.declared_reads_checked(every_way) == Ok({})
}

## The exit is `mov rax, 231` just before its `syscall` or one instruction
## before it, with no label between: with a label between (the plant), the
## `syscall` is no exit and reads `rdx`, which the kava trap doesn't declare.
expect {
	trap = RuntimeBuilders.kava_trap
	exiting = |between|
		[
			[Assembly.Statement.Mark(trap), Instruction(MovRegImm({ to: Rax, value: 231 }))],
			between,
			[Instruction(MovRegImm({ to: Rdi, value: 1 })), Instruction(Syscall)],
		].join()
	rdx = X86.register_index(Rdx)
	planted = Moves.declared_reads_checked(exiting([Mark("reached")]))
	planted == Err(Undeclared({ stop: trap, register: rdx }))
		and Moves.declared_reads_checked(exiting([])) == Ok({})
}

## A read of a copy reads its source, past a conditional jump to the way
## that falls through, and the copy, read no more, goes: `mov r11, r9`,
## `cmp r11, [rbp-16]`, `jge`, `mov rax, r11` (a loop's head and its first
## use, as squares lowers them); the store after reads `r9` too, `rax`
## being its copy.
expect {
	trims_to(
		[
			Instruction(MovRegReg({ to: R11, from: R9 })),
			Instruction(
				AluMem({
					operation: Cmp,
					to: R11,
					from: slot(-16),
				}),
			),
			JccTo({ condition: Ge, label: "out" }),
			Instruction(MovRegReg({ to: Rax, from: R11 })),
			Instruction(MovMemReg({ to: slot(-24), from: Rax })),
			Instruction(MovRegImm({ to: R11, value: 0 })),
			Instruction(Ret),
			Mark("out"),
			Instruction(MovRegImm({ to: R11, value: 1 })),
			Instruction(Ret),
		],
		[
			Instruction(
				AluMem({
					operation: Cmp,
					to: R9,
					from: slot(-16),
				}),
			),
			JccTo({ condition: Ge, label: "out" }),
			Instruction(MovRegReg({ to: Rax, from: R9 })),
			Instruction(MovMemReg({ to: slot(-24), from: R9 })),
			Instruction(MovRegImm({ to: R11, value: 0 })),
			Instruction(Ret),
			Mark("out"),
			Instruction(MovRegImm({ to: R11, value: 1 })),
			Instruction(Ret),
		],
	)
}

## The plants: a copy that a jump's way reads stays, its reads on the way
## that falls through rewritten; a copy whose source is written before the
## read, an operand also written, and a read past a label a jump names keep
## their registers.
expect {
	read_at_label = trims_to(
		[
			Instruction(MovRegReg({ to: R11, from: R9 })),
			Instruction(
				AluMem({
					operation: Cmp,
					to: R11,
					from: slot(-16),
				}),
			),
			JccTo({ condition: Ge, label: "out" }),
			Instruction(MovRegReg({ to: Rax, from: R11 })),
			Instruction(MovMemReg({ to: slot(-24), from: Rax })),
			Instruction(MovRegImm({ to: R11, value: 0 })),
			Instruction(Ret),
			Mark("out"),
			Instruction(MovMemReg({ to: slot(-32), from: R11 })),
			Instruction(Ret),
		],
		[
			Instruction(MovRegReg({ to: R11, from: R9 })),
			Instruction(
				AluMem({
					operation: Cmp,
					to: R9,
					from: slot(-16),
				}),
			),
			JccTo({ condition: Ge, label: "out" }),
			Instruction(MovRegReg({ to: Rax, from: R9 })),
			Instruction(MovMemReg({ to: slot(-24), from: R9 })),
			Instruction(MovRegImm({ to: R11, value: 0 })),
			Instruction(Ret),
			Mark("out"),
			Instruction(MovMemReg({ to: slot(-32), from: R11 })),
			Instruction(Ret),
		],
	)
	source_written = [
		Assembly.Statement.Instruction(MovRegReg({ to: R11, from: R9 })),
		Instruction(
			AluImm({
				operation: Add,
				to: R9,
				value: 1,
			}),
		),
		Instruction(
			AluMem({
				operation: Cmp,
				to: R11,
				from: slot(-16),
			}),
		),
		Instruction(MovMemReg({ to: slot(-24), from: R9 })),
		Instruction(Ret),
	]
	both_ways = [
		Assembly.Statement.Instruction(MovRegReg({ to: R11, from: R9 })),
		Instruction(
			AluImm({
				operation: Add,
				to: R11,
				value: 1,
			}),
		),
		Instruction(MovMemReg({ to: slot(-24), from: R11 })),
		Instruction(MovMemReg({ to: slot(-32), from: R9 })),
		Instruction(Ret),
	]
	call_between = [
		Assembly.Statement.Instruction(MovRegReg({ to: R11, from: R9 })),
		CallTo("routine"),
		Instruction(
			AluMem({
				operation: Cmp,
				to: R11,
				from: slot(-16),
			}),
		),
		Instruction(MovMemReg({ to: slot(-24), from: R9 })),
		Instruction(Ret),
	]
	past_named = [
		Assembly.Statement.Instruction(MovRegReg({ to: R11, from: R9 })),
		Mark("again"),
		Instruction(
			AluMem({
				operation: Cmp,
				to: R11,
				from: slot(-16),
			}),
		),
		JccTo({ condition: Ge, label: "again" }),
		Instruction(MovMemReg({ to: slot(-24), from: R9 })),
		Instruction(Ret),
	]
	read_at_label
		and trims_to(source_written, source_written)
		and trims_to(both_ways, both_ways)
		and trims_to(past_named, past_named)
		and trims_to(call_between, call_between)
}

## A call reads the `rdi` some way to it wrote since a call before it, met
## along the jumps, not in text order: the slow way's call reads the `rdi`
## written before the branch though the fast way's call comes between in
## the text, so `rdi` is busy at the slow way's label.
expect {
	statements = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rdi, from: Rax })),
		JccTo({ condition: E, label: "slow" }),
		CallTo("fast"),
		JmpTo("done"),
		Mark("slow"),
		CallTo("routine"),
		Mark("done"),
		Instruction(Ret),
	]
	busy = Moves.busy_sets(statements)
	at_slow = (busy.get(4) ?? { read_after: 0, written: 0 }).read_after
	U32.bitwise_and(at_slow, general_unit(Rdi)) != 0
}
