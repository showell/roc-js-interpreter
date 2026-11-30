## This module holds what wasm reads of the program besides kava's types
## (wasm/SPLIT.md, "The seam"): the program it lowers, as js-x86's lowering
## shapes it (its walks counted, its calls put in line), which codes that
## program never runs, and the object literals whose objects never leave
## their code (the escape facts, x86/roc/Escapes.roc), by which an object
## literal is scalar replaced. Every kind it lowers by, an integer's among
## them, is kava's types' (wasm/roc/Lower.roc's `typed_signatures`,
## `whole_locals_of` and `is_whole_answer`), never x86's.
##
## **NONE OF IT RUNS x86's ANALYSIS.** Each fact is found from the bytecode
## alone, by the rule js-x86's analysis (`Lowering.program_analysis_with`)
## comes to it by for a program kava types, so the module is the one that
## analysis's facts gave, byte for byte:
##
## - **The program** is the bytecode with each `SkipIfFalsy` that comes to a
##   `JumpIfFalse` made that jump (Lowering.roc's `threaded_skips`), its
##   walks counted (CountedWalks), its calls put in line (Inlining) and its
##   walks counted again: the program the analysis takes first, and keeps
##   whenever it types it.
## - **THE ONE EXCEPTION: NO LOOP IS VERSIONED.** The analysis then tried
##   Versioning (x86/roc/Versioning.roc), which needs its loops' heads'
##   kinds, and wasm lowered the versioned program when it lowered. wasm
##   lowers the unversioned one, so a program with a versioned loop has a
##   smaller module that runs the same (the one named exception to byte
##   identity, 2026-11-30). In the bytecode a versioned loop's guard is a plain `Jump`
##   to the generic copy; only js-x86's lowering makes it the tests, from the
##   analysis's `versions`, which wasm never read. So no way reached the fast
##   copy or its exits (every jump into the loop lands on the guard, and the
##   fast copy's own jumps stay in it or go to its exits): wasm compiled them
##   as code nothing runs.
## - **A code is reached** when it is the program's own, when it isn't known
##   before the program runs (`KnownFunctions.statics_of`: its value is made
##   as the program runs, so it may be called through it), or when some code
##   reads a slot that holds it (`KnownFunctions.held_function`), to call it
##   or to pass its value on. A code whose every call went in line is read
##   by no code, and isn't.
## - **The escape facts** are Escapes' sites, given no settled states: a
##   string's `+` is no site, which no object literal's outcome reads.
import js.Bytecode
import x86.CountedWalks
import x86.Escapes
import x86.Inlining
import x86.KnownFunctions
import x86.LoweringBasics

Kinds :: [].{

	## What wasm reads of a compiled program (the header): the program it
	## lowers, by each code's index whether that code is reached, and the
	## places of each code's object literals whose objects stay in it.
	Facts : {
		program : Bytecode.Program,
		reached : List(Bool),
		replaceable_sites : List(List(U64)),
	}

	## The facts of a compiled program (the header), or why it has none: a
	## function made at two places, whose captures would differ.
	facts_of : Bytecode.Program -> Try(Kinds.Facts, Str)
	facts_of = |compiled| {
		program = lowered_program(compiled)
		makers = match KnownFunctions.makers_of(program) {
			Ok(found) => found
			Err(Refused(why)) => return Err(why)
		}
		known = {
			program,
			makers,
			statics: KnownFunctions.statics_of(program, makers),
		}
		Ok({
			program,
			reached: reached_codes(known),
			replaceable_sites: local_objects(known),
		})
	}

	## Whether the program never runs a code (the header's rule): it isn't
	## lowered, since its parameters have nothing to be gathered from.
	is_unreached : Kinds.Facts, U64 -> Bool
	is_unreached = |facts, index| !(facts.reached.get(index) ?? False)

}

## The program wasm lowers (the header): its skips threaded, its walks
## counted, its calls put in line and its walks counted again.
lowered_program : Bytecode.Program -> Bytecode.Program
lowered_program = |compiled| {
	threaded = { ..compiled, codes: compiled.codes.map(threaded_skips) }
	counted = CountedWalks.counted_program(threaded)
	walked = if counted.walks > 0 {
		counted.program
	} else {
		threaded
	}
	inlining = Inlining.inlined_program(walked)
	if inlining.sites == 0 {
		return walked
	}
	recounted = CountedWalks.counted_program(inlining.program)
	if recounted.walks > 0 {
		recounted.program
	} else {
		inlining.program
	}
}

## A code with each `SkipIfFalsy` that comes to a `JumpIfFalse` made that
## jump, as js-x86's lowering makes it (Lowering.roc's `threaded_skips`).
threaded_skips : Bytecode.Code -> Bytecode.Code
threaded_skips = |code| {
	# Where a falsy value skipped from `at` past `skip` instructions ends
	# up: the `JumpIfFalse`'s target, through any `SkipIfFalsy` between.
	falsy_target = |at, skip| {
		var $place = at + 1 + skip
		var $found = Err(NoJump)
		var $looking = True
		while $looking {
			match code.ops.get($place) {
				Ok(SkipIfFalsy(next)) => {
					$place = $place + 1 + next
				}
				Ok(JumpIfFalse(next)) => {
					$found = Ok($place + 1 + next)
					$looking = False
				}
				_ => {
					$looking = False
				}
			}
		}
		$found
	}
	threaded = code.ops.map_with_index(
		|instruction, at|
			match instruction {
				SkipIfFalsy(skip) =>
					match falsy_target(at, skip) {
						Ok(target) => JumpIfFalse(target - at - 1)
						Err(NoJump) => instruction
					}
				_ => instruction
			},
	)
	{ ..code, ops: threaded }
}

## By each code's index, whether it is reached (the header's rule).
reached_codes : LoweringBasics.Known -> List(Bool)
reached_codes = |known| {
	program = known.program
	var $reached = program.codes.map_with_index(
		|_, index|
			index == program.main
				or (known.makers.contains(index) and !known.statics.contains(index)),
	)
	for (code, index) in program.codes.map_with_index(|code, index| (code, index)) {
		for instruction in code.ops {
			read_slot = match instruction {
				LoadLocal(slot) | PeekBoxed(slot) => Ok(slot)
				LoadBoxed({ slot, name: _, at: _ }) => Ok(slot)
				_ => Err(NoRead)
			}
			match read_slot {
				Ok(slot) =>
					match KnownFunctions.held_function(known, { code: index, slot }) {
						Ok(held) => {
							$reached =
								$reached.set(held, True) ?? crash "Kinds.reached_codes: a code"
						}
						Err(Unheld) => {}
					}
				Err(NoRead) => {}
			}
		}
	}
	$reached
}

## The object literals of each code, by its index, whose objects the escape
## facts (x86/roc/Escapes.roc) prove `Local`: no value a site makes leaves
## the code that made it, by a return, a store into the heap, a cell, a call
## or a throw. Read there, never derived: the rule has one home.
local_objects : LoweringBasics.Known -> List(List(U64))
local_objects = |known| {
	local = Escapes.sites_of({ known, states: [] }).keep_if(
		|site| site.kind == Object and site.outcome == Local,
	)
	known.program.codes.map_with_index(
		|_, index| local.keep_if(|site| site.code == index).map(|site| site.at),
	)
}
