## This module threads a code's falsy skips, for both backends' lowerings:
## a `SkipIfFalsy` whose way lands on a `JumpIfFalse`, through any more
## `SkipIfFalsy`s, is made a `JumpIfFalse` to that jump's target, so an `&&`
## an `if` tests jumps once (Lowering.roc's `A && THAT AN if TESTS JUMPS
## ONCE`). A falsy value the chain skips with is the value the `if`
## tests, so the threaded jump goes where the test's own jump would.
import js.Bytecode
import js.Successors

SkipThreading :: [].{

	## The code with each `SkipIfFalsy` that comes to a `JumpIfFalse` made
	## that jump.
	threaded_code : Bytecode.Code -> Bytecode.Code
	threaded_code = |code| {
		threaded = code.ops.map_with_index(
			|instruction, at|
				match instruction {
					SkipIfFalsy(_) =>
						match falsy_target(code.ops, at) {
							Ok(target) => JumpIfFalse(target - at - 1)
							Err(NoJump) => instruction
						}
					_ => instruction
				},
		)
		{ ..code, ops: threaded }
	}
}

## Where a falsy value the `SkipIfFalsy` at `at` skips with ends up: the
## target of the `JumpIfFalse` it comes to, through any `SkipIfFalsy`
## between, or `NoJump` when it comes to anything else.
falsy_target : List(Bytecode.Op), U64 -> Try(U64, [NoJump])
falsy_target = |instructions, at| {
	var $place = at
	var $found = Err(NoJump)
	var $looking = True
	while $looking {
		skip = instructions.get($place) ?? crash "SkipThreading: a skip in the code"
		target = Successors.target_of(Successors.of(skip, $place))
		landing = target ?? crash "SkipThreading: a skip's target"
		match instructions.get(landing) {
			Ok(SkipIfFalsy(_)) => {
				$place = landing
			}
			Ok(JumpIfFalse(count)) => {
				$found = Successors.target_of(Successors.of(JumpIfFalse(count), landing))
				$looking = False
			}
			_ => {
				$looking = False
			}
		}
	}
	$found
}

## A chain of two skips to a test's jump threads both to its target; a skip
## to anything else stays.
expect {
	code = {
		ops: [
			SkipIfFalsy(1),
			Pop,
			SkipIfFalsy(1),
			Pop,
			JumpIfFalse(2),
			PushNumber(1),
			Pop,
			SkipIfFalsy(0),
			Return,
		],
		frame_size: 0,
		arguments: Each(0),
		entry: [],
		form: Ordinary,
		declarations: [],
	}
	threaded = SkipThreading.threaded_code(code).ops.map(
		|instruction|
			match instruction {
				JumpIfFalse(count) => "JumpIfFalse(${count.to_str()})"
				SkipIfFalsy(count) => "SkipIfFalsy(${count.to_str()})"
				_ => "-"
			},
	)
	threaded == [
		"JumpIfFalse(6)",
		"-",
		"JumpIfFalse(4)",
		"-",
		"JumpIfFalse(2)",
		"-",
		"-",
		"SkipIfFalsy(0)",
		"-",
	]
}
