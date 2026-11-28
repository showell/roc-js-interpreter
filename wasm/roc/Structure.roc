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
##   can't place, and `structured` refuses it, naming the jump.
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
## `block` is made for a pad. After it, three tidyings: a `br` to the `block` whose end the code falls to
## anyway is dropped, a `block` no `br` names any more is taken away, and an
## `if` with an arm left empty is a `br_if` or an `if` of `i32.eqz`.
##
## What goes between the branches is out of this module's hands: each
## bytecode instruction that isn't a jump is a `Code` item naming its place,
## and each conditional jump a `Taken` item, the code that leaves an `i32`
## that is nonzero when the jump is taken, right before the `if` or the
## `br_if` that reads it. A backend lowers those; the structure is held
## here. A block that no path from the first reaches is left out.
import js.Bytecode
import js.Compile
import js.Parser
import Wasm

Structure :: [].{

	## A piece of a structured body: a bytecode instruction by its place, a
	## conditional jump's test by its place, or WebAssembly's own control.
	Item := [Code(U64), Taken(U64), Wasm(Wasm.Instruction)]

	## Why a function's code has no structure here: a jump that makes the
	## graph irreducible (from the jump's place to its target's), a jump
	## past the code, the code running off its end after a place, or an
	## instruction the structure doesn't take yet.
	Refusal : [
		Irreducible({ from : U64, to : U64 }),
		OutOfRange(U64),
		FallsOffTheEnd(U64),
		Unsupported({ at : U64, why : Str }),
	]

	## The structured body of a function's bytecode.
	structured : List(Bytecode.Op) -> Try(List(Structure.Item), Structure.Refusal)
	structured = |ops| {
		cut = blocks_of(ops)?
		plan = plan_of(cut)?
		tree = do_tree(plan, 0)
		tidied = unbranched_blocks_flattened(simplified(elided(tree, Opens)))
		Ok(lowered(tidied, []))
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
		program = compiled(src)
		code_text(src, program.main)
	}

	## The structured body of the program's code at `index`, as `main_text`
	## spells it.
	code_text : Str, U64 -> Str
	code_text = |src, index| {
		program = compiled(src)
		code = program.codes.get(index) ?? crash "Structure.code_text: a code the program has"
		refusal_or_text(structured(code.ops))
	}

	## A structured body's words, or its refusal's.
	refusal_or_text : Try(List(Structure.Item), Structure.Refusal) -> Str
	refusal_or_text = |made| match made {
		Ok(items) => text(items)
		Err(Irreducible({ from, to })) => "irreducible: the jump at ${from.to_str()} to ${to.to_str()}"
		Err(OutOfRange(at)) => "out of range: the jump at ${at.to_str()}"
		Err(FallsOffTheEnd(at)) => "falls off the end after ${at.to_str()}"
		Err(Unsupported({ at, why })) => "unsupported at ${at.to_str()}: ${why}"
	}

	## What `structured` builds before it lowers: branches name what they
	## go to, a merge's `block` (`Follows`) or a head's `loop` (`Heads`),
	## by the block's number, rather than by depth.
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
## place (`Goto`), by a conditional jump to a place or the next (`Branch`),
## or out of the function (`Stop`).
Flow : [Plain, Goto(U64), Branch(U64), Stop]

## How control leaves a basic block, its targets by block number.
Ending : [Goto(U64), Branch({ at : U64, taken : U64, fall : U64 }), Stop]

## The code cut into basic blocks, numbered by their first place: each
## block's `Code` places, how it ends, and its first place.
Cut : { places : List(List(U64)), endings : List(Ending), starts : List(U64) }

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

## The place a forward jump of `count` at `at` lands on, inside the code.
forward_target : U64, U64, U64 -> Try(U64, Structure.Refusal)
forward_target = |at, count, size| {
	target = at + 1 + count
	if target < size {
		Ok(target)
	} else {
		Err(OutOfRange(at))
	}
}

## How control leaves the instruction at `at`.
flow_of : Bytecode.Op, U64, U64 -> Try(Flow, Structure.Refusal)
flow_of = |op, at, size| match op {
	Jump(count) => Ok(Goto(forward_target(at, count, size)?))
	Loop(count) =>
		if count <= at + 1 {
			Ok(Goto(at + 1 - count))
		} else {
			Err(OutOfRange(at))
		}
	JumpIfFalse(count) => Ok(Branch(forward_target(at, count, size)?))
	SkipIfFalsy(count) => Ok(Branch(forward_target(at, count, size)?))
	SkipIfTruthy(count) => Ok(Branch(forward_target(at, count, size)?))
	SkipIfDefined(count) => Ok(Branch(forward_target(at, count, size)?))
	SkipIfNotUndefined(count) => Ok(Branch(forward_target(at, count, size)?))
	JumpIfSame(count) => Ok(Branch(forward_target(at, count, size)?))
	ShortIfNullish(count) => Ok(Branch(forward_target(at, count, size)?))
	IterNext({ exit, .. }) => Ok(Branch(forward_target(at, exit, size)?))
	EnterTry(_) => Err(Unsupported({ at, why: "a try's handler" }))
	Return | Throw(_) | Finish | Rethrow => Ok(Stop)
	_ => Ok(Plain)
}

## The code cut into basic blocks: one starts at the first place, at each
## jump's target, and after each jump and each instruction that stops.
blocks_of : List(Bytecode.Op) -> Try(Cut, Structure.Refusal)
blocks_of = |ops| {
	size = ops.len()
	var $flows = List.with_capacity(size)
	for at in 0..<size {
		op = ops.get(at) ?? crash "Structure.blocks_of: an instruction"
		$flows = $flows.append(flow_of(op, at, size)?)
	}
	var $leads = List.repeat(False, size)
	$leads = $leads.set(0, True) ?? $leads
	for at in 0..<size {
		match $flows.get(at) ?? crash "Structure.blocks_of: a flow" {
			Plain => {}
			Goto(target) | Branch(target) => {
				$leads = led($leads, target)
				$leads = led($leads, at + 1)
			}
			Stop => {
				$leads = led($leads, at + 1)
			}
		}
	}
	# Each place's block, by the leaders before it.
	var $starts = []
	var $block_at = List.with_capacity(size)
	for at in 0..<size {
		if $leads.get(at) ?? False {
			$starts = $starts.append(at)
		}
		$block_at = $block_at.append($starts.len() - 1)
	}
	block_of = |place| $block_at.get(place) ?? crash "Structure.blocks_of: a place inside"
	var $places = []
	var $endings = []
	for block in 0..<$starts.len() {
		first = $starts.get(block) ?? crash "Structure.blocks_of: a start"
		after = $starts.get(block + 1) ?? size
		last = after - 1
		var $codes = []
		for at in first..<after {
			match $flows.get(at) ?? crash "Structure.blocks_of: a flow" {
				Plain | Stop => {
					$codes = $codes.append(at)
				}
				Goto(_) | Branch(_) => {}
			}
		}
		ending = match $flows.get(last) ?? crash "Structure.blocks_of: a flow" {
			Goto(target) => Goto(block_of(target))
			Branch(target) =>
				if after < size {
					Branch({ at: last, taken: block_of(target), fall: block_of(after) })
				} else {
					return Err(FallsOffTheEnd(last))
				}
			Stop => Stop
			Plain =>
				if after < size {
					Goto(block_of(after))
				} else {
					return Err(FallsOffTheEnd(last))
				}
		}
		$places = $places.append($codes)
		$endings = $endings.append(ending)
	}
	pads = { places: $places, endings: $endings }
	threaded = $endings.map(
		|ending| match ending {
			Goto(target) => Goto(past_pads(pads, target))
			Branch({ at, taken, fall }) => Branch({ at, taken: past_pads(pads, taken), fall: past_pads(pads, fall) })
			Stop => Stop
		},
	)
	Ok({ places: $places, endings: threaded, starts: $starts })
}

## Where a jump to `block` ends up past the blocks that only jump on (a
## `break` or `continue` is one, its `Jump` alone), so no `block` is made
## for a pad. A cycle of pads ends after as many hops as there are blocks.
past_pads : { places : List(List(U64)), endings : List(Ending) }, U64 -> U64
past_pads = |{ places, endings }, block| {
	var $at = block
	for _ in 0..<endings.len() {
		match (places.get($at) ?? [], endings.get($at) ?? Stop) {
			([], Goto(next)) if next != $at => {
				$at = next
			}
			_ => return $at
		}
	}
	$at
}

## The leaders with the place at `at` one, when it is inside the code.
led : List(Bool), U64 -> List(Bool)
led = |leads, at| leads.set(at, True) ?? leads

## A block's successors, in the order its ending names them.
successors_of : Ending -> List(U64)
successors_of = |ending| match ending {
	Goto(target) => [target]
	Branch({ taken, fall, .. }) => [taken, fall]
	Stop => []
}

## Ending's targets renumbered.
renumbered : Ending, List(U64) -> Ending
renumbered = |ending, number| {
	of = |block| number.get(block) ?? crash "Structure.renumbered: a reached block"
	match ending {
		Goto(target) => Goto(of(target))
		Branch({ at, taken, fall }) => Branch({ at, taken: of(taken), fall: of(fall) })
		Stop => Stop
	}
}

## The blocks a depth-first walk from `block` finishes, in the order it
## finishes them, after those already walked.
postorder : List(List(U64)), U64, { seen : List(Bool), order : List(U64) } -> { seen : List(Bool), order : List(U64) }
postorder = |successors, block, walked| {
	var $now = { ..walked, seen: walked.seen.set(block, True) ?? walked.seen }
	for next in successors.get(block) ?? [] {
		if !($now.seen.get(next) ?? True) {
			$now = postorder(successors, next, $now)
		}
	}
	{ ..$now, order: $now.order.append(block) }
}

## The placement of the reached blocks: their order, dominators, loops,
## merges, and which blocks go inside or after which.
plan_of : Cut -> Try(Plan, Structure.Refusal)
plan_of = |cut| {
	count = cut.endings.len()
	walked = postorder(cut.endings.map(successors_of), 0, { seen: List.repeat(False, count), order: [] })
	reached = walked.order.len()
	# A block's number in reverse postorder, `count` for one unreached.
	var $number = List.repeat(count, count)
	for i in 0..<reached {
		block = walked.order.get(reached - 1 - i) ?? crash "Structure.plan_of: a walked block"
		$number = $number.set(block, i) ?? $number
	}
	var $places = []
	var $endings = []
	var $starts = []
	for i in 0..<reached {
		block = walked.order.get(reached - 1 - i) ?? crash "Structure.plan_of: a walked block"
		$places = $places.append(cut.places.get(block) ?? [])
		$endings = $endings.append(renumbered(cut.endings.get(block) ?? Stop, $number))
		$starts = $starts.append(cut.starts.get(block) ?? 0)
	}
	var $predecessors = List.repeat([], reached)
	for from in 0..<reached {
		for to in successors_of($endings.get(from) ?? Stop) {
			$predecessors = $predecessors.set(to, ($predecessors.get(to) ?? []).append(from)) ?? $predecessors
		}
	}
	idom = dominators($predecessors)
	# The back edges, each checked, and each block's forward edges in.
	var $heads = List.repeat(False, reached)
	var $forward_in = List.repeat(0, reached)
	for to in 0..<reached {
		for from in $predecessors.get(to) ?? [] {
			if to <= from {
				if !dominates(idom, to, from) {
					jump = match $endings.get(from) ?? Stop {
						Branch({ at, .. }) => at
						_ => last_place($places.get(from) ?? [], $starts.get(from) ?? 0)
					}
					return Err(Irreducible({ from: jump, to: $starts.get(to) ?? 0 }))
				}
				$heads = $heads.set(to, True) ?? $heads
			} else {
				$forward_in = $forward_in.set(to, ($forward_in.get(to) ?? 0) + 1) ?? $forward_in
			}
		}
	}
	var $loops = []
	for head in 0..<reached {
		if $heads.get(head) ?? False {
			var $members = Set.empty().insert(head)
			for from in $predecessors.get(head) ?? [] {
				if head <= from {
					$members = gathered($predecessors, from, $members)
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
		parent = idom.get(block) ?? 0
		left = $loops.keep_if(|l| l.members.contains(parent) and !l.members.contains(block)).first()
		merge = ($forward_in.get(block) ?? 0) >= 2
		match left {
			Ok({ head, .. }) => {
				$followers = $followers.set(block, True) ?? $followers
				$exits = $exits.set(head, [block].concat($exits.get(head) ?? [])) ?? $exits
			}
			Err(_) =>
				if merge {
					$followers = $followers.set(block, True) ?? $followers
					$merges = $merges.set(parent, [block].concat($merges.get(parent) ?? [])) ?? $merges
				}
		}
	}
	Ok({ places: $places, endings: $endings, heads: $heads, followers: $followers, exits: $exits, merges: $merges })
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
gathered : List(List(U64)), U64, Set(U64) -> Set(U64)
gathered = |predecessors, block, members| {
	if members.contains(block) {
		members
	} else {
		var $now = members.insert(block)
		for from in predecessors.get(block) ?? [] {
			$now = gathered(predecessors, from, $now)
		}
		$now
	}
}

## Each block's immediate dominator, the blocks numbered in reverse
## postorder and the first its own: Cooper, Harvey and Kennedy's iteration,
## until a pass changes nothing.
dominators : List(List(U64)) -> List(U64)
dominators = |predecessors| {
	count = predecessors.len()
	var $idom = List.repeat(count, count).set(0, 0) ?? []
	for _ in 0..<(count + 1) {
		var $changed = False
		for block in 1..<count {
			var $found = count
			for from in predecessors.get(block) ?? [] {
				if ($idom.get(from) ?? count) != count {
					$found = if $found == count {
						from
					} else {
						common_dominator($idom, from, $found)
					}
				}
			}
			if $found != ($idom.get(block) ?? count) {
				$idom = $idom.set(block, $found) ?? $idom
				$changed = True
			}
		}
		if !$changed {
			return $idom
		}
	}
	$idom
}

## The nearest block that dominates both: each walks up its dominators
## until they meet, the later-numbered first.
common_dominator : List(U64), U64, U64 -> U64
common_dominator = |idom, a, b|
	if a == b {
		a
	} else if a > b {
		common_dominator(idom, idom.get(a) ?? 0, b)
	} else {
		common_dominator(idom, a, idom.get(b) ?? 0)
	}

## Whether `head` dominates `block`: it is on the way up `block`'s
## dominators.
dominates : List(U64), U64, U64 -> Bool
dominates = |idom, head, block|
	if block == head {
		True
	} else if block == 0 {
		False
	} else {
		dominates(idom, head, idom.get(block) ?? 0)
	}

## A block's code with what it dominates placed inside: Ramsey's `doTree`,
## with the loop's exits after its `loop`.
do_tree : Plan, U64 -> List(Structure.Tree)
do_tree = |plan, block| {
	inside = within_blocks(plan, plan.merges.get(block) ?? [], node_code(plan, block))
	if plan.heads.get(block) ?? False {
		within_blocks(plan, plan.exits.get(block) ?? [], [Loop(block, inside)])
	} else {
		inside
	}
}

## `inside` in a `block` for each follower, the latest outermost, each
## follower's code right after its `block` ends.
within_blocks : Plan, List(U64), List(Structure.Tree) -> List(Structure.Tree)
within_blocks = |plan, followers, inside| match followers.first() {
	Err(_) => inside
	Ok(follower) => [Block(follower, within_blocks(plan, followers.drop_first(1), inside))].concat(do_tree(plan, follower))
}

## A block's own code and its ending: an `if` for a conditional jump, a
## branch for each edge.
node_code : Plan, U64 -> List(Structure.Tree)
node_code = |plan, block| {
	own = (plan.places.get(block) ?? []).map(|at| Code(at))
	ending = match plan.endings.get(block) ?? Stop {
		Goto(target) => branch(plan, block, target)
		Branch({ at, taken, fall }) => [Taken(at), If(branch(plan, block, taken), branch(plan, block, fall))]
		Stop => []
	}
	own.concat(ending)
}

## An edge from `from` to `to`: a `br` back to a loop, a `br` out to a
## follower, or the target's code in place.
branch : Plan, U64, U64 -> List(Structure.Tree)
branch = |plan, from, to|
	if to <= from {
		[Br(Heads(to))]
	} else if plan.followers.get(to) ?? False {
		[Br(Follows(to))]
	} else {
		do_tree(plan, to)
	}

## Where the end of a piece of code goes: out of the `block` of a follower,
## or on to the code after it.
Fall : [Falls(U64), Opens]

## The code with each `br` dropped that goes where the code falls anyway.
elided : List(Structure.Tree), Fall -> List(Structure.Tree)
elided = |items, fall| {
	var $kept = []
	for at in 0..<items.len() {
		item = items.get(at) ?? crash "Structure.elided: an item"
		here = if at + 1 == items.len() {
			fall
		} else {
			Opens
		}
		match item {
			Br(Follows(follower)) => {
				dropped = match here {
					Falls(to) => to == follower
					Opens => False
				}
				if !dropped {
					$kept = $kept.append(item)
				}
			}
			Block(follower, body) => {
				$kept = $kept.append(Block(follower, elided(body, Falls(follower))))
			}
			Loop(head, body) => {
				$kept = $kept.append(Loop(head, elided(body, here)))
			}
			If(taken, fallen) => {
				$kept = $kept.append(If(elided(taken, here), elided(fallen, here)))
			}
			_ => {
				$kept = $kept.append(item)
			}
		}
	}
	$kept
}

## The code with each `if` made shorter where an arm allows: an arm that
## only branches a `br_if`, the other arm after it (a `br_if` not taken
## goes on), nothing in either arm a `drop` of its test, and nothing when
## the test holds an `if` of `i32.eqz`.
simplified : List(Structure.Tree) -> List(Structure.Tree)
simplified = |items| {
	var $kept = []
	for item in items {
		match item {
			Block(follower, body) => {
				$kept = $kept.append(Block(follower, simplified(body)))
			}
			Loop(head, body) => {
				$kept = $kept.append(Loop(head, simplified(body)))
			}
			If(taken, fallen) => {
				$kept = $kept.concat(if_of(simplified(taken), simplified(fallen)))
			}
			_ => {
				$kept = $kept.append(item)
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
branched : List(Structure.Tree), Set(Structure.Label) -> Set(Structure.Label)
branched = |items, named| {
	var $now = named
	for item in items {
		$now = match item {
			Br(label) | BrIf(label) => $now.insert(label)
			Block(_, body) | Loop(_, body) => branched(body, $now)
			If(taken, fallen) => branched(fallen, branched(taken, $now))
			_ => $now
		}
	}
	$now
}

## The code with each `block` no branch names taken away, its code kept.
unbranched_blocks_flattened : List(Structure.Tree) -> List(Structure.Tree)
unbranched_blocks_flattened = |items| flattened(items, branched(items, Set.empty()))

flattened : List(Structure.Tree), Set(Structure.Label) -> List(Structure.Tree)
flattened = |items, named| {
	var $kept = []
	for item in items {
		match item {
			Block(follower, body) =>
				if named.contains(Follows(follower)) {
					$kept = $kept.append(Block(follower, flattened(body, named)))
				} else {
					$kept = $kept.concat(flattened(body, named))
				}
			Loop(head, body) => {
				$kept = $kept.append(Loop(head, flattened(body, named)))
			}
			If(taken, fallen) => {
				$kept = $kept.append(If(flattened(taken, named), flattened(fallen, named)))
			}
			_ => {
				$kept = $kept.append(item)
			}
		}
	}
	$kept
}

## What encloses a piece of code, innermost last: a labelled `block` or
## `loop`, or an `if`'s arm, which a branch counts but never names.
Around : [Labelled(Structure.Label), Arm]

## The tree as items, each branch's label its depth.
lowered : List(Structure.Tree), List(Around) -> List(Structure.Item)
lowered = |items, around| {
	var $out = []
	for item in items {
		$out = $out.concat(
			match item {
				Code(at) => [Code(at)]
				Taken(at) => [Taken(at)]
				Eqz => [Wasm(I32Eqz)]
				Dropped => [Wasm(Drop)]
				Block(follower, body) => [Wasm(Block(Empty))].concat(lowered(body, around.append(Labelled(Follows(follower))))).append(Wasm(End))
				Loop(head, body) => [Wasm(Loop(Empty))].concat(lowered(body, around.append(Labelled(Heads(head))))).append(Wasm(End))
				If(taken, fallen) => {
					arms = if fallen.is_empty() {
						lowered(taken, around.append(Arm))
					} else {
						lowered(taken, around.append(Arm)).append(Wasm(Else)).concat(lowered(fallen, around.append(Arm)))
					}
					[Wasm(If(Empty))].concat(arms).append(Wasm(End))
				}
				Br(label) => [Wasm(Br(depth_of(around, label)))]
				BrIf(label) => [Wasm(BrIf(depth_of(around, label)))]
			},
		)
	}
	$out
}

## A label's depth from the innermost of what encloses the branch.
depth_of : List(Around), Structure.Label -> U64
depth_of = |around, label| {
	count = around.len()
	for depth in 0..<count {
		match around.get(count - 1 - depth) {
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
compiled : Str -> Bytecode.Program
compiled = |src| {
	tree = Parser.program_of(src, Core) ?? crash "Structure.compiled: a program that parses"
	Compile.program(tree) ?? crash "Structure.compiled: a program that compiles"
}

# Straight code: one run of places, no control.
expect {
	ops : List(Bytecode.Op)
	ops = [PushNull, Pop, PushUndefined, Return]
	Structure.refusal_or_text(Structure.structured(ops)) == "0-3"
}

# A program with no jumps is one run too.
expect Structure.main_text("let a = 1; console.log(a + 2);") == "0-9"

# `if` and `else`: the test's jump is taken to the `else` arm (10-12), so
# that is the `if`'s first arm, and both arms fall to the code after.
expect Structure.main_text("let a = 1; if (a < 2) { a = 3; } else { a = 4; } console.log(a);") == "0-4 t5 if 10-12 else 6-8 end 13-18"

# A `while`: the head is a `loop`, the test's jump leaves it by falling off
# its end, and the body's `Loop` is a `br` back to it.
expect Structure.main_text("let i = 0; while (i < 3) { i = i + 1; } console.log(i);") == "0-1 loop 2-4 t5 i32.eqz if 6-10 br 1 end end 12-17"

# A `do ... while`: the test at the bottom branches back to the `loop`.
expect Structure.main_text("let k = 0; do { k++; } while (k < 3); console.log(k);") == "0-1 loop 2-6 t7 i32.eqz br_if 0 end 9-14"

# Nested loops: the inner `continue` falls to the update (28-29), the
# inner `break` is a `br_if` out of the `block` around the inner loop to
# the outer update (31-32), each update a `br` back to its own `loop`.
expect {
	src = "for (let i = 0; i < 3; i++) { for (let j = 0; j < 3; j++) { if (j === 1) continue; if (i === 2) break; console.log(i, j); } }"
	words = [
		"0-1 loop 2-4 t5 i32.eqz if 6-7",
		"block loop 8-10 t11 i32.eqz if 12-14 t15 if 17-19 t20 i32.eqz br_if 3 22-27 end 28-29 br 1 end end end",
		"31-32 br 1 end end 34",
	]
	Structure.main_text(src) == Str.join_with(words, " ")
}

# A labelled `continue` and `break` reach past the inner loop: `continue
# outer` falls off it to the outer update (25-26), and `break outer` is a
# `br_if` out of the `block` around the outer loop.
expect {
	src = "outer: for (let i = 0; i < 3; i++) { for (let j = 0; j < 3; j++) { if (j === i) continue outer; if (j === 2) break outer; } } console.log(1);"
	words = [
		"0-1 block loop 2-4 t5 i32.eqz if 6-7",
		"loop 8-10 t11 i32.eqz if 12-14 t15 if 17-19 t20 i32.eqz br_if 5 22-23 br 2 end end end",
		"25-26 br 1 end end end 28-33",
	]
	Structure.main_text(src) == Str.join_with(words, " ")
}

# `&&` short-circuits: `SkipIfFalsy` jumps over the right side to the
# `if`'s test, a merge of the two ways.
expect Structure.main_text("let a = 1; let b = 2; if (a && b) { console.log(a); }") == "0-4 t5 i32.eqz if 6 end t7 i32.eqz if 8-12 end 13"

# An early return inside a loop: the `return` (8-9) is placed after the
# `loop`, which the test falls off to reach it, and the loop's exit (13-14)
# after the `block` the head's test leaves by.
expect Structure.code_text("function f(n) { let i = 0; while (true) { if (i === n) return i; i++; } } console.log(f(3));", 0) == "0-1 block loop 2 t3 br_if 1 4-6 t7 if 10-11 br 1 end end 8-9 end 13-14"

# A `try` is refused: its handler is a way in no jump names.
expect Structure.main_text("try { console.log(1); } catch (e) { console.log(2); }") == "unsupported at 0: a try's handler"

# Two blocks that each jump into the other, both reached from the first:
# the back edge's target (3) doesn't dominate the jump at 2, so the graph
# is irreducible and refused.
expect {
	ops : List(Bytecode.Op)
	ops = [JumpIfFalse(2), Pop, Jump(0), JumpIfFalse(1), Loop(4), Return]
	Structure.refusal_or_text(Structure.structured(ops)) == "irreducible: the jump at 2 to 3"
}

# Code that runs off its end, and a jump past it, are refused.
expect {
	falls : List(Bytecode.Op)
	falls = [PushNull]
	past : List(Bytecode.Op)
	past = [Jump(5), Return]
	Structure.refusal_or_text(Structure.structured(falls)) == "falls off the end after 0" and Structure.refusal_or_text(Structure.structured(past)) == "out of range: the jump at 0"
}
