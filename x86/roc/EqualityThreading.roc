## This module threads the jumps whose answer is known where they land, in
## the bytecode, before anything is lowered: a `JumpIfFalse` that an
## equality makes (`x === k`, `x !== k`) and that lands on the same
## equality, made of the same operands, and its own `JumpIfFalse`, is made
## a jump to that one's target. No instruction runs between the two tests
## on that way, and an equality of a slot's load and a number literal runs
## no program code and reads nothing else, so the second test's answer is
## the first's: false. This is jump threading, the classic rewrite, on the
## one test it can't get wrong.
##
## So `if (op === 2 && run === 0) return REJECTED; if (op === 2) return
## run - 1;`, whose `op === 2` is false on the way that skips the first
## `if`, sends that way past the second `if`, and `run - 1` is reached only
## from `run === 0`'s false way, which knows `run !== 0`
## (OperatorLowering's `narrowed_apart`): an `Integer` `run` of 0 to 3 is
## then 1 to 3 there, and `run - 1` can't go below 0.
##
## **WHAT IS AN EQUALITY HERE.** Three instructions: two operands, each a
## `LoadLocal` or a `PushNumber`, then `Binary(StrictEqual)` or
## `Binary(StrictNotEqual)`. Two are the same when their operators and
## their operands are, in order (a number by its bits). The first test's
## `JumpIfFalse` must be reached by its equality alone: no jump lands on it
## or inside the equality, since a way that lands there may bring another
## value (a conditional's arm, `c ? y : x === 1`). A load of a cell
## (a captured variable) is a `LoadBoxed`, never one of these, so another
## function can't write between the two either. An ordering is no test
## here: on an object it calls `valueOf`, which may write a slot.
##
## A jump is threaded again from where it lands, so a chain of the same
## test is crossed at once. Every `JumpIfFalse` goes forward, so each
## threading moves its target on, and the chain ends. x86/tests/
## integer-threading.kava holds threaded jumps and near misses (another
## constant, another slot, a write between) to node.
import js.Bytecode
import js.Successors

EqualityThreading :: [].{

	## A code with each `JumpIfFalse` threaded past the equality it lands
	## on, when that equality is its own.
	threaded_equalities : Bytecode.Code -> Bytecode.Code
	threaded_equalities = |code| {
		instructions = code.ops
		# Every place an instruction's jump or handler names (Successors'
		# `target_of`): a `JumpIfFalse` that another way reaches (at it, or
		# inside its equality) may drop another value.
		landings = Set.from_list(
			instructions
				.map_with_index(
					|instruction, at| Successors.target_of(Successors.of(instruction, at)),
				)
				.keep_oks(|found| found),
		)
		alone = |at| at >= 3 and [at, at - 1, at - 2].all(|place| !landings.contains(place))
		# Where a way on which `test` is false, landing at `target`, ends up:
		# past each copy of `test` and its `JumpIfFalse` it lands on.
		final_target = |test, target| {
			var $place = target
			var $looking = True
			while $looking {
				match (equality_at(instructions, $place), instructions.get($place + 3)) {
					(Ok(found), Ok(JumpIfFalse(skip))) if found == test => {
						$place = $place + 4 + skip
					}
					_ => {
						$looking = False
					}
				}
			}
			$place
		}
		threaded = instructions.map_with_index(
			|instruction, at|
				match instruction {
					JumpIfFalse(skip) if alone(at) =>
						match equality_at(instructions, at - 3) {
							Ok(test) => JumpIfFalse(final_target(test, at + 1 + skip) - at - 1)
							Err(NoTest) => instruction
						}
					_ => instruction
				},
		)
		{ ..code, ops: threaded }
	}
}

## One operand of an equality: a slot's load or a number's bits.
TestSide : [Slot(U64), Number(U64)]

## An equality: its operator and its two operands, in order.
Test : {
	operator : [Equal, NotEqual],
	left : TestSide,
	right : TestSide,
}

## The operand an instruction pushes, when it is one an equality here takes.
operand_of : Bytecode.Op -> Try(TestSide, [NoOperand])
operand_of = |instruction|
	match instruction {
		LoadLocal(slot) => Ok(Slot(slot))
		PushNumber(number) => Ok(Number(number.to_bits()))
		_ => Err(NoOperand)
	}

## The equality whose three instructions start at `at`.
equality_at : List(Bytecode.Op), U64 -> Try(Test, [NoTest])
equality_at = |instructions, at| {
	operator = match instructions.get(at + 2) {
		Ok(Binary(StrictEqual, _)) => Equal
		Ok(Binary(StrictNotEqual, _)) => NotEqual
		_ => return Err(NoTest)
	}
	match (instructions.get(at), instructions.get(at + 1)) {
		(Ok(first), Ok(second)) =>
			match (operand_of(first), operand_of(second)) {
				(Ok(left), Ok(right)) => Ok({ operator, left, right })
				_ => Err(NoTest)
			}
		_ => Err(NoTest)
	}
}
