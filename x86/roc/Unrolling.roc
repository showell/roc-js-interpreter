## This module unrolls a counted walk over an array whose length is known
## before the program runs, in the bytecode, after Inlining and the walks'
## recount (Lowering's `inlined_lowering`): the walk's loop becomes one copy
## of its body for each item, each copy's item read at a constant index, as
## LLVM unrolls a loop of a known small trip count.
##
## **THE LENGTH IS A FACT OF ESCAPES' WALK** (Escapes.roc, "WRITTEN IS A
## FACT OF ITS OWN" and "THE ARGUMENTS"), the one home of what may hold or
## change a value, before any lowering. A counted walk's array has length N
## when every value its slot may hold at the walk's step is an array literal
## of N plain items (`MakeArray`, no spread) that is neither written nor
## escaped, a parameter's value standing for every direct call's argument
## there (`walk_length`). A literal neither written nor escaped keeps its
## count of items for good, whatever frame holds it: nothing can push to it,
## pop it, store an item or a length, or hand it to code that may. Any doubt
## (a value the walk doesn't know, a code whose value is lost, a code the
## walk can't follow) is no fact, and the walk stays a loop.
##
## **THE COPIES.** A counted walk (CountedWalks.roc's step, its body, and the
## `Loop` back to the step) of N items, N at most `most_trips` and growing
## its code by at most `most_growth` instructions, becomes N copies of
##
##     LoadLocal(walked) PushNumber(k) GetIndex   the body
##
## for k from 0: the step's test, its place's `++` and the `Loop` go. The
## item is read as the step read it, and the walk's hidden place, which no
## other instruction reads, is never moved. A `continue` (a jump to the step
## or to the `Loop`) goes on to the next copy, a `break` (a jump past the
## `Loop`) past the last. A body that holds a loop, a walk's `IterNext` or a
## `try`, or that jumps anywhere else, and a walk some other jump lands in,
## are left as they are. Unrolling changes what runs, never what it does: the
## copies run what the loop's trips ran, in order.
##
## The lowering takes the unrolled program first and the program as it was
## when that one is refused, so unrolling never refuses a program. It is
## bytecode in and bytecode out, so js-to-wasm can take it too.
import js.Ast
import js.Bytecode
import js.Compile
import js.Parser
import js.Successors
import CountedWalks
import Escapes
import KnownFunctions
import LoweringBasics
import Remarks
import Versioning

Unrolling :: [].{

	## The most items a walk is unrolled for.
	most_trips : U64
	most_trips = 8

	## The most instructions a code grows by from its unrolled walks together.
	most_growth : U64
	most_growth = 512

	## One walk unrolled, in its code as it was before this walk was: its
	## step's place, its `Loop`'s, how many copies, and its body's length.
	Walk : { step : U64, back : U64, trips : U64, body : U64 }

	## A program with its walks unrolled: how many, for each code the walks
	## in the order they were unrolled (each later one earlier in the code, so
	## its places are the code's as it was) and the places of the copies'
	## item reads in the unrolled code, and each walk's length where its
	## copies read (`LoweringBasics.FixedLength`), for the lowering to take
	## their range tests out.
	Unrolled : {
		program : Bytecode.Program,
		walks : U64,
		unrolled : List(List(Unrolling.Walk)),
		reads : List(List(U64)),
		fixed : List(LoweringBasics.FixedLength),
		remarks : List(Remarks.Remark),
	}

	## The program with each walk whose length is known unrolled.
	unrolled_program : Bytecode.Program -> Unrolling.Unrolled
	unrolled_program = |program| {
		none = {
			program,
			walks: 0,
			unrolled: program.codes.map(|_| []),
			reads: program.codes.map(|_| []),
			fixed: [],
			remarks: [],
		}
		# Cheap first: a code with no counted walk asks Escapes nothing.
		candidates = program.codes.map(|code| walk_shapes(code))
		if candidates.all(|found| found.is_empty()) {
			return none
		}
		facts = match facts_of(program) {
			Ok(found) => found
			Err(Unknown) => return none
		}
		var $codes = []
		var $walks = 0
		var $unrolled = []
		var $reads = []
		var $fixed = []
		var $remarks = []
		for (code, index) in program.codes.map_with_index(|code, index| (code, index)) {
			shapes = candidates.get(index) ?? []
			done = code_unrolled(facts, { code, index, shapes })
			$codes = $codes.append(done.code)
			$walks = $walks + done.walks.len()
			$unrolled = $unrolled.append(done.walks)
			$reads = $reads.append(done.reads)
			$fixed = $fixed.concat(done.fixed)
			$remarks = $remarks.concat(done.remarks)
		}
		{
			program: { ..program, codes: $codes },
			walks: $walks,
			unrolled: $unrolled,
			reads: $reads,
			fixed: $fixed,
			remarks: $remarks,
		}
	}

	## Where the instruction at `place` of a code before its walks were
	## unrolled lies after: one place, or one in each copy for a place of an
	## unrolled body; none for a step's or a `Loop`'s, which go.
	placed : List(Unrolling.Walk), U64 -> List(U64)
	placed = |walks, place|
		walks.fold(
			[place],
			|places, walk| places.join_map(|one| placed_once(walk, one)),
		)
}

## Escapes' facts of a program, read by `walk_length`.
Facts : {
	known : LoweringBasics.Known,
	sites : List(Escapes.Allocation),
	arguments : List(Try(List(List(Escapes.Given)), [Unknown])),
}

facts_of : Bytecode.Program -> Try(Facts, [Unknown])
facts_of = |program| {
	makers = KnownFunctions.makers_of(program).map_err(|_| Unknown)?
	statics = KnownFunctions.statics_of(program, makers)
	known = { program, makers, statics }
	Ok({
		known,
		sites: Escapes.sites_of({ known, states: [] }),
		arguments: Escapes.arguments_of(known),
	})
}

## A counted walk's shape in a code: its step's place, its walked slot, the
## step's item read's place in the source, and its `Loop`'s place.
Shape : { step : U64, walked : U64, spot : Ast.Where, back : U64 }

## The counted walks of a code (CountedWalks' step, found by its shape
## through `counted_places`) whose step a `Loop` goes back to and whose test
## exits just past that `Loop`.
walk_shapes : Bytecode.Code -> List(Shape)
walk_shapes = |code| {
	places = CountedWalks.counted_places(code)
	if places.is_empty() {
		return []
	}
	instructions = code.ops
	var $found = []
	for at in 0..<instructions.len() {
		shape = instructions.drop_first(at).take_first(10)
		match shape {
			[
				LoadLocal(place),
				LoadLocal(walked),
				GetProperty("length", _),
				Binary(Less, _),
				JumpIfFalse(skip),
				LoadLocal(_),
				LoadLocal(_),
				GetIndex(spot),
				UpdateLocal(_),
				Pop,
			] if places.contains(place) and place == walked + 1 => {
				exit = at + 5 + skip
				back = exit - 1
				match instructions.get(back) {
					Ok(Loop(distance)) if back + 1 >= distance and back + 1 - distance == at => {
						$found = $found.append({ step: at, walked, spot, back })
					}
					_ => {}
				}
			}
			_ => {}
		}
	}
	$found
}

## A code with each of its walks unrolled whose length is known and whose
## body and jumps the copies can hold, the later walks first.
code_unrolled : Facts,
{
	code : Bytecode.Code,
	index : U64,
	shapes : List(Shape),
} -> {
	code : Bytecode.Code,
	walks : List(Unrolling.Walk),
	reads : List(U64),
	fixed : List(LoweringBasics.FixedLength),
	remarks : List(Remarks.Remark),
}
code_unrolled = |facts, { code, index, shapes }| {
	var $code = code
	var $walks = []
	var $reads = []
	var $grown = 0
	var $fixed = []
	var $remarks = []
	later_first = shapes.sort_with(|one, other| place_order(other.step, one.step))
	for shape in later_first {
		match walk_planned(facts, { instructions: $code.ops, index, shape, grown: $grown }) {
			Ok(walk) => {
				$code = { ..$code, ops: copied($code.ops, { shape, walk }) }
				# The reads already found lie after this walk, so they move with it.
				moved = $reads.join_map(|read| placed_once(walk, read))
				mine = counted_up(walk.trips).map(|k| shape.step + k * (3 + walk.body) + 2)
				$reads = mine.concat(moved)
				$walks = $walks.append(walk)
				$grown = $grown + walk_growth(walk)
				$fixed = $fixed.append({ code: index, slot: shape.walked, at: shape.spot, length: walk.trips })
				# Each remark already made lies after this walk, so it moves too.
				moved_remarks = $remarks.join_map(
					|remark|
						match remark.place.at {
							Instruction(old) =>
								placed_once(walk, old).map(
									|at| { ..remark, place: { ..remark.place, at: Instruction(at) } },
								)
							Function => [remark]
						},
				)
				$remarks = [unrolled_remark({ index, shape, trips: walk.trips })].concat(moved_remarks)
			}
			Err(Kept) => {}
		}
	}
	{
		code: $code,
		walks: $walks,
		reads: $reads,
		fixed: $fixed,
		remarks: $remarks,
	}
}

## A walk's unrolling, when its length is known, within the caps with the
## code's walks unrolled already (`grown`), and its body one the copies can
## hold; `Kept` for a walk left a loop.
walk_planned : Facts,
{
	instructions : List(Bytecode.Op),
	index : U64,
	shape : Shape,
	grown : U64,
} -> Try(Unrolling.Walk, [Kept])
walk_planned = |facts, { instructions, index, shape, grown }| {
	trips = walk_length(facts, { index, step: shape.step }).map_err(|_| Kept)?
	walk = {
		step: shape.step,
		back: shape.back,
		trips,
		body: shape.back - shape.step - 10,
	}
	within = trips <= Unrolling.most_trips and grown + walk_growth(walk) <= Unrolling.most_growth
	if within and is_unrollable(instructions, shape) {
		Ok(walk)
	} else {
		Err(Kept)
	}
}

## How many instructions a walk's copies add to its loop's.
walk_growth : Unrolling.Walk -> U64
walk_growth = |walk| {
	copies = walk.trips * (3 + walk.body)
	region = walk.back - walk.step + 1
	if copies > region {
		copies - region
	} else {
		0
	}
}

## A walk's remark (Remarks.roc, "UNROLLING"), at its first copy's item read.
unrolled_remark : { index : U64, shape : Shape, trips : U64 } -> Remarks.Remark
unrolled_remark = |{ index, shape, trips }| {
	place: {
		function: index,
		at: Instruction(shape.step + 2),
		source: At(shape.spot),
		inlined: Direct,
	},
	act: Unrolling({ trips, outcome: Applied(Unrolled) }),
	saved: 0,
	budget: NoBudget,
	count: Uncounted,
}

## Whether a walk's copies can hold its body: no loop, walk step or `try`
## in it, its jumps each within it, to the step or the `Loop` (a
## `continue`), or just past the `Loop` (a `break`), and no jump from
## outside the walk into it.
is_unrollable : List(Bytecode.Op), Shape -> Bool
is_unrollable = |instructions, { step, walked: _, spot: _, back }| {
	first = step + 10
	instructions.map_with_index(|instruction, at| (instruction, at)).all(
		|(instruction, at)| {
			target = Successors.target_of(Successors.of(instruction, at))
			inside = at >= first and at < back
			if inside {
				match instruction {
					Loop(_) | IterNext(_) | EnterTry(_) | LeaveTry | Rethrow => False
					_ =>
						match target {
							Ok(to) => (to >= first and to < back) or to == step or to == back or to == back + 1
							Err(NoJump) => True
						}
				}
			} else if at >= step and at <= back {
				# The step's own exit and the `Loop` back to it.
				True
			} else {
				match target {
					Ok(to) => to < step or to > back
					Err(NoJump) => True
				}
			}
		},
	)
}

## The code's instructions with one walk unrolled (the header's copies).
copied : List(Bytecode.Op), { shape : Shape, walk : Unrolling.Walk } -> List(Bytecode.Op)
copied = |instructions, { shape, walk }| {
	first = walk.step + 10
	size = 3 + walk.body
	ended = walk.step + walk.trips * size
	var $out = []
	for (instruction, at) in instructions.map_with_index(|instruction, at| (instruction, at)) {
		if at < walk.step or at > walk.back {
			now = placed_after(walk, at)
			match Successors.target_of(Successors.of(instruction, at)) {
				Ok(target) => {
					$out = $out.append(Versioning.aimed_at(instruction, { at: now, target: placed_after(walk, target) }))
				}
				Err(NoJump) => {
					$out = $out.append(instruction)
				}
			}
		} else if at == walk.step {
			for k in counted_up(walk.trips) {
				base = walk.step + k * size
				$out = $out.concat([
					LoadLocal(shape.walked),
					PushNumber(k.to_f64()),
					GetIndex(shape.spot),
				])
				for (inner, offset) in instructions.drop_first(first).take_first(walk.body).map_with_index(|one, offset| (one, offset)) {
					now = base + 3 + offset
					match Successors.target_of(Successors.of(inner, first + offset)) {
						Ok(target) => {
							aimed =
								if target >= first and target < walk.back {
									base + 3 + (target - first)
								} else if target == walk.back + 1 {
									ended
								} else {
									base + size
								}
							$out = $out.append(jump_at(inner, { at: now, target: aimed }))
						}
						Err(NoJump) => {
							$out = $out.append(inner)
						}
					}
				}
			}
		} else {
			# The rest of the step, the body and the `Loop`: in the copies.
			{}
		}
	}
	$out
}

## A body's jump at `at` aimed at `target`: a `Loop` aimed ahead (a
## `continue`, now to the next copy) becomes a `Jump`, and a `Jump` aimed
## back a `Loop`.
jump_at : Bytecode.Op, { at : U64, target : U64 } -> Bytecode.Op
jump_at = |instruction, { at, target }|
	match instruction {
		Loop(_) if target > at => Jump(target - at - 1)
		Jump(_) if target <= at => Loop(at + 1 - target)
		_ => Versioning.aimed_at(instruction, { at, target })
	}

## Where a place outside an unrolled walk lies after it.
placed_after : Unrolling.Walk, U64 -> U64
placed_after = |walk, place|
	if place <= walk.step {
		place
	} else {
		place - (walk.back - walk.step + 1) + walk.trips * (3 + walk.body)
	}

## Where a place lies once one walk is unrolled (`Unrolling.placed`).
placed_once : Unrolling.Walk, U64 -> List(U64)
placed_once = |walk, place| {
	first = walk.step + 10
	if place < walk.step or place > walk.back {
		[placed_after(walk, place)]
	} else if place >= first and place < walk.back {
		counted_up(walk.trips).map(
			|k| walk.step + k * (3 + walk.body) + 3 + (place - first),
		)
	} else {
		[]
	}
}

## The length of the array a code's counted walk at `step` walks, when
## Escapes' facts know it (the header's rule).
walk_length : Facts, { index : U64, step : U64 } -> Try(U64, [Unknown])
walk_length = |facts, { index, step }| {
	code = facts.known.program.codes.get(index).map_err(|_| Unknown)?
	literals = literal_places(code)
	stacks = Escapes.sources_of(facts.known, { index, sites: literals }).map_err(|_| Unknown)?
	# After the step's two loads, its walked array is on the stack's top.
	walked = stacks.get(step + 2).map_err(|_| Unknown)?.last().map_err(|_| Unknown)?
	lengths = lengths_of(facts, { index, source: walked, seen: [] })?
	match lengths {
		[length, .. as rest] if rest.all(|other| other == length) => Ok(length)
		_ => Err(Unknown)
	}
}

## The places of a code's array literals.
literal_places : Bytecode.Code -> List(U64)
literal_places = |code|
	code.ops.map_with_index(|instruction, at| (instruction, at)).keep_oks(
		|(instruction, at)|
			match instruction {
				MakeArray(_) => Ok(at)
				_ => Err(NotLiteral)
			},
	)

## The lengths of every array a value of a code may be, each a literal
## neither written nor escaped, a parameter standing for every direct call's
## argument there; `Unknown` for any other.
lengths_of : Facts,
{
	index : U64,
	source : Escapes.StackSource,
	seen : List((U64, U64)),
} -> Try(List(U64), [Unknown])
lengths_of = |facts, { index, source, seen }| {
	if source.unknown {
		return Err(Unknown)
	}
	code = facts.known.program.codes.get(index).map_err(|_| Unknown)?
	var $lengths = []
	for at in source.sites {
		site = facts.sites.find_first(|one| one.code == index and one.at == at).map_err(|_| Unknown)?
		unchanged =
			match site.outcome {
				Escapes(_) => False
				_ => !site.written
			}
		match code.ops.get(at) {
			Ok(MakeArray({ count, at: _ })) if unchanged => {
				$lengths = $lengths.append(count)
			}
			_ => return Err(Unknown)
		}
	}
	# A parameter met again on a way round the calls adds nothing new.
	for parameter in source.parameters.keep_if(|parameter| !seen.contains((index, parameter))) {
		given = match facts.arguments.get(index) ?? Err(Unknown) {
			Ok(parameters) => parameters.get(parameter).map_err(|_| Unknown)?
			Err(Unknown) => return Err(Unknown)
		}
		for argument in given {
			found = lengths_of(
				facts,
				{
					index: argument.caller,
					source: argument.source,
					seen: seen.append((index, parameter)),
				},
			)?
			$lengths = $lengths.concat(found)
		}
	}
	Ok($lengths)
}

## The numbers from 0 below `count`.
counted_up : U64 -> List(U64)
counted_up = |count| {
	var $numbers = []
	for number in 0..<count {
		$numbers = $numbers.append(number)
	}
	$numbers
}

place_order : U64, U64 -> [Before, Same, After]
place_order = |one, other|
	if one < other {
		Before
	} else if one > other {
		After
	} else {
		Same
	}

## A program's text compiled, its walks counted, then unrolled, for the
## expects: how many walks were unrolled.
unrolled_walks : List(Str) -> U64
unrolled_walks = |source_lines| {
	text = Str.join_with(source_lines, "\n")
	tree = Parser.program_of(text, Core) ?? crash "Unrolling: a program that parses"
	program = Compile.program(tree) ?? crash "Unrolling: a program that compiles"
	counted = CountedWalks.counted_program(program)
	Unrolling.unrolled_program(counted.program).walks
}

## A literal passed to a function that walks it is unrolled; pushed to, or
## passed to a function that pushes, it isn't.
expect {
	walked = [
		"function f(xs) { let s = 0; for (const x of xs) s = s + x; return s; }",
		"function main() { const xs = [1, 2, 3]; return f(xs) + f(xs); }",
		"console.log(main());",
	]
	pushed = [
		"function f(xs) { let s = 0; for (const x of xs) s = s + x; return s; }",
		"function main() { const xs = [1, 2, 3]; xs.push(4); return f(xs); }",
		"console.log(main());",
	]
	callee_pushes = [
		"function g(ys) { ys.push(4); return 0; }",
		"function f(xs) { let s = 0; for (const x of xs) s = s + x; return s; }",
		"function main() { const xs = [1, 2, 3]; g(xs); return f(xs); }",
		"console.log(main());",
	]
	unrolled_walks(walked) == 1 and unrolled_walks(pushed) == 0 and unrolled_walks(callee_pushes) == 0
}

## Two lengths, a length past the cap, and a function lost as a value are
## no fact; an empty literal unrolls to nothing.
expect {
	two = [
		"function f(xs) { let s = 0; for (const x of xs) s = s + x; return s; }",
		"function main() { return f([1, 2]) + f([1, 2, 3]); }",
		"console.log(main());",
	]
	past_cap = [
		"function main() { const xs = [1, 2, 3, 4, 5, 6, 7, 8, 9]; let s = 0;",
		"for (const x of xs) s = s + x; return s; }",
		"console.log(main());",
	]
	lost = [
		"function f(xs) { let s = 0; for (const x of xs) s = s + x; return s; }",
		"function g(h) { return h([1, 2, 3, 4]); }",
		"function main() { return f([1, 2]) + g(f); }",
		"console.log(main());",
	]
	empty = [
		"function main() { const xs = []; let s = 0;",
		"for (const x of xs) s = s + x; return s; }",
		"console.log(main());",
	]
	unrolled_walks(two) == 0
		and unrolled_walks(past_cap) == 0
		and unrolled_walks(lost) == 0
		and unrolled_walks(empty) == 1
}

## A place in an unrolled body lies in each copy; one after the walk moves
## by the copies' growth; the step's own places go.
expect {
	walk = { step: 4, back: 20, trips: 3, body: 6 }
	Unrolling.placed([walk], 14) == [7, 16, 25]
		and Unrolling.placed([walk], 21) == [31]
		and Unrolling.placed([walk], 2) == [2]
		and Unrolling.placed([walk], 6) == []
}
