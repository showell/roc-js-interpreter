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
## **ONLY AN ARRAY'S WALK IS COUNTED.** A Map's, a Set's and an iterator's
## walks are live, and an item read of one isn't its next entry, so the
## rewrite holds only when the walked slot holds an array, which only the
## lowering knows. The lowering takes the counted program first and the
## program as it was when that one is refused (Lowering's
## `program_lowering_with`), and it refuses a counted walk whose walked
## value isn't known to be an array or a string, which `IterStart` makes an
## array (`is_counted_start`). So a walk of anything else is lowered as it
## was, and counting never refuses a program. x86/tests/counted-walks.js
## holds walks that push, shorten and hold `undefined` to node.
import js.Ast
import js.Bytecode
import Versioning

CountedWalks :: [].{

	## A program with its walks counted, and how many it counted.
	Counted : { program : Bytecode.Program, walks : U64 }

	## The program with each walk whose `IterStart` sets its slot counted.
	counted_program : Bytecode.Program -> CountedWalks.Counted
	counted_program = |program| {
		var $codes = []
		var $walks = 0
		for code in program.codes {
			done = code_counted(code)
			$codes = $codes.append(done.code)
			$walks = $walks + done.walks
		}
		{ program: { ..program, codes: $codes }, walks: $walks }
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
## step's `at` is its `IterStart`'s), and how many.
code_counted : Bytecode.Code -> { code : Bytecode.Code, walks : U64 }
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
	steps = $steps
	if steps.is_empty() {
		return { code, walks: 0 }
	}
	moved = |place| place + grown * steps.keep_if(|step| step < place).len()
	var $ops = []
	for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
		match instruction {
			IterNext({ slot, exit }) if steps.contains(at) => {
				spot = where_of(slot) ?? crash "CountedWalks.code_counted: a step's start"
				$ops = $ops.concat(
					step_instructions({
						slot,
						spot,
						start: moved(at),
						exit: moved(at + 1 + exit),
					}),
				)
			}
			_ =>
				match Versioning.target_of(instruction, at) {
					Ok(target) => {
						$ops = $ops.append(
							Versioning.aimed_at(instruction, { at: moved(at), target: moved(target) }),
						)
					}
					Err(NoJump) => {
						$ops = $ops.append(instruction)
					}
				}
		}
	}
	{ code: { ..code, ops: $ops }, walks: steps.len() }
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
		UpdateLocal({ slot: place, step: { delta: 1.0, fixity: Postfix, at: spot } }),
		Pop,
	]
}
