## This module rewrites a `for ... of` as the counted loop it is, in the
## bytecode, before anything is lowered. A walk's step (`IterNext`) reads
## its array's length anew, ends the walk when its place is not below it,
## else gives the item at its place and moves the place on, which is what
## `for (let i = 0; i < a.length; i++) { const x = a[i]; ... }` does with
## the walk's hidden place for `i`. So each step becomes those
## instructions, the ones a C-form `for` compiles to:
##
##     LoadLocal(place) LoadLocal(walked) GetProperty("length") Binary(Less)
##     JumpIfFalse(past the walk)
##     LoadLocal(walked) LoadLocal(place) GetIndex
##     UpdateLocal(place, +1) Pop
##
## and every rule that holds for that loop holds for the walk: the place is
## an `Integer` counter from 0 that the test narrows, the test proves the
## item read in range (IndexLowering's `fall_through_checks`), the read
## makes its bounds remarks, LoopInvariants keeps the walked array's facts,
## and Versioning may place the loop twice. The place moves on before the
## body runs, so a `continue`, which goes back to the step, finds it moved,
## as the walk does. Items pushed during the walk are walked and a walk of
## an array made shorter ends at its new length, as in node.
##
## **A WALK IS COUNTED WHEN ITS LOOP KEEPS ITS FACTS.** Without
## LoopInvariants, the counted loop untags the array twice a step (its
## length and its item read), where the in-line step (IndexLowering's
## `walk_step_items`) untags it once, so a walk whose counted loop
## LoopInvariants can't plan (one with a call in it, but a pure one of
## `Math`) is left as it was. Lowering counts the walks again once Inlining
## has put calls in line (`inlined_lowering`), so a walk whose only call
## was inlined is counted then.
##
## **ONLY AN ARRAY'S WALK IS COUNTED.** A Map's, a Set's and an iterator's
## walks are live, and an item read of one isn't its next entry, so the
## rewrite holds only when the walked slot holds an array, which only the
## lowering knows. The lowering takes the counted program first and the
## program as it was when that one is refused (Lowering's
## `program_lowering_with`), and it refuses a counted walk whose walked
## value isn't known to be an array or a string, which `IterStart` makes an
## array (`is_counted_start`). That refusal under the last rule for arrays
## of numbers, whose arrays are all one kind, ends every counted lowering
## at once (Lowering's `inlined_lowering`), so the program is lowered once
## more, with no walk counted. So a walk of anything else is lowered as it
## was, and counting never refuses a program. x86/tests/counted-walks.kava
## holds walks that push, shorten and hold `undefined` to node.
import js.Ast
import js.Bytecode
import js.Compile
import js.Parser
import js.Successors
import LoopInvariants
import Versioning

CountedWalks :: [].{

	## A program with its walks counted, how many it counted, and each
	## code's counted steps, by their places before the count.
	Counted : {
		program : Bytecode.Program,
		walks : U64,
		steps : List(List(U64)),
	}

	## The program with each walk whose `IterStart` sets its slot counted.
	counted_program : Bytecode.Program -> CountedWalks.Counted
	counted_program = |program| {
		var $codes = []
		var $walks = 0
		var $steps = []
		for code in program.codes {
			done = code_counted(code)
			$codes = $codes.append(done.code)
			$walks = $walks + done.walks
			$steps = $steps.append(done.steps)
		}
		{
			program: { ..program, codes: $codes },
			walks: $walks,
			steps: $steps,
		}
	}

	## Where the instruction at `place` of a code lies once the code's
	## `steps` (a `Counted`'s) are counted.
	counted_place : List(U64), U64 -> U64
	counted_place = |steps, place| moved_place(steps, place)

	## The places of a code's counted walks (`step_instructions`' shape, its
	## one home, read back where it was written): each a hidden slot set to 0
	## at the walk's start and moved on by 1 a step, never past the walked
	## array's length, so a whole number from 0 below 2^53, where nothing
	## else in the code writes the slot (`only_counted`: a later scope may
	## reuse a hidden slot). js-x86's analysis finds them `Integer`s from the
	## loop; js-to-wasm, which runs no such analysis, takes them as integer
	## slots from here.
	counted_places : Bytecode.Code -> List(U64)
	counted_places = |code| {
		instructions = code.ops
		var $places = []
		for at in 0..<instructions.len() {
			shape = instructions.drop_first(at).take_first(10)
			match shape {
				[
					LoadLocal(place),
					LoadLocal(walked),
					GetProperty("length", _),
					Binary(Less, _),
					JumpIfFalse(_),
					LoadLocal(read),
					LoadLocal(index),
					GetIndex(_),
					UpdateLocal({ slot: moved, step }),
					Pop,
				] if place == walked + 1 and read == walked and index == place => {
					stepped = moved == place and is_one_up(step)
					counts = stepped and only_counted(instructions, place)
					if counts and !$places.contains(place) {
						$places = $places.append(place)
					}
				}
				_ => {}
			}
		}
		$places
	}

	## Whether the `IterStart` at `at` starts a counted walk: no `IterNext`
	## walks the slot it sets.
	is_counted_start : Bytecode.Code, U64 -> Bool
	is_counted_start = |code, at|
		match code.ops.get(at + 1) {
			Ok(SetLocal(slot)) => !code.ops.any(|instruction| walks_slot(instruction, slot))
			_ => False
		}
}

## Whether every write of `slot` in `instructions` is a counted walk's:
## its start's `PushNumber(0.0) SetLocal(slot)`, or its step's `++`.
only_counted : List(Bytecode.Op), U64 -> Bool
only_counted = |instructions, slot|
	instructions.map_with_index(|instruction, at| (instruction, at)).all(
		|(instruction, at)|
			match instruction {
				SetLocal(written) if written == slot =>
					at > 0 and is_zero_push(instructions.get(at - 1))
				UpdateLocal({ slot: written, step }) if written == slot => is_one_up(step)
				StoreLocal(written) | SetBoxed(written) => written != slot
				NewBox(written) | CopyBox(written) => written != slot
				StoreBoxed({ slot: written, .. }) => written != slot
				AppendLocal({ slot: written, .. }) => written != slot
				UpdateBoxed({ slot: written, .. }) => written != slot
				IterNext({ slot: walked, .. }) => walked + 1 != slot and walked != slot
				_ => True
			},
	)

## Whether a step is a counted walk's `++`: up by 1, after its value.
is_one_up : Bytecode.Update -> Bool
is_one_up = |step| step.delta == 1.0 and step.fixity == Postfix

## Whether an instruction pushes the number 0.
is_zero_push : Try(Bytecode.Op, [OutOfBounds]) -> Bool
is_zero_push = |found| match found {
	Ok(PushNumber(number)) => number == 0.0
	_ => False
}

## How many instructions a counted step adds to the one it replaces.
grown : U64
grown = 9

## Whether the instruction is a walk's step of the array in `slot`.
walks_slot : Bytecode.Op, U64 -> Bool
walks_slot = |instruction, slot|
	match instruction {
		IterNext({ slot: walked, exit: _ }) => walked == slot
		_ => False
	}

## The code with each walk counted whose `IterStart` sets its slot (each
## step's `at` is its `IterStart`'s) and whose counted loop LoopInvariants
## may keep the walked array's facts in, and how many. A walk whose loop
## can't keep them steps in line as it was (IndexLowering's
## `walk_step_items`), which untags the array once a step where the counted
## loop's length and item read untag it twice.
code_counted : Bytecode.Code -> {
	code : Bytecode.Code,
	walks : U64,
	steps : List(U64),
}
code_counted = |code| {
	var $starts = []
	for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
		match (instruction, code.ops.get(at + 1)) {
			(IterStart({ source: _, at: spot }), Ok(SetLocal(slot))) => {
				$starts = $starts.append((slot, spot))
			}
			_ => {}
		}
	}
	starts = $starts
	where_of = |slot| starts.find_first(|(started, _)| started == slot).map_ok(|(_, spot)| spot)
	var $steps = []
	for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
		match instruction {
			IterNext({ slot, exit: _ }) if where_of(slot).is_ok() => {
				$steps = $steps.append(at)
			}
			_ => {}
		}
	}
	# The steps whose counted loops keep their facts, found again until
	# none is dropped: an outer walk's loop keeps them only when its inner
	# walks are counted.
	var $kept = $steps
	var $settled = False
	while !$settled {
		tried = $kept
		counted = steps_counted(code, { steps: tried, where_of })
		$kept = tried.keep_if(
			|step| {
				head = moved_place(tried, step)
				Versioning.loop_ranges(counted).any(
					|(start, back)|
						start == head and LoopInvariants.is_plannable(counted, { head, back }),
				)
			},
		)
		$settled = $kept.len() == tried.len()
	}
	kept = $kept
	if kept.is_empty() {
		return { code, walks: 0, steps: [] }
	}
	{
		code: steps_counted(code, { steps: kept, where_of }),
		walks: kept.len(),
		steps: kept,
	}
}

## Where the instruction at `place` lies once each of `steps` is counted.
moved_place : List(U64), U64 -> U64
moved_place = |steps, place| place + grown * steps.keep_if(|step| step < place).len()

## The code with each walk's step at one of `steps` counted, `where_of`
## giving each walked slot's `IterStart` place in the source.
steps_counted : Bytecode.Code,
{
	steps : List(U64),
	where_of : U64 -> Try(Ast.Where, [NotFound]),
} -> Bytecode.Code
steps_counted = |code, { steps, where_of }| {
	moved = |place| moved_place(steps, place)
	var $instructions = []
	for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
		match instruction {
			IterNext({ slot, exit }) if steps.contains(at) => {
				spot = where_of(slot) ?? crash "CountedWalks.code_counted: a step's start"
				$instructions = $instructions.concat(
					step_instructions({
						slot,
						spot,
						start: moved(at),
						exit: moved(at + 1 + exit),
					}),
				)
			}
			_ =>
				match Successors.target_of(Successors.of(instruction, at)) {
					Ok(target) => {
						$instructions = $instructions.append(
							Versioning.aimed_at(
								instruction,
								{ at: moved(at), target: moved(target) },
							),
						)
					}
					Err(NoJump) => {
						$instructions = $instructions.append(instruction)
					}
				}
		}
	}
	{ ..code, ops: $instructions }
}

## A counted step of the array in `slot`, its place in the slot after
## (the header's instructions), placed at `start`, its walk's end a jump to
## `exit`.
step_instructions : {
	slot : U64,
	spot : Ast.Where,
	start : U64,
	exit : U64,
} -> List(Bytecode.Op)
step_instructions = |{ slot, spot, start, exit }| {
	place = slot + 1
	test_at = start + 4
	[
		LoadLocal(place),
		LoadLocal(slot),
		GetProperty("length", spot),
		Binary(Less, spot),
		JumpIfFalse(exit - test_at - 1),
		LoadLocal(slot),
		LoadLocal(place),
		GetIndex(spot),
		UpdateLocal({
			slot: place,
			step: {
				delta: 1.0,
				fixity: Postfix,
				at: spot,
			},
		}),
		Pop,
	]
}

## A counted walk's place is found from its shape, and a code with no walk
## (here, the program's own, whose function holds the walk) has none.
expect {
	places_of = |text| {
		tree = Parser.program_of(text, Core) ?? crash "CountedWalks: a program that parses"
		program = Compile.program(tree) ?? crash "CountedWalks: a program that compiles"
		counted = CountedWalks.counted_program(program)
		code = counted.program.codes.get(counted.program.main) ?? crash "CountedWalks: main"
		CountedWalks.counted_places(code).len()
	}
	walked = Str.concat(
		"function f() { const xs = [1, 2]; let s = 0;",
		" for (const x of xs) s = s + x; return s; }\n",
	)
	places_of("let t = 0; for (const x of [1, 2]) t = t + x;") == 1 and places_of(walked) == 0
}
