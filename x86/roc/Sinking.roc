## This module sinks a store to the frame, with the instructions that compute
## its value, past the conditional jumps whose ways never read it, onto the
## way that does. Typed squares' inner loop computes `side` and stores it on
## every step, but reads it only on the way where the cell at `right` is a
## tree, 40% of the steps; sunk past the bounds test's jump and the cell's
## test, the three instructions run only there:
##
##     mov rax, r9                    ...index, bounds test, cell test...
##     sub rax, [rbp-56]              je latch
##     mov [rbp-72], rax              mov rax, r9
##     ...index, bounds test...       sub rax, [rbp-56]
##     je latch                       mov [rbp-72], rax
##
## `stores_sunk` runs once over each function's statements, just after
## FrameValues (Lowering's `functions_trimmed`), whose live sets it reads,
## found once for both, and before ColdPaths: a slow way still lies inline,
## so a region ends at the fast way's `jmp done`, and the landing walk
## follows that jump.
##
## **THE RULE, AN ALLOW-LIST.** A store of a register to a tracked place of
## the frame, `d`, moves with its chain: the instructions just before it
## (labels nothing names passed by, and left where they are), back from the
## store, at most `most_chain`, while each writes a register the chain still needs,
## writes no memory, can't fault (`Moves.never_faults`), names every
## register it uses (`Moves.accesses`), reads no flags
## (`InstructionTable.flags_use`), and names `rbp` only as a plain load of a
## place. It moves to just after the last conditional jump J of the region R
## that follows it, when all hold:
##
## 1. **No read on the other way.** `d` is dead at the label of every
##    conditional jump in R (FrameValues' live sets: a place is live where
##    some way from there loads it before it is stored again, every jump
##    followed, a loop's way back included), and nothing in R loads or
##    stores `d`.
## 2. **Nothing between that may need it.** R is straight: its statements
##    are instructions `Moves.accesses` describes, conditional jumps, and
##    labels no statement names (nor any other function, the start or the
##    runtime: `outside`), so no way enters R part-way. No `jmp`, `ret`,
##    call, `syscall` or data. A side exit is a conditional jump to a label
##    the function marks, so (1) covers it. A jump to a stop reads no frame:
##    RuntimeBuilders' `stop_declarations` say so, and `stops_checked` holds
##    each stop's code to it (RuntimeCode's expect), as FrameValues relies on.
## 3. **The collector never sees the difference.** It runs only from the
##    allocator, inside a call, and R holds none. Its roots are
##    conservative and nothing moves, so a place left holding an older value
##    on a way that never reads it only keeps a block longer, as
##    FrameValues' dropped stores already do.
## 4. **The chain reads at J what it read before.** No register it reads
##    from before it (its inputs) is written in R, and no place it loads is
##    stored in R.
## 5. **What the chain wrote was dead where it changed.** Every register the
##    chain writes, and the flags when the chain is more than the store, are
##    written in R before R reads them and before R's first jump, so no way
##    out of R, and nothing in R, read the chain's values. And just after J,
##    where the chain lands, each is written again before anything reads it
##    on every way from there (`landing`: jumps to the function's labels
##    followed, a statement met again with no more pending ending its way; a
##    jump to a stop passes only with the flags written and none of the
##    registers the stops declare they read pending; any other way out
##    refuses). So the code after J reads no flag J's own compare set (a
##    second jump on it refuses), and no register R left there.
## 6. **Loop-carried values need no rule of their own.** A place read on the
##    loop's next pass before it is stored is live at the loop's back edge,
##    so (1) refuses a store whose region jumps there; the chain's own loads
##    read at J what they read before, by (4).
##
## Lowering calls this only for a function FrameValues' frame rule allows
## (no place's address taken, `rbp` named only in plain moves; its live sets
## are `NotPlain` otherwise), and never in a program with a `try`: there no
## store is known to be read only where the moves show.
##
## **WHAT THE RULE ASSUMES OF A PLACE.** The rules speak of a place's loads
## and stores. They hold for a local kept in a register too, but this module
## sinks only stores to tracked frame places (`rbp-8` down to `rbp-1024`),
## so a local Registers or a later allocator keeps in a register is never
## sunk, and a register write is only ever part of a chain, held by (5).
## Two assumptions would break if a place's value could live elsewhere:
## that only plain moves name a place (FrameValues' frame rule), and that a
## fault reads no frame (FrameValues' dropped stores assume it as well).
##
## Sinks don't overlap: the next store looked at lies past the last sink's
## region, no sink moves a statement an earlier landing walk read, and no
## landing walk reads one an earlier sink moved (`apart`). FrameValues'
## live sets are found once, before any sink; a sink only makes its place
## dead in its region and its loads read later, so the sets stay true or
## larger for the sinks after it.
import Assembly
import FrameValues
import InstructionTable
import Moves
import RuntimeBuilders
import X86

Sinking :: [].{

	## The function's statements with each store the rule above allows
	## sunk, with its chain, past its region's conditional jumps, and the
	## sinks made, in the order of their stores (Remarks.roc's `Sinking`).
	stores_sunk : {
		statements : List(Assembly.Statement),
		live_sets : List(FrameValues.Live),
		outside : Str -> Bool,
		stops : Str -> Bool,
	} -> { statements : List(Assembly.Statement), sinks : List(Sinking.Sink) }
	stores_sunk = |{ statements, live_sets, outside, stops }| {
		var $marks = Dict.empty()
		var $at = 0
		while $at < statements.len() {
			match statements.get($at) {
				Ok(Mark(label)) | Ok(SlowMark({ label, done: _ })) => {
					$marks = $marks.insert(label, $at)
				}
				_ => {}
			}
			$at = $at + 1
		}
		named = Assembly.named_labels(statements)
		context = {
			statements,
			live_sets,
			register_reads: Moves.reads_after(statements),
			marks: $marks,
			passed: |label| !named.contains(label) and !outside(label),
			stops,
		}
		var $out = []
		var $copied = 0
		var $floor = 0
		var $store = 0
		var $seen = Set.empty()
		var $moved = []
		var $sinks = []
		while $store < statements.len() {
			match sink_of(context, { store: $store, floor: $floor }) {
				Ok(
					{
						start,
						to,
						end,
						seen,
						offset,
						renames,
					},
				) if apart({ start, to, seen: $seen }, { moved: $moved, seen }) => {
					# Each chain statement reads a copied input from its source.
					renamed = |statement|
						renames.fold(
							statement,
							|current, rename| statement_read_renamed(current, rename) ?? current,
						)
					chain = statements
						.sublist({ start, len: $store + 1 - start })
						.map(renamed)
					$sinks = $sinks.append({
						offset: match offset {
							Place(displacement) => (0 - displacement).to_u64_wrap()
							Register(_) => 0
						},
						moved: chain.keep_if(|statement| !is_label(statement)).len(),
					})
					$out = [
						$out,
						statements.sublist({ start: $copied, len: start - $copied }),
						chain.keep_if(is_label),
						statements.sublist({ start: $store + 1, len: to - $store - 1 }),
						chain.keep_if(|statement| !is_label(statement)),
					].join()
					$copied = to
					$floor = end
					$store = end
					$seen = $seen.union(seen)
					$moved = $moved.append({ start, to })
				}
				_ => {
					$store = $store + 1
				}
			}
		}
		if $copied == 0 {
			{ statements, sinks: [] }
		} else {
			{ statements: $out.concat(statements.drop_first($copied)), sinks: $sinks }
		}
	}

	## A sink made: the store's place, `rbp - offset` (0 for a value whose
	## home is a register), and the instructions moved with it, the store's
	## included.
	Sink : { offset : U64, moved : U64 }
}

## Whether a sink's statements, from its chain's start up to where it lands
## (`to`), are none that an earlier sink's landing walk read (`seen`), and
## its own landing walk read none an earlier sink moved: so each sink's
## walks read the statements as they are once every sink is made.
apart : {
	start : U64,
	to : U64,
	seen : Set(U64),
},
{ moved : List({ start : U64, to : U64 }), seen : Set(U64) } -> Bool
apart = |{ start, to, seen: earlier }, { moved, seen }| {
	var $at = start
	while $at < to {
		if earlier.contains($at) {
			return False
		}
		$at = $at + 1
	}
	!seen.to_list().any(|at| moved.any(|span| at >= span.start and at < span.to))
}

## Whether a statement is a label: a chain's labels stay where they were,
## and its instructions move.
is_label : Assembly.Statement -> Bool
is_label = |statement|
	match statement {
		Mark(_) | SlowMark(_) => True
		_ => False
	}

## What the walks read of the function: its statements, the places live
## after each, where each label is marked, whether a label may be passed (no
## statement and no other code names it), and its stops.
FunctionCode : {
	statements : List(Assembly.Statement),
	live_sets : List(FrameValues.Live),
	register_reads : List(U32),
	marks : Dict(Str, U64),
	passed : Str -> Bool,
	stops : Str -> Bool,
}

## A store's chain: its first statement, the registers it reads from before
## it (`inputs`), the places it loads, and the registers it writes.
Chain : {
	start : U64,
	inputs : U32,
	places : List(I32),
	writes : U32,
}

## The most instructions a chain takes before its store.
most_chain : U64
most_chain = 16

## Every register, as `Moves.accesses`' bits.
every_unit : U32
every_unit = 0xFFFF_FFFF

## `rbp`'s bit.
rbp_unit : U32
rbp_unit = Moves.register_bit(Rbp)

## `rsp`'s and `rbp`'s bits.
frame_units : U32
frame_units = U32.bitwise_or(Moves.register_bit(Rsp), rbp_unit)

## The registers of `units` but those of `taken`.
without : U32, U32 -> U32
without = |units, taken| U32.bitwise_and(units, U32.bitwise_xor(taken, every_unit))

## The sink of the statement at `store`, by the rule above: the chain's
## first statement, the statement the chain goes before (`to`, just after
## J), the first statement past the region's walk (`end`), and the
## statements the landing walk read (`seen`), and the place's offset from
## `rbp`. The chain starts at `floor` or later.
sink_of : FunctionCode,
{ store : U64, floor : U64 } -> Try(
	{
		start : U64,
		to : U64,
		end : U64,
		seen : Set(U64),
		offset : ValueHome,
		renames : List(Rename),
	},
	[NoSink],
)
sink_of = |context, { store, floor }| {
	stored = match context.statements.get(store) {
		Ok(Instruction(instruction)) => value_home(instruction)?
		_ => return Err(NoSink)
	}
	found = chain_of(context, { store, floor, unit: stored.unit })
	renames = sources_of(
		context,
		{
			start: found.start,
			store,
			floor,
			chain: found,
		},
	)
	renamed_inputs = renames.fold(
		found.inputs,
		|inputs, one| U32.bitwise_or(
			without(inputs, Moves.register_bit(one.copy)),
			Moves.register_bit(one.source),
		),
	)
	chain = { ..found, inputs: renamed_inputs }
	flagged = chain.start < store
	{ to, walked } = region_of(context, { store, home: stored.home, chain, flagged })?
	landed = landing(
		context,
		{
			at: to,
			pending: chain.writes,
			flags: flagged,
			walked: Dict.empty(),
		},
	)?
	Ok({
		start: chain.start,
		to,
		end: walked,
		seen: Set.from_list(landed.keys()),
		offset: stored.home,
		renames,
	})
}

## Where a value lives: a place of the frame, by its offset, or a register,
## by its bit (a place Registers keeps there, its store a move).
ValueHome : [Place(I32), Register(U32)]

## **A VALUE'S LAST WRITE**, what a sink moves with its chain: a store of a
## register to a place at `rbp`, or a move of a register into another (not
## `rsp` or `rbp`), the value's home either way, with the register the
## value comes from.
value_home : X86.Instruction -> Try({ home : ValueHome, unit : U32 }, [NoSink])
value_home = |instruction|
	match instruction {
		MovRegReg({ to, from }) => {
			to_unit = Moves.register_bit(to)
			same = X86.register_index(to) == X86.register_index(from)
			if same or U32.bitwise_and(to_unit, frame_units) != 0 {
				Err(NoSink)
			} else {
				Ok({ home: Register(to_unit), unit: Moves.register_bit(from) })
			}
		}
		MovMemReg({ to: _, from }) =>
			match FrameValues.place_of(instruction) {
				Ok({ offset, stores: True }) => Ok({
					home: Place(offset),
					unit: Moves.register_bit(from),
				})
				_ => Err(NoSink)
			}
		MovsdStore({ to: _, from }) =>
			match FrameValues.place_of(instruction) {
				Ok({ offset, stores: True }) => Ok({
					home: Place(offset),
					unit: Moves.xmm_bit(from),
				})
				_ => Err(NoSink)
			}
		_ => Err(NoSink)
	}

## The chain of the store at `store` whose register is `unit`, walked back
## no further than `floor`, past labels nothing names (which stay where
## they are when the chain moves).
chain_of : FunctionCode,
{
	store : U64,
	floor : U64,
	unit : U32,
} -> Chain
chain_of = |context, { store, floor, unit }| {
	var $at = store
	var $start = store
	var $taken = 0
	var $need = unit
	var $places = []
	var $writes = 0
	while $at > floor and $taken < most_chain {
		step = match context.statements.get($at - 1) {
			Ok(Instruction(instruction)) => chain_step(instruction, $need)
			Ok(Mark(label)) | Ok(SlowMark({ label, done: _ })) =>
				if (context.passed)(label) {
					Ok(Label)
				} else {
					Err(Outside)
				}
			_ => Err(Outside)
		}
		match step {
			Ok(Computes({ reads, writes, place })) => {
				$need = U32.bitwise_or(without($need, writes), reads)
				$writes = U32.bitwise_or($writes, writes)
				$places = match place {
					Ok(offset) => $places.append(offset)
					Err(NoPlace) => $places
				}
				$taken = $taken + 1
				$at = $at - 1
				$start = $at
			}
			Ok(Label) => {
				$at = $at - 1
			}
			Err(Outside) => return {
				start: $start,
				inputs: $need,
				places: $places,
				writes: $writes,
			}
		}
	}
	{
		start: $start,
		inputs: $need,
		places: $places,
		writes: $writes,
	}
}

## An instruction of a chain that still needs the registers `need`: what it
## reads (`rbp` aside, which nothing writes; `rsp` kept, which a `push` in
## the region would write), what it writes, and the place it loads.
chain_step : X86.Instruction,
U32 -> Try(
	[
		Computes(
			{
				reads : U32,
				writes : U32,
				place : Try(I32, [NoPlace]),
			},
		),
		Label,
	],
	[Outside],
)
chain_step = |instruction, need| {
	access = match Moves.accesses(instruction) {
		Ok(known) => known
		Err(Opaque) => return Err(Outside)
	}
	computes = U32.bitwise_and(access.writes, need)
		!= 0
		and U32.bitwise_and(access.writes, frame_units)
			== 0
		and Moves.stores_nothing(instruction)
		and Moves.never_faults(instruction)
	if !computes {
		return Err(Outside)
	}
	match InstructionTable.flags_use(instruction) {
		Reads | Returns => return Err(Outside)
		Sets | Keeps => {}
	}
	place = match FrameValues.place_of(instruction) {
		Ok({ offset, stores: False }) => Ok(offset)
		Ok({ offset: _, stores: True }) => return Err(Outside)
		Err(NotPlain) =>
			if U32.bitwise_and(access.reads, rbp_unit) != 0 {
				return Err(Outside)
			} else {
				Err(NoPlace)
			}
	}
	Ok(
		Computes({
			reads: without(access.reads, rbp_unit),
			writes: access.writes,
			place,
		}),
	)
}

## The region after the store at `store`, walked by rules 1 to 5: the
## statement just after its last conditional jump J (`to`), and the first
## statement the walk didn't pass (`walked`).
region_of : FunctionCode,
{
	store : U64,
	home : ValueHome,
	chain : Chain,
	flagged : Bool,
} -> Try({ to : U64, walked : U64 }, [NoSink])
region_of = |context, { store, home, chain, flagged }| {
	var $pending = chain.writes
	var $flags = flagged
	var $to = 0
	var $at = store + 1
	while $at < context.statements.len() {
		statement = context.statements.get($at) ?? crash "Sinking.region_of: a statement"
		match region_step(
			context,
			{
				statement,
				home,
				chain,
				pending: $pending,
				flags: $flags,
			},
		) {
			Passed({ pending, flags }) => {
				$pending = pending
				$flags = flags
			}
			Jumped => {
				$to = $at + 1
			}
			Halted => return region_found($to, $at)
		}
		$at = $at + 1
	}
	region_found($to, $at)
}

## A region's result: none when it passed no conditional jump.
region_found : U64, U64 -> Try({ to : U64, walked : U64 }, [NoSink])
region_found = |to, walked|
	if to == 0 {
		Err(NoSink)
	} else {
		Ok({ to, walked })
	}

## One statement of a region: passed, with the chain's registers (`pending`)
## and flags (`flags`) still not written again; a conditional jump the
## chain may sink past; or the region's end.
region_step : FunctionCode,
{
	statement : Assembly.Statement,
	home : ValueHome,
	chain : Chain,
	pending : U32,
	flags : Bool,
} -> [
	Passed({ pending : U32, flags : Bool }),
	Jumped,
	Halted,
]
region_step = |context, { statement, home, chain, pending, flags }|
	match statement {
		Mark(label) | SlowMark({ label, done: _ }) =>
			if (context.passed)(label) {
				Passed({ pending, flags })
			} else {
				Halted
			}
		JccTo({ condition: _, label }) => {
			# The value at the jump's label: a place by FrameValues' live sets,
			# a register by Moves' reads, for a label the function marks; dead
			# at a stop, live elsewhere.
			dead = match context.marks.get(label) {
				Ok(at) =>
					match home {
						Place(offset) => {
							live = context.live_sets.get(at) ?? crash "Sinking: live places"
							!FrameValues.may_be_live(live, offset)
						}
						Register(unit) => {
							reads = context.register_reads.get(at) ?? crash "Sinking: reads"
							U32.bitwise_and(reads, unit) == 0
						}
					}
				Err(_) =>
					(context.stops)(label)
						and (
							match home {
								Place(_) => True
								Register(unit) => U32.bitwise_and(stop_reads, unit) == 0
							}
						)
			}
			if pending == 0 and !flags and dead {
				Jumped
			} else {
				Halted
			}
		}
		Instruction(instruction) =>
			match Moves.accesses(instruction) {
				Ok(access) => {
					flags_use = InstructionTable.flags_use(instruction)
					# The stored place and the chain's loaded places left as
					# they are: a plain move of another place, a load of one
					# the chain loads, or no naming of `rbp` at all.
					touched = U32.bitwise_or(access.reads, access.writes)
					held_apart = match home {
						Place(_) => True
						Register(unit) => U32.bitwise_and(touched, unit) == 0
					}
					home_offset = match home {
						Place(offset) => Ok(offset)
						Register(_) => Err(NoPlace)
					}
					frame_kept = match FrameValues.place_of(instruction) {
						Ok(move) =>
							Ok(move.offset)
								!= home_offset
								and !(move.stores and chain.places.contains(move.offset))
						Err(NotPlain) =>
							U32.bitwise_and(
								U32.bitwise_or(access.reads, access.writes),
								rbp_unit,
							) == 0
					}
					kept = U32.bitwise_and(access.reads, pending)
						== 0
						and U32.bitwise_and(access.writes, chain.inputs)
							== 0
						and !(flags and (flags_use == Reads or flags_use == Returns))
						and frame_kept
						and held_apart
					if kept {
						Passed({
							pending: without(pending, access.writes),
							flags: flags and flags_use != Sets,
						})
					} else {
						Halted
					}
				}
				Err(Opaque) => Halted
			}
		_ => Halted
	}

## Rule 5 where the chain lands: on every way from `at`, each register
## still `pending`, and the flags while `flags`, written before anything
## reads it. The walk follows conditional and plain jumps to the labels the
## function marks; a jump to a stop reads only the registers the stops
## declare (`RuntimeBuilders.stop_declarations`, held to each stop's code by
## `Moves.declared_reads_checked`) and no flags, and any other way out
## refuses. `walked` holds each statement walked, with what was pending
## there (the registers and the flags as one number): a statement met
## again with nothing more pending has been walked already, so loops end.
## The statements walked, at most `most_landing` of them.
landing : FunctionCode,
{
	at : U64,
	pending : U32,
	flags : Bool,
	walked : Dict(U64, U64),
} -> Try(Dict(U64, U64), [NoSink])
landing = |context, { at, pending, flags, walked }| {
	var $at = at
	var $pending = pending
	var $flags = flags
	var $walked = walked
	while $pending != 0 or $flags {
		# The registers still to be written and the flags (bit 32) as one number.
		state = U64.bitwise_or($pending.to_u64(), if ($flags) U64.shl_wrap(1, 32) else 0)
		match $walked.get($at) {
			Ok(before) =>
				return if U64.bitwise_and(
					state,
					U64.bitwise_xor(before, 0xFFFF_FFFF_FFFF_FFFF),
				) == 0 {
					Ok($walked)
				} else {
					Err(NoSink)
				}
			Err(_) => {}
		}
		if $walked.len() >= most_landing {
			return Err(NoSink)
		}
		$walked = $walked.insert($at, state)
		statement = match context.statements.get($at) {
			Ok(found) => found
			Err(_) => return Err(NoSink)
		}
		match statement {
			Mark(_) | SlowMark(_) => {}
			Instruction(instruction) => {
				access = match Moves.accesses(instruction) {
					Ok(known) => known
					Err(Opaque) => return Err(NoSink)
				}
				flags_use = InstructionTable.flags_use(instruction)
				if U32.bitwise_and(
					access.reads,
					$pending,
				) != 0 or ($flags and (flags_use == Reads or flags_use == Returns)) {
					return Err(NoSink)
				}
				$pending = without($pending, access.writes)
				$flags = $flags and flags_use != Sets
			}
			LeaTo({ to, label: _ }) => {
				$pending = without($pending, Moves.register_bit(to))
			}
			JccTo({ condition: _, label }) => {
				if $flags {
					return Err(NoSink)
				}
				$walked = way_landed(context, { label, pending: $pending, walked: $walked })?
			}
			JmpTo(label) => return way_landed(
				context,
				{ label, pending: $pending, walked: $walked },
			)
			_ => return Err(NoSink)
		}
		$at = $at + 1
	}
	Ok($walked)
}

## A jump's way in the landing walk, the flags already written: on at its
## label when the function marks it; at a stop, none of the registers the
## stops read pending.
way_landed : FunctionCode,
{
	label : Str,
	pending : U32,
	walked : Dict(U64, U64),
} -> Try(Dict(U64, U64), [NoSink])
way_landed = |context, { label, pending, walked }|
	match context.marks.get(label) {
		Ok(at) => landing(context, { at, pending, flags: False, walked })
		Err(_) =>
			if (context.stops)(label) and U32.bitwise_and(pending, stop_reads) == 0 {
				Ok(walked)
			} else {
				Err(NoSink)
			}
	}

## The most statements a landing walk reads.
most_landing : U64
most_landing = 64

## The registers a jump to a stop hands it: each stop's declared reads and
## the runtime's registers.
stop_reads : U32
stop_reads =
	RuntimeBuilders.stop_declarations
		.join_map(|declared| declared.reads)
		.concat(RuntimeBuilders.runtime_registers)
		.fold(0, |units, register| U32.bitwise_or(units, Moves.register_bit(register)))

# The expects: one loop, `head` to `latch`, in the shape of typed squares'
# inner loop. The chain computes `rax = r9 - [rbp-8]` (writing `rax`, `rcx`
# and the flags), the store puts it at `rbp-16`, the region tests and leaves
# for a stop or the latch, and the way that falls through reads `rbp-16`.

## A place at `rbp`.
slot : I32 -> X86.Mem
slot = |displacement| Based({ base: Rbp, index: NoIndex, displacement })

## The chain and its store.
chain_statements : List(Assembly.Statement)
chain_statements = [
	Instruction(MovRegReg({ to: Rax, from: R9 })),
	Instruction(MovRegMem({ to: Rcx, from: slot(-8) })),
	Instruction(
		Alu({
			operation: Sub,
			to: Rax,
			from: Rcx,
		}),
	),
	Instruction(MovMemReg({ to: slot(-16), from: Rax })),
]

## The region: `rax` and `rcx` written, a compare, a jump to a stop and a
## jump to the latch.
region_statements : List(Assembly.Statement)
region_statements = [
	Instruction(MovRegMem({ to: Rax, from: slot(-24) })),
	Instruction(MovRegMem({ to: Rcx, from: slot(-32) })),
	Instruction(
		Alu({
			operation: Cmp,
			to: Rax,
			from: Rcx,
		}),
	),
	JccTo({ condition: Ae, label: "stop" }),
	Instruction(Test({ left: Rax, right: Rax })),
	JccTo({ condition: E, label: "latch_statements" }),
]

## The way that reads the stored place, writing `rax`, `rcx` and the flags
## before it reads them.
reader_statements : List(Assembly.Statement)
reader_statements = [
	Instruction(MovRegMem({ to: Rax, from: slot(-16) })),
	Instruction(MovRegReg({ to: Rcx, from: Rax })),
	Instruction(
		AluImm({
			operation: Add,
			to: Rcx,
			value: 1,
		}),
	),
	Instruction(MovMemReg({ to: slot(-40), from: Rcx })),
]

## The latch and the way out.
latch_statements : List(Assembly.Statement)
latch_statements = [
	Mark("latch_statements"),
	Instruction(
		AluImm({
			operation: Add,
			to: R9,
			value: 1,
		}),
	),
	Instruction(
		Alu({
			operation: Cmp,
			to: R9,
			from: Rdx,
		}),
	),
	JccTo({ condition: L, label: "head" }),
	Instruction(Ret),
]

## A loop of these pieces.
loop_statements_of : {
	chain_statements : List(Assembly.Statement),
	region_statements : List(Assembly.Statement),
	reader_statements : List(Assembly.Statement),
	latch_statements : List(Assembly.Statement),
} -> List(Assembly.Statement)
loop_statements_of = |pieces| [
	[Assembly.Statement.Mark("head")],
	pieces.chain_statements,
	pieces.region_statements,
	pieces.reader_statements,
	pieces.latch_statements,
].join()

## `stores_sunk` of `body` after a frame's prologue, with its live sets as
## FrameValues finds them, a jump to `stop` a jump to a stop, assembled with
## `stop` and `f` marked after it.
sunk_code : List(Assembly.Statement) -> Try(List(U8), [UnknownLabel(Str), DuplicateLabel(Str)])
sunk_code = |body_statements| {
	statements = function_statements(body_statements)
	stops = |label| label == "stop"
	sunk = Sinking.stores_sunk({
		statements,
		live_sets: FrameValues.live_sets_after(statements, stops),
		outside: |_| False,
		stops,
	}).statements
	Assembly.assemble(sunk.concat(closing_statements))
}

## The code of `body` after a frame's prologue, unchanged.
code_of : List(Assembly.Statement) -> Try(List(U8), [UnknownLabel(Str), DuplicateLabel(Str)])
code_of = |body_statements|
	Assembly.assemble(function_statements(body_statements).concat(closing_statements))

## A frame's prologue, then `body`.
function_statements : List(Assembly.Statement) -> List(Assembly.Statement)
function_statements = |body_statements| [
	[Assembly.Statement.Instruction(Push(Rbp)), Instruction(MovRegReg({ to: Rbp, from: Rsp }))],
	body_statements,
].join()

## The labels the expects jump to outside the function.
closing_statements : List(Assembly.Statement)
closing_statements = [
	Mark("stop"),
	Mark("f"),
	Instruction(Ret),
]

## Whether `stores_sunk` leaves `body` as it is.
is_kept : List(Assembly.Statement) -> Bool
is_kept = |body_statements| {
	made = sunk_code(body_statements)
	made.is_ok() and made == code_of(body_statements)
}

## The squares shape: the chain and its store sink past both jumps, onto
## the way that reads the place.
expect {
	made = sunk_code(
		loop_statements_of({
			chain_statements,
			region_statements,
			reader_statements,
			latch_statements,
		}),
	)
	made.is_ok() and made == code_of(
		[
			[Assembly.Statement.Mark("head")],
			region_statements,
			chain_statements,
			reader_statements,
			latch_statements,
		].join(),
	)
}

## The squares shape's one sink is told: its place, `rbp-16`, and the four
## instructions moved, the store's included (Remarks.roc's `Sinking`).
expect {
	statements = function_statements(
		loop_statements_of({
			chain_statements,
			region_statements,
			reader_statements,
			latch_statements,
		}),
	)
	stops = |label| label == "stop"
	sunk = Sinking.stores_sunk({
		statements,
		live_sets: FrameValues.live_sets_after(statements, stops),
		outside: |_| False,
		stops,
	})
	sunk.sinks == [{ offset: 16, moved: 4 }]
}

## The bytecode's labels nothing names stay where they were; the chain's
## instructions move.
expect {
	marked = [
		chain_statements.take_first(1),
		[Assembly.Statement.Mark("code_1")],
		chain_statements.drop_first(1),
	].join()
	made = sunk_code(
		loop_statements_of({
			chain_statements: marked,
			region_statements,
			reader_statements,
			latch_statements,
		}),
	)
	expected = [
		[Assembly.Statement.Mark("head"), Mark("code_1")],
		region_statements,
		chain_statements,
		reader_statements,
		latch_statements,
	].join()
	made.is_ok() and made == code_of(expected)
}

## Rule 1: the place read on the jump's way (at the latch), or in the
## region, refuses.
expect {
	read_at_latch = [
		[
			Assembly.Statement.Mark("latch_statements"),
			Instruction(MovRegMem({ to: R10, from: slot(-16) })),
		],
		latch_statements.drop_first(1),
	].join()
	read_in_region = [
		[Assembly.Statement.Instruction(MovRegMem({ to: R10, from: slot(-16) }))],
		region_statements,
	].join()
	is_kept(
		loop_statements_of({
			chain_statements,
			region_statements,
			reader_statements,
			latch_statements: read_at_latch,
		}),
	)
		and is_kept(
			loop_statements_of({
				chain_statements,
				region_statements: read_in_region,
				reader_statements,
				latch_statements,
			}),
		)
}

## Rule 2: a call, a label a jump names, or a `jmp` in the region refuses.
expect {
	called = [[Assembly.Statement.CallTo("f")], region_statements].join()
	named = [[Assembly.Statement.Mark("inside")], region_statements].join()
	jumped = [
		region_statements.take_first(4),
		[Assembly.Statement.JmpTo("latch_statements")],
		region_statements.drop_first(4),
	].join()
	body_named = loop_statements_of({
		chain_statements,
		region_statements: named,
		reader_statements,
		latch_statements,
	}).append(JmpTo("inside"))
	is_kept(
		loop_statements_of({
			chain_statements,
			region_statements: called,
			reader_statements,
			latch_statements,
		}),
	)
		and is_kept(body_named)
		and is_kept(
			loop_statements_of({
				chain_statements,
				region_statements: jumped,
				reader_statements,
				latch_statements,
			}),
		)
}

## Rule 4: the chain's input register, or the place it loads, written in
## the region refuses.
expect {
	input_written = [
		[Assembly.Statement.Instruction(MovRegImm({ to: R9, value: 0 }))],
		region_statements,
	].join()
	place_stored = [
		[Assembly.Statement.Instruction(MovMemReg({ to: slot(-8), from: R10 }))],
		region_statements,
	].join()
	# The planted store is itself sunk past the jump to the stop, which
	# reads no frame; the latch's way reads `rbp-8` at the head.
	place_sunk = [
		region_statements.take_first(4),
		place_stored.take_first(1),
		region_statements.drop_first(4),
	].join()
	made = sunk_code(
		loop_statements_of({
			chain_statements,
			region_statements: place_stored,
			reader_statements,
			latch_statements,
		}),
	)
	is_kept(
		loop_statements_of({
			chain_statements,
			region_statements: input_written,
			reader_statements,
			latch_statements,
		}),
	)
		and made.is_ok()
		and made == code_of(
			loop_statements_of({
				chain_statements,
				region_statements: place_sunk,
				reader_statements,
				latch_statements,
			}),
		)
}

## Rule 5 in the region: a chain's register read before the region writes
## it, the chain's flags read, or a register the chain writes that the
## region never writes before its jump, refuses.
expect {
	register_read = [
		[Assembly.Statement.Instruction(MovRegReg({ to: R10, from: Rcx }))],
		region_statements,
	].join()
	flags_read = [
		[
			Assembly.Statement.Instruction(
				Cmov({
					condition: L,
					to: R10,
					from: R11,
				}),
			),
		],
		region_statements,
	].join()
	unwritten = [
		Assembly.Statement.Instruction(MovRegMem({ to: Rax, from: slot(-24) })),
		Instruction(
			Alu({
				operation: Cmp,
				to: Rax,
				from: Rdx,
			}),
		),
	]
		.concat(region_statements.drop_first(3))
	is_kept(
		loop_statements_of({
			chain_statements,
			region_statements: register_read,
			reader_statements,
			latch_statements,
		}),
	)
		and is_kept(
			loop_statements_of({
				chain_statements,
				region_statements: flags_read,
				reader_statements,
				latch_statements,
			}),
		)
		and is_kept(
			loop_statements_of({
				chain_statements,
				region_statements: unwritten,
				reader_statements,
				latch_statements,
			}),
		)
}

## Rule 5 where the chain lands: a second jump on the region's compare
## (its target reading the place, so the chain can't pass it) would read
## the chain's flags; a reader that reads a chain's register first would
## read the chain's. Both refuse.
expect {
	second_jump = [
		region_statements,
		[Assembly.Statement.JccTo({ condition: Ne, label: "other" })],
	].join()
	with_other = loop_statements_of({
		chain_statements,
		region_statements: second_jump,
		reader_statements,
		latch_statements,
	})
		.concat([
			Mark("other"),
			Instruction(MovRegMem({ to: R10, from: slot(-16) })),
			Instruction(Ret),
		])
	reads_rcx = reader_statements.prepend(Instruction(MovRegReg({ to: R10, from: Rcx })))
	is_kept(with_other) and is_kept(
		loop_statements_of({
			chain_statements,
			region_statements,
			reader_statements: reads_rcx,
			latch_statements,
		}),
	)
}

## Rule 5 where the chain lands, through a jump: the way to `trap` reads
## the place, so the chain lands before its jump, and `trap` jumps to a
## stop. A register a stop reads (`rsi`) still holding the chain's value
## there refuses; the same chain through `rcx`, which no stop reads, sinks.
expect {
	through = |register| [
		Assembly.Statement.Instruction(MovRegReg({ to: register, from: R9 })),
		Instruction(MovRegReg({ to: Rax, from: register })),
		Instruction(MovMemReg({ to: slot(-16), from: Rax })),
	]
	written = |register| region_statements.prepend(
		Instruction(MovRegImm({ to: register, value: 0 })),
	)
	reader_trap = |register| [
		[
			Assembly.Statement.Instruction(Test({ left: R11, right: R11 })),
			JccTo({ condition: O, label: "trap" }),
			Instruction(MovRegImm({ to: register, value: 0 })),
		],
		reader_statements,
	].join()
	trap = [
		Assembly.Statement.Mark("trap"),
		Instruction(MovRegMem({ to: R10, from: slot(-16) })),
		JmpTo("stop"),
	]
	body_statements = |register|
		loop_statements_of({
			chain_statements: through(register),
			region_statements: written(register),
			reader_statements: reader_trap(register),
			latch_statements,
		})
			.concat(trap)
	made = sunk_code(body_statements(Rcx))
	expected = [
		[Assembly.Statement.Mark("head")],
		written(Rcx),
		through(Rcx),
		reader_trap(Rcx),
		latch_statements,
		trap,
	].join()
	refused = is_kept(body_statements(Rsi))
	sunk = made.is_ok() and made == code_of(expected)
	(refused, sunk) == (True, True)
}

## Rule 6: a place the loop's next pass reads at its head, before the
## store, is live at the latch, and refuses.
expect {
	carried = [
		[Assembly.Statement.Mark("head"), Instruction(MovRegMem({ to: R10, from: slot(-16) }))],
		chain_statements,
		region_statements,
		reader_statements,
		latch_statements,
	].join()
	is_kept(carried)
}

## A load that may fault stays where it is, ending the chain: the rest of
## the chain, from the register it loaded, sinks.
expect {
	faulting = Assembly.Statement.Instruction(
		MovRegMem({
			to: R10,
			from: Based({
				base: Rsi,
				index: NoIndex,
				displacement: 0,
			}),
		}),
	)
	rest = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rax, from: R10 })),
		Instruction(
			AluImm({
				operation: Add,
				to: Rax,
				value: 1,
			}),
		),
		Instruction(MovMemReg({ to: slot(-16), from: Rax })),
	]
	made = sunk_code(
		loop_statements_of({
			chain_statements: rest.prepend(faulting),
			region_statements,
			reader_statements,
			latch_statements,
		}),
	)
	made.is_ok() and made == code_of(
		[
			[Assembly.Statement.Mark("head"), faulting],
			region_statements,
			rest,
			reader_statements,
			latch_statements,
		].join(),
	)
}

## A sink is apart from the sinks before it when its statements hold none
## an earlier landing walk read, and its own landing walk read none an
## earlier sink moved.
expect {
	earlier = Set.from_list([3, 4])
	moved = [{ start: 10, to: 14 }]
	apart(
		{
			start: 5,
			to: 9,
			seen: earlier,
		},
		{ moved, seen: Set.from_list([20]) },
	)
		and !apart(
			{
				start: 4,
				to: 9,
				seen: earlier,
			},
			{ moved, seen: Set.from_list([20]) },
		)
		and !apart(
			{
				start: 5,
				to: 9,
				seen: earlier,
			},
			{ moved, seen: Set.from_list([12]) },
		)
}

## **A CHAIN'S INPUTS BY VALUE.** A register the chain reads that is a copy
## of another, the copy made before the chain and neither written since,
## holds the other's value there: the chain may read the other instead, and
## then a region that writes the copy (a bytecode stack place's register
## reused for the next push) no longer stops the sink. A copy's source:
## the `copy` register and the register the chain reads in its place.
Rename : { copy : X86.Register, source : X86.Register }

## The sources of the chain's inputs that are copies, found by walking back
## from the chain's start past labels nothing names, to `floor`: an input's
## last write a move from another register, or a move from a register whose
## own last write before it is a move, the source not written since. Only
## an input every chain instruction can read from another register
## (`statement_read_renamed`) is renamed.
sources_of : FunctionCode,
{
	start : U64,
	store : U64,
	floor : U64,
	chain : Chain,
} -> List(Rename)
sources_of = |context, { start, store, floor, chain }| {
	moved_statements = context.statements.sublist({ start, len: store + 1 - start })
	unwritten = |register| U32.bitwise_and(chain.writes, Moves.register_bit(register)) == 0
	general = [Rax, Rcx, Rdx, Rbx, Rsi, Rdi, R8, R9, R10, R11]
	general
		.keep_if(|register| U32.bitwise_and(chain.inputs, Moves.register_bit(register)) != 0)
		.join_map(
			|register|
				match source_at(context, { register, at: start, floor }) {
					Ok(source) => {
						rename = { copy: register, source }
						readable = |statement| statement_read_renamed(statement, rename).is_ok()
						kept = unwritten(register) and unwritten(source)
						if kept and moved_statements.all(readable) {
							[rename]
						} else {
							[]
						}
					}
					Err(_) => []
				},
		)
}

## The register whose value `register` holds just before `at`, by the copies
## before it, when it is a copy; at most three copies back.
source_at : FunctionCode,
{
	register : X86.Register,
	at : U64,
	floor : U64,
} -> Try(X86.Register, [NoSource])
source_at = |context, { register, at, floor }| {
	var $wanted = register
	var $from = at
	var $hops = 0
	var $found = Err(NoSource)
	while $hops < 3 {
		$hops = $hops + 1
		match last_write(context, { register: $wanted, before: $from, floor }) {
			Ok({ at: written, instruction: MovRegReg({ to: _, from: source }) }) => {
				untouched = last_write(context, { register: source, before: at, floor })
				still = match untouched {
					Ok(write) => write.at < written
					Err(_) => True
				}
				if still {
					$found = Ok(source)
					$hops = 3
				} else {
					$wanted = source
					$from = written
				}
			}
			_ => {
				$hops = 3
			}
		}
	}
	$found
}

## The last instruction before `before`, back to `floor`, that writes
## `register`, along the straight run (labels nothing names passed by).
last_write : FunctionCode,
{
	register : X86.Register,
	before : U64,
	floor : U64,
} -> Try({ at : U64, instruction : X86.Instruction }, [NotFound])
last_write = |context, { register, before, floor }| {
	unit = Moves.register_bit(register)
	var $at = before
	var $found = Err(NotFound)
	var $going = True
	while $going and $at > floor {
		$at = $at - 1
		match context.statements.get($at) {
			Ok(Instruction(instruction)) =>
				match Moves.accesses(instruction) {
					Ok(access) =>
						if U32.bitwise_and(access.writes, unit) != 0 {
							$found = Ok({ at: $at, instruction })
							$going = False
						}
					Err(Opaque) => {
						$going = False
					}
				}
			Ok(Mark(label)) | Ok(SlowMark({ label, done: _ })) =>
				if !(context.passed)(label) {
					$going = False
				}
			_ => {
				$going = False
			}
		}
	}
	$found
}

## A statement with its reads of `copy` made reads of `source`, when every
## read of it is one the forms below take from another register; a
## statement that doesn't read `copy` is as it is.
statement_read_renamed : Assembly.Statement, Rename -> Try(Assembly.Statement, [Unrenamed])
statement_read_renamed = |statement, { copy, source }| {
	same = |one, other| X86.register_index(one) == X86.register_index(other)
	match statement {
		Instruction(instruction) => {
			reads_copy = match Moves.accesses(instruction) {
				Ok(access) => U32.bitwise_and(access.reads, Moves.register_bit(copy)) != 0
				Err(Opaque) => True
			}
			if !reads_copy {
				Ok(statement)
			} else {
				match instruction {
					MovRegReg({ to, from }) if same(from, copy) => Ok(
						Instruction(MovRegReg({ to, from: source })),
					)
					Alu({ operation, to, from }) if same(from, copy) and !same(to, copy) =>
						Ok(Instruction(Alu({ operation, to, from: source })))
					Imul({ to, from }) if same(
						from,
						copy,
					) and !same(to, copy) => Ok(Instruction(Imul({ to, from: source })))
					_ => Err(Unrenamed)
				}
			}
		}
		_ => Ok(statement)
	}
}
