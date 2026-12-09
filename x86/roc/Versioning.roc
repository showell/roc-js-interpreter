## This module places some loops twice in the bytecode, before they are
## lowered again: a generic copy, the loop as it was, and a fast copy whose
## variables are slots of their own, with a guard at the loop's entry that
## chooses between them. A loop is versioned when it reads, as a number, a
## variable it never writes that the lowering keeps as a `Value` at its head
## (sat's `nw` and `base`), or, failing that, when it reads or writes the
## items of an array held in a slot as a `Value` or an `Array` (sat's
## `pool`, `value`, `arena`), unless kava's types prove its items no
## numbers (`is_unnumbered`: a `boolean[]`'s, whose header never says Int32
## while it holds an item, so its guard would only fail) or the loop takes
## an item it reads as an object, the receiver of a property, a method or an
## item, at once or through a slot it is stored in (`has_object_item`:
## `points[j].x`, `grid[r][c]`, `const row = m[r]; row.length`, an
## `Integer` in the fast copy, where the lowering refuses one,
## `LoweringBasics.integer_operand_refused`, so the guard would have the
## whole versioned program refused; a fact of the code, for JavaScript as
## for kava). The guard tests each such number, and each variable the loop
## writes and reads as a number from before (its counters), for a whole
## number of 32 bits, and each such array for a header that says Int32
## (Heap.roc's element kinds); when every test holds, the fast copy
## runs with the numbers as `Integer`s and the arrays as `Int32Items`, whose
## items read as `Integer`s. When one fails, the generic copy runs.
##
## **SIDE EXITS.** A number the loop never writes can't change while it
## runs, but an array's facts can: a read past its end gives `undefined`, a
## store may lower its kind, and a call may store into it. So the fast copy
## may leave mid-iteration, by a **side exit** into the generic copy at the
## same instruction, each stack place and each slot the loop writes carried
## over (an `Integer` made a double), and the generic copy finishes the
## loop: an item read or write past the end, a write of an item that isn't a
## whole number of 32 bits, a store into a guarded array's slot of a value
## whose header doesn't say Int32, and, after an instruction that may lower
## any array's kind (a call, a method, another write), each guarded array
## tested again (Lowering's `fast_before` and `fast_after`). Exits go one
## way, from the fast copy to the generic one.
##
## **THE LAYOUT.** The loop's instructions, from its head to its `Loop`,
## become: the guard (a `Jump` to the generic copy, which the lowering makes
## the tests, falling to the fast copy when they hold:
## `LoweringBasics.Guard`), the fast copy, the generic copy, then one exit
## for each place the loop leaves to (a `Jump` there, which the lowering
## makes the copies back: `LoweringBasics.Versions`' `exits`). The fast copy
## lies first, so every side exit is a jump forward, whose kinds the walk
## meets before it lowers the generic copy (`LoweringBasics.Versions`'
## `fast`, each fast place's generic twin). A jump from before the loop to
## its head lands on the guard; the generic copy's jumps stay inside it or
## leave as before; the fast copy's jumps stay inside it or go to its exits.
## The fast copy names, in place of each slot the loop writes or the guard
## tests, a slot of its own past the frame's, so the two copies' kinds never
## meet: the guard copies each in, and each exit copies back those the loop
## writes.
##
## **ONLY WHAT IS LIVE IS COPIED.** Of the slots the loop writes, the guard
## copies in only those live at the loop's head, and each exit copies back
## only those live where it leaves to (`live_masks`: some way from there
## reads the slot before it sets it). A slot dead at the head is set before
## it is read in both copies, so its value there can't matter; one dead past
## an exit keeps its old value, which nothing reads. A side exit, which goes
## into the generic copy mid-iteration, still copies back every slot the
## loop writes: a `const` of the loop's body is live there.
##
## **WHEN IN DOUBT, NOT VERSIONED.** A program with a `try` is left as it
## is, and so is a loop that makes a closure or a cell, steps a `for ... of`
## (whose slot holds a second slot's place), names a cell in a slot it
## would rename, is entered other than at its head, or leaves backwards but
## by its own `Loop`. A loop inside a versioned loop is copied with it, not
## versioned again, and the loops with a number to guard are chosen before
## those with arrays alone, so a loop never contains another versioned one.
## The lowering lowers the versioned program after the
## program as it was has lowered, and keeps the program as it was when the
## versioned one is refused, so versioning never refuses a program, and a
## program with no loop to version is lowered once, to the same bytes.
##
## **THE BUDGET.** A function may copy at most `most_function_instructions`
## instructions into its fast copies, and the program at most
## `most_program_instructions`; a loop past either is left as it is.
import js.Ast
import js.Bytecode
import js.Successors
import LoweringBasics

Versioning :: [].{

	## A program with its loops versioned, each code's guards and exits, how
	## many loops were versioned and how many instructions their fast copies
	## hold, and where each code's old places went (`placed`: the generic
	## copy's place, in a loop; empty for a code left as it was), for the
	## remarks made before versioning (Inlining's).
	Versioned : {
		program : Bytecode.Program,
		versions : List(LoweringBasics.Versions),
		loops : U64,
		instructions : U64,
		placed : List(List(U64)),
		# Whether each code was left as it was: no loop of it versioned, so
		# its instructions, frame and versions are the program's own.
		unchanged : List(Bool),
	}

	## The program with each loop the rules and the budget allow versioned,
	## given each code's kinds at its loops' heads (`heads`, by the head's
	## place) and the slots of its frame that hold a cell (`cells`), from the
	## program's lowering as it is, and the kinds kava's types prove of the
	## program's operations (`proved`, none for JavaScript).
	versioned_program : {
		program : Bytecode.Program,
		heads : List(Dict(U64, LoweringBasics.State)),
		cells : List(List(U64)),
		proved : Dict(LoweringBasics.Operation, LoweringBasics.Kind),
		flip : Bool,
	} -> Versioning.Versioned
	versioned_program = |{ program, heads, cells, proved, flip }| {
		unversioned = {
			program,
			versions: program.codes.map(|_| LoweringBasics.plain_versions),
			loops: 0,
			instructions: 0,
			placed: program.codes.map(|_| []),
			unchanged: program.codes.map(|_| True),
		}
		if program.codes.any(has_try) {
			return unversioned
		}
		var $codes = []
		var $versions = []
		var $loops = 0
		var $instructions = 0
		var $placed = []
		var $unchanged = []
		for (code, index) in program.codes.map_with_index(|code, index| (code, index)) {
			done = code_versioned(
				code,
				{
					heads: heads.get(index) ?? Dict.empty(),
					cells: cells.get(index) ?? [],
					proved,
					left: Versioning.most_program_instructions - $instructions,
				},
			)
			$codes = $codes.append(done.code)
			$versions = $versions.append({ ..done.versions, flip })
			$loops = $loops + done.loops
			$instructions = $instructions + done.instructions
			$placed = $placed.append(done.placed)
			$unchanged = $unchanged.append(done.unchanged)
		}
		if $loops == 0 {
			return unversioned
		}
		{
			program: { ..program, codes: $codes },
			versions: $versions,
			loops: $loops,
			instructions: $instructions,
			placed: $placed,
			unchanged: $unchanged,
		}
	}

	## The most instructions one function's fast copies may hold: propagate's
	## watch loop in the SAT race is about 200.
	most_function_instructions : U64
	most_function_instructions = 400

	## The most instructions the program's fast copies may hold.
	most_program_instructions : U64
	most_program_instructions = 1600

	## Each loop of the code, its head's place and its `Loop`'s, the outer
	## ones of a nest first, as the versioning reads them (for LoopInvariants).
	loop_ranges : Bytecode.Code -> List((U64, U64))
	loop_ranges = |code| outer_first_loops(code)

	## The jump at `at` aimed at `target` (for CountedWalks).
	aimed_at : Bytecode.Op, { at : U64, target : U64 } -> Bytecode.Op
	aimed_at = |instruction, place| jump_with_target(instruction, place)

	## The slots the instructions write, each once.
	slots_written : List(Bytecode.Op) -> List(U64)
	slots_written = |body_instructions| written_slots(body_instructions)

	## Whether the value the instruction at `at` pushes is next taken as the
	## receiver of an item read or write.
	receiver_use : List(Bytecode.Op), U64 -> Bool
	receiver_use = |body_instructions, at| is_receiver_use(body_instructions, at)

	## Of the slots `tracked`, those live at each place of the code's
	## instructions, and at the place past the last (the code's end, where none
	## is): a mask whose bit `n` is `tracked`'s `n`th slot. A slot is live at a
	## place when some way from there reads it before it is set. A `StoreLocal`
	## or a `SetLocal` sets it; every other instruction that names it reads it
	## (`slot_named`). The ways are the code's jumps and falls; a `try` is never
	## versioned, so none goes to a handler. With more than 64 slots tracked,
	## each is live everywhere.
	live_masks : List(Bytecode.Op), List(U64) -> List(U64)
	live_masks = |instructions, tracked| {
		count = instructions.len()
		if tracked.len() > 64 {
			return List.repeat(all_slots, count + 1)
		}
		bit = |slot|
			match tracked.find_first_index(|one| one == slot) {
				Ok(index) => U64.shl_wrap(1, index.to_u8_wrap())
				Err(_) => 0
			}
		# Each instruction's reads and sets, as masks, then the places it goes on to.
		steps = instructions.map_with_index(
			|instruction, at| {
				named = Versioning.slot_named(instruction)
				{
					reads: named.reads.fold(0, |mask, slot| U64.bitwise_or(mask, bit(slot))),
					sets: named.sets.fold(0, |mask, slot| U64.bitwise_or(mask, bit(slot))),
					next: Successors.next_places(Successors.of(instruction, at), at),
				}
			},
		)
		var $live = List.repeat(0, count + 1)
		var $changed = True
		while $changed {
			$changed = False
			var $at = count
			while $at > 0 {
				$at = $at - 1
				step = steps.get($at) ?? crash "Versioning.live_masks: a step"
				var $after = 0
				for next in step.next {
					mask = $live.get(next) ?? crash "Versioning.live_masks: past the code's end"
					$after = U64.bitwise_or($after, mask)
				}
				before = U64.bitwise_or(
					step.reads,
					U64.bitwise_and($after, U64.bitwise_xor(step.sets, all_slots)),
				)
				if before != ($live.get($at) ?? crash "Versioning.live_masks: a place's mask") {
					$live = $live.set($at, before) ?? crash "Versioning.live_masks: a place"
					$changed = True
				}
			}
		}
		$live
	}

	## Whether `slot` is live at `place` by the masks `live_masks` made for
	## `tracked`: a slot it didn't track is taken to be.
	slot_live : List(U64),
	{
		tracked : List(U64),
		slot : U64,
		place : U64,
	} -> Bool
	slot_live = |masks, { tracked, slot, place }|
		match tracked.find_first_index(|one| one == slot) {
			Ok(index) if index < 64 => {
				mask = masks.get(place) ?? crash "Versioning.slot_live: a place past the code's end"
				U64.bitwise_and(mask, U64.shl_wrap(1, index.to_u8_wrap())) != 0
			}
			_ => True
		}

	## The slots an instruction reads and those it sets, for `live_masks`: a
	## step, an append, a walk's next item and each instruction on a cell's
	## slot read their slot (and a step and a walk set it after), so only a
	## store or a set sets one outright.
	slot_named : Bytecode.Op -> { reads : List(U64), sets : List(U64) }
	slot_named = |instruction|
		match instruction {
			StoreLocal(slot) | SetLocal(slot) => { reads: [], sets: [slot] }
			LoadLocal(slot) | PeekBoxed(slot) | SetBoxed(slot) | NewBox(slot) | CopyBox(slot) =>
				{ reads: [slot], sets: [] }
			LoadBoxed({ slot, name: _, at: _ }) => { reads: [slot], sets: [] }
			StoreBoxed(
				{
					slot,
					name: _,
					kind: _,
					at: _,
				},
			) => { reads: [slot], sets: [] }
			UpdateBoxed(
				{
					slot,
					name: _,
					kind: _,
					step: _,
				},
			) => { reads: [slot], sets: [] }
			AppendLocal({ slot, at: _ }) | UpdateLocal({ slot, step: _ }) => {
				reads: [slot],
				sets: [],
			}
			IterNext({ slot, exit: _ }) => { reads: [slot], sets: [] }
			MakeClosure({ code: _, captures, definition: _ }) => { reads: captures, sets: [] }
			_ => { reads: [], sets: [] }
		}
}

## A loop chosen to be versioned: its head and its `Loop`'s places, the
## slots the guard tests for whole numbers and for Int32 arrays, the slots
## the loop writes, and each slot the fast copy names in place of one of the
## loop's (`renamed`, the loop's slot first).
Chosen : {
	head : U64,
	back : U64,
	checked : List(U64),
	arrays : List(U64),
	written : List(U64),
	renamed : List((U64, U64)),
}

has_try : Bytecode.Code -> Bool
has_try = |code|
	code.ops.any(
		|instruction|
			match instruction {
				EnterTry(_) | LeaveTry | Rethrow => True
				_ => False
			},
	)

## One code with the loops the rules and the budget allow versioned. `left`
## is what the program's budget has left.
code_versioned : Bytecode.Code,
{
	heads : Dict(U64, LoweringBasics.State),
	cells : List(U64),
	proved : Dict(LoweringBasics.Operation, LoweringBasics.Kind),
	left : U64,
} -> {
	code : Bytecode.Code,
	versions : LoweringBasics.Versions,
	loops : U64,
	instructions : U64,
	placed : List(U64),
	unchanged : Bool,
}
code_versioned = |code, { heads, cells, proved, left }| {
	budget = U64.min(Versioning.most_function_instructions, left)
	var $chosen = []
	var $used = 0
	var $frame = code.frame_size
	# The loops with an invariant read as a number first, as they were
	# chosen before arrays were guarded, then the loops that guard arrays
	# alone, each pass the outer loops of a nest first.
	for scalars in [True, False] {
		for (head, back) in outer_first_loops(code) {
			nested = $chosen.any(
				|chosen|
					(head >= chosen.head and back <= chosen.back)
						or (chosen.head >= head and chosen.back <= back),
			)
			size = back - head + 1
			if !nested and $used + size <= budget {
				match loop_choice(
					code,
					{
						head,
						back,
						heads,
						cells,
						proved,
						frame: $frame,
						scalars,
					},
				) {
					Ok(chosen) => {
						$chosen = $chosen.append(chosen)
						$used = $used + size
						$frame = $frame + chosen.renamed.len()
					}
					Err(NotVersioned) => {}
				}
			}
		}
	}
	if $chosen.is_empty() {
		return {
			code,
			versions: LoweringBasics.plain_versions,
			loops: 0,
			instructions: 0,
			placed: [],
			unchanged: True,
		}
	}
	placed = placed_code(code, $chosen.sort_with(|a, b| place_order(a.head, b.head)))
	{
		code: { ..code, ops: placed.instructions, frame_size: $frame },
		versions: placed.versions,
		loops: $chosen.len(),
		instructions: $used,
		placed: placed.placed_at,
		unchanged: False,
	}
}

## Each loop of the code, its head's place and its `Loop`'s, the outer ones
## of a nest first.
outer_first_loops : Bytecode.Code -> List((U64, U64))
outer_first_loops = |code| {
	var $out = []
	for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
		match instruction {
			Loop(back) => {
				$out = $out.append((at + 1 - back, at))
			}
			_ => {}
		}
	}
	$out.sort_with(
		|(head_a, back_a), (head_b, back_b)|
			match place_order(head_a, head_b) {
				Same => place_order(back_b, back_a)
				order => order
			},
	)
}

## Two places in order.
place_order : U64, U64 -> [Before, Same, After]
place_order = |one, other|
	if one < other {
		Before
	} else if one > other {
		After
	} else {
		Same
	}

## The loop from `head` to `back` chosen, or not: the rules in the header,
## and, with `scalars`, at least one slot it reads as a number and never
## writes that holds a `Value` at its head; without, none such and at least
## one slot holding a `Value` or an `Array` whose items it reads or writes,
## that kava's types don't prove holds no numbers (`is_unnumbered`) and
## whose items the loop doesn't take as objects (`has_object_item`). Its
## fast slots start at `frame`.
loop_choice : Bytecode.Code,
{
	head : U64,
	back : U64,
	heads : Dict(U64, LoweringBasics.State),
	cells : List(U64),
	proved : Dict(LoweringBasics.Operation, LoweringBasics.Kind),
	frame : U64,
	scalars : Bool,
} -> Try(Chosen, [NotVersioned])
loop_choice = |
	code,
	{
		head,
		back,
		heads,
		cells,
		proved,
		frame,
		scalars,
	},
| {
	if back < head + 2 {
		return Err(NotVersioned)
	}
	state = heads.get(head) ?? return Err(NotVersioned)
	inside = |place| place >= head and place <= back
	for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
		if inside(at) and !is_copyable(instruction) {
			return Err(NotVersioned)
		}
		crossing = match Successors.target_of(Successors.of(instruction, at)) {
			Ok(target) => {
				leaves_backwards = inside(at) and target < head
				enters_inside = !inside(at) and inside(target) and target != head
				leaves_backwards or enters_inside
			}
			Err(NoJump) => False
		}
		if crossing {
			return Err(NotVersioned)
		}
	}
	body_instructions = code.ops.sublist({ start: head, len: back - head + 1 })
	written = written_slots(body_instructions)
	if written.any(|slot| cells.contains(slot)) {
		return Err(NotVersioned)
	}
	kind_at_head = |slot|
		match state.slots.get(slot) {
			Ok(Ready(kind)) => Ok(kind)
			_ => Err(NotReady)
		}
	numeric = numeric_slots(body_instructions)
	invariant = numeric.keep_if(
		|slot|
			!written.contains(slot) and !cells.contains(slot) and kind_at_head(slot) == Ok(Value),
	)
	arrays = receiver_slots(body_instructions).keep_if(
		|slot| {
			kind = kind_at_head(slot)
			!cells.contains(slot)
				and (kind == Ok(Value) or kind == Ok(Array(Boxed)))
				and !is_unnumbered(body_instructions, { slot, proved })
				and !has_object_item(body_instructions, slot)
		},
	)
	chosen_here =
		if scalars {
			!invariant.is_empty()
		} else {
			invariant.is_empty() and !arrays.is_empty()
		}
	if !chosen_here {
		return Err(NotVersioned)
	}
	counters = numeric.keep_if(
		|slot| {
			kind = kind_at_head(slot)
			written.contains(slot) and read_first(
				body_instructions,
				slot,
			) and (kind == Ok(Value) or kind == Ok(Number))
		},
	)
	renamed_slots = written
		.concat(invariant)
		.concat(arrays.drop_if(|slot| written.contains(slot) or invariant.contains(slot)))
	renamed = renamed_slots.map_with_index(|slot, at| (slot, frame + at))
	Ok({
		head,
		back,
		checked: invariant.concat(counters),
		arrays,
		written,
		renamed,
	})
}

## Whether a loop's instruction may be copied: none that makes a closure or
## a cell, steps a `for ... of`, or takes part in a `try`.
is_copyable : Bytecode.Op -> Bool
is_copyable = |instruction|
	match instruction {
		MakeClosure(_) | NewBox(_) | CopyBox(_) | SetBoxed(_) => False
		IterStart(_) | IterNext(_) => False
		EnterTry(_) | LeaveTry | Rethrow => False
		_ => True
	}

## The slots the instructions write, each once, in the order first written.
written_slots : List(Bytecode.Op) -> List(U64)
written_slots = |body_instructions| {
	var $out = []
	for instruction in body_instructions {
		match written_slot(instruction) {
			Ok(slot) =>
				if !$out.contains(slot) {
					$out = $out.append(slot)
				}
			Err(NoSlot) => {}
		}
	}
	$out
}

## The slot an instruction writes in the frame.
written_slot : Bytecode.Op -> Try(U64, [NoSlot])
written_slot = |instruction|
	match instruction {
		StoreLocal(slot) | SetLocal(slot) => Ok(slot)
		UpdateLocal({ slot, step: _ }) | AppendLocal({ slot, at: _ }) => Ok(slot)
		_ => Err(NoSlot)
	}

## Whether the first of the instructions that names `slot` reads it (so the
## loop reads what it held before it was entered), not writes it.
read_first : List(Bytecode.Op), U64 -> Bool
read_first = |body_instructions, slot| {
	for instruction in body_instructions {
		match instruction {
			LoadLocal(read) if read == slot => return True
			UpdateLocal({ slot: stepped, step: _ }) if stepped == slot => return True
			AppendLocal({ slot: appended, at: _ }) if appended == slot => return True
			StoreLocal(set) | SetLocal(set) if set == slot => return False
			_ => {}
		}
	}
	False
}

## Every tracked slot's bit.
all_slots : U64
all_slots = 0xFFFF_FFFF_FFFF_FFFF

## Liveness over a counting loop: a slot set before each read is dead at
## the head, one read after the loop is live.
expect {
	# let s0; while (s1 < 3) { s2 = s1; s1 = s2 + 1 } s3 = s1; return s0
	# s2 is set before each read, so dead at the head and past the exit; s1 is
	# live at both, and s0, never written in the loop, is live everywhere.
	code = [
		LoadLocal(1),
		PushNumber(3),
		JumpIfFalse(6),
		LoadLocal(1),
		SetLocal(2),
		LoadLocal(2),
		PushNumber(1),
		SetLocal(1),
		Loop(9),
		LoadLocal(1),
		SetLocal(3),
		LoadLocal(0),
		Return,
	]
	masks = Versioning.live_masks(code, [0, 1, 2, 3])
	is_live = |slot, place| Versioning.slot_live(
		masks,
		{
			tracked: [0, 1, 2, 3],
			slot,
			place,
		},
	)
	live_at_head = is_live(1, 0) and is_live(0, 0) and !is_live(2, 0)
	live_past_exit = is_live(1, 9) and !is_live(2, 9) and !is_live(3, 9)
	live_at_head and live_past_exit
}

## Liveness over a loop with two exits, both to a read.
expect {
	# while (s1) { s2 = 1; if (s0) break } return s2: the loop reads s2
	# nowhere, but both its exits lead to the read, so s2 is live at the head
	# (a way from there leaves at once, with s2 not set in the loop).
	code = [
		LoadLocal(1),
		JumpIfFalse(6),
		PushNumber(1),
		SetLocal(2),
		LoadLocal(0),
		JumpIfFalse(1),
		Jump(1),
		Loop(8),
		LoadLocal(2),
		Return,
	]
	masks = Versioning.live_masks(code, [2])
	is_live = |place| Versioning.slot_live(masks, { tracked: [2], slot: 2, place })
	is_live(0) and is_live(8)
}

## An untracked slot is live, and so is each past 64 tracked.
expect {
	# A slot it didn't track is live, and so is each past 64 tracked.
	many = List.repeat(0, 65).map_with_index(|_, at| at)
	masks = Versioning.live_masks([PushNumber(1), SetLocal(64), Return], many)
	untracked = Versioning.slot_live(masks, { tracked: [], slot: 5, place: 0 })
	untracked and Versioning.slot_live(
		masks,
		{
			tracked: many,
			slot: 64,
			place: 1,
		},
	)
}

## The slots some `LoadLocal` of the instructions pushes a value that is
## used as a number (`is_numeric_use`), each once.
numeric_slots : List(Bytecode.Op) -> List(U64)
numeric_slots = |body_instructions| {
	var $out = []
	for (instruction, at) in body_instructions.map_with_index(|instruction, at| (instruction, at)) {
		match instruction {
			LoadLocal(slot) =>
				if !$out.contains(slot) and is_numeric_use(body_instructions, at) {
					$out = $out.append(slot)
				}
			_ => {}
		}
	}
	$out
}

## The slots some `LoadLocal` of the instructions pushes an array whose
## item is read or written next (`is_receiver_use`), each once.
receiver_slots : List(Bytecode.Op) -> List(U64)
receiver_slots = |body_instructions| {
	var $out = []
	for (instruction, at) in body_instructions.map_with_index(|instruction, at| (instruction, at)) {
		match instruction {
			LoadLocal(slot) =>
				if !$out.contains(slot) and is_receiver_use(body_instructions, at) {
					$out = $out.append(slot)
				}
			_ => {}
		}
	}
	$out
}

## Whether kava's types prove that the array in `slot` holds no numbers:
## some item read of it in the loop (`receiver_access`) gives a kind no
## number has (a `boolean`, a string, an array or a record). Arrays are
## invariant in kava, so every item is of that type, and its header never
## says Int32 while it holds one: a guard on it would only fail, and the
## generic copy run, each side exit's target a meeting that makes every
## `Integer` on the stack a double (an item read's index among them).
is_unnumbered : List(Bytecode.Op),
{
	slot : U64,
	proved : Dict(LoweringBasics.Operation, LoweringBasics.Kind),
} -> Bool
is_unnumbered = |body_instructions, { slot, proved }| {
	if proved.is_empty() {
		return False
	}
	item_reads(body_instructions, slot).any(
		|place|
			match body_instructions.get(place) {
				Ok(GetIndex(read_at)) =>
					match proved.get({ node: Index, at: read_at }) {
						Ok(Boolean) | Ok(String) | Ok(Object) | Ok(Array(_)) => True
						_ => False
					}
				_ => False
			},
	)
}

## The places of the item reads (`GetIndex`) whose receiver some `LoadLocal`
## of `slot` pushes (`receiver_access`).
item_reads : List(Bytecode.Op), U64 -> List(U64)
item_reads = |body_instructions, slot|
	body_instructions
		.map_with_index(|instruction, at| (instruction, at))
		.keep_oks(
			|(instruction, at)|
				match instruction {
					LoadLocal(read) if read == slot => {
						place = receiver_access(body_instructions, at)?
						match body_instructions.get(place) {
							Ok(GetIndex(_)) => Ok(place)
							_ => Err(NoAccess)
						}
					}
					_ => Err(NoAccess)
				},
		)

## Whether the loop takes some item it reads of the array in `slot` as an
## object: the value of an item read whose receiver a `LoadLocal` of the
## slot pushes (`receiver_access`) is taken, at once or from a slot it is
## stored in (`slots_holding_items`), where the lowering refuses an
## `Integer` (`is_object_use`): the receiver of a property, a method or an
## item. In the fast copy that item is an `Integer`, so a guard on the array
## would only have the versioned program refused. The verdict leans to
## "object": a wrong one costs the array's guard, so at most a fast copy
## that would have run, and a missed one costs the whole versioned program.
## So every slot an item is stored in is followed, whatever else the loop
## stores there (two arrays' items in one slot each lose their guard when
## the slot is taken as an object), and an item passed to a call is not.
has_object_item : List(Bytecode.Op), U64 -> Bool
has_object_item = |body_instructions, slot| {
	reads = item_reads(body_instructions, slot)
	direct = reads.any(|place| is_object_use(body_instructions, place))
	direct
		or slots_holding_items(body_instructions, reads).any(
			|held| is_loaded_as_object(body_instructions, held),
		)
}

## The slots a `StoreLocal` or `SetLocal` stores the value of one of the
## item reads at `reads` in (`value_taker`): `const row = m[r]`, and a
## counted `for ... of`'s item, which its step's `UpdateLocal` and `Pop`
## pass over (CountedWalks' header).
slots_holding_items : List(Bytecode.Op), List(U64) -> List(U64)
slots_holding_items = |body_instructions, reads|
	reads.keep_oks(
		|place|
			match value_taker(body_instructions, place) {
				Ok(
					{
						instruction: StoreLocal(held),
						operand: 0,
						place: _,
						plain: _,
					},
				) => Ok(held)
				Ok(
					{
						instruction: SetLocal(held),
						operand: 0,
						place: _,
						plain: _,
					},
				) => Ok(held)
				_ => Err(NotStored)
			},
	)

## Whether some `LoadLocal` of `held` pushes a value taken as an object
## (`is_object_use`).
is_loaded_as_object : List(Bytecode.Op), U64 -> Bool
is_loaded_as_object = |body_instructions, held|
	body_instructions
		.map_with_index(|instruction, at| (instruction, at))
		.any(
			|(instruction, at)|
				match instruction {
					LoadLocal(read) if read == held => is_object_use(body_instructions, at)
					_ => False
				},
		)

## An item of `a` (slot 0) read, `i` in slot 2, `s` in slot 1, `o` in slot
## 3: taken as an object by a property read, write or step or a method call,
## the array is one `has_object_item` names.
expect {
	at = { line: 1, column: 1 }
	item = [
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
	]
	# s = s + a[i].pos
	read = [
		LoadLocal(1),
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		GetProperty("pos", at),
		Binary(Add, at),
		SetLocal(1),
	]
	# a[i].pos = s
	written = item.concat([
		LoadLocal(1),
		SetProperty("pos", at),
		Pop,
	])
	# a[i].n += 1
	stepped = item.concat([
		Duplicate,
		GetProperty("n", at),
		PushNumber(1.0),
		Binary(Add, at),
		SetProperty("n", at),
		Pop,
	])
	# a[i].go()
	called = item.concat([
		MethodLookup("go", at),
		CallMethod({ name: "go", site: { count: 0, written: "go", at } }),
		Pop,
	])
	# s = s + a[i][1]
	indexed = [
		LoadLocal(1),
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		PushNumber(1.0),
		GetIndex(at),
		Binary(Add, at),
		SetLocal(1),
	]
	# a[i][1] = s
	item_written = item.concat([
		PushNumber(1.0),
		LoadLocal(1),
		SetIndex(at),
		Pop,
	])
	[
		read,
		written,
		stepped,
		called,
		indexed,
		item_written,
	].all(|body| has_object_item(body, 0))
}

## An item of `m` (slot 0) stored in a slot, `const row = m[r]` (`r` in
## slot 2, `row` in 3, `c` in 4), then read as an object (`row.length`):
## the array is one `has_object_item` names. So it is when the slot is also
## written from elsewhere (`row = null`) or read before the item's store (a
## value from before the loop): every slot an item is stored in is
## followed, as a wrong "object" costs at most a fast copy and a missed one
## the whole versioned program. So too for a counted `for (const v of m)`,
## whose step moves its place (slot 2) on between the read and the store.
expect {
	at = { line: 1, column: 1 }
	step = { delta: 1.0, fixity: Postfix, at }
	row_held = [
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		SetLocal(3),
		LoadLocal(4),
		LoadLocal(3),
		GetProperty("length", at),
		Binary(Less, at),
		JumpIfFalse(1),
	]
	written_elsewhere = [
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		SetLocal(3),
		LoadLocal(3),
		GetProperty("length", at),
		Pop,
		PushNull,
		SetLocal(3),
	]
	read_before = [
		LoadLocal(3),
		GetProperty("length", at),
		Pop,
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		SetLocal(3),
		LoadLocal(3),
		GetProperty("length", at),
		Pop,
	]
	walked = [
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		UpdateLocal({ slot: 2, step }),
		Pop,
		SetLocal(3),
		LoadLocal(3),
		GetProperty("x", at),
		Pop,
	]
	[row_held, written_elsewhere, read_before, walked].all(|body| has_object_item(body, 0))
}

## More shapes of the slot rule and of the walk: a store in one branch only
## (`if (c) row = m[r]; s = row.length`), a nested loop reading the stored
## row (`for (c = 0; c < row.length; c++)`), an item step (`m[r][0]++`, an
## `UpdateIndex`) and a compound item write through a slot (`row[1] += 5`,
## a `DuplicatePair` of the receiver and the index) each take `m`'s item
## as an object; a counted walk over numbers (`for (const v of m) s += v`)
## doesn't, and its array stays guarded.
expect {
	at = { line: 1, column: 1 }
	step = { delta: 1.0, fixity: Postfix, at }
	branch_only = [
		LoadLocal(4),
		JumpIfFalse(4),
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		SetLocal(3),
		LoadLocal(3),
		GetProperty("length", at),
		SetLocal(1),
	]
	nested = [
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		SetLocal(3),
		PushNumber(0.0),
		SetLocal(4),
		LoadLocal(4),
		LoadLocal(3),
		GetProperty("length", at),
		Binary(Less, at),
		JumpIfFalse(3),
		UpdateLocal({ slot: 4, step }),
		Pop,
		Loop(8),
	]
	item_stepped = [
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		PushNumber(0.0),
		UpdateIndex(step),
		Pop,
	]
	compound = [
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		SetLocal(3),
		LoadLocal(3),
		PushNumber(1.0),
		DuplicatePair,
		GetIndex(at),
		PushNumber(5.0),
		Binary(Add, at),
		SetIndex(at),
		Pop,
	]
	walked_numbers = [
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		UpdateLocal({ slot: 2, step }),
		Pop,
		SetLocal(3),
		LoadLocal(1),
		LoadLocal(3),
		Binary(Add, at),
		SetLocal(1),
	]
	objects = [branch_only, nested, item_stepped, compound].all(|body| has_object_item(body, 0))
	objects and !has_object_item(walked_numbers, 0)
}

## Two arrays' items in one slot, `let v = a[i]; s += v; v = b[i]; s +=
## v.x` (`a` in slot 0, `b` in 5): the slot is taken as an object, so both
## arrays lose their guard, `a` too, though only `b`'s item reaches `v.x`.
## Telling them apart would take which store reaches which read; leaning to
## "object" costs `a` its fast copy, never the versioned program.
expect {
	at = { line: 1, column: 1 }
	shared = [
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		SetLocal(3),
		LoadLocal(1),
		LoadLocal(3),
		Binary(Add, at),
		SetLocal(1),
		LoadLocal(5),
		LoadLocal(2),
		GetIndex(at),
		SetLocal(3),
		LoadLocal(1),
		LoadLocal(3),
		GetProperty("x", at),
		Binary(Add, at),
		SetLocal(1),
	]
	has_object_item(shared, 0) and has_object_item(shared, 5)
}

## An item used as an index (`o[a[i]]`) is not the receiver: the array is
## left to the guard.
expect {
	at = { line: 1, column: 1 }
	index_of = [
		LoadLocal(3),
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		GetIndex(at),
		SetLocal(1),
	]
	!has_object_item(index_of, 0)
}

## Near misses: an item taken as a number (`a[i] + 1`), stored in a slot,
## compared by `===`, or written as a property's value (`o.k = a[i]`) is
## not taken as an object, so `has_object_item` leaves its array to the
## guard.
expect {
	at = { line: 1, column: 1 }
	item = [
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
	]
	added = item.concat([
		PushNumber(1.0),
		Binary(Add, at),
		SetLocal(1),
	])
	stored = item.concat([SetLocal(1)])
	compared = item.concat([
		LoadLocal(3),
		Binary(StrictEqual, at),
		JumpIfFalse(1),
	])
	value_written = [
		LoadLocal(3),
		LoadLocal(0),
		LoadLocal(2),
		GetIndex(at),
		SetProperty("k", at),
		Pop,
	]
	[added, stored, compared, value_written].all(|body| !has_object_item(body, 0))
}

## The instruction that takes the value the instruction at `at` pushes,
## next in the straight run after it, its place, and which of its operands
## the value is (`operand`, its depth below the top, 0 the top). The value's
## depth is followed through each instruction above it by what it takes and
## gives (`stack_effect`); a `Duplicate` or a `DuplicatePair` of it leaves
## a copy above, the one followed. `plain` holds when every instruction
## passed and the one that takes it is one of the first walks' (`basic`),
## none a copy, so `is_numeric_use` and `receiver_access` answer as they
## did before the walks were one. An instruction it has no effect for ends
## the walk.
value_taker : List(Bytecode.Op),
U64 -> Try(
	{
		instruction : Bytecode.Op,
		place : U64,
		operand : U64,
		plain : Bool,
	},
	[NoTaker],
)
value_taker = |body_instructions, at| {
	var $above = 0
	var $plain = True
	var $place = at + 1
	while $place < body_instructions.len() {
		instruction = body_instructions.get($place) ?? crash "Versioning.value_taker: a place"
		match instruction {
			Duplicate => {
				$plain = False
				if $above > 0 {
					$above = $above + 1
				}
			}
			DuplicatePair => {
				$plain = False
				if $above > 1 {
					$above = $above + 2
				}
			}
			_ => {
				effect = stack_effect(instruction) ?? return Err(NoTaker)
				if effect.takes > $above {
					return Ok({
						instruction,
						place: $place,
						operand: $above,
						plain: $plain and effect.basic,
					})
				}
				$above = $above - effect.takes + effect.gives
				$plain = $plain and effect.basic
			}
		}
		$place = $place + 1
	}
	Err(NoTaker)
}

## What the instruction takes off the stack and gives back, for
## `value_taker`, and whether it is `basic`: one the walks followed before
## they were one (the pushes, the loads, the operators, the property read
## and the item read and write).
stack_effect : Bytecode.Op -> Try(
	{
		takes : U64,
		gives : U64,
		basic : Bool,
	},
	[NoEffect],
)
stack_effect = |instruction|
	match instruction {
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined =>
			Ok({
				takes: 0,
				gives: 1,
				basic: True,
			})
		LoadLocal(_) | LoadBoxed(_) | LoadBuiltin(_) => Ok({
			takes: 0,
			gives: 1,
			basic: True,
		})
		Unary(_, _) | GetProperty(_, _) => Ok({
			takes: 1,
			gives: 1,
			basic: True,
		})
		Binary(_, _) | GetIndex(_) => Ok({
			takes: 2,
			gives: 1,
			basic: True,
		})
		SetIndex(_) => Ok({
			takes: 3,
			gives: 1,
			basic: True,
		})
		UpdateProperty(_) | StoreLocal(_) => Ok({
			takes: 1,
			gives: 1,
			basic: False,
		})
		SetProperty(_, _) | UpdateIndex(_) => Ok({
			takes: 2,
			gives: 1,
			basic: False,
		})
		# The receiver kept, the method above it.
		MethodLookup(_, _) => Ok({
			takes: 1,
			gives: 2,
			basic: False,
		})
		SetLocal(_) | Pop => Ok({
			takes: 1,
			gives: 0,
			basic: False,
		})
		UpdateLocal(_) => Ok({
			takes: 0,
			gives: 1,
			basic: False,
		})
		_ => Err(NoEffect)
	}

## Whether the value the instruction at `at` pushes is taken
## (`value_taker`) as an operand where the lowering refuses an `Integer`
## (`LoweringBasics.integer_operand_refused`): the receiver of a property,
## a method or an item, never a number.
is_object_use : List(Bytecode.Op), U64 -> Bool
is_object_use = |body_instructions, at|
	match value_taker(body_instructions, at) {
		Ok(
			{
				instruction,
				operand,
				place: _,
				plain: _,
			},
		) =>
			LoweringBasics.integer_operand_refused(instruction, operand)
		Err(NoTaker) => False
	}

## Whether the value the instruction at `at` pushes is next taken as the
## receiver of an item read or write, in the straight run after it
## (`receiver_access`).
is_receiver_use : List(Bytecode.Op), U64 -> Bool
is_receiver_use = |body_instructions, at| receiver_access(body_instructions, at).is_ok()

## The place of the item read or write that takes the value the
## instruction at `at` pushes as its receiver, by a plain walk
## (`value_taker`).
receiver_access : List(Bytecode.Op), U64 -> Try(U64, [NoAccess])
receiver_access = |body_instructions, at|
	match value_taker(body_instructions, at) {
		Ok(
			{
				instruction: GetIndex(_),
				operand: 1,
				place,
				plain: True,
			},
		) => Ok(place)
		Ok(
			{
				instruction: SetIndex(_),
				operand: 2,
				place,
				plain: True,
			},
		) => Ok(place)
		_ => Err(NoAccess)
	}

## Whether the value the instruction at `at` pushes is next taken as a
## number, by a plain walk (`value_taker`): an operand of an arithmetic, an
## ordering, an equality or a bitwise operator, or an item read's or write's
## index.
is_numeric_use : List(Bytecode.Op), U64 -> Bool
is_numeric_use = |body_instructions, at|
	match value_taker(body_instructions, at) {
		Ok(
			{
				instruction: Binary(operator, _),
				operand: _,
				place: _,
				plain: True,
			},
		) =>
			is_numeric_operator(operator)
		Ok(
			{
				instruction: GetIndex(_),
				operand: 0,
				place: _,
				plain: True,
			},
		) => True
		Ok(
			{
				instruction: SetIndex(_),
				operand: 1,
				place: _,
				plain: True,
			},
		) => True
		_ => False
	}

is_numeric_operator : Ast.BinaryOperator -> Bool
is_numeric_operator = |operator|
	match operator {
		Add | Subtract | Multiply | Divide | Remainder => True
		StrictEqual | StrictNotEqual => True
		Less | LessOrEqual | Greater | GreaterOrEqual => True
		BitAnd | BitOr | BitExclusiveOr => True
		ShiftLeft | ShiftRight | ShiftRightUnsigned => True
		Power => False
	}

## Where an instruction of the code as it was is placed: outside every
## chosen loop it is placed once; inside one, in the generic copy and the
## fast copy.
Placement : {
	# Where each old place's instruction is placed (the generic copy's, in a
	# loop), and where a jump from outside its loop lands on it: the guard,
	# for a loop's head.
	placed_at : List(U64),
	landing_places : List(U64),
}

## The code's instructions with each chosen loop (in the order of their
## heads) placed twice, their guards and exits, and where each old place
## went.
placed_code : Bytecode.Code,
List(Chosen) -> {
	instructions : List(Bytecode.Op),
	versions : LoweringBasics.Versions,
	placed_at : List(U64),
}
placed_code = |code, chosen_loops| {
	# Where each instruction, guard and exit goes.
	var $placed_at = []
	var $landing_places = []
	var $place = 0
	# For each chosen loop: its guard's place, its fast copy's first place,
	# and its exits, each the old place it leaves to and its own place.
	var $layouts = []
	var $old = 0
	for loop in chosen_loops {
		while $old < loop.head {
			$placed_at = $placed_at.append($place)
			$landing_places = $landing_places.append($place)
			$place = $place + 1
			$old = $old + 1
		}
		size = loop.back - loop.head + 1
		guard = $place
		fast = guard + 1
		generic = fast + size
		for step in 0..<size {
			$placed_at = $placed_at.append(generic + step)
			$landing_places = $landing_places.append(
				if step == 0 {
					guard
				} else {
					generic + step
				},
			)
		}
		leaves = exit_targets(code, loop)
		exits_start = generic + size
		$layouts = $layouts.append({
			loop,
			guard,
			fast,
			generic,
			exits_start,
			leaves,
		})
		$place = exits_start + leaves.len()
		$old = loop.back + 1
	}
	while $old < code.ops.len() {
		$placed_at = $placed_at.append($place)
		$landing_places = $landing_places.append($place)
		$place = $place + 1
		$old = $old + 1
	}
	placement = { placed_at: $placed_at, landing_places: $landing_places }
	var $out = []
	var $guards = Dict.empty()
	var $exits = Dict.empty()
	var $fast = Dict.empty()
	var $twins = []
	var $old_at = 0
	for layout in $layouts {
		loop = layout.loop
		while $old_at < loop.head {
			$out = $out.append(moved_outside(code, { placement, old: $old_at }))
			$old_at = $old_at + 1
		}
		$twins = $twins.concat(loop.renamed.map(|(slot, to)| { from: slot, to }))
		masks = Versioning.live_masks(code.ops, loop.written)
		is_live = |slot, place| Versioning.slot_live(masks, { tracked: loop.written, slot, place })
		guard_place = $out.len()
		$out = $out.append(Jump(layout.generic - guard_place - 1))
		$guards = $guards.insert(
			guard_place,
			{
				checked: loop.checked.map(|slot| { from: slot, to: renamed_slot(loop, slot) }),
				arrays: loop.arrays.map(|slot| { from: slot, to: renamed_slot(loop, slot) }),
				copied: loop.renamed
					.keep_if(
						|
							(slot, _),
						| !loop.checked.contains(slot) and !loop.arrays.contains(slot) and is_live(
							slot,
							loop.head,
						),
					)
					.map(|(slot, to)| { from: slot, to }),
				generic: layout.generic,
			},
		)
		copies_back = loop.written.map(|slot| { from: renamed_slot(loop, slot), to: slot })
		fast_arrays = loop.arrays.map(|slot| renamed_slot(loop, slot))
		for old in loop.head..<(loop.back + 1) {
			$fast = $fast.insert(
				$out.len(),
				{
					generic: layout.generic + old - loop.head,
					copies: copies_back,
					arrays: fast_arrays,
				},
			)
			$out = $out.append(moved_fast(code, { layout, old }))
		}
		for old in loop.head..<(loop.back + 1) {
			$out = $out.append(moved_generic(code, { placement, loop, old }))
		}
		for target in layout.leaves {
			exit_place = $out.len()
			landing = landing_place(placement, target)
			$out = $out.append(Jump(landing - exit_place - 1))
			$exits = $exits.insert(
				exit_place,
				{
					copies: copies_back.keep_if(|{ from: _, to }| is_live(to, target)),
					dead_slots: loop.written.drop_if(|slot| is_live(slot, target)),
				},
			)
		}
		$old_at = loop.back + 1
	}
	while $old_at < code.ops.len() {
		$out = $out.append(moved_outside(code, { placement, old: $old_at }))
		$old_at = $old_at + 1
	}
	{
		instructions: $out,
		versions: {
			guards: $guards,
			exits: $exits,
			fast: $fast,
			twins: $twins,
			flip: False,
		},
		placed_at: placement.placed_at,
	}
}

## The fast copy's slot for one of the loop's.
renamed_slot : Chosen, U64 -> U64
renamed_slot = |loop, slot|
	match loop.renamed.find_first(|(from, _)| from == slot) {
		Ok((_, to)) => to
		Err(_) => slot
	}

## The old places past a loop that its jumps leave to, each once, in order.
exit_targets : Bytecode.Code, Chosen -> List(U64)
exit_targets = |code, loop| {
	var $out = []
	for old in loop.head..<(loop.back + 1) {
		instruction = code.ops.get(old) ?? crash "Versioning.exit_targets: a loop's place"
		match Successors.target_of(Successors.of(instruction, old)) {
			Ok(target) if target > loop.back and !$out.contains(target) => {
				$out = $out.append(target)
			}
			_ => {}
		}
	}
	$out.sort_with(place_order)
}

## An instruction outside every chosen loop, placed: its jump to a loop's
## head lands on the guard.
moved_outside : Bytecode.Code, { placement : Placement, old : U64 } -> Bytecode.Op
moved_outside = |code, { placement, old }| {
	instruction = code.ops.get(old) ?? crash "Versioning.moved_outside: a place"
	at = placement.placed_at.get(old) ?? crash "Versioning.moved_outside: a placed place"
	match Successors.target_of(Successors.of(instruction, old)) {
		Ok(target) => jump_with_target(
			instruction,
			{ at, target: landing_place(placement, target) },
		)
		Err(NoJump) => instruction
	}
}

## Where a jump to an old place lands, from outside its loop; the place past
## the last is the code's end.
landing_place : Placement, U64 -> U64
landing_place = |placement, target|
	match placement.landing_places.get(target) {
		Ok(place) => place
		Err(_) => {
			last = placement.placed_at.last() ?? crash "Versioning.landing_place: an instruction"
			last + 1 + target - placement.placed_at.len()
		}
	}

## An instruction of a chosen loop's generic copy: a jump inside the loop
## stays in the copy, one out of it lands where any jump from outside would.
moved_generic : Bytecode.Code,
{
	placement : Placement,
	loop : Chosen,
	old : U64,
} -> Bytecode.Op
moved_generic = |code, { placement, loop, old }| {
	instruction = code.ops.get(old) ?? crash "Versioning.moved_generic: a place"
	at = placement.placed_at.get(old) ?? crash "Versioning.moved_generic: a placed place"
	match Successors.target_of(Successors.of(instruction, old)) {
		Ok(target) if target >= loop.head and target <= loop.back => {
			inner = placement.placed_at.get(target) ?? crash "Versioning.moved_generic: a target"
			jump_with_target(instruction, { at, target: inner })
		}
		Ok(target) => jump_with_target(
			instruction,
			{ at, target: landing_place(placement, target) },
		)
		Err(NoJump) => instruction
	}
}

## An instruction of a chosen loop's fast copy: its slots renamed, a jump
## inside the loop kept in the copy, one out of it sent to its exit.
moved_fast : Bytecode.Code,
{
	layout : {
		loop : Chosen,
		guard : U64,
		fast : U64,
		generic : U64,
		exits_start : U64,
		leaves : List(U64),
	},
	old : U64,
} -> Bytecode.Op
moved_fast = |code, { layout, old }| {
	loop = layout.loop
	instruction = code.ops.get(old) ?? crash "Versioning.moved_fast: a place"
	at = layout.fast + old - loop.head
	renamed = slots_renamed(instruction, loop)
	match Successors.target_of(Successors.of(instruction, old)) {
		Ok(target) if target >= loop.head and target <= loop.back =>
			jump_with_target(renamed, { at, target: layout.fast + target - loop.head })
		Ok(target) => {
			exit =
				layout.leaves.find_first_index(|left| left == target)
					?? crash "Versioning.moved_fast: an exit"
			jump_with_target(renamed, { at, target: layout.exits_start + exit })
		}
		Err(NoJump) => renamed
	}
}

## The instruction with each slot it names that the loop renames renamed.
slots_renamed : Bytecode.Op, Chosen -> Bytecode.Op
slots_renamed = |instruction, loop| {
	to = |slot| renamed_slot(loop, slot)
	match instruction {
		LoadLocal(slot) => LoadLocal(to(slot))
		StoreLocal(slot) => StoreLocal(to(slot))
		SetLocal(slot) => SetLocal(to(slot))
		UpdateLocal({ slot, step }) => UpdateLocal({ slot: to(slot), step })
		AppendLocal({ slot, at }) => AppendLocal({ slot: to(slot), at })
		_ => instruction
	}
}

## The jump at `at` aimed at `target`.
jump_with_target : Bytecode.Op, { at : U64, target : U64 } -> Bytecode.Op
jump_with_target = |instruction, { at, target }|
	match instruction {
		Loop(_) => Loop(at + 1 - target)
		Jump(_) => Jump(target - at - 1)
		JumpIfFalse(_) => JumpIfFalse(target - at - 1)
		SkipIfFalsy(_) => SkipIfFalsy(target - at - 1)
		SkipIfTruthy(_) => SkipIfTruthy(target - at - 1)
		SkipIfDefined(_) => SkipIfDefined(target - at - 1)
		SkipIfNotUndefined(_) => SkipIfNotUndefined(target - at - 1)
		JumpIfSame(_) => JumpIfSame(target - at - 1)
		ShortIfNullish(_) => ShortIfNullish(target - at - 1)
		IterNext({ slot, exit: _ }) => IterNext({ slot, exit: target - at - 1 })
		EnterTry({ handler: _, kind }) => EnterTry({ handler: target - at - 1, kind })
		_ => crash "Versioning.jump_with_target: an instruction that is no jump"
	}
