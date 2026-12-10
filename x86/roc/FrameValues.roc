## This module takes out a function's frame traffic that carries nothing:
## the loads of a value a register already holds, and the stores of a value
## no way ever loads back. The lowering moves every value through the frame,
## an instruction at a time, and it works in `rax` and `xmm0`: a value pushed
## onto the bytecode's stack is stored to its place, and by the time the next
## instruction loads it back `rax` often holds something else. Registers'
## renaming keeps a function's busiest places in registers, but a versioned
## loop doubles the places a function has, and the four registers go to the
## busiest of all of them, so most of a fast copy's places stay in the frame.
## `trim_frame_statements` runs once over each function's statements, after Registers, and
## does two things:
##
## - **A LOAD OF A VALUE A REGISTER HOLDS IS A MOVE** (`forward_frame_loads`, forward).
##   Each register and each place of the frame has a value number: a store
##   gives its place the register's number, a copy between registers gives
##   the copy the source's, and any other write gives a register none. So
##   after `mov rax, rbx` and `mov [rbp-472], rax`, a load of `[rbp-472]` is
##   `mov rcx, rbx` even once `rax` is written again, which Forwarding, which
##   knows only the register a store came from, can't see. A place stored
##   from a register that holds an immediate is loaded as the immediate
##   (`mov rax, 2`). A place whose number no register holds is loaded from
##   the number's home, the place a load first gave it, while the home still
##   holds it: so a slot copied to a bytecode stack place (`mov rax, [rbp-a]`,
##   `mov [rbp-b], rax`) is read from the slot, `[rbp-b]` is never loaded,
##   and the copy's store goes with the stores below. Nothing tells a stack
##   place from a slot here, since none needs to: the numbering says which
##   places hold one value, at labels and side exits as everywhere, and only
##   the plain moves write a place. A number a register made (a sum stored)
##   takes the first place it is stored to as its home, which a load
##   trusts only once a load has read the number there, so the home's store
##   is live anyway: `mov [rbp-64], rax`, then `rax` written, then a copy
##   of `[rbp-64]` to a stack place (`mov rax, [rbp-64]`, `mov [rbp-184],
##   rax`) loaded back is loaded from `[rbp-64]`, and the copy's store goes
##   too. A home no load has read is passed by, so a store that would go
##   (a sum stored to a slot read only past a label) is never kept alive
##   for a load another place could serve. A label all of whose jumps come before it (an item
##   read's `done`, a side exit's way back) starts with what every way to it
##   knows; any other label a statement names starts with nothing known.
## - **A STORE NO WAY LOADS BACK IS DROPPED** (`drop_dead_stores`, backward).
##   A place is live where some way from there loads it before it is stored
##   again; a store to a place that isn't live there is taken out. Every
##   jump is followed (to a label this function marks; a jump anywhere else
##   is taken to load every place), and what is live at each label is found
##   by walking the statements backward again until no label's set grows.
##   A `ret` loads nothing, and nor does a jump to a stop (`stops`: a
##   routine that writes its text and exits, reading no frame's places, so
##   a store only a stop's way passes is dead). A call loads nothing of this frame: no routine
##   and no function reads a caller's places, since no place's address is
##   ever handed out (below).
##
## **THE RULE, KEPT CONSERVATIVE.** A function is left as it is when any
## instruction names `rbp` but as the base of a plain place (a `lea` of a
## place, a byte of one, an index at `rbp`) or as a register (but the
## frame made at its start and taken down before each `pop rbp`), or names
## it in a way Moves can't describe (`plain_frame`), so no place's address
## is taken and only the four plain moves of `Registers.plain_place` read or
## write the frame. Then nothing but those moves reads or writes a place:
## a store through any other register can't reach the frame, and neither can
## a call. The caller (`Lowering.code_walk`) passes nothing of a program with
## a `try`, as for Registers: a throw lands in a handler that reads the frame
## where no jump shows it. The labels another way may reach, those another
## function, the start, the tail or the runtime names (a function's entries,
## which a call or a closure record names), are given as `outside`
## (`Lowering.is_outside`), and start with nothing known; a label only the
## function's own statements name is met as any of its labels is. Only the
## places from `rbp-8` down to `rbp-1024`, 8 bytes each, are tracked for the
## stores: a store to any other place stays. The stores' moves are left to Moves, which runs after
## and takes out a move into a register nothing reads once its store is gone.
import Assembly
import Moves
import X86

FrameValues :: [].{

	## One function's statements with the loads a register holds made moves
	## and the stores nothing loads taken out; the statements as they are when
	## the rule above keeps it from either. `outside` says whether a label the
	## function marks may be reached from elsewhere; `stops` whether a label
	## it doesn't mark is a stop, which never comes back and reads no frame.
	trim_frame_statements : {
		statements : List(Assembly.Statement),
		outside : Str -> Bool,
		stops : Str -> Bool,
	} -> List(Assembly.Statement)
	trim_frame_statements = |given| FrameValues.trimmed_with_live(given).statements

	## `trim_frame_statements`, with the places live after each statement it
	## keeps (`live_sets_after` of what it gives: a store taken out was dead
	## after it, so what is live before it is what is live after), or
	## `NotPlain` when the rule above keeps it from both (Sinking reads them).
	trimmed_with_live : {
		statements : List(Assembly.Statement),
		outside : Str -> Bool,
		stops : Str -> Bool,
	} -> {
		statements : List(Assembly.Statement),
		live_sets : Try(List(FrameValues.Live), [NotPlain]),
	}
	trimmed_with_live = |{ statements, outside, stops }| {
		if !plain_frame(statements) {
			return { statements, live_sets: Err(NotPlain) }
		}
		dropped = drop_dead_stores(forward_frame_loads(statements, outside), stops)
		{ statements: dropped.kept, live_sets: Ok(dropped.live_sets) }
	}

	## The tracked places live at a point, a bit each: the place at
	## `rbp - 8 * (k + 1)` is bit `k`, `low` the first 64 and `high` the next.
	Live : { low : U64, high : U64 }

	## The tracked places live after each statement of a function, in order,
	## by the rule above: a place is live where some way from there loads it
	## before it is stored again, a call loads none, and a jump to one of
	## `stops` loads none. Statements the rule refuses (a place's address
	## taken, `rbp` named otherwise) have every place live after each.
	live_sets_after : List(Assembly.Statement), (Str -> Bool) -> List(FrameValues.Live)
	live_sets_after = |statements, stops| {
		if !plain_frame(statements) {
			return List.repeat(all_live, statements.len())
		}
		var $marked = Set.empty()
		# While loops, not `for`s, whose every step cost the dev build a
		# thousand instructions and more on these hot walks.
		var $at = 0
		while $at < statements.len() {
			statement = statements.get($at) ?? crash "FrameValues.live_sets_after: a statement"
			$at = $at + 1
			match statement {
				Mark(label) | SlowMark({ label, done: _ }) => {
					$marked = $marked.insert(label)
				}
				_ => {}
			}
		}
		jumped = jumped_labels(statements)
		labels = settle_labels(statements, { marked: $marked, jumped, stops })
		var $backward = List.with_capacity(statements.len())
		var $live = all_live
		var $back = statements.len()
		while $back > 0 {
			$back = $back - 1
			statement = statements.get($back) ?? crash "FrameValues.live_sets_after: a statement"
			$backward = $backward.append($live)
			$live = places_live_before(
				statement,
				{
					after: $live,
					labels,
					marked: $marked,
					stops,
				},
			)
		}
		items_in_running_order($backward)
	}

	## Whether the function's frame follows FrameValues' frame rule, its
	## places at `rbp` named as memory operands' bases (Registers bars any
	## but the plain moves' itself): Registers renames only such a function.
	frame_made_at_entries : List(Assembly.Statement) -> Bool
	frame_made_at_entries = |statements| frame_follows_rule(statements, BasedPlaces)

	## A plain move's place, its offset from `rbp`, and whether it stores
	## to it; `NotPlain` for any other instruction (Sinking reads it).
	place_of : X86.Instruction -> Try({ offset : I32, stores : Bool }, [NotPlain])
	place_of = |instruction| place_move(instruction)

	## **REACHING STORES**, a prepared fact for Webs: for each place, the
	## plain stores (`place_of`) whose value it may hold, by the store's
	## statement. A place no key names, and the statements' count among a
	## key's stores, stand for a value from
	## before the function or from a way the walk can't follow.
	Reaching : Dict(I32, List(U64))

	## The stores that may reach each statement, before it, by a forward
	## walk settled at the labels: a store makes its place's set its own;
	## a jump to a label the function marks carries the set there, and
	## any other jump, a `ret` or a jump by offset ends the way; a label
	## meets what every way to it carries. A label something else names (a
	## call, a `lea` or a distance, or that no jump of the function names, no
	## way falls into, and that makes the frame next (another function's call
	## of a second entry: the frame rule makes every entry make the frame), is
	## entered from outside, with every place unknown, as the function's start
	## is. Any other label nothing reaches (a slow way its fast way never
	## takes) is unreached. A statement no way reaches is `Unreached`: no store reaches it, and
	## no load of it runs.
	##
	## **A WORKLIST OF BLOCKS.** The statements are cut into blocks, one at
	## the start and one at each label, and the walk goes in sweeps, each
	## down the blocks in order, walking only the blocks marked since their
	## last walk: all of them at first; after that a block whose label a jump
	## met with something new (as `after != before` below), and the block
	## after one whose state at its end changed (what falls into it). A
	## block marked after the one being walked is walked in this sweep, one
	## marked at or before it in the next, and the walk stops when a sweep leaves none
	## marked. This is the same walk as walking every statement each round
	## until no label meets anything new (`reaching_sets_by_rounds`, kept for the
	## expects), round for sweep: a block's walk depends only on the state
	## falling into it and what its label has met when the walk reaches it
	## (the rest, `named_else`, `jumped` and `makes_frame_next`, is fixed),
	## so a block neither changed would give again the states it gave, and
	## its jumps would meet again what their labels have met already, which
	## changes nothing, as `ways_met` is idempotent. So each sweep leaves
	## every label and every block's states as that round does, and the last
	## sweep, which meets nothing new, is the last round.
	reaching_sets_before : List(Assembly.Statement) -> List(Try(FrameValues.Reaching, [Unreached]))
	reaching_sets_before = |statements| {
		jumped = jumped_labels(statements)
		named_else = labels_named_else(statements)
		# Each block's first statement, and the blocks each label starts.
		var $starts = [0]
		var $label_blocks = Dict.empty()
		var $at = 0
		while $at < statements.len() {
			statement = statements.get($at) ?? crash "FrameValues.reaching_sets_before: a statement"
			match statement {
				Mark(label) | SlowMark({ label, done: _ }) => {
					if $at > 0 {
						$starts = $starts.append($at)
					}
					blocks = $label_blocks.get(label) ?? []
					# Let go of the list first, so appending doesn't copy it.
					$label_blocks = $label_blocks.insert(label, [])
					$label_blocks = $label_blocks.insert(label, blocks.append($starts.len() - 1))
				}
				_ => {}
			}
			$at = $at + 1
		}
		starts = $starts
		label_blocks = $label_blocks
		var $out = List.repeat(Err(Unreached), statements.len())
		# The state falling into each block: the start's, then each block's end.
		var $falling_into = [Reached(Dict.empty())].concat(List.repeat(Unreached, starts.len()))
		var $marked = List.repeat(True, starts.len())
		var $at_labels = Dict.empty()
		while $marked.any(|marked| marked) {
			var $block = 0
			while $block < starts.len() {
				if $marked.get($block) ?? False {
					lost = "FrameValues.reaching_sets_before: a block"
					$marked = $marked.set($block, False) ?? crash lost
					walked = block_walked({
						statements,
						span: {
							start: starts.get($block) ?? crash lost,
							end: starts.get($block + 1) ?? statements.len(),
						},
						state: $falling_into.get($block) ?? crash lost,
						out: $out,
						at_labels: $at_labels,
						marked: $marked,
						labels: { jumped, named_else, blocks: label_blocks },
					})
					$out = walked.out
					$at_labels = walked.at_labels
					$marked = walked.marked
					if $falling_into.get($block + 1) != Ok(walked.state) {
						$falling_into = $falling_into.set($block + 1, walked.state) ?? crash lost
						if $block + 1 < starts.len() {
							$marked = $marked.set($block + 1, True) ?? crash lost
						}
					}
				}
				$block = $block + 1
			}
		}
		$out
	}

	## Whether the place at `offset` may be live in `live`: an untracked
	## place always may.
	may_be_live : FrameValues.Live, I32 -> Bool
	may_be_live = |live, offset|
		match place_bit(offset) {
			Ok(bit) => holds_any(live, bit)
			Err(Untracked) => True
		}
}

## Whether each frame the function makes is made at one of its entries,
## taken down only just before a `pop rbp`, and otherwise named only as the
## base of plain places: the frame rule, with `PlainPlaces` (FrameValues'
## own view).
plain_frame : List(Assembly.Statement) -> Bool
plain_frame = |statements| frame_follows_rule(statements, PlainPlaces)

## The frame rule, an allow-list. `push rbp`, with `mov rbp, rsp` right after
## it and nothing between but labels no jump names, starts the function, or
## follows a `jmp` or `ret` with no label between that a jump of the
## function names, so only a call reaches it (a function a value may hold
## has a second entry, each making the same frame, the first jumping past
## the second's prologue). Before the first, nothing names `rbp`. After it,
## `mov rsp, rbp`, `pop rbp` only right after that and then only `ret`, and
## any other instruction only when `names_rbp` knows it doesn't name `rbp`
## or it names `rbp` as `places` allows: `PlainPlaces`, only in a plain
## move of a place; `BasedPlaces` (Registers' view, which bars the places
## it can't rename itself), only as a memory operand's base.
frame_follows_rule : List(Assembly.Statement), [PlainPlaces, BasedPlaces] -> Bool
frame_follows_rule = |statements, places| {
	jumped = jumped_labels(statements)
	var $before = Unframed
	# Whether a label a jump names lies since the last `jmp` or `ret`.
	var $jumped_into = False
	for statement in statements {
		# Between `push rbp` and `mov rbp, rsp`, and after `pop rbp`, only
		# the one instruction that must come next, and labels no jump names.
		bound = match ($before, statement) {
			(PushedRbp, Instruction(MovRegReg({ to: Rbp, from: Rsp }))) => Passes
			(PoppedRbp, Instruction(Ret)) => Passes
			(PushedRbp, Mark(label))
			| (PoppedRbp, Mark(label))
			| (PushedRbp, SlowMark({ label, done: _ }))
			| (PoppedRbp, SlowMark({ label, done: _ })) =>
				if jumped.contains(label) {
					Refused
				} else {
					Passes
				}
			(PushedRbp, _) | (PoppedRbp, _) => Refused
			_ => Unbound
		}
		if bound == Refused {
			return False
		}
		match statement {
			Instruction(instruction) => {
				allowed = match (instruction, $before) {
					(_, PushedRbp) | (_, PoppedRbp) => True
					(Push(Rbp), Unframed) => True
					(Push(Rbp), Ended) => !$jumped_into
					(_, Unframed) => names_rbp(instruction) == Ok(False)
					(Pop(Rbp), TookDownFrame) => True
					(MovRegReg({ to: Rsp, from: Rbp }), _) => True
					_ =>
						names_rbp(instruction)
							== Ok(False)
							or (
								match places {
									PlainPlaces => is_plain_place_move(instruction)
									BasedPlaces => names_rbp_as_base(instruction)
								}
							)
				}
				if !allowed {
					return False
				}
				$before = match (instruction, $before) {
					(Push(Rbp), _) => PushedRbp
					(_, Unframed) => Unframed
					(MovRegReg({ to: Rsp, from: Rbp }), _) => TookDownFrame
					(Pop(Rbp), _) => PoppedRbp
					(Ret, _) => Ended
					_ => Framed
				}
				$jumped_into = False
			}
			JmpTo(_) =>
				match $before {
					Unframed => {}
					_ => {
						$before = Ended
						$jumped_into = False
					}
				}
			Mark(label) | SlowMark({ label, done: _ }) => {
				if jumped.contains(label) {
					$jumped_into = True
				}
			}
			_ => {}
		}
	}
	$before != PushedRbp and $before != PoppedRbp
}

## Whether an instruction names `rbp` only as its memory operand's base:
## one of the moves through memory, with neither its register operand nor
## its memory operand's index `rbp`.
names_rbp_as_base : X86.Instruction -> Bool
names_rbp_as_base = |instruction| {
	base_only = |mem|
		match mem {
			Based(
				{
					base: _,
					index: Scaled({ reg, scale: _ }),
					displacement: _,
				},
			) => !is_rbp(reg)
			Based(
				{
					base: _,
					index: NoIndex,
					displacement: _,
				},
			) => True
			Rip(_) => True
		}
	match instruction {
		MovRegMem({ to, from }) | Lea({ to, from }) | MovzxByteLoad({ to, from }) =>
			!is_rbp(to) and base_only(from)
		MovMemReg({ to, from }) => !is_rbp(from) and base_only(to)
		MovByteStore({ to, from: _ }) => base_only(to)
		MovsdLoad({ to: _, from }) => base_only(from)
		MovsdStore({ to, from: _ }) => base_only(to)
		_ => False
	}
}

## The labels the function's jumps name.
jumped_labels : List(Assembly.Statement) -> Set(Str)
jumped_labels = |statements| {
	var $jumped = Set.empty()
	for statement in statements {
		match statement {
			JmpTo(label) | JccTo({ condition: _, label }) => {
				$jumped = $jumped.insert(label)
			}
			_ => {}
		}
	}
	$jumped
}

## Whether an instruction names `rbp`, as an operand or a memory operand's
## base or index: by `Moves.accesses` where it can say, else by the
## instructions it can't describe, listed here with their operands. Any
## other is `Unknown`, and a function holding one is not plain.
names_rbp : X86.Instruction -> Try(Bool, [Unknown])
names_rbp = |instruction|
	match Moves.accesses(instruction) {
		Ok({ reads, writes }) => Ok(U32.bitwise_and(U32.bitwise_or(reads, writes), rbp_unit) != 0)
		Err(Opaque) =>
			match instruction {
				ImulWide(register) | Div(register) | Idiv(register) | CallReg(register) =>
					Ok(is_rbp(register))
				# Each names its registers by its nature, none of them `rbp`
				# (InstructionTable's forms, held by Registers' expects).
				Cqo | RepMovsb | Jmp(_) | Jcc(_) | Call(_) | Ret | Syscall => Ok(False)
				_ => Err(Unknown)
			}
	}

## `rbp`'s bit in `Moves.accesses`' sets.
rbp_unit : U32
rbp_unit = Moves.register_bit(Rbp)

## The instructions that make a frame and take it down.
is_frame_making : X86.Instruction -> Bool
is_frame_making = |instruction|
	match instruction {
		Push(Rbp) | Pop(Rbp) => True
		MovRegReg({ to: Rbp, from: Rsp }) | MovRegReg({ to: Rsp, from: Rbp }) => True
		_ => False
	}

## Whether an instruction is one of the four plain moves of a place at
## `rbp`, with no index, and names `rbp` only as that place's base.
is_plain_place_move : X86.Instruction -> Bool
is_plain_place_move = |instruction|
	match instruction {
		MovRegMem({ to, from }) => !is_rbp(to) and frame_offset(from).is_ok()
		MovMemReg({ to, from }) => !is_rbp(from) and frame_offset(to).is_ok()
		MovsdLoad({ to: _, from }) => frame_offset(from).is_ok()
		MovsdStore({ to, from: _ }) => frame_offset(to).is_ok()
		_ => False
	}

## Whether a register is `rbp`, the frame's.
is_rbp : X86.Register -> Bool
is_rbp = |register| X86.register_index(register) == X86.register_index(Rbp)

## A memory operand's offset from `rbp`, when it is a place at `rbp` with no
## index.
frame_offset : X86.Mem -> Try(I32, [Elsewhere])
frame_offset = |mem|
	match mem {
		Based({ base, index: NoIndex, displacement }) if is_rbp(base) => Ok(displacement)
		_ => Err(Elsewhere)
	}

# Forward: the value numbers.

## What is known at a point: each register's value number (a general
## register's index, an xmm register's 16 more; 0 for none), each place's,
## the immediates some numbers are, the homes of the numbers a load
## made (the place each was first loaded from) or a register made (the place
## each was first stored to), and `unread`, the numbers of the second kind
## whose home no load has read yet on some way here.
Numbering : {
	units : List(U64),
	places : Dict(I32, U64),
	immediates : Dict(U64, I64),
	homes : Dict(U64, I32),
	unread : Set(U64),
}

## Nothing known: every register's number 0, no place's.
fresh_numbering : Numbering
fresh_numbering = {
	units: List.repeat(0, 32),
	places: Dict.empty(),
	immediates: Dict.empty(),
	homes: Dict.empty(),
	unread: Set.empty(),
}

## A general register's place among a numbering's units.
general_unit : X86.Register -> U64
general_unit = |register| X86.register_index(register).to_u64()

## An xmm register's place among a numbering's units.
xmm_unit : X86.Xmm -> U64
xmm_unit = |xmm| 16 + X86.xmm_index(xmm).to_u64()

## A register's value number.
number_of : Numbering, U64 -> U64
number_of = |numbering, unit|
	match numbering.units.get(unit) {
		Ok(number) => number
		Err(_) => crash "FrameValues.number_of: a unit past the 32 registers"
	}

## The numbering with a register's number set.
with_number : Numbering, { unit : U64, number : U64 } -> Numbering
with_number = |numbering, { unit, number }| {
	..numbering,
	units: numbering.units.set(unit, number) ?? crash "FrameValues.with_number: a unit",
}

## The numbering with a place's number set.
with_place : Numbering, { offset : I32, number : U64 } -> Numbering
with_place = |numbering, { offset, number }| {
	..numbering,
	places: numbering.places.insert(offset, number),
}

## The numbering with every register forgotten, the places kept.
registers_forgotten : Numbering -> Numbering
registers_forgotten = |numbering| { ..numbering, units: List.repeat(0, 32) }

## The numbering after an instruction that is no plain move of the frame or
## between registers: what it writes forgotten, and every register when it
## may write any. No place changes: only the plain moves write the frame.
## The written units are visited lowest first, by their set bits alone: an
## instruction writes one register or none almost always, and a loop over all
## 32 units cost the dev build thousands of instructions a unit.
numbering_after : Numbering, X86.Instruction -> Numbering
numbering_after = |numbering, instruction|
	match Moves.accesses(instruction) {
		Ok({ reads: _, writes }) => {
			var $numbering = numbering
			var $left = writes
			while $left != 0 {
				unit = U32.count_trailing_zero_bits($left).to_u64()
				$numbering = with_number($numbering, { unit, number: 0 })
				$left = U32.bitwise_and($left, $left - 1)
			}
			$numbering
		}
		Err(Opaque) => registers_forgotten(numbering)
	}

## What two ways both know. A register or place that holds one number on
## both ways keeps it. Registers and places that hold different numbers on
## the two ways, but the same pair of numbers (a value in `rax` and its
## copy in a place, on each way its own), hold one value here: they share a
## new number, `next` on, so a load of the place is a move from the
## register after the ways meet (a slow way's call result and the fast
## way's load, joined at `done`). A new number's home is a place of its
## group.
meet : Numbering, { other : Numbering, next : U64 } -> { numbering : Numbering, next : U64 }
meet = |one, { other, next }| {
	var $pairs = Dict.empty()
	var $next = next
	# A while loop over the 32 units, not a `for` over a range, whose every
	# step cost the dev build thousands of instructions.
	var $units = List.with_capacity(32)
	var $unit = 0
	while $unit < 32 {
		mine = number_of(one, $unit)
		theirs = number_of(other, $unit)
		kept =
			if mine == theirs {
				mine
			} else if mine == 0 or theirs == 0 {
				0
			} else {
				key = "${mine.to_str()},${theirs.to_str()}"
				match $pairs.get(key) {
					Ok(number) => number
					Err(_) => {
						$pairs = $pairs.insert(key, $next)
						$next = $next + 1
						$next - 1
					}
				}
			}
		$units = $units.append(kept)
		$unit = $unit + 1
	}
	var $places = Dict.empty()
	# The homes taken out of other first, so their growth copies nothing.
	var $homes = other.homes
	rest = { ..other, homes: Dict.empty() }
	for (number, home) in one.homes.to_list() {
		$homes = $homes.insert(number, home)
	}
	for (offset, number) in one.places.to_list() {
		match rest.places.get(offset) {
			Ok(theirs) if theirs == number => {
				$places = $places.insert(offset, number)
			}
			Ok(theirs) => {
				key = "${number.to_str()},${theirs.to_str()}"
				joined = match $pairs.get(key) {
					Ok(found) => found
					Err(_) => {
						$pairs = $pairs.insert(key, $next)
						$next = $next + 1
						$next - 1
					}
				}
				$places = $places.insert(offset, joined)
				if !$homes.contains(joined) {
					$homes = $homes.insert(joined, offset)
				}
			}
			Err(_) => {}
		}
	}
	var $immediates = one.immediates
	for (number, value) in rest.immediates.to_list() {
		$immediates = $immediates.insert(number, value)
	}
	unread = one.unread.union(rest.unread)
	{
		numbering: {
			units: $units,
			places: $places,
			immediates: $immediates,
			homes: $homes,
			unread,
		},
		next: $next,
	}
}

## The general registers, in the order a holder is looked for, `rsp` and
## `rbp` left out.
holders : List(X86.Register)
holders = [Rax, Rcx, Rdx, Rbx, Rsi, Rdi, R8, R9, R10, R11, R12, R13, R14, R15]

## The xmm registers, in the order a holder is looked for.
xmm_holders : List(X86.Xmm)
xmm_holders = [
	Xmm0,
	Xmm1,
	Xmm2,
	Xmm3,
	Xmm4,
	Xmm5,
	Xmm6,
	Xmm7,
	Xmm8,
	Xmm9,
	Xmm10,
	Xmm11,
	Xmm12,
	Xmm13,
	Xmm14,
	Xmm15,
]

## A general register holding the value number.
general_holder : Numbering, U64 -> Try(X86.Register, [NotHeld])
general_holder = |numbering, number| {
	holding = |register| number_of(numbering, general_unit(register)) == number
	holders.find_first(holding).map_err(|_| NotHeld)
}

## An xmm register holding the value number.
xmm_holder : Numbering, U64 -> Try(X86.Xmm, [NotHeld])
xmm_holder = |numbering, number| {
	holding = |xmm| number_of(numbering, xmm_unit(xmm)) == number
	xmm_holders.find_first(holding).map_err(|_| NotHeld)
}

## The labels whose every naming is a jump that comes before the label,
## where what each jump knew can be met; not one `outside` reaches.
forward_only : List(Assembly.Statement), (Str -> Bool) -> Set(Str)
forward_only = |statements, outside| {
	var $marks = Dict.empty()
	for (statement, at) in statements.map_with_index(|statement, at| (statement, at)) {
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
				$marks = $marks.insert(label, at)
			}
			_ => {}
		}
	}
	var $jumped = Set.empty()
	var $spoiled = Set.empty()
	for (statement, at) in statements.map_with_index(|statement, at| (statement, at)) {
		match statement {
			JmpTo(label) | JccTo({ condition: _, label }) =>
				match $marks.get(label) {
					Ok(marked) if at < marked => {
						$jumped = $jumped.insert(label)
					}
					_ => {
						$spoiled = $spoiled.insert(label)
					}
				}
			CallTo(label) | Distance(label) | LeaTo({ to: _, label }) => {
				$spoiled = $spoiled.insert(label)
			}
			_ => {}
		}
	}
	$jumped.keep_if(|label| !$spoiled.contains(label) and !outside(label))
}

## The load of a place whose number is known, made a load of the number's
## home when the home still holds it: so a value copied from one place to
## another (a slot pushed onto the bytecode's stack) is loaded from where it
## came from, and the copy's store is left for `drop_dead_stores`.
from_home : Numbering, { number : U64, load : X86.Instruction } -> X86.Instruction
from_home = |numbering, { number, load }| {
	# A stored home no load has read yet is passed by (`Numbering`'s `unread`).
	home_read = !numbering.unread.contains(number)
	match numbering.homes.get(number) {
		Ok(home) if numbering.places.get(home) == Ok(number) and home_read =>
			match load {
				MovRegMem({ to, from: _ }) => MovRegMem({ to, from: slot(home) })
				MovsdLoad({ to, from: _ }) => MovsdLoad({ to, from: slot(home) })
				_ => load
			}
		_ => load
	}
}

## A load of a general register from a place whose number is known: a move
## from a register holding it, or its immediate, or a load of its home, or
## the load as it was; or nothing, when the load's own register holds it.
general_load_instructions : Numbering,
{
	to : X86.Register,
	number : U64,
	load : X86.Instruction,
} -> List(X86.Instruction)
general_load_instructions = |numbering, { to, number, load }| {
	if number_of(numbering, general_unit(to)) == number {
		return []
	}
	match general_holder(numbering, number) {
		Ok(register) => [MovRegReg({ to, from: register })]
		Err(NotHeld) =>
			match xmm_holder(numbering, number) {
				Ok(xmm) => [MovqFromXmm({ to, from: xmm })]
				Err(NotHeld) =>
					match numbering.immediates.get(number) {
						Ok(value) => [MovRegImm({ to, value })]
						Err(_) => [from_home(numbering, { number, load })]
					}
			}
	}
}

## A load of an xmm register from a place whose number is known, as
## `general_load_instructions` makes one.
xmm_load_instructions : Numbering,
{
	to : X86.Xmm,
	number : U64,
	load : X86.Instruction,
} -> List(X86.Instruction)
xmm_load_instructions = |numbering, { to, number, load }| {
	if number_of(numbering, xmm_unit(to)) == number {
		return []
	}
	match xmm_holder(numbering, number) {
		Ok(xmm) => [MovsdRegReg({ to, from: xmm })]
		Err(NotHeld) =>
			match general_holder(numbering, number) {
				Ok(register) => [MovqToXmm({ to, from: register })]
				Err(NotHeld) => [from_home(numbering, { number, load })]
			}
	}
}

## One instruction's walk: what it becomes, the numbering after it, and the
## next fresh number.
Step : {
	made : List(X86.Instruction),
	numbering : Numbering,
	next : U64,
}

## A load of the register at `unit` from the place at `offset`, made by
## `made_of` when the place's number is known.
load_step : Numbering,
{
	unit : U64,
	offset : I32,
	next : U64,
	load : X86.Instruction,
	made_of : U64 -> List(X86.Instruction),
} -> Step
load_step = |numbering, { unit, offset, next, load, made_of }|
	match numbering.places.get(offset) {
		Ok(number) => {
			made = made_of(number)
			# A load that still reads a stored home makes that home's store
			# live, so later loads of the number may read it too.
			reads_home = match numbering.homes.get(number) {
				Ok(home) =>
					made.any(
						|instruction|
							match instruction {
								MovRegMem({ to: _, from }) | MovsdLoad({ to: _, from }) =>
									frame_offset(from) == Ok(home)
								_ => False
							},
					)
				Err(_) => False
			}
			# A number whose home no longer holds it, or holds it unread (a home no
			# load trusts), moves its home to the place this load reads it from,
			# so a copy of it pushed later is read from
			# here (a variable's value pushed onto the bytecode's stack after the
			# stack place it was first made in was reused).
			home_lost = match numbering.homes.get(number) {
				Ok(home) => numbering.places.get(home) != Ok(number)
				Err(_) => True
			}
			home_untrusted = home_lost or numbering.unread.contains(number)
			numbered = with_number(numbering, { unit, number })
			made_load = match made {
				[MovRegMem({ to: _, from })]
				| [MovsdLoad({ to: _, from })] => frame_offset(from) == Ok(offset)
				_ => False
			}
			rehomed =
				if home_untrusted and made_load {
					{
						..numbered,
						homes: numbered.homes.insert(number, offset),
						unread: numbered.unread.remove(number),
					}
				} else {
					numbered
				}
			{
				made,
				numbering: if reads_home {
					{ ..rehomed, unread: rehomed.unread.remove(number) }
				} else {
					rehomed
				},
				next,
			}
		}
		Err(_) => {
			numbered = with_place(
				with_number(numbering, { unit, number: next }),
				{ offset, number: next },
			)
			{
				made: [load],
				numbering: { ..numbered, homes: numbered.homes.insert(next, offset) },
				next: next + 1,
			}
		}
	}

## A store from the register at `unit` to the place at `offset`; none when
## the place already holds the register's number.
store_step : Numbering,
{
	unit : U64,
	offset : I32,
	next : U64,
	store : X86.Instruction,
} -> Step
store_step = |numbering, { unit, offset, next, store }| {
	held = numbering.places.get(offset)
	given = copied_number(numbering, { from: unit, next })
	# A store of the number the place already holds writes nothing new: only
	# plain moves write a place (the frame rule), so every way here left the
	# place holding these very bits, for any later reader, a call's, a slow
	# way's, the collector's or a guard's.
	if given.next == next and held == Ok(given.number) {
		return { made: [], numbering: given.numbering, next }
	}
	placed = with_place(given.numbering, { offset, number: given.number })
	# A number no load gave a home (one a register made) takes the first
	# place it is stored to as its home, unread until a load reads it there.
	homed =
		if placed.homes.contains(given.number) {
			placed
		} else {
			{
				..placed,
				homes: placed.homes.insert(given.number, offset),
				unread: placed.unread.insert(given.number),
			}
		}
	{
		made: [store],
		numbering: homed,
		next: given.next,
	}
}

## A copy from the register at `from` to the one at `to`.
copy_step : Numbering,
{
	from : U64,
	to : U64,
	next : U64,
	copy : X86.Instruction,
} -> Step
copy_step = |numbering, { from, to, next, copy }| {
	given = copied_number(numbering, { from, next })
	{
		made: [copy],
		numbering: with_number(given.numbering, { unit: to, number: given.number }),
		next: given.next,
	}
}

## An instruction's walk forward (but `ret` and a jump by offset, which the
## walk itself takes).
instruction_step : Numbering, { instruction : X86.Instruction, next : U64 } -> Step
instruction_step = |numbering, { instruction, next }| {
	unchanged = {
		made: [instruction],
		numbering: numbering_after(numbering, instruction),
		next,
	}
	match instruction {
		MovRegMem({ to, from }) =>
			match frame_offset(from) {
				Ok(offset) => load_step(
					numbering,
					{
						unit: general_unit(to),
						offset,
						next,
						load: instruction,
						made_of: |number|
							general_load_instructions(numbering, { to, number, load: instruction }),
					},
				)
				Err(Elsewhere) => unchanged
			}
		MovsdLoad({ to, from }) =>
			match frame_offset(from) {
				Ok(offset) => load_step(
					numbering,
					{
						unit: xmm_unit(to),
						offset,
						next,
						load: instruction,
						made_of: |number|
							xmm_load_instructions(numbering, { to, number, load: instruction }),
					},
				)
				Err(Elsewhere) => unchanged
			}
		MovMemReg({ to, from }) =>
			match frame_offset(to) {
				Ok(offset) => store_step(
					numbering,
					{
						unit: general_unit(from),
						offset,
						next,
						store: instruction,
					},
				)
				Err(Elsewhere) => { made: [instruction], numbering, next }
			}
		MovsdStore({ to, from }) =>
			match frame_offset(to) {
				Ok(offset) => store_step(
					numbering,
					{
						unit: xmm_unit(from),
						offset,
						next,
						store: instruction,
					},
				)
				Err(Elsewhere) => { made: [instruction], numbering, next }
			}
		MovRegReg({ to, from }) if !is_frame_making(instruction) => copy_step(
			numbering,
			{
				from: general_unit(from),
				to: general_unit(to),
				next,
				copy: instruction,
			},
		)
		MovqToXmm({ to, from }) => copy_step(
			numbering,
			{
				from: general_unit(from),
				to: xmm_unit(to),
				next,
				copy: instruction,
			},
		)
		MovqFromXmm({ to, from }) => copy_step(
			numbering,
			{
				from: xmm_unit(from),
				to: general_unit(to),
				next,
				copy: instruction,
			},
		)
		MovsdRegReg({ to, from }) => copy_step(
			numbering,
			{
				from: xmm_unit(from),
				to: xmm_unit(to),
				next,
				copy: instruction,
			},
		)
		MovRegImm({ to, value }) => {
			numbered = with_number(numbering, { unit: general_unit(to), number: next })
			{
				made: [instruction],
				numbering: { ..numbered, immediates: numbered.immediates.insert(next, value) },
				next: next + 1,
			}
		}
		Pop(Rbp) => { made: [instruction], numbering: fresh_numbering, next }
		_ => unchanged
	}
}

## The statements with each load of a place whose value a register holds
## made a move from it (or nothing, when the load's own register holds it),
## or the immediate it is.
forward_frame_loads : List(Assembly.Statement), (Str -> Bool) -> List(Assembly.Statement)
forward_frame_loads = |statements, outside| {
	named = Assembly.named_labels(statements)
	metable = forward_only(statements, outside)
	var $out = List.with_capacity(statements.len())
	var $numbering = fresh_numbering
	var $next = 1
	var $falls = True
	var $waiting = Dict.empty()
	for statement in statements {
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
				$out = $out.append(statement)
				at_label = numbering_at_label(
					$numbering,
					{
						label,
						metable: metable.contains(label),
						reached: named.contains(label) or outside(label),
						falls: $falls,
						waiting: $waiting,
						next: $next,
					},
				)
				$numbering = at_label.numbering
				$next = at_label.next
				$falls = True
			}
			JmpTo(label) => {
				$out = $out.append(statement)
				if metable.contains(label) {
					waited = waiting_with($waiting, { label, numbering: $numbering, next: $next })
					$waiting = waited.waiting
					$next = waited.next
				}
				$falls = False
			}
			JccTo({ condition: _, label }) => {
				$out = $out.append(statement)
				if metable.contains(label) {
					waited = waiting_with($waiting, { label, numbering: $numbering, next: $next })
					$waiting = waited.waiting
					$next = waited.next
				}
			}
			Instruction(Ret) | Instruction(Jmp(_)) => {
				$out = $out.append(statement)
				$numbering = fresh_numbering
				$falls = False
			}
			Instruction(instruction) => {
				step = instruction_step($numbering, { instruction, next: $next })
				$out = $out.concat(step.made.map(|made| Instruction(made)))
				$numbering = step.numbering
				$next = step.next
				$falls = True
			}
			CallTo(_) => {
				$out = $out.append(statement)
				$numbering = registers_forgotten($numbering)
				$falls = True
			}
			LeaTo({ to, label: _ }) => {
				$out = $out.append(statement)
				$numbering = with_number($numbering, { unit: general_unit(to), number: 0 })
				$falls = True
			}
			_ => {
				$out = $out.append(statement)
				$numbering = fresh_numbering
				$falls = True
			}
		}
	}
	$out
}

## The numbering at a label: what every way to it knew, met, for one whose
## jumps all come before it; nothing, for one another way may reach; what
## the way that falls to it knew, for one nothing names.
numbering_at_label : Numbering,
{
	label : Str,
	metable : Bool,
	reached : Bool,
	falls : Bool,
	waiting : Dict(Str, Numbering),
	next : U64,
} -> { numbering : Numbering, next : U64 }
numbering_at_label = |
	numbering,
	{
		label,
		metable,
		reached,
		falls,
		waiting,
		next,
	},
| {
	if !metable {
		return if reached {
			{ numbering: fresh_numbering, next }
		} else {
			{ numbering, next }
		}
	}
	brought = waiting.get(label) ?? fresh_numbering
	if falls {
		meet(brought, { other: numbering, next })
	} else {
		{ numbering: brought, next }
	}
}

## The numberings labels wait with, a jump to `label` with `numbering` met
## into what every jump to it so far knew.
waiting_with : Dict(Str, Numbering),
{
	label : Str,
	numbering : Numbering,
	next : U64,
} -> { waiting : Dict(Str, Numbering), next : U64 }
waiting_with = |waiting, { label, numbering, next }|
	match waiting.get(label) {
		Ok(before) => {
			met = meet(before, { other: numbering, next })
			{ waiting: waiting.insert(label, met.numbering), next: met.next }
		}
		Err(_) => { waiting: waiting.insert(label, numbering), next }
	}

## The value number a copy from `from` carries, one made for it when it has
## none.
copied_number : Numbering,
{ from : U64, next : U64 } -> {
	numbering : Numbering,
	number : U64,
	next : U64,
}
copied_number = |numbering, { from, next }| {
	number = number_of(numbering, from)
	if number != 0 {
		{ numbering, number, next }
	} else {
		{
			numbering: with_number(numbering, { unit: from, number: next }),
			number: next,
			next: next + 1,
		}
	}
}

# Backward: the stores nothing loads.

## No tracked place live.
all_dead : FrameValues.Live
all_dead = { low: 0, high: 0 }

## Every tracked place live.
all_live : FrameValues.Live
all_live = { low: 0xFFFF_FFFF_FFFF_FFFF, high: 0xFFFF_FFFF_FFFF_FFFF }

## The bit of a tracked place: from `rbp-8` to `rbp-1024`, 8 bytes each.
place_bit : I32 -> Try(FrameValues.Live, [Untracked])
place_bit = |offset| {
	depth = 0 - offset
	if offset >= 0 or depth > 1024 or (depth // 8) * 8 != depth {
		return Err(Untracked)
	}
	bit_index = (depth // 8 - 1).to_u8_wrap()
	if bit_index < 64 {
		Ok({ low: U64.shl_wrap(1, bit_index), high: 0 })
	} else {
		Ok({ low: 0, high: U64.shl_wrap(1, bit_index - 64) })
	}
}

## The places live in either.
join_live : FrameValues.Live, FrameValues.Live -> FrameValues.Live
join_live = |one, other| {
	low: U64.bitwise_or(one.low, other.low),
	high: U64.bitwise_or(one.high, other.high),
}

## The places live but those of `bit`.
live_without : FrameValues.Live, FrameValues.Live -> FrameValues.Live
live_without = |live, bit| {
	low: U64.bitwise_and(live.low, U64.bitwise_xor(bit.low, 0xFFFF_FFFF_FFFF_FFFF)),
	high: U64.bitwise_and(live.high, U64.bitwise_xor(bit.high, 0xFFFF_FFFF_FFFF_FFFF)),
}

## Whether any place of `bit` is live.
holds_any : FrameValues.Live, FrameValues.Live -> Bool
holds_any = |live, bit|
	U64.bitwise_and(live.low, bit.low) != 0 or U64.bitwise_and(live.high, bit.high) != 0

## A plain move's place and whether it stores to it.
place_move : X86.Instruction -> Try({ offset : I32, stores : Bool }, [NotPlain])
place_move = |instruction|
	match instruction {
		MovRegMem({ to: _, from }) | MovsdLoad({ to: _, from }) =>
			frame_offset(from).map_ok(|offset| { offset, stores: False }).map_err(|_| NotPlain)
		MovMemReg({ to, from: _ }) | MovsdStore({ to, from: _ }) =>
			frame_offset(to).map_ok(|offset| { offset, stores: True }).map_err(|_| NotPlain)
		_ => Err(NotPlain)
	}

## The places live before a statement, given those `after` it and at each
## label: a plain move's place loaded or stored (`live_before_move`), a
## jump's are its label's (every place, for a label this function doesn't
## mark, but none for a stop), a conditional jump's both, none before a
## `ret`, and every one before a jump by offset or data. Any other
## statement (a label, a call) leaves them as they are.
places_live_before : Assembly.Statement,
{
	after : FrameValues.Live,
	labels : Dict(Str, FrameValues.Live),
	marked : Set(Str),
	stops : Str -> Bool,
} -> FrameValues.Live
places_live_before = |statement, { after, labels, marked, stops }| {
	at_label = |label|
		if marked.contains(label) {
			labels.get(label) ?? all_dead
		} else if stops(label) {
			all_dead
		} else {
			all_live
		}
	match statement {
		JmpTo(label) => at_label(label)
		JccTo({ condition: _, label }) => join_live(after, at_label(label))
		Instruction(Ret) => all_dead
		Instruction(Jmp(_)) | Instruction(Jcc(_)) => all_live
		Instruction(instruction) =>
			match place_move(instruction) {
				Ok(move) => live_before_move(after, move)
				Err(NotPlain) => after
			}
		Data(_) | Distance(_) => all_live
		_ => after
	}
}

## The places live before a plain move, given those live after it.
live_before_move : FrameValues.Live, { offset : I32, stores : Bool } -> FrameValues.Live
live_before_move = |after, { offset, stores }|
	match place_bit(offset) {
		Ok(bit) =>
			if stores {
				live_without(after, bit)
			} else {
				join_live(after, bit)
			}
		Err(Untracked) => after
	}

## The places live at each label a jump names, found by walking backward
## again until no label's set grows.
settle_labels : List(Assembly.Statement),
{
	marked : Set(Str),
	jumped : Set(Str),
	stops : Str -> Bool,
} -> Dict(Str, FrameValues.Live)
settle_labels = |statements, { marked, jumped, stops }| {
	var $labels = Dict.empty()
	for _ in 0..<statements.len() {
		var $live = all_live
		var $grown = False
		# A while loop, last statement first, not a `for` over a range, whose
		# every step cost the dev build thousands of instructions on this hot
		# walk.
		var $at = statements.len()
		while $at > 0 {
			$at = $at - 1
			statement = statements.get($at) ?? crash "FrameValues.settle_labels: a statement"
			match statement {
				Mark(label) | SlowMark({ label, done: _ }) if jumped.contains(label) => {
					known = $labels.get(label) ?? all_dead
					now = join_live(known, $live)
					if now != known {
						$labels = $labels.insert(label, now)
						$grown = True
					}
				}
				_ => {
					$live = places_live_before(
						statement,
						{
							after: $live,
							labels: $labels,
							marked,
							stops,
						},
					)
				}
			}
		}
		if !$grown {
			return $labels
		}
	}
	crash "FrameValues.settle_labels: what is live at the labels never settled"
}

## The statements with each store to a tracked place that isn't live after
## it taken out, and the places live after each statement kept.
drop_dead_stores : List(Assembly.Statement),
(Str -> Bool) -> {
	kept : List(Assembly.Statement),
	live_sets : List(FrameValues.Live),
}
drop_dead_stores = |statements, stops| {
	live_after = FrameValues.live_sets_after(statements, stops)
	var $kept = List.with_capacity(statements.len())
	var $kept_live = List.with_capacity(statements.len())
	# A while loop, not a `for`, whose every step cost the dev build a
	# thousand instructions and more on this hot walk.
	var $at = 0
	while $at < statements.len() {
		statement = statements.get($at) ?? crash "FrameValues.drop_dead_stores: a statement"
		live = live_after.get($at) ?? crash "FrameValues.drop_dead_stores: live places"
		$at = $at + 1
		dead = match statement {
			Instruction(instruction) =>
				match place_move(instruction) {
					Ok({ offset, stores }) => stores and !FrameValues.may_be_live(live, offset)
					Err(NotPlain) => False
				}
			_ => False
		}
		if !dead {
			$kept = $kept.append(statement)
			$kept_live = $kept_live.append(live)
		}
	}
	{ kept: $kept, live_sets: $kept_live }
}

## A backward walk's list in the order the statements run.
items_in_running_order : List(a) -> List(a)
items_in_running_order = |backwards| {
	var $out = List.with_capacity(backwards.len())
	# A while loop from the last, not a `for` over a range, whose every step
	# cost the dev build thousands of instructions.
	var $at = backwards.len()
	while $at > 0 {
		$at = $at - 1
		$out = $out.append(backwards.get($at) ?? crash "FrameValues.items_in_running_order")
	}
	$out
}

## The frame's place at `displacement`.
slot : I32 -> X86.Mem
slot = |displacement| Based({ base: Rbp, index: NoIndex, displacement })

## Whether `trim_frame_statements` makes of `statements` the code of
## `expected`, each after a frame's prologue, as every function has one.
## Each must assemble, so an unknown label can't make two equal.
trims_to : List(Assembly.Statement), List(Assembly.Statement) -> Bool
trims_to = |statements, expected| {
	trimmed = FrameValues.trim_frame_statements({
		statements: framed_body(statements),
		outside: |_| False,
		stops: |_| False,
	})
	made = Assembly.assemble(trimmed)
	made.is_ok() and made == Assembly.assemble(framed_body(expected))
}

## The statements after a frame's prologue, `push rbp` and `mov rbp, rsp`.
framed_body : List(Assembly.Statement) -> List(Assembly.Statement)
framed_body = |statements|
	[
		[Assembly.Statement.Instruction(Push(Rbp)), Instruction(MovRegReg({ to: Rbp, from: Rsp }))],
		statements,
	].join()

## `rcx` plus `rdx` into `rcx`, for the expects.
sum : X86.Instruction
sum = Alu({
	operation: Add,
	to: Rcx,
	from: Rdx,
})

## A copy's number survives the copy's register being written: the load
## is a move from the register copied, and both stores go, since nothing
## loads either place again before the `ret`.
expect {
	body = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rax, from: Rbx })),
		Instruction(MovMemReg({ to: slot(-16), from: Rax })),
		Instruction(MovRegImm({ to: Rax, value: 2 })),
		Instruction(MovMemReg({ to: slot(-8), from: Rax })),
		Instruction(MovRegMem({ to: Rcx, from: slot(-16) })),
		Instruction(MovRegMem({ to: Rdx, from: slot(-8) })),
		Instruction(sum),
		Instruction(MovRegReg({ to: Rax, from: Rcx })),
		Instruction(Ret),
	]
	expected = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rax, from: Rbx })),
		Instruction(MovRegImm({ to: Rax, value: 2 })),
		Instruction(MovRegReg({ to: Rcx, from: Rbx })),
		Instruction(MovRegReg({ to: Rdx, from: Rax })),
		Instruction(sum),
		Instruction(MovRegReg({ to: Rax, from: Rcx })),
		Instruction(Ret),
	]
	trims_to(body, expected)
}

## A store before a jump to a label every place is live at stays; a store
## overwritten on every way goes, and so does one whose one load, on a
## jump's way, became a move from the register stored.
expect {
	body = [
		Assembly.Statement.Instruction(MovMemReg({ to: slot(-8), from: Rax })),
		JccTo({ condition: E, label: "exit" }),
		Instruction(MovMemReg({ to: slot(-8), from: Rcx })),
		Instruction(MovMemReg({ to: slot(-16), from: Rcx })),
		Instruction(MovMemReg({ to: slot(-16), from: Rdx })),
		JmpTo("elsewhere"),
		Mark("exit"),
		Instruction(MovRegMem({ to: Rsi, from: slot(-8) })),
		Instruction(Ret),
	]
	expected = [
		Assembly.Statement.JccTo({ condition: E, label: "exit" }),
		Instruction(MovMemReg({ to: slot(-8), from: Rcx })),
		Instruction(MovMemReg({ to: slot(-16), from: Rdx })),
		JmpTo("elsewhere"),
		Mark("exit"),
		Instruction(MovRegReg({ to: Rsi, from: Rax })),
		Instruction(Ret),
		Mark("elsewhere"),
	]
	# "elsewhere" is marked past the end so the code assembles: the jump to
	# it is a jump this function marks, and nothing loads after it.
	trims_to(body.append(Mark("elsewhere")), expected)
}

## A store that only a jump to a stop passes before it is stored again
## goes, since a stop reads no frame; a store before a jump to a label
## that is no stop, and that this function doesn't mark, stays. Neither label is marked in
## what is trimmed; both are marked after, so the code assembles.
expect {
	body = [
		Assembly.Statement.Instruction(MovMemReg({ to: slot(-8), from: Rax })),
		JccTo({ condition: E, label: "stop" }),
		Instruction(MovMemReg({ to: slot(-8), from: Rcx })),
		Instruction(MovMemReg({ to: slot(-16), from: Rax })),
		JccTo({ condition: E, label: "away" }),
		Instruction(Ret),
	]
	expected = [
		Assembly.Statement.JccTo({ condition: E, label: "stop" }),
		Instruction(MovMemReg({ to: slot(-8), from: Rcx })),
		Instruction(MovMemReg({ to: slot(-16), from: Rax })),
		JccTo({ condition: E, label: "away" }),
		Instruction(Ret),
	]
	trimmed = FrameValues.trim_frame_statements({
		statements: framed_body(body),
		outside: |_| False,
		stops: |label| label == "stop",
	})
	marks = [Assembly.Statement.Mark("stop"), Mark("away")]
	made = Assembly.assemble(trimmed.concat(marks))
	made.is_ok() and made == Assembly.assemble(framed_body(expected).concat(marks))
}

## A number a register made, stored to a slot and copied from it to a stack
## place, each register written before the next read: the stack place's
## read is a load of the slot, the number's home, and its store goes.
expect {
	body = [
		Assembly.Statement.Instruction(sum),
		Instruction(MovMemReg({ to: slot(-64), from: Rcx })),
		Instruction(MovRegImm({ to: Rcx, value: 7 })),
		Instruction(MovRegMem({ to: Rax, from: slot(-64) })),
		Instruction(MovMemReg({ to: slot(-184), from: Rax })),
		Instruction(MovRegImm({ to: Rax, value: 9 })),
		Instruction(MovRegMem({ to: Rdx, from: slot(-184) })),
		Instruction(Ret),
	]
	expected = [
		Assembly.Statement.Instruction(sum),
		Instruction(MovMemReg({ to: slot(-64), from: Rcx })),
		Instruction(MovRegImm({ to: Rcx, value: 7 })),
		Instruction(MovRegMem({ to: Rax, from: slot(-64) })),
		Instruction(MovRegImm({ to: Rax, value: 9 })),
		Instruction(MovRegMem({ to: Rdx, from: slot(-64) })),
		Instruction(Ret),
	]
	trims_to(body, expected)
}

## The near miss: the slot is stored again before the stack place is read,
## so the home no longer holds the number, the read stays a load of the
## stack place, and its store stays.
expect {
	body = [
		Assembly.Statement.Instruction(sum),
		Instruction(MovMemReg({ to: slot(-64), from: Rcx })),
		Instruction(MovRegImm({ to: Rcx, value: 7 })),
		Instruction(MovRegMem({ to: Rax, from: slot(-64) })),
		Instruction(MovMemReg({ to: slot(-184), from: Rax })),
		Instruction(MovRegImm({ to: Rax, value: 9 })),
		Instruction(MovMemReg({ to: slot(-64), from: Rsi })),
		Instruction(MovRegMem({ to: Rdx, from: slot(-184) })),
		Instruction(MovRegMem({ to: Rdi, from: slot(-64) })),
		Instruction(Ret),
	]
	expected = [
		Assembly.Statement.Instruction(sum),
		Instruction(MovMemReg({ to: slot(-64), from: Rcx })),
		Instruction(MovRegImm({ to: Rcx, value: 7 })),
		Instruction(MovRegMem({ to: Rax, from: slot(-64) })),
		Instruction(MovMemReg({ to: slot(-184), from: Rax })),
		Instruction(MovRegImm({ to: Rax, value: 9 })),
		Instruction(MovRegMem({ to: Rdx, from: slot(-184) })),
		Instruction(MovRegReg({ to: Rdi, from: Rsi })),
		Instruction(Ret),
	]
	trims_to(body, expected)
}

## The near miss of fib's loop: a number stored to a slot no load reads,
## then copied by a register to a stack place that is loaded back. The
## slot's home is unread, so the stack place's load stays, and the slot's
## store goes as before, rather than the redirect keeping it alive.
expect {
	body = [
		Assembly.Statement.Instruction(sum),
		Instruction(MovMemReg({ to: slot(-56), from: Rcx })),
		Instruction(MovMemReg({ to: slot(-144), from: Rcx })),
		Instruction(MovRegImm({ to: Rcx, value: 7 })),
		Instruction(MovRegMem({ to: Rdx, from: slot(-144) })),
		Instruction(Ret),
	]
	expected = [
		Assembly.Statement.Instruction(sum),
		Instruction(MovMemReg({ to: slot(-144), from: Rcx })),
		Instruction(MovRegImm({ to: Rcx, value: 7 })),
		Instruction(MovRegMem({ to: Rdx, from: slot(-144) })),
		Instruction(Ret),
	]
	trims_to(body, expected)
}

## A slot copied to a stack place, its register written before the stack
## place is read: the read is a load of the slot, and the stack place's
## store goes.
expect {
	body = [
		Assembly.Statement.Instruction(MovRegMem({ to: Rcx, from: slot(-16) })),
		Instruction(MovMemReg({ to: slot(-24), from: Rcx })),
		Instruction(sum),
		Instruction(MovRegMem({ to: Rdx, from: slot(-24) })),
		Instruction(Ret),
	]
	expected = [
		Assembly.Statement.Instruction(MovRegMem({ to: Rcx, from: slot(-16) })),
		Instruction(sum),
		Instruction(MovRegMem({ to: Rdx, from: slot(-16) })),
		Instruction(Ret),
	]
	trims_to(body, expected)
}

## The slot is stored again before the stack place is read, so the slot
## no longer holds the copy: the read stays, and so does its store.
expect {
	body = [
		Assembly.Statement.Instruction(MovRegMem({ to: Rcx, from: slot(-16) })),
		Instruction(MovMemReg({ to: slot(-24), from: Rcx })),
		Instruction(sum),
		Instruction(MovMemReg({ to: slot(-16), from: Rcx })),
		Instruction(MovRegMem({ to: Rdx, from: slot(-24) })),
		Instruction(MovRegMem({ to: Rsi, from: slot(-16) })),
		Instruction(Ret),
	]
	expected = [
		Assembly.Statement.Instruction(MovRegMem({ to: Rcx, from: slot(-16) })),
		Instruction(MovMemReg({ to: slot(-24), from: Rcx })),
		Instruction(sum),
		Instruction(MovRegMem({ to: Rdx, from: slot(-24) })),
		Instruction(MovRegReg({ to: Rsi, from: Rcx })),
		Instruction(Ret),
	]
	trims_to(body, expected)
}

## A copy carried over a label that a way from before the copy reaches is
## not known there: the read after the label stays.
expect {
	body = [
		Assembly.Statement.JccTo({ condition: E, label: "join" }),
		Instruction(MovRegMem({ to: Rcx, from: slot(-16) })),
		Instruction(MovMemReg({ to: slot(-24), from: Rcx })),
		Instruction(sum),
		Mark("join"),
		Instruction(MovRegMem({ to: Rdx, from: slot(-24) })),
		Instruction(Ret),
	]
	trims_to(body, body)
}

## A function that takes a place's address is left as it is.
expect {
	body = [
		Assembly.Statement.Instruction(MovMemReg({ to: slot(-8), from: Rax })),
		Instruction(Lea({ to: Rdi, from: slot(-8) })),
		Instruction(Ret),
	]
	trims_to(body, body)
}

## The frame's allow-list: a prologue only at the start, a `pop rbp` only
## after `mov rsp, rbp`, and an instruction Moves can't describe only when
## it doesn't name `rbp`.
expect {
	prologue = [
		Assembly.Statement.Instruction(Push(Rbp)),
		Instruction(MovRegReg({ to: Rbp, from: Rsp })),
	]
	epilogue = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
		Instruction(Ret),
	]
	framed = |middle| [prologue, middle, epilogue].join()
	plain = [
		Div(Rcx),
		Idiv(Rcx),
		ImulWide(Rcx),
		CallReg(Rax),
		Cqo,
		RepMovsb,
		Syscall,
	]
	naming = [
		Div(Rbp),
		Idiv(Rbp),
		ImulWide(Rbp),
		CallReg(Rbp),
	]
	plain.all(|instruction| plain_frame(framed([Instruction(instruction)])))
		and naming.all(|instruction| !plain_frame(framed([Instruction(instruction)])))
		and !plain_frame(framed([Instruction(Push(Rbp))]))
		and !plain_frame(framed([Instruction(MovRegReg({ to: Rbp, from: Rsp }))]))
		and !plain_frame(framed([Instruction(Pop(Rbp))]))
		and !plain_frame([Assembly.Statement.Instruction(Push(Rbp)), Instruction(Div(Rcx))])
		and !plain_frame([Assembly.Statement.Instruction(Push(Rbp))])
		and plain_frame([[Assembly.Statement.Instruction(Div(Rcx))], framed([])].join())
		and !plain_frame(
			[
				[
					Assembly.Statement.Instruction(
						MovRegMem({
							to: Rax,
							from: Based({
								base: Rbp,
								index: NoIndex,
								displacement: -8,
							}),
						}),
					),
				],
				framed([]),
			].join(),
		)
}

## A second entry's prologue passes after a `jmp`, when no jump of the
## function names a label between, as a function a value may hold has one.
expect {
	prologue = [
		Assembly.Statement.Instruction(Push(Rbp)),
		Instruction(MovRegReg({ to: Rbp, from: Rsp })),
	]
	two_entries = |between, inside| [
		[Assembly.Statement.Mark("value")],
		prologue,
		[JmpTo("body")],
		between,
		prologue,
		[Mark("body")],
		inside,
		[
			Instruction(MovRegReg({ to: Rsp, from: Rbp })),
			Instruction(Pop(Rbp)),
			Instruction(Ret),
		],
	].join()
	back = [Assembly.Statement.JccTo({ condition: E, label: "direct" })]
	plain_frame(two_entries([Mark("direct")], []))
		and !plain_frame(two_entries([Mark("direct")], back))
		and !plain_frame(two_entries([Mark("direct"), Instruction(Div(Rcx))], []))
}

## Between `push rbp` and `mov rbp, rsp` no label a jump names passes, and
## after `pop rbp` only `ret`: a place's move there reads the caller's
## frame.
expect {
	slot_load = Assembly.Statement.Instruction(MovRegMem({ to: Rax, from: slot(-8) }))
	epilogue = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
	]
	function = |between, after| [
		[Assembly.Statement.Instruction(Push(Rbp))],
		between,
		[Instruction(MovRegReg({ to: Rbp, from: Rsp }))],
		[slot_load, JccTo({ condition: E, label: "inside" })],
		epilogue,
		after,
		[Instruction(Ret)],
	].join()
	plain_frame(function([Mark("unnamed")], []))
		and !plain_frame(function([Mark("inside")], []))
		and !plain_frame(function([], [slot_load]))
		and !plain_frame(function([], [Mark("inside")]))
}

## Squares' `side`, as the lowering moves it: made in a register, pushed to
## a bytecode stack place (its home), popped into its variable; the stack
## place reused for another push; then the variable pushed again and popped
## at once. The second push's load reads the variable, whose number lost its
## home, so the variable becomes the home and the pop reads it: the stack
## place is never loaded again, and its stores are dropped.
expect {
	stack = slot(-136)
	side = slot(-72)
	statements = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rax, from: R9 })),
		Instruction(
			Alu({
				operation: Sub,
				to: Rax,
				from: Rdi,
			}),
		),
		Instruction(MovMemReg({ to: stack, from: Rax })),
		Instruction(MovRegMem({ to: Rax, from: stack })),
		Instruction(MovMemReg({ to: side, from: Rax })),
		Instruction(MovRegMem({ to: Rax, from: slot(-48) })),
		Instruction(MovMemReg({ to: stack, from: Rax })),
		Instruction(MovRegMem({ to: R11, from: stack })),
		Mark("pushed"),
		Instruction(MovRegMem({ to: Rax, from: side })),
		Instruction(MovMemReg({ to: stack, from: Rax })),
		Instruction(MovRegReg({ to: Rax, from: R11 })),
		Instruction(MovRegMem({ to: Rcx, from: stack })),
		Instruction(
			Alu({
				operation: Add,
				to: Rax,
				from: Rcx,
			}),
		),
		Instruction(Ret),
	]
	trimmed = FrameValues.trim_frame_statements({
		statements: framed_body(statements),
		outside: |_| False,
		stops: |_| False,
	})
	stack_loads = trimmed.keep_if(
		|statement|
			match statement {
				Instruction(MovRegMem({ to: _, from })) => frame_offset(from) == Ok(-136)
				_ => False
			},
	)
	stack_loads.is_empty()
}

## One block's walk in a sweep of `reaching_sets_before`: each of its
## statements' states set in `out`, each label a jump meets with something
## new given what it met and its blocks marked, and the state at its end.
block_walked : {
	statements : List(Assembly.Statement),
	span : { start : U64, end : U64 },
	state : [Reached(FrameValues.Reaching), Unreached],
	out : List(Try(FrameValues.Reaching, [Unreached])),
	at_labels : Dict(Str, [Reached(FrameValues.Reaching), Unreached]),
	marked : List(Bool),
	labels : {
		jumped : Set(Str),
		named_else : Set(Str),
		blocks : Dict(Str, List(U64)),
	},
} -> {
	state : [Reached(FrameValues.Reaching), Unreached],
	out : List(Try(FrameValues.Reaching, [Unreached])),
	at_labels : Dict(Str, [Reached(FrameValues.Reaching), Unreached]),
	marked : List(Bool),
}
block_walked = |
	{
		statements,
		span,
		state,
		out,
		at_labels,
		marked,
		labels,
	},
| {
	var $state = state
	var $out = out
	var $at_labels = at_labels
	var $marked = marked
	var $index = span.start
	while $index < span.end {
		statement = statements.get($index) ?? crash "FrameValues.block_walked: a statement"
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
				from_jumps = $at_labels.get(label) ?? Unreached
				falls_in = match $state {
					Reached(_) => True
					Unreached => False
				}
				outside = !falls_in and makes_frame_next(statements, $index)
				named = labels.named_else.contains(label)
				entered =
					if named or (!labels.jumped.contains(label) and outside) {
						Reached(Dict.empty())
					} else {
						Unreached
					}
				$state = ways_met(ways_met($state, from_jumps), entered)
			}
			_ => {}
		}
		$out = $out.set(
			$index,
			match $state {
				Reached(reaching) => Ok(reaching)
				Unreached => Err(Unreached)
			},
		) ?? crash "FrameValues.block_walked: a statement's state"
		$state = match statement {
			Instruction(instruction) =>
				match (place_move(instruction), $state) {
					(Ok({ offset, stores: True }), Reached(reaching)) =>
						Reached(reaching.insert(offset, [$index]))
					_ =>
						match instruction {
							Ret | Jmp(_) => Unreached
							_ => $state
						}
				}
			JmpTo(label) | JccTo({ condition: _, label }) => {
				before = $at_labels.get(label) ?? Unreached
				after = ways_met(before, $state)
				if after != before {
					$at_labels = $at_labels.insert(label, after)
					for met in labels.blocks.get(label) ?? [] {
						$marked = $marked.set(
							met,
							True,
						) ?? crash "FrameValues.block_walked: a label's block"
					}
				}
				match statement {
					JmpTo(_) => Unreached
					_ => $state
				}
			}
			Data(_) | Distance(_) => Unreached
			_ => $state
		}
		$index = $index + 1
	}
	{
		state: $state,
		out: $out,
		at_labels: $at_labels,
		marked: $marked,
	}
}

## The labels something but a jump names: a call, a `lea` or a distance.
labels_named_else : List(Assembly.Statement) -> Set(Str)
labels_named_else = |statements| {
	var $named_else = Set.empty()
	for statement in statements {
		match statement {
			CallTo(label) | LeaTo({ to: _, label }) | Distance(label) => {
				$named_else = $named_else.insert(label)
			}
			_ => {}
		}
	}
	$named_else
}

## `reaching_sets_before` as it was, for the expects that hold the worklist
## to it: the whole function walked as one block (`block_walked`, the one
## home of each statement's step) each round, until a round meets nothing
## new at any label, so the expects test only the worklist's scheduling.
## The old walk met a jump's label only when `jumped` held it, which it
## always does (`jumped_labels` takes every `JmpTo` and `JccTo`), so neither
## walk asks.
reaching_sets_by_rounds : List(Assembly.Statement) -> List(Try(FrameValues.Reaching, [Unreached]))
reaching_sets_by_rounds = |statements| {
	labels = {
		jumped: jumped_labels(statements),
		named_else: labels_named_else(statements),
		blocks: Dict.empty(),
	}
	var $at_labels = Dict.empty()
	var $out = List.repeat(Err(Unreached), statements.len())
	var $settled = False
	while !$settled {
		walked = block_walked({
			statements,
			span: { start: 0, end: statements.len() },
			state: Reached(Dict.empty()),
			out: $out,
			at_labels: $at_labels,
			marked: [],
			labels,
		})
		$settled = walked.at_labels == $at_labels
		$out = walked.out
		$at_labels = walked.at_labels
	}
	$out
}

## Two ways' reaching stores met at a label: each place's stores from
## both, a place one way doesn't name being unknown on it.
ways_met : [
	Reached(FrameValues.Reaching),
	Unreached,
],
[Reached(FrameValues.Reaching), Unreached] -> [Reached(FrameValues.Reaching), Unreached]
ways_met = |one, other|
	match (one, other) {
		(Unreached, _) => other
		(_, Unreached) => one
		(Reached(left), Reached(right)) => {
			var $both = Dict.empty()
			for (offset, stores) in left.to_list() {
				match right.get(offset) {
					Ok(theirs) => {
						$both = $both.insert(offset, stores_joined(stores, theirs))
					}
					Err(_) => {}
				}
			}
			Reached($both)
		}
	}

## Two sorted lists of stores as one, sorted, each once: one merge of
## the two, each list walked once (every list of stores is made sorted,
## each once, by a store or by this join). Equal lists, the most common
## meeting (a loop's head met by a way that stored nothing new), are
## their own join, with no merge.
stores_joined : List(U64), List(U64) -> List(U64)
stores_joined = |one, theirs|
	if one == theirs {
		one
	} else {
		var $joined = List.with_capacity(one.len() + theirs.len())
		var $left = 0
		var $right = 0
		while $left < one.len() or $right < theirs.len() {
			match (one.get($left), theirs.get($right)) {
				(Ok(mine), Ok(other)) if mine < other => {
					$joined = $joined.append(mine)
					$left = $left + 1
				}
				(Ok(mine), Ok(other)) if mine > other => {
					$joined = $joined.append(other)
					$right = $right + 1
				}
				(Ok(mine), Ok(_)) => {
					$joined = $joined.append(mine)
					$left = $left + 1
					$right = $right + 1
				}
				(Ok(mine), Err(_)) => {
					$joined = $joined.append(mine)
					$left = $left + 1
				}
				(Err(_), Ok(other)) => {
					$joined = $joined.append(other)
					$right = $right + 1
				}
				(Err(_), Err(_)) => crash "FrameValues.stores_joined: both lists ended"
			}
		}
		$joined
	}

## Two sorted lists met: each store once, in order.
expect {
	merged = stores_joined([1, 4, 9], [2, 4, 10, 12])
	merged == [1, 2, 4, 9, 10, 12] and stores_joined([3], [3]) == [3]
}

## A store reaches the load after it; two ways' stores meet at a label; a
## loop's head is reached by the store before it and the one in its body.
expect {
	place = slot(-8)
	statements = [
		Assembly.Statement.Instruction(MovMemReg({ to: place, from: Rax })),
		Instruction(MovRegMem({ to: Rcx, from: place })),
		JccTo({ condition: E, label: "other" }),
		Instruction(MovMemReg({ to: place, from: Rdx })),
		Mark("other"),
		Instruction(MovRegMem({ to: Rcx, from: place })),
		Mark("head"),
		Instruction(MovRegMem({ to: Rcx, from: place })),
		Instruction(MovMemReg({ to: place, from: Rcx })),
		JccTo({ condition: L, label: "head" }),
		Instruction(Ret),
	]
	reaching = FrameValues.reaching_sets_before(statements)
	at = |index|
		match reaching.get(index) {
			Ok(Ok(sets)) => sets.get(-8)
			_ => Err(Missing)
		}
	same_as_rounds = reaching == reaching_sets_by_rounds(statements)
	same_as_rounds and at(1) == Ok([0]) and at(5) == Ok([0, 3]) and at(7) == Ok([0, 3, 8])
}

## A place never stored is unknown, and so is every place at a label a call
## names.
expect {
	place = slot(-8)
	statements = [
		Assembly.Statement.Instruction(MovRegMem({ to: Rcx, from: place })),
		Instruction(MovMemReg({ to: place, from: Rax })),
		Instruction(Ret),
		Mark("entry"),
		Instruction(MovRegMem({ to: Rcx, from: place })),
		CallTo("entry"),
		Instruction(Ret),
	]
	reaching = FrameValues.reaching_sets_before(statements)
	at = |index|
		match reaching.get(index) {
			Ok(Ok(sets)) => sets.get(-8)
			_ => Err(Missing)
		}
	at(0).is_err() and at(4).is_err() and reaching == reaching_sets_by_rounds(statements)
}

## A loop in a loop, with a way past the inner loop and a label every way
## jumps past: the worklist settles where walking every statement each
## round does, and the outer head meets the stores of both loops.
expect {
	outer = slot(-8)
	inner = slot(-16)
	statements = [
		Assembly.Statement.Instruction(MovMemReg({ to: outer, from: Rax })),
		Instruction(MovMemReg({ to: inner, from: Rax })),
		Mark("outer"),
		Instruction(MovRegMem({ to: Rcx, from: outer })),
		JccTo({ condition: E, label: "past" }),
		Mark("inner"),
		Instruction(MovRegMem({ to: Rcx, from: inner })),
		Instruction(MovMemReg({ to: inner, from: Rcx })),
		JccTo({ condition: L, label: "inner" }),
		Mark("past"),
		Instruction(MovMemReg({ to: outer, from: Rcx })),
		JccTo({ condition: L, label: "outer" }),
		JmpTo("done"),
		Mark("skipped"),
		Instruction(MovMemReg({ to: outer, from: Rdx })),
		Mark("done"),
		Instruction(MovRegMem({ to: Rcx, from: outer })),
		Instruction(Ret),
	]
	reaching = FrameValues.reaching_sets_before(statements)
	at = |index, offset|
		match reaching.get(index) {
			Ok(Ok(sets)) => sets.get(offset)
			_ => Err(Missing)
		}
	same_as_rounds = reaching == reaching_sets_by_rounds(statements)
	unreached = reaching.get(14) == Ok(Err(Unreached))
	same_as_rounds and unreached and at(3, -8) == Ok([0, 10]) and at(6, -16) == Ok([1, 7])
}

## A label only a later jump reaches falls into a label no jump names with
## a frame made after it: unreached in the first round, that label is
## entered from outside, with every place unknown; once the jump reaches the
## first, the second is fallen into, and holds the first's store.
expect {
	place = slot(-8)
	statements = [
		Assembly.Statement.Instruction(MovMemReg({ to: place, from: Rax })),
		JmpTo("start"),
		Mark("late"),
		Instruction(MovMemReg({ to: place, from: Rcx })),
		Mark("entry"),
		Instruction(Push(Rbp)),
		Instruction(Ret),
		Mark("start"),
		JccTo({ condition: E, label: "late" }),
		Instruction(Ret),
	]
	reaching = FrameValues.reaching_sets_before(statements)
	same_as_rounds = reaching == reaching_sets_by_rounds(statements)
	fallen_into =
		match reaching.get(5) {
			Ok(Ok(sets)) => sets.get(-8) == Ok([3])
			_ => False
		}
	same_as_rounds and fallen_into
}

## A slow way, a jump to a label never marked, a label marked twice, and
## data and a distance between the code: each mark of the label meets every
## jump to it, a label a distance names is entered with every place unknown,
## and what follows the data is unreached until a label.
expect {
	place = slot(-8)
	statements = [
		Assembly.Statement.Instruction(MovMemReg({ to: place, from: Rax })),
		JccTo({ condition: E, label: "nowhere" }),
		JccTo({ condition: L, label: "slow" }),
		JmpTo("twice"),
		SlowMark({ label: "slow", done: "twice" }),
		Instruction(MovMemReg({ to: place, from: Rcx })),
		JmpTo("twice"),
		Mark("twice"),
		Instruction(MovRegMem({ to: Rcx, from: place })),
		Instruction(Ret),
		Data([0x41]),
		Distance("table"),
		Mark("table"),
		Instruction(MovRegMem({ to: Rcx, from: place })),
		Instruction(Ret),
		Mark("twice"),
		Instruction(MovRegMem({ to: Rcx, from: place })),
		Instruction(Ret),
	]
	reaching = FrameValues.reaching_sets_before(statements)
	at = |index|
		match reaching.get(index) {
			Ok(Ok(sets)) => sets.get(-8)
			_ => Err(Missing)
		}
	same_as_rounds = reaching == reaching_sets_by_rounds(statements)
	unknown =
		match reaching.get(13) {
			Ok(Ok(sets)) => sets.get(-8).is_err()
			_ => False
		}
	unreached = reaching.get(10) == Ok(Err(Unreached)) and reaching.get(11) == Ok(Err(Unreached))
	same_as_rounds and unknown and unreached and at(8) == Ok([0, 5]) and at(16) == Ok([0, 5])
}

## Whether the first instruction from `at` on, labels passed, is `push
## rbp`: a frame made there, as at an entry.
makes_frame_next : List(Assembly.Statement), U64 -> Bool
makes_frame_next = |statements, at| {
	var $next = at
	var $answer = False
	var $settled = False
	while !$settled {
		match statements.get($next) {
			Ok(Mark(_)) | Ok(SlowMark(_)) => {
				$next = $next + 1
			}
			Ok(Instruction(Push(Rbp))) => {
				$answer = True
				$settled = True
			}
			_ => {
				$settled = True
			}
		}
	}
	$answer
}

## A frame made at the function's entry and taken down before its `ret`
## follows the frame rule; a second `push rbp` a jump reaches doesn't.
expect {
	body = [
		Assembly.Statement.Instruction(MovRegMem({ to: Rax, from: slot(-8) })),
		Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
		Instruction(Ret),
	]
	looped = [
		[Assembly.Statement.Mark("again"), Instruction(Push(Rbp))],
		body,
		[JmpTo("again")],
	].join()
	made = |statements| FrameValues.frame_made_at_entries(framed_body(statements))
	made(body) and !made(looped)
}

## Squares' `side` pushed again while the stack place still holds it from
## its first push: the second push stores nothing new, and goes. A near
## miss: the stack place written by something else in between holds
## another number, and no read after the push sees that other value.
expect {
	stack = slot(-136)
	side = slot(-72)
	pushes = |between| [
		[
			Assembly.Statement.Instruction(MovRegReg({ to: Rax, from: R9 })),
			Instruction(
				Alu({
					operation: Sub,
					to: Rax,
					from: Rdi,
				}),
			),
			Instruction(MovMemReg({ to: stack, from: Rax })),
			Instruction(MovRegMem({ to: Rax, from: stack })),
			Instruction(MovMemReg({ to: side, from: Rax })),
		],
		between,
		[
			Mark("again"),
			Instruction(MovRegMem({ to: Rax, from: side })),
			Instruction(MovMemReg({ to: stack, from: Rax })),
			Instruction(MovRegReg({ to: Rax, from: R11 })),
			Instruction(MovRegMem({ to: Rcx, from: stack })),
			Instruction(
				Alu({
					operation: Add,
					to: Rax,
					from: Rcx,
				}),
			),
			CallTo("routine"),
			Instruction(MovRegMem({ to: Rdx, from: stack })),
			Instruction(MovRegMem({ to: Rcx, from: side })),
			Instruction(Ret),
			Mark("routine"),
			Instruction(Ret),
		],
	].join()
	stores_to_stack = |statements|
		FrameValues.trim_frame_statements({
			statements: framed_body(statements),
			outside: |_| False,
			stops: |_| False,
		})
			.keep_if(
				|statement|
					match statement {
						Instruction(MovMemReg({ to, from: _ })) => frame_offset(to) == Ok(-136)
						_ => False
					},
			)
			.len()
	reused = [
		Assembly.Statement.Instruction(MovRegMem({ to: Rax, from: slot(-48) })),
		Instruction(MovMemReg({ to: stack, from: Rax })),
	]
	# The near miss: no later read of the stack place reads the other value.
	stale_reads =
		FrameValues.trim_frame_statements({
			statements: framed_body(pushes(reused)),
			outside: |_| False,
			stops: |_| False,
		})
			.keep_if(
				|statement|
					match statement {
						Instruction(MovRegMem({ to: Rcx, from }))
						| Instruction(MovRegMem({ to: Rdx, from })) => frame_offset(from) == Ok(-48)
						_ => False
					},
			)
	stores_to_stack(pushes([])) == 1 and stale_reads.is_empty()
}

## Squares' `side` on Webs' code: made and pushed to a stack place whose
## store no load reads there (its pop read the register), so that home is
## unread; popped into the variable; pushed again later from the variable.
## The variable becomes the home, so the second pop reads it and the stack
## place is never loaded.
expect {
	first = slot(-128)
	stack = slot(-136)
	side = slot(-72)
	statements = [
		Assembly.Statement.Instruction(MovRegReg({ to: Rax, from: R9 })),
		Instruction(
			Alu({
				operation: Sub,
				to: Rax,
				from: Rdi,
			}),
		),
		Instruction(MovMemReg({ to: first, from: Rax })),
		Instruction(MovRegMem({ to: Rax, from: first })),
		Instruction(MovMemReg({ to: side, from: Rax })),
		Instruction(MovRegMem({ to: Rax, from: slot(-48) })),
		Instruction(MovRegReg({ to: R11, from: Rax })),
		Mark("pushed"),
		Instruction(MovRegMem({ to: Rax, from: side })),
		Instruction(MovMemReg({ to: stack, from: Rax })),
		Instruction(MovRegReg({ to: Rax, from: R11 })),
		Instruction(MovRegMem({ to: Rcx, from: stack })),
		Instruction(
			Alu({
				operation: Add,
				to: Rax,
				from: Rcx,
			}),
		),
		Instruction(Ret),
	]
	trimmed = FrameValues.trim_frame_statements({
		statements: framed_body(statements),
		outside: |_| False,
		stops: |_| False,
	})
	trimmed.all(
		|statement|
			match statement {
				Instruction(MovRegMem({ to: _, from })) => frame_offset(from) != Ok(-136)
				_ => True
			},
	)
}

## A value pushed on two ways that meet (fib's `a.length`: the fast way's
## load and a slow way's call, each its result in `rax`, each stored to the
## stack place): at `done` `rax` and the stack place hold one value, so the
## pop is no load of the stack place, and both pushes' stores go.
expect {
	stack = slot(-128)
	statements = [
		Assembly.Statement.JccTo({ condition: E, label: "slow" }),
		Instruction(
			MovRegMem({
				to: Rax,
				from: Based({
					base: Rdi,
					index: NoIndex,
					displacement: 0,
				}),
			}),
		),
		Instruction(MovMemReg({ to: stack, from: Rax })),
		JmpTo("done"),
		SlowMark({ label: "slow", done: "done" }),
		CallTo("routine"),
		Instruction(MovMemReg({ to: stack, from: Rax })),
		Mark("done"),
		Instruction(MovRegMem({ to: Rax, from: stack })),
		Instruction(MovMemReg({ to: slot(-24), from: Rax })),
		Instruction(MovRegMem({ to: Rcx, from: slot(-24) })),
		Instruction(Ret),
		Mark("routine"),
		Instruction(Ret),
	]
	trimmed = FrameValues.trim_frame_statements({
		statements: framed_body(statements),
		outside: |_| False,
		stops: |_| False,
	})
	trimmed.all(
		|statement|
			match statement {
				Instruction(MovRegMem({ to: _, from })) => frame_offset(from) != Ok(-128)
				Instruction(MovMemReg({ to, from: _ })) => frame_offset(to) != Ok(-128)
				_ => True
			},
	)
}
