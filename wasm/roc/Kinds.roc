## This module holds what wasm reads of the program besides kava's types
## (wasm/SPLIT.md, "The seam"): the program it lowers, as js-x86's lowering
## shapes it (its walks counted, its calls put in line), which codes that
## program never runs, and the object literals scalar replaced (the sites
## x86/roc/ScalarSites.roc decides, the rules' one home), with the object
## and array literals whose values die when their call returns
## (`is_owned`), which ownership's rule O1 frees there (LowerOwned.roc's
## `owned_sites`). Every kind it lowers by, an integer's among them, is
## kava's types' (LowerSignatures.roc's
## `typed_signatures`, LowerInstructions.roc's `is_whole_answer`,
## x86/roc/IntegerSlots.roc's `whole_locals_of`), never x86's analysis's.
##
## **NONE OF IT RUNS x86's ANALYSIS.** Each fact is found from the bytecode
## alone, by the rule js-x86's analysis (`Lowering.program_analysis_with`)
## comes to it by for a program kava types, so the module is the one that
## analysis's facts gave, byte for byte, but for the two exceptions below:
##
## - **The program** is the bytecode with each `SkipIfFalsy` that comes to a
##   `JumpIfFalse` made that jump (x86's SkipThreading.roc), its
##   walks counted (CountedWalks' `counted_array_walks`, given kava's
##   `proved`, as js-x86's is, so a walk certainly not of an array is left
##   as it was), its calls put in line (Inlining) and its walks counted
##   again: the program the analysis takes first, and keeps whenever it
##   types it. An inlined leaf whose `return`s meet at its end
##   sets each result into a slot of its own past the callee's frame and
##   loads it at the end (Inlining's `leaf_body`), so wasm's program holds
##   that set and load, as the analysis's does.
## - **NO EQUALITY IS THREADED.** The analysis's program also has each
##   `JumpIfFalse` that lands on its own equality threaded past it (x86's
##   EqualityThreading.roc); wasm's doesn't, since it reads no x86 kind that
##   the threading narrows. Such a jump lands on the second test, which
##   gives the same answer, so the module runs the same.
## - **NO LOOP IS VERSIONED.** The analysis then tried
##   Versioning (x86/roc/Versioning.roc), which needs its loops' heads'
##   kinds, and wasm lowered the versioned program when it lowered. wasm
##   lowers the unversioned one, so a program with a versioned loop has a
##   smaller module that runs the same (an exception to byte identity since
##   2026-11-30). In the bytecode a versioned loop's guard is a plain `Jump`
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
##   string's `+` is no site, which no object literal's outcome reads. The
##   strings' own facts (`owned_strings`) are a second reading, given the
##   string places the lowering's kinds find, and only its string sites are
##   kept, so every object's and array's fact is the first reading's.
import js.Bytecode
import SlotEffects
import x86.CountedWalks
import x86.Escapes
import x86.Inlining
import x86.KnownFunctions
import x86.LoweringBasics
import x86.ScalarSites
import x86.SkipThreading

Kinds :: [].{

	## What wasm reads of a compiled program (the header): the program it
	## lowers, by each code's index whether that code is reached, and the
	## places of each code's object literals ScalarSites decides.
	Facts : {
		program : Bytecode.Program,
		reached : List(Bool),
		replaceable_sites : List(List(U64)),
		owned_sites : List(List(U64)),
		# The slots the calls put in line gave their bodies' parameters
		# (Inlining's `parameters`), as js-x86's analysis reads them.
		inlined_parameters : List(LoweringBasics.InlinedParameter),
	}

	## Which walks a program's facts count. `Counted(proved)`: every walk
	## CountedWalks' `counted_array_walks` counts under kava's `proved`, which
	## leaves a walk certainly not of an array as it was. `Uncounted`: none,
	## the program js-x86 lowers when the counted one is refused.
	Walks : [Counted(LoweringBasics.Proved), Uncounted]

	## The facts of a compiled program (the header), its walks counted under
	## kava's `proved` (`LoweringBasics.unannotated` for JavaScript), or why
	## it has none: a function made at two places, whose captures would
	## differ.
	facts_of : Bytecode.Program, LoweringBasics.Proved -> Try(Kinds.Facts, Str)
	facts_of = |compiled, proved| walked_facts(compiled, Counted(proved))

	## The facts of a compiled program, its walks counted under kava's
	## `proved` or not. With none counted, it is the program js-x86's
	## lowering takes when the counted one is refused (x86/roc/Lowering.roc's
	## `inlined_lowering`): a walk of a string, which a counted step would
	## read by its UTF-16 units, steps by its characters instead.
	walked_facts : Bytecode.Program, Kinds.Walks -> Try(Kinds.Facts, Str)
	walked_facts = |compiled, walks| {
		lowered = lowered_program(compiled, walks)
		program = lowered.program
		makers = match KnownFunctions.makers_of(program) {
			Ok(found) => found
			Err(Refused(why)) => return Err(why)
		}
		known = {
			program,
			makers,
			statics: KnownFunctions.statics_of(program, makers),
		}
		sites = Escapes.sites_of({ known, states: [] })
		plans = ScalarSites.plans_of(known, sites)
		Ok({
			program,
			reached: reached_codes(known),
			replaceable_sites: plans.map(|plan| plan.sites.map(|decided| decided.site)),
			owned_sites: sites_by_code(known, sites.keep_if(is_owned)),
			inlined_parameters: lowered.parameters,
		})
	}

	## A place where the lowering's kinds make a string: a `+` with a string
	## operand (`Joined`), or a `+=` onto a slot holding strings (`Appended`,
	## its place and its slot). A template's part is a string's always.
	StringPlace : [Joined(U64), Appended(U64, U64)]

	## By each code's index, the places of its string sites whose values die
	## when the call that made them returns (`is_owned_string`), given each
	## code's string places (`StringPlace`): Escapes' sites read again with
	## those places' states, the one way it tells a string's `+` from a
	## number's.
	owned_strings : Kinds.Facts, List(List(Kinds.StringPlace)) -> List(List(U64))
	owned_strings = |facts, places| {
		program = facts.program
		makers = match KnownFunctions.makers_of(program) {
			Ok(found) => found
			Err(_) => return program.codes.map(|_| [])
		}
		known = {
			program,
			makers,
			statics: KnownFunctions.statics_of(program, makers),
		}
		states = places.map(
			|each|
				Dict.from_list(
					each.map(
						|place|
							match place {
								Joined(at) => (at, { slots: [], stack_kinds: [String] })
								Appended(at, slot) => (
									at,
									{
										slots: List.repeat(Unsure, slot).append(Ready(String)),
										stack_kinds: [],
									},
								)
							},
					),
				),
		)
		sites = Escapes.sites_of({ known, states })
		sites_by_code(known, sites.keep_if(is_owned_string))
	}

	## Whether the program never runs a code (the header's rule): it isn't
	## lowered, since its parameters have nothing to be gathered from.
	is_unreached : Kinds.Facts, U64 -> Bool
	is_unreached = |facts, index| !(facts.reached.get(index) ?? False)

}

## The program wasm lowers (the header): its skips threaded, its walks
## counted, its calls put in line and its walks counted again; with the
## slots the inlined bodies' parameters took (none when no call went in
## line).
lowered_program : Bytecode.Program,
Kinds.Walks -> {
	program : Bytecode.Program,
	parameters : List(LoweringBasics.InlinedParameter),
}
lowered_program = |compiled, walks| {
	threaded = { ..compiled, codes: compiled.codes.map(SkipThreading.threaded_code) }
	counted_of = |program|
		match walks {
			Counted(proved) => CountedWalks.counted_array_walks(program, proved)
			Uncounted => { program, walks: 0, steps: [] }
		}
	counted = counted_of(threaded)
	walked = if counted.walks > 0 {
		counted.program
	} else {
		threaded
	}
	inlining = Inlining.inlined_program(walked)
	if inlining.sites == 0 {
		return { program: walked, parameters: [] }
	}
	recounted = counted_of(inlining.program)
	program = if recounted.walks > 0 {
		recounted.program
	} else {
		inlining.program
	}
	{ program, parameters: inlining.parameters }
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
			# The slot a load puts on the stack (SlotEffects.roc). One it
			# doesn't name loads none: the lowering refuses it wherever it
			# runs, so no function it might hold is called.
			read_slot = match SlotEffects.of(instruction) {
				Ok({ loads: Loads(slot), .. }) => Ok(slot)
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

## The places of the sites given, by each code's index.
sites_by_code : LoweringBasics.Known, List(Escapes.Allocation) -> List(List(U64))
sites_by_code = |known, sites|
	known.program.codes.map_with_index(
		|_, index| sites.keep_if(|site| site.code == index).map(|site| site.at),
	)

## Whether a site's values die when the call that made them returns, so
## LowerOwned.roc's ownership frees (rule O1) may hand their blocks back there:
## an object or an array literal whose escape outcome is `Local` or
## `PassedDown`. `PassedDown(callees)` trusts each callee's summary
## (Escapes.roc's `summary_of`): a callee keeps its argument on any escape of
## its parameter's value but a merge, and the walk rules every way a value
## leaves a frame an escape, audited 2026-12-04:
## - stored into a global, another argument or anything reachable from one:
##   a top-level variable a function writes is a cell (`StoreBoxed`,
##   `Captured`), and every store into the heap (`SetProperty`, `SetIndex`,
##   `SetField`, `AppendItem`, `MakeArray`'s items) is `StoredInto`;
## - returned, or returned inside a value that holds it: `Return` is
##   `Returned`, and the holder got it by a store, `StoredInto`;
## - pushed into an older array: a `push` or an `unshift`'s argument is
##   `StoredInto` whatever the receiver;
## - passed on to a callee that keeps it: `argument_events` makes it
##   `PassedToUnknown`, and the summaries are a fixed point over every code;
##   an unknown callee, a method, a constructor or a spread is
##   `PassedToUnknown` too.
## A merge keeps nothing itself, and a merged value later returned or stored
## escapes every origin it may be, the parameter among them. So a site whose
## values are only read where they may be another value (`merged`) is still
## owned: a read hands its value to nothing, and the frees never ask which
## value a read sees. Rule O1 frees only the block the site's own local
## holds, and rule O2's proof (RemadeDead.roc) is that no other live place
## may hold it.
is_owned : Escapes.Allocation -> Bool
is_owned = |site| {
	made = site.kind == Object or site.kind == Array
	made and dies_with_call(site)
}

## Whether a string site's values die when the call that made them returns,
## by `is_owned`'s outcomes and audit. A string is printed by a method call
## (`console.log`), which Escapes rules `PassedToUnknown`, so a printed
## string is never owned.
is_owned_string : Escapes.Allocation -> Bool
is_owned_string = |site| site.kind == String and dies_with_call(site)

## `Local`, or `PassedDown` to callees that keep nothing (`is_owned`).
dies_with_call : Escapes.Allocation -> Bool
dies_with_call = |site|
	match site.outcome {
		Local | PassedDown(_) => True
		Escapes(_) => False
	}
