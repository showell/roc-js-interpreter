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
## - global 0, the heap's next free address: set by `allocate`
##   (Strings.roc's `allocate_instructions`) and by `number_text`, which
##   moves it back to just past the text of the block it allocated itself,
##   both within one call; the reset's own word;
## - the top-level constants' globals (Lower.roc's `slot_written`): rule 2
##   refuses a pass that writes a string, an array or an object into one;
## - the counted mode's `counted` (Counter.roc), an `i64` count, no address.
## The memory the routines store addresses into, outside heap blocks:
## - the runtime's area (Printing.roc's header): its one address word is the
##   iovec's (area + 0, `written_to`), stored just before `fd_write` reads
##   it in the same call and stored again before every later read, so never
##   read stale; the rest holds counts, bytes and the number table;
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

PassReset :: [].{

	## What the lowering knows of a value on the stack, as far as the proof
	## reads it: a string, an array or an object (`Pointer`), a number or a
	## boolean (`Value`), a code a call calls (`Callee`), an array's `push`
	## (`Pusher`), or something with no value at run time that a call of it
	## writes nothing through (`Inert`: `console.log`, `Math`, a conversion).
	View : [
		Pointer,
		Value,
		Callee(U64),
		Pusher,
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
					Walked(code) => {
						start = { slots: List.repeat(unknown_tag, code.frame_size), stack_tags: [] }
						match pass_walk(
							code,
							{
								first: 0,
								last: code.ops.len(),
								start,
								clean: Set.empty(),
								own: True,
							},
						) {
							Ok(found) => Calls(found.calls)
							Err(_) => Dirty
						}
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
			MakeArray(0),
			SetLocal(0),
			LoadLocal(1),
			JumpIfFalse(3),
			MakeArray(0),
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
			MakeArray(0),
			SetLocal(0),
			LoadLocal(1),
			JumpIfFalse(3),
			MakeArray(0),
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
			MakeArray(0),
			SetLocal(0),
			LoadLocal(0),
			JumpIfFalse(3),
			MakeArray(0),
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

	## **RULE O2's PROOF** (wasm/roc/Lower.roc's `owned_sites`): of the sites
	## given, those whose earlier value is dead each time the site runs again,
	## so the lowering may free that value just before the site makes its
	## next. The walk is this module's own over the whole code (`pass_walk`
	## from the code's start, every slot `unknown`, its callees kept), so it
	## refuses what the pass walk refuses: an instruction it doesn't name, and
	## a write into an object or an array the code didn't make. A site is
	## proved when, at its place, no slot live there (`live_slots`) and no
	## stack place may hold a value the site made (its tag names the site).
	## That is enough only for a site whose values the escape facts prove stay
	## in the frame's slots and stack (Kinds.roc's `is_owned`): the walk
	## follows every move between them (a load, a store, the stack's
	## shuffles, a jump's kept values, a join's union), and every instruction
	## it tags `unknown` makes a new value, which can't be such a site's (an
	## item or a field read can't give a value never stored, and a callee that
	## returned its argument would keep it, an escape).
	remade_dead : PassReset.Code, List(U64) -> Set(U64)
	remade_dead = |code, sites| {
		if sites.is_empty() {
			return Set.empty()
		}
		start = { slots: List.repeat(unknown_tag, code.frame_size), stack_tags: [] }
		walked = pass_walk(
			code,
			{
				first: 0,
				last: code.ops.len(),
				start,
				clean: Set.empty(),
				own: True,
			},
		)
		frames = match walked {
			Ok(found) => found.frames
			Err(_) => return Set.empty()
		}
		live = PassReset.live_slots(code)
		Set.from_list(
			sites.keep_if(
				|site|
					match frames.get(site) {
						Ok(frame) => {
							live_here = (live.get(site) ?? code.pointer_slots).to_list()
							slots_clear = live_here.all(
								|slot|
									match frame.slots.get(slot) {
										Ok(tag) => !tag.sites.contains(site)
										Err(_) => False
									},
							)
							stack_clear = frame.stack_tags.all(|tag| !tag.sites.contains(site))
							slots_clear and stack_clear
						}
						Err(_) => False
					},
			),
		)
	}

	## Rule O2's proof: a literal whose slot is set again before any read is
	## proved where it runs again; one whose earlier value a live slot still
	## holds there (read after the literal, before the slot is set) is not.
	expect {
		code_of = |ops, places| {
			ops,
			places,
			pointer_slots: Set.from_list([0]),
			global_slots: Set.empty(),
			presized: [],
			frame_size: 1,
		}
		set_first = code_of(
			[
				MakeArray(0),
				SetLocal(0),
				LoadLocal(0),
				Pop,
				Loop(5),
				Finish,
			],
			[
				Reached([]),
				Reached([Pointer]),
				Reached([]),
				Reached([Pointer]),
				Reached([]),
				Reached([]),
			],
		)
		read_first = code_of(
			[
				MakeArray(0),
				LoadLocal(0),
				Pop,
				SetLocal(0),
				Loop(5),
				Finish,
			],
			[
				Reached([]),
				Reached([Pointer]),
				Reached([Pointer, Pointer]),
				Reached([Pointer]),
				Reached([]),
				Reached([]),
			],
		)
		PassReset.remade_dead(set_first, [0]) == Set.from_list([0])
			and PassReset.remade_dead(read_first, [0]) == Set.empty()
	}

	## Rule O2 through a `for ... of` (`IterNext` reads its array's slot and
	## writes the place in the slot after): a literal remade inside the walk
	## of an array it made before (slot 1 takes `cur`, slot 0) is not proved,
	## since `IterNext` still reads that array; with slot 1 taking a literal of
	## its own, the remade one is proved.
	expect {
		code_of = |ops| {
			ops,
			places: [
				Reached([]),
				Reached([Pointer]),
				Reached([]),
				Reached([Pointer]),
				Reached([]),
				Reached([Value]),
				Reached([]),
				Reached([Pointer]),
				Reached([]),
				Reached([]),
				Reached([]),
			],
			pointer_slots: Set.from_list([0, 1]),
			global_slots: Set.empty(),
			presized: [],
			frame_size: 3,
		}
		body = [
			SetLocal(1),
			IterNext({ slot: 1, exit: 4 }),
			Pop,
			MakeArray(0),
			SetLocal(0),
			Loop(5),
			Loop(8),
			Finish,
		]
		walked = code_of(
			[
				MakeArray(0),
				SetLocal(0),
				LoadLocal(0),
			].concat(body),
		)
		own = code_of(
			[
				MakeArray(0),
				SetLocal(0),
				MakeArray(0),
			].concat(body),
		)
		PassReset.remade_dead(walked, [6]) == Set.empty()
			and PassReset.remade_dead(own, [6]) == Set.from_list([6])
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
				effect = slot_effect(instruction)
				kept = match effect.kills {
					Kills(slot) if !effect.reads.contains(slot) => after.remove(slot)
					_ => after
				}
				read = effect.reads.keep_if(|slot| code.pointer_slots.contains(slot))
				now = union_of(kept, Set.from_list(read))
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

## The places control may go to after an instruction, or `Unfollowed` for
## one the walk doesn't follow (a `try`, a `throw`).
ways_of : Bytecode.Op, U64 -> Try(List(U64), [Unfollowed])
ways_of = |instruction, at| match instruction {
	Jump(count) => Ok([at + 1 + count])
	Loop(count) =>
		if count <= at + 1 {
			Ok([at + 1 - count])
		} else {
			Err(Unfollowed)
		}
	JumpIfFalse(count) | SkipIfFalsy(count) | SkipIfTruthy(count) | JumpIfSame(count) => Ok([
		at + 1,
		at + 1 + count,
	])
	IterNext({ exit, .. }) => Ok([at + 1, at + 1 + exit])
	Return | Finish => Ok([])
	EnterTry(_) | LeaveTry | Rethrow | Throw(_) => Err(Unfollowed)
	SkipIfDefined(_) | SkipIfNotUndefined(_) | ShortIfNullish(_) => Err(Unfollowed)
	_ => Ok([at + 1])
}

## The slots an instruction reads and the one it sets.
slot_effect : Bytecode.Op -> { reads : List(U64), kills : [Kills(U64), KillsNone] }
slot_effect = |instruction| match instruction {
	LoadLocal(slot) | PeekBoxed(slot) | CopyBox(slot) => { reads: [slot], kills: KillsNone }
	LoadBoxed({ slot, .. }) => { reads: [slot], kills: KillsNone }
	UpdateLocal({ slot, .. }) | AppendLocal({ slot, .. }) => { reads: [slot], kills: KillsNone }
	UpdateBoxed({ slot, .. }) | IterNext({ slot, .. }) => { reads: [slot], kills: KillsNone }
	StoreLocal(slot) | SetLocal(slot) | SetBoxed(slot) | NewBox(slot) => {
		reads: [],
		kills: Kills(slot),
	}
	StoreBoxed({ slot, .. }) => { reads: [], kills: Kills(slot) }
	_ => { reads: [], kills: KillsNone }
}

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
			AppendLocal(_) | TemplatePart(_) => True
			Binary(_, _) =>
				match views_at(code, $at + 1) {
					Ok(after) => after.last() == Ok(Pointer)
					Err(_) => True
				}
			Call({ count, .. }) =>
				match view_below(views, count) {
					Callee(callee) => allocating.contains(callee)
					_ => False
				}
			CallMethod({ site, .. }) =>
				match view_below(views, site.count) {
					Callee(callee) => allocating.contains(callee)
					Pusher => True
					# `console.log` makes its number texts; `Math` makes nothing.
					Inert => True
					_ => True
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
		_ => Err(Refused)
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
	# Rule 2: a string, an array or an object written to a top-level constant.
	global_allowed = |slot, down|
		if code.global_slots.contains(slot) and view_below(views, down) == Pointer {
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
	match instruction {
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined => plain(
			0,
			unknown_tag,
			frame.slots,
		)
		LoadBuiltin(_) | MissingName(_) | MakeClosure(_) => plain(0, unknown_tag, frame.slots)
		Pop => plain(1, unknown_tag, frame.slots)
		Duplicate => moved([0, 0], 1)
		DuplicatePair => moved([0, 1, 0, 1], 2)
		Nip => moved([1], 2)
		Swap => moved([1, 0], 2)
		Rotate => moved([1, 2, 0], 3)
		LoadLocal(slot) | PeekBoxed(slot) => plain(0, slot_tag(slot)?, frame.slots)
		LoadBoxed({ slot, .. }) => plain(0, slot_tag(slot)?, frame.slots)
		# A store keeps its value on the stack, its tag as it was.
		StoreLocal(slot) => {
			global_allowed(slot, 0)?
			plain(
				0,
				unknown_tag,
				slot_set(frame.slots, slot, tag_below(frame, 0)?)?,
			)
		}
		StoreBoxed({ slot, .. }) => {
			global_allowed(slot, 0)?
			plain(
				0,
				unknown_tag,
				slot_set(frame.slots, slot, tag_below(frame, 0)?)?,
			)
		}
		SetLocal(slot) | SetBoxed(slot) => {
			global_allowed(slot, 0)?
			plain(
				1,
				unknown_tag,
				slot_set(frame.slots, slot, tag_below(frame, 0)?)?,
			)
		}
		NewBox(slot) => plain(
			0,
			unknown_tag,
			slot_set(frame.slots, slot, unknown_tag)?,
		)
		CopyBox(_) => plain(0, unknown_tag, frame.slots)
		UpdateLocal({ slot, .. }) => plain(
			0,
			unknown_tag,
			slot_set(frame.slots, slot, unknown_tag)?,
		)
		UpdateBoxed({ slot, .. }) => plain(
			0,
			unknown_tag,
			slot_set(frame.slots, slot, unknown_tag)?,
		)
		# `s += e`: a new string, in the slot and on the stack.
		AppendLocal({ slot, .. }) => {
			if code.global_slots.contains(slot) {
				return Err(Refused)
			}
			plain(
				1,
				site_tag(at),
				slot_set(frame.slots, slot, site_tag(at))?,
			)
		}
		Unary(_, _) => plain(1, unknown_tag, frame.slots)
		Binary(_, _) => plain(2, site_tag(at), frame.slots)
		TemplatePart(_) => plain(2, site_tag(at), frame.slots)
		MakeArray(count) => plain(count, site_tag(at), frame.slots)
		NewObject => plain(0, site_tag(at), frame.slots)
		GetProperty(_, _) => plain(1, unknown_tag, frame.slots)
		GetIndex(_) => plain(2, unknown_tag, frame.slots)
		# A literal's field: the object stays.
		SetField(_) => {
			write_allowed(frame, { views, down: 1 })?
			plain(2, tag_below(frame, 1)?, frame.slots)
		}
		# A number or a boolean in place into any object; anything else only
		# into one the pass made.
		SetProperty(_, _) => {
			if view_below(views, 0) != Value {
				write_allowed(frame, { views, down: 1 })?
			}
			plain(2, tag_below(frame, 0)?, frame.slots)
		}
		UpdateProperty(_) => plain(1, unknown_tag, frame.slots)
		SetIndex(_) => {
			write_allowed(frame, { views, down: 2 })?
			plain(3, tag_below(frame, 0)?, frame.slots)
		}
		# The receiver stays under what the lookup finds, which for an array or
		# a string is the receiver itself again (Bytecode.roc): its sites, and
		# `unknown` for a function a property holds.
		MethodLookup(_, _) => plain(
			0,
			tag_union(tag_below(frame, 0)?, unknown_tag),
			frame.slots,
		)
		IterStart(_) => plain(0, unknown_tag, frame.slots)
		Call({ count, .. }) =>
			match view_below(views, count) {
				Callee(callee) => {
					calls = call_allowed({ callee, clean, own })?
					done = plain(count + 1, unknown_tag, frame.slots)?
					Ok({ ..done, calls })
				}
				Inert => plain(count + 1, unknown_tag, frame.slots)
				_ => Err(Refused)
			}
		CallMethod({ site, .. }) =>
			match view_below(views, site.count) {
				Pusher => {
					write_allowed(frame, { views, down: site.count + 1 })?
					plain(site.count + 2, unknown_tag, frame.slots)
				}
				Callee(callee) => {
					calls = call_allowed({ callee, clean, own })?
					done = plain(site.count + 2, unknown_tag, frame.slots)?
					Ok({ ..done, calls })
				}
				Inert => plain(site.count + 2, unknown_tag, frame.slots)
				_ => Err(Refused)
			}
		# It reads the array in `slot` and writes the place in the slot after
		# (Bytecode.roc, and `slot_effect`): the array's sites stay, so rule
		# O2 sees what it walks; `unknown` is added, as before, so rules 1 and
		# 3 judge the slot as they did.
		IterNext({ slot, .. }) => {
			walked = slot_set(
				frame.slots,
				slot,
				tag_union(slot_tag(slot)?, unknown_tag),
			)?
			jumped(slot_set(walked, slot + 1, unknown_tag)?)
		}
		Jump(_) | Loop(_) | JumpIfFalse(_) => jumped(frame.slots)
		SkipIfFalsy(_) | SkipIfTruthy(_) | JumpIfSame(_) => jumped(frame.slots)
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
	making = code_of([MakeArray(0), Pop, Finish], [Reached([]), Reached([Pointer]), Reached([])])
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
