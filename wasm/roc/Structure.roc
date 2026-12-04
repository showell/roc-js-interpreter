## This module turns a function's bytecode, whose jumps go by offsets, into
## the structured control WebAssembly has instead: `block`, `loop` and `if`
## nested inside each other, and `br` and `br_if` to an enclosing one by its
## depth. It is the method of Norman Ramsey, "Beyond Relooper: Recursive
## Translation of Unstructured Control Flow to Structured Control Flow
## (Functional Pearl)", Proc. ACM Program. Lang. 6, ICFP, article 90 (2022),
## the one the WebAssembly community uses for reducible control flow:
##
## - The code is cut into basic blocks, numbered in reverse postorder from
##   the first, and each block's immediate dominator is found by Cooper,
##   Harvey and Kennedy's "A Simple, Fast Dominance Algorithm" (2001).
## - An edge to a block numbered no later than its source is a back edge,
##   and its target is a loop's head. **A back edge whose target doesn't
##   dominate its source makes the graph irreducible**, which this method
##   can't place, and `structured_items` refuses it, naming the jump.
## - A block two or more forward edges reach is a merge. Each block's code
##   is placed inside its immediate dominator's: a `block` for each merge
##   the dominator immediately dominates, the latest merge outermost, ends
##   right before that merge's code, so a branch to the merge is a `br` out
##   of its `block`. A head's code is wrapped in a `loop`, so a back edge is
##   a `br` to the loop. A forward edge to a block that is not a merge is
##   that block's code placed where the edge is, and a conditional jump an
##   `if` whose two arms are its two edges.
##
## **One change to Ramsey's placement keeps a loop's exits out of it.**
## Placed by the dominator alone, the code after a `while` lands inside the
## loop, in the arm of the test that leaves it. Here a block that is outside
## a loop its dominator is in is placed after the outermost such loop
## instead, in a `block` around that loop's `loop`, as a merge is, and an
## edge to it is a `br` out. The loop's head dominates it, so the placement
## is still inside a dominator's code.
##
## Before the placement, a jump to a block that only jumps on (a `break`'s
## or a `continue`'s `Jump` alone) goes where that block goes, so no
## `block` is made for a pad. After it, three tidyings: a `br` to the
## `block` whose end the code falls to anyway is dropped, a `block` no `br`
## names any more is taken away, and an `if` with an arm left empty is a
## `br_if` or an `if` of `i32.eqz`.
##
## What goes between the branches is out of this module's hands: each
## bytecode instruction that isn't a jump is a `Code` item naming its place,
## and each conditional jump a `Taken` item, the code that leaves an `i32`
## that is nonzero when the jump is taken, right before the `if` or the
## `br_if` that reads it. A backend lowers those; the structure is held
## here. A block that no path from the first reaches is left out.
import js.Bytecode
import js.Successors
import js.Compile
import js.Parser
import Wasm

Structure :: [].{

	## A structured body's item: a bytecode instruction by its place, a
	## conditional jump's test by its place, or WebAssembly's own control.
	Item := [
		Code(U64),
		Taken(U64),
		Wasm(Wasm.Instruction),
	]

	## The structured body of a function's bytecode, or why it has none: a
	## jump that makes the graph irreducible (from the jump's place to its
	## target's), a jump past the code, the code running off its end after a
	## place, or an instruction the structure doesn't take yet.
	structured_items : List(Bytecode.Op) -> Try(
		List(Structure.Item),
		[
			Irreducible({ from : U64, to : U64 }),
			OutOfRange(U64),
			FallsOffTheEnd(U64),
			Unsupported({ at : U64, why : Str }),
		],
	)
	structured_items = |instructions| {
		cut = blocks_of(instructions)?
		plan = plan_of(cut)?
		trees = dominated_trees(plan, 0)
		tidied = unbranched_blocks_flattened(ifs_simplified(falls_elided(trees, Opens)))
		Ok(items_lowered(tidied, []))
	}

	## A structured body as words, for the expects and for wasm-structure:
	## a run of `Code` places as `3-5` (or `3` alone), a `Taken` as `t6`,
	## and the control as the text format spells it (`block`, `br_if 1`).
	text : List(Structure.Item) -> Str
	text = |items| {
		var $words = []
		var $run = NoRun
		for item in items {
			match item {
				Code(at) => {
					$run = match $run {
						Run({ first, last }) if last + 1 == at => Run({ first, last: at })
						Run(done) => {
							$words = $words.append(run_word(done))
							Run({ first: at, last: at })
						}
						NoRun => Run({ first: at, last: at })
					}
				}
				_ => {
					match $run {
						Run(done) => {
							$words = $words.append(run_word(done))
						}
						NoRun => {}
					}
					$run = NoRun
					$words = $words.append(item_word(item))
				}
			}
		}
		match $run {
			Run(done) => {
				$words = $words.append(run_word(done))
			}
			NoRun => {}
		}
		Str.join_with($words, " ")
	}

	## The structured body of the program's own code, as `text` spells it,
	## or the refusal's name: what the expects hold.
	main_text : Str -> Str
	main_text = |src| {
		program = program_compiled(src)
		code_text(src, program.main)
	}

	## The structured body of the program's code at `index`, as `main_text`
	## spells it.
	code_text : Str, U64 -> Str
	code_text = |src, index| {
		program = program_compiled(src)
		code = program.codes.get(index) ?? crash "Structure.code_text: a code the program has"
		refusal_or_text(structured_items(code.ops))
	}

	## A structured body's words, or its refusal's.
	refusal_or_text : Try(
		List(Structure.Item),
		[
			Irreducible({ from : U64, to : U64 }),
			OutOfRange(U64),
			FallsOffTheEnd(U64),
			Unsupported({ at : U64, why : Str }),
		],
	) -> Str
	refusal_or_text = |made| match made {
		Ok(items) => text(items)
		Err(Irreducible({ from, to })) => {
			jump = "the jump at ${from.to_str()}"
			"irreducible: ${jump} to ${to.to_str()}"
		}
		Err(OutOfRange(at)) => "out of range: the jump at ${at.to_str()}"
		Err(FallsOffTheEnd(at)) => "falls off the end after ${at.to_str()}"
		Err(Unsupported({ at, why })) => "unsupported at ${at.to_str()}: ${why}"
	}

	## What `structured_items` builds before it lowers: branches name what they go
	## to, a merge's `block` (`Follows`) or a head's `loop` (`Heads`), by
	## the block's number, rather than by depth.
	Tree := [
		Code(U64),
		Taken(U64),
		Eqz,
		Dropped,
		Block(U64, List(Structure.Tree)),
		Loop(U64, List(Structure.Tree)),
		If(List(Structure.Tree), List(Structure.Tree)),
		Br(Structure.Label),
		BrIf(Structure.Label),
	]

	Label : [Follows(U64), Heads(U64)]
}

## How control leaves one instruction: to the next (`Plain`), by a jump to a
## place (`JumpTo`), by a conditional jump to a place or the next
## (`Branch`), or out of the function (`Stop`).
Flow : [
	Plain,
	JumpTo(U64),
	Branch(U64),
	Stop,
]

## How control leaves a basic block, its targets by block number.
Ending : [
	JumpTo(U64),
	Branch(
		{
			at : U64,
			taken : U64,
			fall : U64,
		},
	),
	Stop,
]

## The code cut into basic blocks, numbered by their first place: each
## block's `Code` places, how it ends, and its first place.
Cut : {
	places : List(List(U64)),
	endings : List(Ending),
	starts : List(U64),
}

## The blocks a path from the first reaches, renumbered in reverse
## postorder, and what the placement needs of each.
Plan : {
	places : List(List(U64)),
	endings : List(Ending),
	heads : List(Bool),
	followers : List(Bool),
	# The blocks placed after the block's loop, the latest first.
	exits : List(List(U64)),
	# The merges placed inside the block's code, the latest first.
	merges : List(List(U64)),
}

## The item at an index every caller knows is inside the list.
item_at : List(item), U64 -> item
item_at = |items, index| items.get(index) ?? crash "Structure.item_at: an index inside its list"

## The list with the item at an index every caller knows is inside it set.
item_set : List(item), { index : U64, replacement : item } -> List(item)
item_set = |items, { index, replacement }|
	items.set(index, replacement) ?? crash "Structure.item_set: an index inside its list"

## How control leaves the instruction at `at`: a forward target must lie
## inside the code, and a `try`'s handler is refused.
flow_of : Bytecode.Op, { at : U64, size : U64 } -> Try(Flow, _)
flow_of = |instruction, { at, size }| {
	inside = |target|
		if target < size {
			Ok(target)
		} else {
			Err(OutOfRange(at))
		}
	match Successors.of(instruction, at) {
		Falls | Faults => Ok(Plain)
		Jumps(target) => Ok(JumpTo(inside(target)?))
		Loops(At(target)) => Ok(JumpTo(target))
		Loops(BeforeStart) => Err(OutOfRange(at))
		Branches(target) | Steps(target) => Ok(Branch(inside(target)?))
		Guards(_) => Err(Unsupported({ at, why: "a try's handler" }))
		Returns | Throws => Ok(Stop)
	}
}

## The code cut into basic blocks: one starts at the first place, at each
## jump's target, and after each jump and each instruction that stops.
blocks_of : List(Bytecode.Op) -> Try(Cut, _)
blocks_of = |instructions| {
	size = instructions.len()
	var $flows = List.with_capacity(size)
	for at in 0..<size {
		$flows = $flows.append(flow_of(item_at(instructions, at), { at, size })?)
	}
	var $leads = leaders_marked(List.repeat(False, size), 0)
	for at in 0..<size {
		match item_at($flows, at) {
			Plain => {}
			JumpTo(target) | Branch(target) => {
				$leads = leaders_marked(leaders_marked($leads, target), at + 1)
			}
			Stop => {
				$leads = leaders_marked($leads, at + 1)
			}
		}
	}
	# Each place's block, by the leaders before it.
	var $starts = []
	var $block_at = List.with_capacity(size)
	for at in 0..<size {
		if item_at($leads, at) {
			$starts = $starts.append(at)
		}
		$block_at = $block_at.append($starts.len() - 1)
	}
	block_of = |place| item_at($block_at, place)
	var $places = []
	var $endings = []
	for block in 0..<$starts.len() {
		first = item_at($starts, block)
		after = $starts.get(block + 1) ?? size
		last = after - 1
		var $codes = []
		for at in first..<after {
			match item_at($flows, at) {
				Plain | Stop => {
					$codes = $codes.append(at)
				}
				JumpTo(_) | Branch(_) => {}
			}
		}
		ending = match item_at($flows, last) {
			JumpTo(target) => JumpTo(block_of(target))
			Branch(target) =>
				if after < size {
					Branch({
						at: last,
						taken: block_of(target),
						fall: block_of(after),
					})
				} else {
					return Err(FallsOffTheEnd(last))
				}
			Stop => Stop
			Plain =>
				if after < size {
					JumpTo(block_of(after))
				} else {
					return Err(FallsOffTheEnd(last))
				}
		}
		$places = $places.append($codes)
		$endings = $endings.append(ending)
	}
	pads = { places: $places, endings: $endings }
	threaded = $endings.map(|ending| ending_past_pads(pads, ending))
	Ok({
		places: $places,
		endings: threaded,
		starts: $starts,
	})
}

## An ending with each target taken past the pads.
ending_past_pads : { places : List(List(U64)), endings : List(Ending) }, Ending -> Ending
ending_past_pads = |pads, ending| match ending {
	JumpTo(target) => JumpTo(past_pads(pads, target))
	Branch({ at, taken, fall }) =>
		Branch({
			at,
			taken: past_pads(pads, taken),
			fall: past_pads(pads, fall),
		})
	Stop => Stop
}

## Where a jump to `block` ends up past the blocks that only jump on (a
## `break` or `continue` is one, its `Jump` alone), so no `block` is made
## for a pad. A cycle of pads ends after as many hops as there are blocks.
past_pads : { places : List(List(U64)), endings : List(Ending) }, U64 -> U64
past_pads = |{ places, endings }, block| {
	var $at = block
	for _ in 0..<endings.len() {
		match (item_at(places, $at), item_at(endings, $at)) {
			([], JumpTo(next)) if next != $at => {
				$at = next
			}
			_ => return $at
		}
	}
	$at
}

## The leaders with the place at `at` one, when it is inside the code (the
## place after the last instruction is none).
leaders_marked : List(Bool), U64 -> List(Bool)
leaders_marked = |leads, at|
	if at < leads.len() {
		item_set(leads, { index: at, replacement: True })
	} else {
		leads
	}

## A block's successors, in the order its ending names them.
successors_of : Ending -> List(U64)
successors_of = |ending| match ending {
	JumpTo(target) => [target]
	Branch({ taken, fall, .. }) => [taken, fall]
	Stop => []
}

## An ending's targets renumbered.
ending_renumbered : Ending, List(U64) -> Ending
ending_renumbered = |ending, numbers| match ending {
	JumpTo(target) => JumpTo(item_at(numbers, target))
	Branch({ at, taken, fall }) =>
		Branch({
			at,
			taken: item_at(numbers, taken),
			fall: item_at(numbers, fall),
		})
	Stop => Stop
}

## The blocks a depth-first walk from `block` finishes, in the order it
## finishes them, after those already walked.
postorder : { successors : List(List(U64)), block : U64 }, Walk -> Walk
postorder = |{ successors, block }, walked| {
	var $now = { ..walked, seen: item_set(walked.seen, { index: block, replacement: True }) }
	for next in item_at(successors, block) {
		if !item_at($now.seen, next) {
			$now = postorder({ successors, block: next }, $now)
		}
	}
	{ ..$now, finished_blocks: $now.finished_blocks.append(block) }
}

## A depth-first walk so far: the blocks it has seen, and those it has
## finished, in order.
Walk : { seen : List(Bool), finished_blocks : List(U64) }

## The placement of the reached blocks: their order, dominators, loops,
## merges, and which blocks go inside or after which.
plan_of : Cut -> Try(Plan, _)
plan_of = |cut| {
	count = cut.endings.len()
	walked = postorder(
		{ successors: cut.endings.map(successors_of), block: 0 },
		{ seen: List.repeat(False, count), finished_blocks: [] },
	)
	reached = walked.finished_blocks.len()
	# A block's number in reverse postorder, `count` for one unreached.
	var $numbers = List.repeat(count, count)
	for number in 0..<reached {
		block = item_at(walked.finished_blocks, reached - 1 - number)
		$numbers = item_set($numbers, { index: block, replacement: number })
	}
	var $places = []
	var $endings = []
	var $starts = []
	for number in 0..<reached {
		block = item_at(walked.finished_blocks, reached - 1 - number)
		$places = $places.append(item_at(cut.places, block))
		$endings = $endings.append(ending_renumbered(item_at(cut.endings, block), $numbers))
		$starts = $starts.append(item_at(cut.starts, block))
	}
	var $predecessors = List.repeat([], reached)
	for from in 0..<reached {
		for to in successors_of(item_at($endings, from)) {
			grown = item_at($predecessors, to).append(from)
			$predecessors = item_set($predecessors, { index: to, replacement: grown })
		}
	}
	dominators = immediate_dominators_of($predecessors)
	# The back edges, each checked, and each block's forward edges in.
	var $heads = List.repeat(False, reached)
	var $forward_in = List.repeat(0, reached)
	for to in 0..<reached {
		for from in item_at($predecessors, to) {
			if to <= from {
				if !dominates(dominators, { head: to, block: from }) {
					jump = match item_at($endings, from) {
						Branch({ at, .. }) => at
						_ => last_place(item_at($places, from), item_at($starts, from))
					}
					return Err(Irreducible({ from: jump, to: item_at($starts, to) }))
				}
				$heads = item_set($heads, { index: to, replacement: True })
			} else {
				more = item_at($forward_in, to) + 1
				$forward_in = item_set($forward_in, { index: to, replacement: more })
			}
		}
	}
	var $loops = []
	for head in 0..<reached {
		if item_at($heads, head) {
			var $members = Set.empty().insert(head)
			for from in item_at($predecessors, head) {
				if head <= from {
					$members = members_gathered($predecessors, { block: from, members: $members })
				}
			}
			$loops = $loops.append({ head, members: $members })
		}
	}
	# Each block but the first placed in its dominator's code, or after the
	# outermost loop its dominator is in and it isn't.
	var $followers = List.repeat(False, reached)
	var $exits = List.repeat([], reached)
	var $merges = List.repeat([], reached)
	for block in 1..<reached {
		parent = item_at(dominators, block)
		left_loops = $loops.keep_if(
			|each| each.members.contains(parent) and !each.members.contains(block),
		)
		left = left_loops.first()
		merge = item_at($forward_in, block) >= 2
		match left {
			Ok({ head, .. }) => {
				$followers = item_set($followers, { index: block, replacement: True })
				placed = [block].concat(item_at($exits, head))
				$exits = item_set($exits, { index: head, replacement: placed })
			}
			Err(_) =>
				if merge {
					$followers = item_set($followers, { index: block, replacement: True })
					placed = [block].concat(item_at($merges, parent))
					$merges = item_set($merges, { index: parent, replacement: placed })
				}
		}
	}
	Ok({
		places: $places,
		endings: $endings,
		heads: $heads,
		followers: $followers,
		exits: $exits,
		merges: $merges,
	})
}

## The place of a block's last instruction, for a refusal: a jump has no
## `Code`, so it is the place after the last one, or the block's start.
last_place : List(U64), U64 -> U64
last_place = |places, start| match places.last() {
	Ok(at) => at + 1
	Err(_) => start
}

## The members of a loop with `block` and the blocks that reach it without
## passing a member already there; the head is in from the start, so the
## walk stops there.
members_gathered : List(List(U64)), { block : U64, members : Set(U64) } -> Set(U64)
members_gathered = |predecessors, { block, members }| {
	if members.contains(block) {
		members
	} else {
		var $now = members.insert(block)
		for from in item_at(predecessors, block) {
			$now = members_gathered(predecessors, { block: from, members: $now })
		}
		$now
	}
}

## Each block's immediate dominator, the blocks numbered in reverse
## postorder and the first its own: Cooper, Harvey and Kennedy's iteration,
## until a pass changes nothing.
immediate_dominators_of : List(List(U64)) -> List(U64)
immediate_dominators_of = |predecessors| {
	count = predecessors.len()
	var $known = item_set(List.repeat(count, count), { index: 0, replacement: 0 })
	for _ in 0..<(count + 1) {
		var $changed = False
		for block in 1..<count {
			var $found = count
			for from in item_at(predecessors, block) {
				if item_at($known, from) != count {
					$found = if $found == count {
						from
					} else {
						common_dominator($known, { one: from, other: $found })
					}
				}
			}
			if $found != item_at($known, block) {
				$known = item_set($known, { index: block, replacement: $found })
				$changed = True
			}
		}
		if !$changed {
			return $known
		}
	}
	$known
}

## The nearest block that dominates both: each walks up its dominators
## until they meet, the later-numbered first.
common_dominator : List(U64), { one : U64, other : U64 } -> U64
common_dominator = |dominators, { one, other }|
	if one == other {
		one
	} else if one > other {
		common_dominator(dominators, { one: item_at(dominators, one), other })
	} else {
		common_dominator(dominators, { one, other: item_at(dominators, other) })
	}

## Whether `head` dominates `block`: it is on the way up `block`'s
## dominators.
dominates : List(U64), { head : U64, block : U64 } -> Bool
dominates = |dominators, { head, block }|
	if block == head {
		True
	} else if block == 0 {
		False
	} else {
		dominates(dominators, { head, block: item_at(dominators, block) })
	}

## A block's code with what it dominates placed inside: Ramsey's `doTree`,
## with the loop's exits after its `loop`.
dominated_trees : Plan, U64 -> List(Structure.Tree)
dominated_trees = |plan, block| {
	inside_trees = trees_in_blocks(
		plan,
		{ followers: item_at(plan.merges, block), inside_trees: own_trees(plan, block) },
	)
	if item_at(plan.heads, block) {
		trees_in_blocks(
			plan,
			{ followers: item_at(plan.exits, block), inside_trees: [Loop(block, inside_trees)] },
		)
	} else {
		inside_trees
	}
}

## The trees inside a `block` for each follower, the latest outermost, each
## follower's code right after its `block` ends.
trees_in_blocks : Plan,
{
	followers : List(U64),
	inside_trees : List(Structure.Tree),
} -> List(Structure.Tree)
trees_in_blocks = |plan, { followers, inside_trees }| match followers.first() {
	Err(_) => inside_trees
	Ok(follower) => {
		rest = trees_in_blocks(plan, { followers: followers.drop_first(1), inside_trees })
		[Block(follower, rest)].concat(dominated_trees(plan, follower))
	}
}

## A block's own code and its ending: an `if` for a conditional jump, a
## branch for each edge.
own_trees : Plan, U64 -> List(Structure.Tree)
own_trees = |plan, block| {
	codes = item_at(plan.places, block).map(|at| Code(at))
	ending = match item_at(plan.endings, block) {
		JumpTo(target) => edge_trees(plan, { from: block, to: target })
		Branch({ at, taken, fall }) => {
			taken_trees = edge_trees(plan, { from: block, to: taken })
			fall_trees = edge_trees(plan, { from: block, to: fall })
			[Taken(at), If(taken_trees, fall_trees)]
		}
		Stop => []
	}
	codes.concat(ending)
}

## An edge from `from` to `to`: a `br` back to a loop, a `br` out to a
## follower, or the target's code in place.
edge_trees : Plan, { from : U64, to : U64 } -> List(Structure.Tree)
edge_trees = |plan, { from, to }|
	if to <= from {
		[Br(Heads(to))]
	} else if item_at(plan.followers, to) {
		[Br(Follows(to))]
	} else {
		dominated_trees(plan, to)
	}

## Where the end of a piece of code goes: out of the `block` of a follower,
## or on to the code after it.
Fall : [Falls(U64), Opens]

## The code with each `br` dropped that goes where the code falls anyway.
falls_elided : List(Structure.Tree), Fall -> List(Structure.Tree)
falls_elided = |trees, fall| {
	var $kept = []
	for at in 0..<trees.len() {
		tree = item_at(trees, at)
		here = if at + 1 == trees.len() {
			fall
		} else {
			Opens
		}
		match tree {
			Br(Follows(follower)) => {
				dropped = match here {
					Falls(to) => to == follower
					Opens => False
				}
				if !dropped {
					$kept = $kept.append(tree)
				}
			}
			Block(follower, body) => {
				$kept = $kept.append(Block(follower, falls_elided(body, Falls(follower))))
			}
			Loop(head, body) => {
				$kept = $kept.append(Loop(head, falls_elided(body, here)))
			}
			If(taken, fallen) => {
				$kept = $kept.append(If(falls_elided(taken, here), falls_elided(fallen, here)))
			}
			_ => {
				$kept = $kept.append(tree)
			}
		}
	}
	$kept
}

## The code with each `if` made shorter where an arm allows: an arm that
## only branches a `br_if`, the other arm after it (a `br_if` not taken
## goes on), nothing in either arm a `drop` of its test, and nothing when
## the test holds an `if` of `i32.eqz`.
ifs_simplified : List(Structure.Tree) -> List(Structure.Tree)
ifs_simplified = |trees| {
	var $kept = []
	for tree in trees {
		match tree {
			Block(follower, body) => {
				$kept = $kept.append(Block(follower, ifs_simplified(body)))
			}
			Loop(head, body) => {
				$kept = $kept.append(Loop(head, ifs_simplified(body)))
			}
			If(taken, fallen) => {
				$kept = $kept.concat(if_of(ifs_simplified(taken), ifs_simplified(fallen)))
			}
			_ => {
				$kept = $kept.append(tree)
			}
		}
	}
	$kept
}

## An `if` of two arms, at its shortest.
if_of : List(Structure.Tree), List(Structure.Tree) -> List(Structure.Tree)
if_of = |taken, fallen|
	if taken.is_empty() and fallen.is_empty() {
		[Dropped]
	} else if taken.is_empty() {
		[Eqz].concat(if_of(fallen, []))
	} else {
		match (taken, fallen) {
			([Br(label)], _) => [BrIf(label)].concat(fallen)
			(_, [Br(label)]) => [Eqz, BrIf(label)].concat(taken)
			(_, []) => [If(taken, [])]
			_ => [If(taken, fallen)]
		}
	}

## The labels some `br` or `br_if` names.
branch_labels : List(Structure.Tree), Set(Structure.Label) -> Set(Structure.Label)
branch_labels = |trees, named| {
	var $now = named
	for tree in trees {
		$now = match tree {
			Br(label) | BrIf(label) => $now.insert(label)
			Block(_, body) | Loop(_, body) => branch_labels(body, $now)
			If(taken, fallen) => branch_labels(fallen, branch_labels(taken, $now))
			_ => $now
		}
	}
	$now
}

## The code with each `block` no branch names taken away, its code kept.
unbranched_blocks_flattened : List(Structure.Tree) -> List(Structure.Tree)
unbranched_blocks_flattened = |trees| blocks_flattened(trees, branch_labels(trees, Set.empty()))

## The code with each `block` whose label isn't in `named` taken away.
blocks_flattened : List(Structure.Tree), Set(Structure.Label) -> List(Structure.Tree)
blocks_flattened = |trees, named| {
	var $kept = []
	for tree in trees {
		match tree {
			Block(follower, body) =>
				if named.contains(Follows(follower)) {
					$kept = $kept.append(Block(follower, blocks_flattened(body, named)))
				} else {
					$kept = $kept.concat(blocks_flattened(body, named))
				}
			Loop(head, body) => {
				$kept = $kept.append(Loop(head, blocks_flattened(body, named)))
			}
			If(taken, fallen) => {
				taken_trees = blocks_flattened(taken, named)
				$kept = $kept.append(If(taken_trees, blocks_flattened(fallen, named)))
			}
			_ => {
				$kept = $kept.append(tree)
			}
		}
	}
	$kept
}

## What encloses a piece of code: a labelled `block` or `loop`, or an
## `if`'s arm, which a branch counts but never names.
Enclosure : [Labelled(Structure.Label), Arm]

## The trees as items, each branch's label its depth; `enclosures` is what
## encloses them, innermost last.
items_lowered : List(Structure.Tree), List(Enclosure) -> List(Structure.Item)
items_lowered = |trees, enclosures| {
	var $out = []
	for tree in trees {
		$out = $out.concat(tree_items(tree, enclosures))
	}
	$out
}

## One tree as items, inside `enclosures`.
tree_items : Structure.Tree, List(Enclosure) -> List(Structure.Item)
tree_items = |tree, enclosures| match tree {
	Code(at) => [Code(at)]
	Taken(at) => [Taken(at)]
	Eqz => [Wasm(I32Eqz)]
	Dropped => [Wasm(Drop)]
	Block(follower, body) => {
		inner = items_lowered(body, enclosures.append(Labelled(Follows(follower))))
		[Wasm(Block(Empty))].concat(inner).append(Wasm(End))
	}
	Loop(head, body) => {
		inner = items_lowered(body, enclosures.append(Labelled(Heads(head))))
		[Wasm(Loop(Empty))].concat(inner).append(Wasm(End))
	}
	If(taken, fallen) => {
		taken_items = items_lowered(taken, enclosures.append(Arm))
		arms = if fallen.is_empty() {
			taken_items
		} else {
			taken_items.append(Wasm(Else)).concat(items_lowered(fallen, enclosures.append(Arm)))
		}
		[Wasm(If(Empty))].concat(arms).append(Wasm(End))
	}
	Br(label) => [Wasm(Br(depth_of(enclosures, label)))]
	BrIf(label) => [Wasm(BrIf(depth_of(enclosures, label)))]
}

## A label's depth from the innermost of what encloses the branch.
depth_of : List(Enclosure), Structure.Label -> U64
depth_of = |enclosures, label| {
	count = enclosures.len()
	for depth in 0..<count {
		match enclosures.get(count - 1 - depth) {
			Ok(Labelled(named)) if named == label => return depth
			_ => {}
		}
	}
	crash "Structure.depth_of: a branch to a label that doesn't enclose it"
}

## A run of `Code` places as a word.
run_word : { first : U64, last : U64 } -> Str
run_word = |{ first, last }|
	if first == last {
		first.to_str()
	} else {
		"${first.to_str()}-${last.to_str()}"
	}

## An item but a `Code` as a word.
item_word : Structure.Item -> Str
item_word = |item| match item {
	Code(at) => at.to_str()
	Taken(at) => "t${at.to_str()}"
	Wasm(Block(_)) => "block"
	Wasm(Loop(_)) => "loop"
	Wasm(If(_)) => "if"
	Wasm(Else) => "else"
	Wasm(End) => "end"
	Wasm(Br(depth)) => "br ${depth.to_str()}"
	Wasm(BrIf(depth)) => "br_if ${depth.to_str()}"
	Wasm(I32Eqz) => "i32.eqz"
	Wasm(Drop) => "drop"
	Wasm(_) => crash "Structure.item_word: an instruction the structure doesn't make"
}

## A program's bytecode, for the expects.
program_compiled : Str -> Bytecode.Program
program_compiled = |src| {
	tree = Parser.program_of(src, Core) ?? crash "Structure.program_compiled: a program that parses"
	Compile.program(tree) ?? crash "Structure.program_compiled: a program that compiles"
}

## A program's text from its statements, a space between, so each expect's
## program reads a statement a line.
program_text : List(Str) -> Str

program_text = |statements| Str.join_with(statements, " ")

## Straight code: one run of places, no control.
expect {
	instructions : List(Bytecode.Op)
	instructions = [PushBoolean(True), Pop, PushUndefined, Return]
	Structure.refusal_or_text(Structure.structured_items(instructions)) == "0-3"
}

## A program with no jumps is one run too.
expect Structure.main_text("let a = 1; console.log(a + 2);") == "0-9"

## `if` and `else`: the test's jump is taken to the `else` arm (10-12), so
## that is the `if`'s first arm, and both arms fall to the code after.
expect {
	src = program_text(["let a = 1;", "if (a < 2) { a = 3; } else { a = 4; }", "console.log(a);"])
	Structure.main_text(src) == "0-4 t5 if 10-12 else 6-8 end 13-18"
}

## A `while`: the head is a `loop`, the test's jump leaves it by falling off
## its end, and the body's `Loop` is a `br` back to it.
expect {
	src = program_text(["let i = 0;", "while (i < 3) { i = i + 1; }", "console.log(i);"])
	Structure.main_text(src) == "0-1 loop 2-4 t5 i32.eqz if 6-10 br 1 end end 12-17"
}

## A `do ... while`: the test at the bottom branches back to the `loop`.
expect {
	src = program_text(["let k = 0;", "do { k++; } while (k < 3);", "console.log(k);"])
	Structure.main_text(src) == "0-1 loop 2-6 t7 i32.eqz br_if 0 end 9-14"
}

## Nested loops: the inner `continue` falls to the update (28-29), the
## inner `break` is a `br_if` out of the `block` around the inner loop to
## the outer update (31-32), each update a `br` back to its own `loop`.
expect {
	src = program_text([
		"for (let i = 0; i < 3; i++) {",
		"for (let j = 0; j < 3; j++) {",
		"if (j === 1) continue;",
		"if (i === 2) break;",
		"console.log(i, j);",
		"} }",
	])
	words = [
		"0-1 loop 2-4 t5 i32.eqz if 6-7",
		"block loop 8-10 t11 i32.eqz if 12-14 t15 if 17-19",
		"t20 i32.eqz br_if 3 22-27 end 28-29 br 1 end end end",
		"31-32 br 1 end end 34",
	]
	Structure.main_text(src) == program_text(words)
}

## A labelled `continue` and `break` reach past the inner loop: `continue
## outer` falls off it to the outer update (25-26), and `break outer` is a
## `br_if` out of the `block` around the outer loop.
expect {
	src = program_text([
		"outer: for (let i = 0; i < 3; i++) {",
		"for (let j = 0; j < 3; j++) {",
		"if (j === i) continue outer;",
		"if (j === 2) break outer;",
		"} }",
		"console.log(1);",
	])
	words = [
		"0-1 block loop 2-4 t5 i32.eqz if 6-7",
		"loop 8-10 t11 i32.eqz if 12-14 t15 if 17-19",
		"t20 i32.eqz br_if 5 22-23 br 2 end end end",
		"25-26 br 1 end end end 28-33",
	]
	Structure.main_text(src) == program_text(words)
}

## `&&` short-circuits: `SkipIfFalsy` jumps over the right side to the
## `if`'s test, a merge of the two ways.
expect {
	src = program_text(["let a = 1;", "let b = 2;", "if (a && b) { console.log(a); }"])
	Structure.main_text(src) == "0-4 t5 i32.eqz if 6 end t7 i32.eqz if 8-12 end 13"
}

## An early return inside a loop: the `return` (8-9) is placed after the
## `loop`, which the test falls off to reach it, and the loop's exit (13-14)
## after the `block` the head's test leaves by.
expect {
	src = program_text([
		"function f(n) {",
		"let i = 0;",
		"while (true) { if (i === n) return i; i++; }",
		"}",
		"console.log(f(3));",
	])
	words = "0-1 block loop 2 t3 br_if 1 4-6 t7 if 10-11 br 1 end end 8-9 end 13-14"
	Structure.code_text(src, 0) == words
}

## A `try` is refused: its handler is a way in no jump names.
expect {
	src = "try { console.log(1); } catch (e) { console.log(2); }"
	Structure.main_text(src) == "unsupported at 0: a try's handler"
}

## Two blocks that each jump into the other, both reached from the first:
## the back edge's target (3) doesn't dominate the jump at 2, so the graph
## is irreducible and refused.
expect {
	instructions : List(Bytecode.Op)
	instructions = [
		JumpIfFalse(2),
		Pop,
		Jump(0),
		JumpIfFalse(1),
		Loop(4),
		Return,
	]
	said = Structure.refusal_or_text(Structure.structured_items(instructions))
	said == "irreducible: the jump at 2 to 3"
}

## Code that runs off its end, and a jump past it, are refused.
expect {
	falls : List(Bytecode.Op)
	falls = [PushUndefined]
	past : List(Bytecode.Op)
	past = [Jump(5), Return]
	falls_said = Structure.refusal_or_text(Structure.structured_items(falls))
	past_said = Structure.refusal_or_text(Structure.structured_items(past))
	falls_said == "falls off the end after 0" and past_said == "out of range: the jump at 0"
}

## How control leaves each kind of instruction, for the structure: a target
## past the code's end, a `Loop` before its start and a `try` refused, a
## fault falling on as laid out.
expect {
	at = 10
	size = 14
	try_refused = Err(Unsupported({ at, why: "a try's handler" }))
	[
		(Jump(2), Ok(JumpTo(13))),
		(Jump(3), Err(OutOfRange(10))),
		(Loop(4), Ok(JumpTo(7))),
		(Loop(12), Err(OutOfRange(10))),
		(SkipIfDefined(1), Ok(Branch(12))),
		(IterNext({ slot: 1, exit: 3 }), Err(OutOfRange(10))),
		(EnterTry({ handler: 1, kind: Catching }), try_refused),
		(LeaveTry, Ok(Plain)),
		(ThrowConstant({ line: 1, column: 1 }), Ok(Plain)),
		(Rethrow, Ok(Stop)),
		(Finish, Ok(Stop)),
	].all(|(instruction, flow)| flow_of(instruction, { at, size }) == flow)
}
