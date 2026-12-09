## This module proves which loops may hand the heap back at the end of each
## pass: the lowering (wasm/roc/Lower.roc) saves the heap's next free address
## (global 0) into a local at the loop's head, and sets it back before each
## jump back to that head (the end of a pass and every `continue`). A
## `break`, a `return` or a jump to an outer loop's head leaves the address
## where it is. A pass's blocks are then made again over the last pass's, so
## a reset that was wrong would be a use after free. The proof is an
## allow-list: anything it doesn't name leaves the loop as it was.
##
## **THE RULE.** After a jump back, the code can reach only what its slots
## and its stack hold at the head, what the heap held before the pass, the
## top-level constants' globals and its callers' frames (which hold only
## values made before the pass). So the pass's blocks are dead when:
##
## 1. every slot holding a string, an array or an object that is live at the
##    head (`live_slots`: read on some way from the head before it is
##    written, a read after the loop's exit among them) holds, at each jump
##    back, the very value it held at the head (`Old`), and so does every
##    stack place of such a kind;
## 2. no such value is written into a top-level constant's slot (its global
##    is read by other codes);
## 3. every write into an object or an array (a field set, a property set
##    of a string, an array or an object, an item store, a push, a presize)
##    goes into one made in this pass (`Fresh`: only allocation sites inside
##    the loop, never a value of unknown origin). A store of a number or a
##    boolean in place into an older object (`SetProperty`, `++` of a
##    property) is allowed: it allocates nothing and stores no address. An
##    item store into an older array is refused, since an index at the
##    length is a push, which may move the items to a new block;
## 4. every call is of a clean code (`clean_codes`): one whose own writes go
##    only into objects its own call made, which writes no top-level
##    constant and calls only clean codes, by the largest such set.
##    `console.log`, `Math`'s methods and kava's conversions write nothing.
##
## Every other instruction the walk meets (a class's instance, a `throw`, a
## spread) refuses the loop, and a code holding one is not clean.
##
## **THE RUNTIME'S OWN MEMORY**, audited 2026-12-03 line by line for every
## word that may hold a heap address from one call to the next. The globals
## any routine sets (each `GlobalSet` in wasm/roc/*.roc):
## - global 0, the heap's next free address: set by `allocate` alone
##   (Strings.roc's `allocate_instructions`); the reset's own word;
## - the top-level constants' globals (LowerStack.roc's `slot_written`): rule 2
##   refuses a pass that writes a string, an array or an object into one;
## - the counted mode's `counted` (Counter.roc), an `i64` count, no address.
## The memory the routines store addresses into, outside heap blocks:
## - the runtime's area (Printing.roc's header): its one address word is the
##   iovec's (area + 0, `written_to`), stored just before `fd_write` reads
##   it in the same call and stored again before every later read, so never
##   read stale; the rest holds counts, bytes and the number table;
## - the scratch string past the free lists' table (Strings.roc's
##   `scratch_bytes`): a number's text, written and copied out within one
##   call of `number_joined_routine`, the one routine that forms its address,
##   so it holds no heap address and no value outlives the call;
## - nothing else: every other store (Arrays.roc's record, length and items
##   words, Objects.roc's entries, the strings' words) is into a block, so
##   into an object rule 3 has proved made in the pass;
## - the constants' data segment, and a class's mark (`mark_at`): below
##   the heap, written by the data segment only;
## - the canvas page's handoff (`heap`, exported): the page sets it between
##   calls, and a pass's mark is taken inside a call, so above it.
## No routine keeps a string, a cache or an interned value: there is no
## runtime cache for the reset to refuse around.
import js.Bytecode
import js.Successors
import js.InstructionSamples
import SlotEffects

PassReset :: [].{

	## What the lowering knows of a value on the stack, as far as the proof
	## reads it: a string, an array or an object (`Pointer`), a number or a
	## boolean (`Value`), a code a call calls (`Callee`), an array's `push`
	## (`Pusher`), a Map's or a Set's method (`Collector`: it may grow the
	## collection's blocks, so no pass may call it), or something with no
	## value at run time that a call of it writes nothing through (`Inert`:
	## `console.log`, `Math`, a conversion).
	View : [
		Pointer,
		Value,
		Callee(U64),
		Pusher,
		Collector,
		Inert,
	]

	## A code as the proof reads it: its instructions; at each place the views
	## of its stack, bottom first, or `Unreached`; its slots that hold strings,
	## arrays or objects; its top-level constants' slots; and its presized
	## loops, each the place before the loop and the array's slot.
	Code : {
		ops : List(Bytecode.Op),
		places : List([Unreached, Reached(List(PassReset.View))]),
		pointer_slots : Set(U64),
		global_slots : Set(U64),
		presized : List({ before : U64, array : U64 }),
		frame_size : U64,
	}

	## The codes a pass may call (rule 4), by index, of codes given by index;
	## `Unwalked` is a code the lowering's walk didn't settle, never clean.
	clean_codes : List([Unwalked, Walked(PassReset.Code)]) -> Set(U64)
	clean_codes = |codes| {
		# Each code's own check and the codes it calls, or `Dirty`.
		owns = codes.map(
			|entry|
				match entry {
					Walked(code) =>
						match PassReset.whole_walk(code) {
							Ok(found) => Calls(found.calls)
							Err(_) => Dirty
						}
					Unwalked => Dirty
				},
		)
		var $clean = Set.from_list(
			owns.map_with_index(|own, index| (own, index)).keep_oks(
				|(own, index)|
					match own {
						Calls(_) => Ok(index)
						Dirty => Err(Dirty)
					},
			),
		)
		var $changed = True
		while $changed {
			$changed = False
			for (own, index) in owns.map_with_index(|own, index| (own, index)) {
				match own {
					Calls(called) if $clean.contains(index) =>
						if !called.all(|callee| $clean.contains(callee)) {
							$clean = $clean.remove(index)
							$changed = True
						}
					_ => {}
				}
			}
		}
		$clean
	}

	## The walk over a whole code from its start, every slot `unknown`, its
	## callees kept: each place's frame and the codes it calls. A code's own
	## check (`clean_codes`) and rule O2's proof (RemadeDead.roc) read it.
	whole_walk : PassReset.Code -> Try({ frames : Dict(U64, Frame), calls : List(U64) }, [Refused])
	whole_walk = |code| {
		start = { slots: List.repeat(unknown_tag, code.frame_size), stack_tags: [] }
		pass_walk(
			code,
			{
				first: 0,
				last: code.ops.len(),
				start,
				clean: Set.empty(),
				own: True,
			},
		)
	}

	## An instruction SlotEffects.roc doesn't name (a `throw`, here) refuses
	## the walk, and holds every slot of a pointer live where it stands.
	expect {
		code = {
			ops: [
				MakeArray({ count: 0, at: { line: 0, column: 0 } }),
				Throw({ line: 1, column: 1 }),
				Finish,
			],
			places: [Reached([]), Reached([Pointer]), Reached([])],
			pointer_slots: Set.from_list([0, 1]),
			global_slots: Set.empty(),
			presized: [],
			frame_size: 2,
		}
		live = PassReset.live_slots(code)
		PassReset.whole_walk(code) == Err(Refused) and live.get(1) == Ok(Set.from_list([0, 1]))
	}

	## The codes that may allocate, by index: one with an allocation site, a
	## push, a `console.log` (its number text), or a call of one.
	allocating_codes : List([Unwalked, Walked(PassReset.Code)]) -> Set(U64)
	allocating_codes = |codes| {
		var $allocating = Set.empty()
		var $changed = True
		while $changed {
			$changed = False
			for (entry, index) in codes.map_with_index(|entry, index| (entry, index)) {
				if !$allocating.contains(index) {
					allocates = match entry {
						Walked(code) => range_allocates(
							code,
							{
								first: 0,
								last: code.ops.len(),
								allocating: $allocating,
							},
						)
						Unwalked => True
					}
					if allocates {
						$allocating = $allocating.insert(index)
						$changed = True
					}
				}
			}
		}
		$allocating
	}

	## The heads of the code's loops whose passes are proved (the header's
	## rule), each once, given the clean codes and those that may allocate. A
	## loop whose pass can't allocate is left as it was.
	proven_heads : PassReset.Code, { clean : Set(U64), allocating : Set(U64) } -> List(U64)
	proven_heads = |code, { clean, allocating }| {
		live = live_slots(code)
		var $heads = []
		var $refused = []
		for (instruction, back) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
			match instruction {
				Loop(count) if count >= 1 and count <= back + 1 => {
					head = back + 1 - count
					if !$heads.contains(head) and !$refused.contains(head) {
						proved = head_proved(code, { head, clean, allocating, live_sets: live })
						if proved {
							$heads = $heads.append(head)
						} else {
							$refused = $refused.append(head)
						}
					}
				}
				_ => {}
			}
		}
		$heads
	}

	## A slot set before a loop and read only after it exits is live at the
	## loop's head, and dead inside the pass once the pass sets it again.
	## Places: 0 `[]`, 1 set slot 0, 2 the head, 3 the exit test, 4 and 5 slot 0
	## set again, 6 the jump back, 7 slot 0 read past the loop.
	expect {
		ops = [
			MakeArray({ count: 0, at: { line: 0, column: 0 } }),
			SetLocal(0),
			LoadLocal(1),
			JumpIfFalse(3),
			MakeArray({ count: 0, at: { line: 0, column: 0 } }),
			SetLocal(0),
			Loop(5),
			LoadLocal(0),
			Finish,
		]
		code = {
			ops,
			places: [],
			pointer_slots: Set.from_list([0]),
			global_slots: Set.empty(),
			presized: [],
			frame_size: 2,
		}
		live = PassReset.live_slots(code)
		head = live.get(2) ?? Set.empty()
		inside = live.get(4) ?? Set.from_list([0])
		head.contains(0) and !inside.contains(0)
	}

	## With no read past the loop, the slot is dead at the head too.
	expect {
		ops = [
			MakeArray({ count: 0, at: { line: 0, column: 0 } }),
			SetLocal(0),
			LoadLocal(1),
			JumpIfFalse(3),
			MakeArray({ count: 0, at: { line: 0, column: 0 } }),
			SetLocal(0),
			Loop(5),
			PushNumber(0.0),
			Finish,
		]
		code = {
			ops,
			places: [],
			pointer_slots: Set.from_list([0]),
			global_slots: Set.empty(),
			presized: [],
			frame_size: 2,
		}
		live = PassReset.live_slots(code)
		!(live.get(2) ?? Set.from_list([0])).contains(0)
	}

	## A slot read in the pass before it is set again is live at the head.
	expect {
		ops = [
			MakeArray({ count: 0, at: { line: 0, column: 0 } }),
			SetLocal(0),
			LoadLocal(0),
			JumpIfFalse(3),
			MakeArray({ count: 0, at: { line: 0, column: 0 } }),
			SetLocal(0),
			Loop(5),
			PushNumber(0.0),
			Finish,
		]
		code = {
			ops,
			places: [],
			pointer_slots: Set.from_list([0]),
			global_slots: Set.empty(),
			presized: [],
			frame_size: 2,
		}
		live = PassReset.live_slots(code)
		(live.get(2) ?? Set.empty()).contains(0)
	}

	## Each place's slots that hold a string, an array or an object and are
	## live there: read on some way from the place before any write. A place
	## the walk can't follow has every such slot live.
	live_slots : PassReset.Code -> List(Set(U64))
	live_slots = |code| {
		count = code.ops.len()
		var $live = List.repeat(Set.empty(), count)
		var $changed = True
		while $changed {
			$changed = False
			var $at = count
			while $at > 0 {
				$at = $at - 1
				instruction = item_at(code.ops, $at)
				after = match ways_of(instruction, $at) {
					Ok(ways) =>
						ways.keep_if(|to| to < count).fold(
							Set.empty(),
							|so_far, to| union_of(so_far, item_at($live, to)),
						)
					Err(Unfollowed) => code.pointer_slots
				}
				# An instruction SlotEffects.roc doesn't name holds every slot live.
				now = match SlotEffects.of(instruction) {
					Ok(effect) => {
						killed = effect.writes.keep_if(|slot| !effect.reads.contains(slot))
						kept = killed.fold(after, |so_far, slot| so_far.remove(slot))
						read = effect.reads.keep_if(|slot| code.pointer_slots.contains(slot))
						union_of(kept, Set.from_list(read))
					}
					Err(Unnamed) => code.pointer_slots
				}
				if now != item_at($live, $at) {
					$live = $live.set($at, now) ?? crash "PassReset.live_slots: a place"
					$changed = True
				}
			}
		}
		$live
	}
}

## What the walk knows of a value: that it is the value its place held at
## the loop's head (`old`), the allocation sites inside the loop it may have
## come from, and whether it may be any other value (`unknown`).
Tag : {
	old : Bool,
	unknown : Bool,
	sites : List(U64),
}

## A place's tags: each slot's, and each stack place's, bottom first.
Frame : { slots : List(Tag), stack_tags : List(Tag) }

old_tag : Tag
old_tag = { old: True, unknown: False, sites: [] }

unknown_tag : Tag
unknown_tag = { old: False, unknown: True, sites: [] }

site_tag : U64 -> Tag
site_tag = |at| {
	old: False,
	unknown: False,
	sites: [at],
}

## A value surely made in the pass (rule 3).
is_fresh : Tag -> Bool
is_fresh = |tag| !tag.old and !tag.unknown and !tag.sites.is_empty()

## A value surely the one its place held at the head (rule 1).
is_old : Tag -> Bool
is_old = |tag| tag.old and !tag.unknown and tag.sites.is_empty()

tag_union : Tag, Tag -> Tag
tag_union = |one, other| {
	added = other.sites.keep_if(|site| !one.sites.contains(site))
	{
		old: one.old or other.old,
		unknown: one.unknown or other.unknown,
		sites: one.sites.concat(added),
	}
}

union_of : Set(U64), Set(U64) -> Set(U64)
union_of = |one, other| other.to_list().fold(one, |so_far, slot| so_far.insert(slot))

item_at : List(item), U64 -> item
item_at = |items, index| items.get(index) ?? crash "PassReset.item_at: an index inside its list"

## The places control may go to after an instruction, the next place
## first, or `Unfollowed` for one the walk doesn't follow: a `try`, a throw,
## a `Loop` before the code's start, and the jumps of `??`, `?.` and a
## default, which the lowering refuses wherever they run.
ways_of : Bytecode.Op, U64 -> Try(List(U64), [Unfollowed])
ways_of = |instruction, at| match instruction {
	SkipIfDefined(_) | SkipIfNotUndefined(_) | ShortIfNullish(_) | LeaveTry => Err(Unfollowed)
	# The kinds that may go anywhere but on (`names_a_place`'s, and the
	# returns) ask Successors; every other goes on to the next place, without a
	# call of `Successors.of` for each pass over each instruction, which costs the
	# dev build more than the walk it serves.
	Jump(_) | Loop(_) | JumpIfFalse(_) | SkipIfFalsy(_) | SkipIfTruthy(_) | JumpIfSame(_) =>
		successor_ways(Successors.of(instruction, at), at)
	IterNext(_) | EnterTry(_) | Throw(_) | Rethrow | Return | Finish =>
		successor_ways(Successors.of(instruction, at), at)
	_ => Ok([at + 1])
}

## The ways a shape of successors gives the walk, the next place first.
successor_ways : Successors.Shape, U64 -> Try(List(U64), [Unfollowed])
successor_ways = |shape, at| match shape {
	Falls | Faults => Ok([at + 1])
	Jumps(target) | Loops(At(target)) => Ok([target])
	Branches(target) | Steps(target) => Ok([at + 1, target])
	Returns => Ok([])
	Loops(BeforeStart) | Guards(_) | Throws => Err(Unfollowed)
}

## `ways_of`'s fast way on is exactly what Successors gives: every kind but the
## four the walk doesn't follow has the ways its successors give, at the start of
## a code and past it.
expect InstructionSamples.sample_instructions.all(
	|instruction|
		match instruction {
			SkipIfDefined(_) | SkipIfNotUndefined(_) | ShortIfNullish(_) | LeaveTry => True
			_ =>
				[0, 3, 10].all(
					|at| {
						shape = Successors.of(instruction, at)
						ways_of(instruction, at) == successor_ways(shape, at)
					},
				)
		},
)

## The stack's views at a place, if the walk reached it.
views_at : PassReset.Code, U64 -> Try(List(PassReset.View), [Unreached])
views_at = |code, at| match code.places.get(at) {
	Ok(Reached(views)) => Ok(views)
	_ => Err(Unreached)
}

## The view `down` places below the top (0 the top) at a place.
view_below : List(PassReset.View), U64 -> PassReset.View
view_below = |views, down|
	if down < views.len() {
		item_at(views, views.len() - 1 - down)
	} else {
		Inert
	}

## Whether the instructions in `first..<last` may allocate: an allocation
## site, a push, a `console.log`, or a call of a code that may.
range_allocates : PassReset.Code,
{
	first : U64,
	last : U64,
	allocating : Set(U64),
} -> Bool
range_allocates = |code, { first, last, allocating }| {
	var $at = first
	while $at < last {
		instruction = item_at(code.ops, $at)
		views = views_at(code, $at) ?? []
		allocates = match instruction {
			MakeArray(_) | NewArray | NewObject | NewInstance(_) => True
			AppendLocal(_) | TemplatePart(_, _) => True
			Binary(_, _) =>
				match views_at(code, $at + 1) {
					Ok(after) => after.last() == Ok(Pointer)
					Err(_) => True
				}
			Call({ count, .. }) =>
				match view_below(views, count) {
					Callee(callee) => allocating.contains(callee)
					Collector => True
					Pointer | Value | Pusher | Inert => False
				}
			CallMethod({ site, .. }) =>
				match view_below(views, site.count) {
					Callee(callee) => allocating.contains(callee)
					Pusher => True
					# `console.log` makes its number texts; `Math` makes nothing.
					Inert => True
					Collector => True
					Pointer | Value => True
				}
			_ => False
		}
		if allocates {
			return True
		}
		$at = $at + 1
	}
	False
}

## Whether the loop at `head` is proved (the header's rule).
head_proved : PassReset.Code,
{
	head : U64,
	clean : Set(U64),
	allocating : Set(U64),
	live_sets : List(Set(U64)),
} -> Bool
head_proved = |code, { head, clean, allocating, live_sets }| {
	# The loop's last jump back to its head bounds it.
	var $last = head
	for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
		match instruction {
			Loop(count) if count <= at + 1 and at + 1 - count == head => {
				$last = at
			}
			_ => {}
		}
	}
	last = $last
	if !range_allocates(
		code,
		{
			first: head,
			last: last + 1,
			allocating,
		},
	) {
		return False
	}
	depth = match views_at(code, head) {
		Ok(views) => views.len()
		Err(_) => return False
	}
	start = {
		slots: List.repeat(old_tag, code.frame_size),
		stack_tags: List.repeat(old_tag, depth),
	}
	found = match pass_walk(
		code,
		{
			first: head,
			last: last + 1,
			start,
			clean,
			own: False,
		},
	) {
		Ok(walk) => walk
		Err(_) => return False
	}
	live_here = item_at(live_sets, head).to_list()
	head_views = views_at(code, head) ?? []
	# Rule 1, at each jump back.
	found.frames.to_list().all(
		|(at, frame)|
			match item_at(code.ops, at) {
				Loop(count) if count <= at + 1 and at + 1 - count == head => {
					slots_old = live_here.all(|slot| is_old(item_at(frame.slots, slot)))
					stack_old = frame.stack_tags.len() == depth
						and frame.stack_tags.map_with_index(|tag, place| (tag, place)).all(
							|(tag, place)|
								match head_views.get(place) {
									Ok(Pointer) => is_old(tag)
									_ => True
								},
						)
					slots_old and stack_old
				}
				_ => True
			},
	)
}

## The walk over `first..<last` from `first` with `start` (a loop's pass, or a
## whole code when `own`): each place's frame, and the codes it calls. It
## fails at any write rule 3 refuses, any call rule 4 refuses (a callee not
## in `clean`; with `own`, every callee is kept for the caller to judge), and
## any instruction it doesn't name.
pass_walk : PassReset.Code,
{
	first : U64,
	last : U64,
	start : Frame,
	clean : Set(U64),
	own : Bool,
} -> Try({ frames : Dict(U64, Frame), calls : List(U64) }, [Refused])
pass_walk = |code, { first, last, start, clean, own }| {
	var $frames = Dict.empty().insert(first, start)
	var $waiting = [first]
	var $calls = []
	while !$waiting.is_empty() {
		at = $waiting.last() ?? crash "PassReset.pass_walk: a place waiting"
		$waiting = $waiting.drop_last(1)
		frame = $frames.get(at) ?? crash "PassReset.pass_walk: a waiting place's frame"
		stepped = step(code, { at, frame, clean, own })?
		$calls = $calls.concat(stepped.calls.keep_if(|callee| !$calls.contains(callee)))
		for (to, after) in stepped.ways {
			# A way out of the range leaves the pass (or the code).
			if to >= first and to < last and !(to == first and !own) {
				match $frames.get(to) {
					Ok(before) => {
						met = frame_union(before, after)?
						if met != before {
							$frames = $frames.insert(to, met)
							$waiting = $waiting.append(to)
						}
					}
					Err(_) => {
						$frames = $frames.insert(to, after)
						$waiting = $waiting.append(to)
					}
				}
			}
		}
	}
	Ok({ frames: $frames, calls: $calls })
}

frame_union : Frame, Frame -> Try(Frame, [Refused])
frame_union = |one, other|
	if one.stack_tags.len() != other.stack_tags.len() or one.slots.len() != other.slots.len() {
		Err(Refused)
	} else {
		Ok({
			slots: one.slots.map2(other.slots, tag_union),
			stack_tags: one.stack_tags.map2(other.stack_tags, tag_union),
		})
	}

## The tag `down` places below the top of a frame's stack.
tag_below : Frame, U64 -> Try(Tag, [Refused])
tag_below = |frame, down|
	if down < frame.stack_tags.len() {
		Ok(item_at(frame.stack_tags, frame.stack_tags.len() - 1 - down))
	} else {
		Err(Refused)
	}

## Rule 3: a write into the value `down` below the top, of the view
## `views` give it there.
write_allowed : Frame, { views : List(PassReset.View), down : U64 } -> Try({}, [Refused])
write_allowed = |frame, { views, down }|
	match view_below(views, down) {
		Pointer =>
			if is_fresh(tag_below(frame, down)?) {
				Ok({})
			} else {
				Err(Refused)
			}
		# A class's table has no value at run time.
		Inert => Ok({})
		Value | Callee(_) | Pusher | Collector => Err(Refused)
	}

## Rule 4: a call of a code, clean (or, for a code's own check, kept).
call_allowed : {
	callee : U64,
	clean : Set(U64),
	own : Bool,
} -> Try(List(U64), [Refused])
call_allowed = |{ callee, clean, own }|
	if own {
		Ok([callee])
	} else if clean.contains(callee) {
		Ok([])
	} else {
		Err(Refused)
	}

## One instruction's ways on, each with its frame, and the codes it calls.
step : PassReset.Code,
{
	at : U64,
	frame : Frame,
	clean : Set(U64),
	own : Bool,
} -> Try({ ways : List((U64, Frame)), calls : List(U64) }, [Refused])
step = |code, { at, frame, clean, own }| {
	instruction = item_at(code.ops, at)
	views = match views_at(code, at) {
		Ok(found) => found
		Err(_) => return Err(Refused)
	}
	if views.len() != frame.stack_tags.len() {
		return Err(Refused)
	}
	depth_at = |place|
		match views_at(code, place) {
			Ok(found) => Ok(found.len())
			Err(_) => Err(Refused)
		}
	slot_tag = |slot|
		match frame.slots.get(slot) {
			Ok(tag) => Ok(tag)
			Err(_) => Err(Refused)
		}
	slot_set = |slots, slot, tag|
		match slots.set(slot, tag) {
			Ok(set) => Ok(set)
			Err(_) => Err(Refused)
		}
	# Which slots it writes is SlotEffects.roc's; one it doesn't name is refused.
	effect = match SlotEffects.of(instruction) {
		Ok(found) => found
		Err(Unnamed) => return Err(Refused)
	}
	# Rule 2: a string, an array or an object written to a top-level constant.
	global_allowed = |down|
		if effect.writes.any(|slot| code.global_slots.contains(slot)) and view_below(
			views,
			down,
		) == Pointer {
			Err(Refused)
		} else {
			Ok({})
		}
	# A plain instruction: `taken` off the stack, then what the next place's
	# depth says, each `made`.
	plain = |taken, made, slots|
		if taken > frame.stack_tags.len() {
			Err(Refused)
		} else {
			next_depth = depth_at(at + 1)?
			kept = frame.stack_tags.take_first(frame.stack_tags.len() - taken)
			if next_depth < kept.len() {
				Err(Refused)
			} else {
				stack_tags = kept.concat(List.repeat(made, next_depth - kept.len()))
				Ok({ ways: [(at + 1, { slots, stack_tags })], calls: [] })
			}
		}
	# A jump's ways, each stack cut to its place's depth, any more `unknown`.
	jumped = |slots|
		match ways_of(instruction, at) {
			Ok(ways) => {
				reached = ways.keep_if(|to| views_at(code, to).is_ok())
				made = reached.map_try(
					|to| {
						to_depth = depth_at(to)?
						kept = frame.stack_tags.take_first(to_depth)
						stack_tags = kept.concat(List.repeat(unknown_tag, to_depth - kept.len()))
						Ok((to, { slots, stack_tags }))
					},
				)?
				Ok({ ways: made, calls: [] })
			}
			Err(Unfollowed) => Err(Refused)
		}
	moved = |picks, count|
		if count > frame.stack_tags.len() {
			Err(Refused)
		} else {
			top = frame.stack_tags.drop_first(frame.stack_tags.len() - count)
			rest = frame.stack_tags.take_first(frame.stack_tags.len() - count)
			picked = picks.map(|pick| item_at(top, pick))
			Ok({
				ways: [(at + 1, { slots: frame.slots, stack_tags: rest.concat(picked) })],
				calls: [],
			})
		}
	# Rule 3 for a presize made before a loop at this place.
	presize_checked = code.presized.keep_if(|each| each.before == at).map_try(
		|each|
			if is_fresh(slot_tag(each.array)?) {
				Ok({})
			} else {
				Err(Refused)
			},
	)
	_ = presize_checked?
	# The tag each slot it writes takes; a write with no tag named here is
	# refused.
	written = match instruction {
		# A store keeps its value on the stack, its tag as it was.
		StoreLocal(_) | StoreBoxed(_) | SetLocal(_) | SetBoxed(_) => {
			global_allowed(0)?
			Ok(tag_below(frame, 0)?)
		}
		# `s += e`: a new string, in the slot and on the stack.
		AppendLocal(_) =>
			if effect.writes.any(|slot| code.global_slots.contains(slot)) {
				Err(Refused)
			} else {
				Ok(site_tag(at))
			}
		# A fresh box holding the same value: the slot's own tag.
		CopyBox(slot) => Ok(slot_tag(slot)?)
		# A fresh unready box, a number stepped, a `for ... of`'s place.
		NewBox(_) | UpdateLocal(_) | UpdateBoxed(_) | IterNext(_) => Ok(unknown_tag)
		_ => Err(NoWrite)
	}
	var $slots = frame.slots
	for slot in effect.writes {
		tag = match written {
			Ok(found) => found
			Err(_) => return Err(Refused)
		}
		$slots = slot_set($slots, slot, tag)?
	}
	slots = $slots
	# The value a load puts on the stack: the slot's tag.
	loaded = match effect.loads {
		Loads(slot) => slot_tag(slot)
		LoadsNone => Err(Refused)
	}
	match instruction {
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined => plain(
			0,
			unknown_tag,
			slots,
		)
		LoadBuiltin(_) | MissingName(_) | MakeClosure(_) => plain(0, unknown_tag, slots)
		Pop => plain(1, unknown_tag, slots)
		Duplicate => moved([0, 0], 1)
		DuplicatePair => moved([0, 1, 0, 1], 2)
		Nip => moved([1], 2)
		Swap => moved([1, 0], 2)
		Rotate => moved([1, 2, 0], 3)
		LoadLocal(_) | PeekBoxed(_) | LoadBoxed(_) => plain(0, loaded?, slots)
		StoreLocal(_) | StoreBoxed(_) => plain(0, unknown_tag, slots)
		SetLocal(_) | SetBoxed(_) => plain(1, unknown_tag, slots)
		NewBox(_) | CopyBox(_) | UpdateLocal(_) | UpdateBoxed(_) => plain(0, unknown_tag, slots)
		AppendLocal(_) => plain(1, site_tag(at), slots)
		Unary(_, _) => plain(1, unknown_tag, slots)
		Binary(_, _) => plain(2, site_tag(at), slots)
		TemplatePart(_, _) => plain(2, site_tag(at), slots)
		MakeArray({ count, at: _ }) => plain(count, site_tag(at), slots)
		NewObject => plain(0, site_tag(at), slots)
		GetProperty(_, _) => plain(1, unknown_tag, slots)
		GetIndex(_) => plain(2, unknown_tag, slots)
		# A literal's field: the object stays.
		SetField(_) => {
			write_allowed(frame, { views, down: 1 })?
			plain(2, tag_below(frame, 1)?, slots)
		}
		# A number or a boolean in place into any object; anything else only
		# into one the pass made.
		SetProperty(_, _) => {
			if view_below(views, 0) != Value {
				write_allowed(frame, { views, down: 1 })?
			}
			plain(2, tag_below(frame, 0)?, slots)
		}
		UpdateProperty(_) => plain(1, unknown_tag, slots)
		SetIndex(_) => {
			write_allowed(frame, { views, down: 2 })?
			plain(3, tag_below(frame, 0)?, slots)
		}
		# The receiver stays under what the lookup finds, which for an array or
		# a string is the receiver itself again (Bytecode.roc): its sites, and
		# `unknown` for a function a property holds.
		MethodLookup(_, _) => plain(
			0,
			tag_union(tag_below(frame, 0)?, unknown_tag),
			slots,
		)
		IterStart(_) => plain(0, unknown_tag, slots)
		Call({ count, .. }) =>
			match view_below(views, count) {
				Callee(callee) => {
					calls = call_allowed({ callee, clean, own })?
					done = plain(count + 1, unknown_tag, slots)?
					Ok({ ..done, calls })
				}
				Inert => plain(count + 1, unknown_tag, slots)
				Pointer | Value | Pusher | Collector => Err(Refused)
			}
		CallMethod({ site, .. }) =>
			match view_below(views, site.count) {
				Pusher => {
					write_allowed(frame, { views, down: site.count + 1 })?
					plain(site.count + 2, unknown_tag, slots)
				}
				Callee(callee) => {
					calls = call_allowed({ callee, clean, own })?
					done = plain(site.count + 2, unknown_tag, slots)?
					Ok({ ..done, calls })
				}
				Inert => plain(site.count + 2, unknown_tag, slots)
				# A Map's or a Set's method may grow its blocks in the pass's heap.
				Collector => Err(Refused)
				Pointer | Value => Err(Refused)
			}
		# **THE ONE TAG ON A SLOT NOT WRITTEN.** `IterNext` only reads the
		# array in `slot` (SlotEffects.roc), and its sites stay, so rule O2
		# sees what it walks; `unknown` is added to it, as before this walk
		# took its writes from SlotEffects.roc, so rules 1 and 3 judge the slot
		# as they did. Dropping it would prove more loops, a change of its own.
		IterNext({ slot, .. }) => {
			walked = tag_union(slot_tag(slot)?, unknown_tag)
			jumped(slot_set(slots, slot, walked)?)
		}
		Jump(_) | Loop(_) | JumpIfFalse(_) => jumped(slots)
		SkipIfFalsy(_) | SkipIfTruthy(_) | JumpIfSame(_) => jumped(slots)
		Return | Finish => Ok({ ways: [], calls: [] })
		_ => Err(Refused)
	}
}

## A code with an allocation site may allocate, and so may one the walk
## didn't settle; a code of numbers alone may not.
expect {
	code_of = |ops, places| {
		ops,
		places,
		pointer_slots: Set.empty(),
		global_slots: Set.empty(),
		presized: [],
		frame_size: 0,
	}
	made = MakeArray({ count: 0, at: { line: 0, column: 0 } })
	making = code_of([made, Pop, Finish], [Reached([]), Reached([Pointer]), Reached([])])
	counting = code_of([PushNumber(1.0), Pop, Finish], [Reached([]), Reached([Value]), Reached([])])
	found = PassReset.allocating_codes([Walked(making), Walked(counting), Unwalked])
	found == Set.from_list([0, 2])
}

## Two frames meet place by place, each tag the union of both; frames of
## two depths of stack don't meet.
expect {
	one = { slots: [old_tag], stack_tags: [site_tag(3)] }
	other = { slots: [unknown_tag], stack_tags: [site_tag(5)] }
	met = frame_union(one, other)
	deeper = frame_union(one, { ..other, stack_tags: [] })
	wanted = {
		slots: [{ old: True, unknown: True, sites: [] }],
		stack_tags: [
			{
				old: False,
				unknown: False,
				sites: [3, 5],
			},
		],
	}
	met == Ok(wanted) and deeper == Err(Refused)
}

## The ways the reset's walk follows from each kind of instruction at place
## 10, the next place first; the jumps of `??`, `?.` and a default, a `try`
## and a throw unfollowed, a fault falling on as laid out.
expect {
	[
		(Pop, Ok([11])),
		(Jump(2), Ok([13])),
		(Loop(4), Ok([7])),
		(Loop(12), Err(Unfollowed)),
		(SkipIfFalsy(2), Ok([11, 13])),
		(IterNext({ slot: 1, exit: 3 }), Ok([11, 14])),
		(SkipIfDefined(2), Err(Unfollowed)),
		(SkipIfNotUndefined(2), Err(Unfollowed)),
		(ShortIfNullish(2), Err(Unfollowed)),
		(LeaveTry, Err(Unfollowed)),
		(EnterTry({ handler: 2, kind: Catching }), Err(Unfollowed)),
		(Throw({ line: 1, column: 1 }), Err(Unfollowed)),
		(ThrowConstant({ line: 1, column: 1 }), Ok([11])),
		(Return, Ok([])),
	].all(|(instruction, ways)| ways_of(instruction, 10) == ways)
}

## A Map's or a Set's method (`Collector`) may grow its blocks in the pass's
## heap: a code calling one walks to no proof and allocates. Its near miss,
## the same call of an `Inert` method, walks and doesn't.
expect {
	code_of = |method| {
		ops: [
			PushNumber(1.0),
			PushNumber(2.0),
			PushNumber(3.0),
			CallMethod(
				{
					name: "set",
					site: {
						count: 1,
						written: "m.set(k)",
						at: { line: 0, column: 0 },
					},
				},
			),
			Pop,
			Finish,
		],
		places: [
			Reached([]),
			Reached([Pointer]),
			Reached([Pointer, method]),
			Reached([Pointer, method, Value]),
			Reached([Pointer]),
			Reached([]),
		],
		pointer_slots: Set.empty(),
		global_slots: Set.empty(),
		presized: [],
		frame_size: 0,
	}
	collecting = code_of(Collector)
	inert = code_of(Inert)
	only_call = {
		first: 3,
		last: 4,
		allocating: Set.empty(),
	}
	pushes = { ..only_call, first: 0, last: 3 }
	refused = PassReset.whole_walk(collecting) == Err(Refused)
	walked = PassReset.whole_walk(inert).is_ok()
	allocates = range_allocates(collecting, only_call) and !range_allocates(collecting, pushes)
	refused and walked and allocates
}
