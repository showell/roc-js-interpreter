## This module inlines small leaf functions into the loops that call them,
## in the bytecode, before anything is lowered. At a direct call it takes
## out the load of the function and puts in its place, at the call, the
## callee's own instructions: each argument set into a slot of its own,
## the callee's slots appended to the caller's frame, each `return` a jump
## to the instruction after the call, with the result on the stack where
## the call's result would be (through a slot of its own when two `return`s
## or more meet there: `leaf_body`). The lowering then walks the inlined body as
## any of the caller's own code, so it sees this call's exact argument
## kinds (an inlined `step(run, op)` sees `op` as an `Integer` of 0 to 3),
## and the call's pushes, frame and saves are gone.
##
## **THE BUDGET.** A site is inlined only when every rule holds, so the
## code grows by little and never in a cascade:
##
## - the callee is a leaf: every instruction is one of a short list of
##   loads, stores, operators and jumps (`leaf_effect`), so it calls no
##   function of the program, has no loop, and recursion can't be inlined;
## - the callee has at most `most_leaf_instructions` instructions that some way
##   reaches;
## - the call is inside a loop of the caller, or the callee is a
##   constructor (below);
## - the caller grows, from all of its inlined sites together, by at most
##   the larger of `most_growth_percent` of its own count of instructions
##   and `least_growth_instructions`, and never by more than
##   `most_growth_instructions`;
## - a callee of at most `always_leaf_instructions` is inlined past the
##   first of those two growth limits, though never past the second.
##
## **CONSTRUCTORS.** A leaf may also build one object and return it, as
## rocco's `vec3Add(a, b)` returns `{ x: a.x + b.x, ... }`: its reached
## code a straight run (no jump), with exactly one `NewObject`, whose
## literal ObjectLiterals builds in line (known keys, each new and no
## index), taken by the `return`, and property reads (`GetProperty`) among
## its other instructions (`body_effect`, `is_constructor`). A body that
## holds a `NewObject`, a `SetField` or a `GetProperty` and isn't so is
## declined by the leaf rule, so a leaf that only reads properties
## (`vec3Dot`) is left as it was. The literal's instructions are placed as
## they are, so the caller builds the same object: ObjectLiterals reads the
## literal in the caller as in the callee (the instruction after the call
## ends it, as the `return` did), each key stored at the place its order
## gives it, the same shape a call would have returned. A property read runs
## no program code (the language has no getters), and its stops are node's
## wherever it sits. A constructor is inlined at a call outside a loop too:
## the call's pushes, frame and saves go, and the object it makes becomes a
## site of the caller's, which Escapes.roc can then find local or passed
## down rather than returned (what scalar replacement would take next).
## The size and growth limits are the same for every site.
##
## The numbers are V8's inlining limits (`--max-inlined-bytecode-size` and
## its kin), scaled to our instructions: nibble's `step` is 75 of V8's
## bytecode bytes and 44 of ours, so one of ours is about 1.7 of V8's bytes.
##
## **WHEN IN DOUBT, NO INLINING.** A program with a `try` anywhere is left
## as it is (a throw lands with every variable a value). So is a callee
## that captures anything but numbers held for good (`constant_numbers`,
## read here as the number), whose entry makes a cell, whose arguments are
## packed, whose count of parameters isn't the call's, or one of whose
## `return`s leaves more than the result on its stack. So is a call whose
## arguments are made by anything but a straight run of the instructions
## `window_effect` knows, or whose run another jump of the caller lands in.
## The callee's own code stays in the program, so its other calls and its
## uses as a value are as before. The lowering is handed the inlined
## program first, and the program as it was when that one is refused
## (`Lowering.program_items`), so inlining can only take code to the fast
## way, never refuse a program.
##
## Frames: an inlined body takes no frame, and only leaves are inlined, so
## how deep a recursion goes before node's `RangeError` is unchanged.
##
## **THE REMARKS.** Each call site whose callee the walk knows (a load of a
## slot holding a function known before the program runs, the load found by
## a straight run of arguments) gets one remark (Remarks.roc), from the rule
## that decided it, in the order the rules are tried: applied
## `WithinShare` or `SmallLeaf`, with the body's growth against what the
## caller's limit had left as its `budget`; declined by the leaf rule, the
## callee's size (its reached instructions against
## `most_leaf_instructions`), the loop rule, a call of the caller itself, or
## the growth's share or cap; missed by each rule of "when in doubt". Its
## place is the call's in the program the lowering is handed: the inlined
## program's (an applied site's place is where its body starts), or the
## program's as it was, where an applied site is missed
## `InlinedProgramRefused` (`Inlined`'s `plain_remarks`). A call whose
## callee the walk can't find (an argument made by an instruction
## `window_effect` doesn't know, or a load of no function known before the
## program runs) is missed `CalleeNotFound`, its callee `Unfound`, so a
## call the walk loses is seen; a call of a builtin or of a name kava
## reserves (`divTrunc`) gets none, since it calls no function of the
## program. `saved` is 0: the bytecode doesn't say what a call costs.
import js.Bytecode
import js.Successors
import KnownFunctions
import LoweringBasics
import ObjectLiterals
import Remarks

Inlining :: [].{

	## A program with its sites inlined, how many sites, how many
	## instructions their bodies placed (each body's, and a set a parameter),
	## and each site's remark (the header's "THE REMARKS"): placed in the
	## inlined program (`remarks`), and in the program as it was
	## (`plain_remarks`), for the lowering to take the one whose code it is.
	Inlined : {
		program : Bytecode.Program,
		sites : U64,
		instructions : U64,
		remarks : List(Remarks.Remark),
		plain_remarks : List(Remarks.Remark),
		parameters : List(LoweringBasics.InlinedParameter),
	}

	## The program with each site the budget allows inlined.
	inlined_program : Bytecode.Program -> Inlining.Inlined
	inlined_program = |program| {
		unchanged = {
			program,
			sites: 0,
			instructions: 0,
			remarks: [],
			plain_remarks: [],
			parameters: [],
		}
		makers = match KnownFunctions.makers_of(program) {
			Ok(found) => found
			Err(_) => return unchanged
		}
		known = {
			program,
			makers,
			statics: KnownFunctions.statics_of(program, makers),
		}
		# A program with a `try` is left as it is; its sites are only remarked.
		trying = program.codes.any(has_try)
		var $codes = []
		var $sites = 0
		var $instructions = 0
		var $remarks = []
		var $plain_remarks = []
		var $parameters = []
		for index in 0..<program.codes.len() {
			code = program.codes.get(index) ?? crash "Inlining.inlined_program: a code's index"
			done = code_inlined(known, { code, index, trying })
			$codes = $codes.append(done.code)
			$sites = $sites + done.sites
			$instructions = $instructions + done.instructions
			$remarks = $remarks.concat(done.remarks)
			$plain_remarks = $plain_remarks.concat(done.plain_remarks)
			$parameters = $parameters.concat(done.parameters)
		}
		if trying {
			return { ..unchanged, remarks: $remarks, plain_remarks: $plain_remarks }
		}
		{
			program: { ..program, codes: $codes },
			sites: $sites,
			instructions: $instructions,
			remarks: $remarks,
			plain_remarks: $plain_remarks,
			parameters: $parameters,
		}
	}

	## The most instructions a callee may have for its calls to be inlined:
	## V8's 460-byte callee is about 250 of ours; a quarter of it, since we
	## inline at every loop site with no count of how often it runs.
	most_leaf_instructions : U64
	most_leaf_instructions = 64

	## How much a caller may grow from its inlined sites, in hundredths of its
	## own count of instructions: a large caller's share, which V8's
	## absolute budgets don't scale.
	most_growth_percent : U64
	most_growth_percent = 25

	## The growth any caller may take whatever its size, one leaf of the
	## largest: V8's budgets are per function, not a ratio, so a small caller
	## may take a leaf about its own size.
	least_growth_instructions : U64
	least_growth_instructions = 64

	## The most a caller may grow, however large it is: V8's 920 bytes
	## inlined into one function are about 540 of ours; about half of it.
	most_growth_instructions : U64
	most_growth_instructions = 256

	## A callee this small is inlined past the caller's share, within
	## `most_growth_instructions`: V8's 27-byte small function, about 16 of ours.
	always_leaf_instructions : U64
	always_leaf_instructions = 16
}

## How an instruction moves the stack: what it takes from the top, and what
## it leaves there.
Effect : { taken : U64, given : U64 }

## A leaf's body, ready to be placed: its instructions, each jump's target a
## place in the body (its length the place after its last), how many of the
## leaf's own instructions some way reaches, its frame, and where its
## result crosses the meeting at its end: the slot of its frame its
## `return`s set and its end loads (`Slot`), or the stack (`OnStack`).
Body : {
	instructions : List(Placed),
	reached : U64,
	parameters : U64,
	frame_size : U64,
	constructs : Bool,
	result : [Slot(U64), OnStack],
}

## An instruction and, for a jump, the place it goes to, in the coordinates
## of the list it sits in.
Placed : { instruction : Bytecode.Op, target : [Toward(U64), Nowhere] }

## A site chosen: the place of the instruction that loads the callee, the
## call's place, the slot of the caller's frame where the callee's start,
## the callee's code and its body.
InlineSite : {
	load : U64,
	call : U64,
	base : U64,
	callee : U64,
	body : Body,
}

## An inlining's outcome (Remarks.roc's `Inlining` act).
InliningOutcome : Remarks.Outcome(
	Remarks.InliningApplied,
	Remarks.InliningDeclined,
	Remarks.InliningMissed,
)

## A site's outcome when it isn't inlined, and the budget its rule weighed.
Refusal : { outcome : InliningOutcome, budget : Remarks.Budget }

## What a site came to: the call's place in the code as it was, its callee,
## where in the JavaScript it is, its outcome and the budget weighed.
Seen : {
	call : U64,
	callee : [Callee(U64), Unfound],
	source : Remarks.Source,
	outcome : InliningOutcome,
	budget : Remarks.Budget,
}

## A site's remark, at `place` of function `function`'s code.
site_remark : {
	function : U64,
	place : U64,
	seen : Seen,
} -> Remarks.Remark
site_remark = |{ function, place, seen }| {
	place: {
		function,
		at: Instruction(place),
		source: seen.source,
		inlined: Direct,
	},
	act: Inlining({ callee: seen.callee, outcome: seen.outcome }),
	saved: 0,
	budget: seen.budget,
	count: Uncounted,
}

## A site's outcome in the program as it was, which the lowering takes when
## it refuses the inlined one.
plain_outcome : InliningOutcome -> InliningOutcome
plain_outcome = |outcome|
	match outcome {
		Applied(_) => Missed(InlinedProgramRefused)
		_ => outcome
	}

has_try : Bytecode.Code -> Bool
has_try = |code|
	code.ops.any(
		|instruction|
			match instruction {
				EnterTry(_) | LeaveTry | Rethrow => True
				_ => False
			},
	)

## One code with the sites the budget allows inlined, how many, and each
## site's remark; with `trying` (a program with a `try`), none inlined and
## each site missed `ProgramHasTry`.
code_inlined : LoweringBasics.Known,
{
	code : Bytecode.Code,
	index : U64,
	trying : Bool,
} -> {
	code : Bytecode.Code,
	sites : U64,
	instructions : U64,
	remarks : List(Remarks.Remark),
	plain_remarks : List(Remarks.Remark),
	parameters : List(LoweringBasics.InlinedParameter),
}
code_inlined = |known, { code, index, trying }| {
	quarter = code.ops.len() * Inlining.most_growth_percent // 100
	floored = U64.max(quarter, Inlining.least_growth_instructions)
	share = U64.min(floored, Inlining.most_growth_instructions)
	var $chosen = []
	var $seen = []
	var $grown = 0
	var $frame = code.frame_size
	for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
		match instruction {
			Call({ count, written: _, at: written_at }) => {
				seen = |callee, { outcome, budget }| {
					call: at,
					callee,
					source: At(written_at),
					outcome: if trying {
						Missed(ProgramHasTry)
					} else {
						outcome
					},
					budget: if trying {
						NoBudget
					} else {
						budget
					},
				}
				match site_at(known, { code, index, call: at, count }) {
					Ok({ load, made, looped }) =>
						if trying {
							$seen = $seen.append(
								seen(
									Callee(made),
									{ outcome: Missed(ProgramHasTry), budget: NoBudget },
								),
							)
						} else {
							# Outside a loop, only a constructor is inlined; any
							# other callee is declined by the loop rule, whatever
							# the leaf rule would say of it.
							weighed = match leaf_body(known, { made, count }) {
								Ok(body) if !looped and !body.constructs => Err(
									NotLeaf({ outcome: Declined(CallNotInLoop), budget: NoBudget }),
								)
								Ok(body) => Ok(body)
								Err(_) if !looped => Err(
									NotLeaf({ outcome: Declined(CallNotInLoop), budget: NoBudget }),
								)
								Err(refusal) => Err(refusal)
							}
							match weighed {
								Ok(body) => {
									growth = body.instructions.len() + body.parameters
									limit = if body.reached <= Inlining.always_leaf_instructions {
										Inlining.most_growth_instructions
									} else {
										share
									}
									room = if $grown >= limit {
										0
									} else {
										limit - $grown
									}
									budget = Budget({ used: growth, most: room })
									if $grown + growth <= limit {
										how = if $grown + growth > share {
											SmallLeaf
										} else {
											WithinShare
										}
										$seen = $seen.append(
											seen(Callee(made), { outcome: Applied(how), budget }),
										)
										$chosen = $chosen.append({
											load,
											call: at,
											base: $frame,
											callee: made,
											body,
										})
										$frame = $frame + body.frame_size
										$grown = $grown + growth
									} else {
										over = if limit == Inlining.most_growth_instructions {
											OverGrowthCap
										} else {
											OverGrowthShare
										}
										$seen = $seen.append(
											seen(Callee(made), { outcome: Declined(over), budget }),
										)
									}
								}
								Err(NotLeaf(refusal)) => {
									$seen = $seen.append(seen(Callee(made), refusal))
								}
							}
						}
					Err(Refused({ made, outcome })) => {
						$seen = $seen.append(seen(Callee(made), { outcome, budget: NoBudget }))
					}
					Err(Unfound) => {
						$seen = $seen.append(
							seen(Unfound, { outcome: Missed(CalleeNotFound), budget: NoBudget }),
						)
					}
					Err(Builtin) => {}
				}
			}
			_ => {}
		}
	}
	plain_remarks = $seen.map(
		|one| site_remark({
			function: index,
			place: one.call,
			seen: { ..one, outcome: plain_outcome(one.outcome) },
		}),
	)
	if $chosen.is_empty() {
		return {
			code,
			sites: 0,
			instructions: 0,
			remarks: plain_remarks,
			plain_remarks,
			parameters: [],
		}
	}
	placed = placed_instructions(code, $chosen)
	remarks = $seen.map(
		|one| {
			place = placed.starts.get(one.call) ?? crash "Inlining.code_inlined: a call's new place"
			site_remark({ function: index, place, seen: one })
		},
	)
	{
		code: { ..code, ops: placed.instructions, frame_size: $frame },
		sites: $chosen.len(),
		instructions: $grown,
		remarks,
		plain_remarks,
		parameters: sites_parameters(index, $chosen),
	}
}

## Each chosen site's parameters, by the slots of the caller's frame they
## took (`LoweringBasics.InlinedParameter`).
sites_parameters : U64, List(InlineSite) -> List(LoweringBasics.InlinedParameter)
sites_parameters = |index, sites| {
	var $parameters = []
	for site in sites {
		for parameter in 0..<site.body.parameters {
			$parameters = $parameters.append({
				code: index,
				slot: site.base + parameter,
				callee: site.callee,
				parameter,
			})
		}
	}
	$parameters
}

## The caller's instructions with each chosen site's load taken out and its
## call made the callee's body, its slots from the site's `base` on, and
## where each old place starts among them.
placed_instructions : Bytecode.Code,
List(InlineSite) -> {
	instructions : List(Bytecode.Op),
	starts : List(U64),
}
placed_instructions = |code, sites| {
	# Each instruction placed, a caller's jump's target still its old place,
	# and where each of the caller's old places starts.
	var $out = []
	var $starts = []
	for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
		$starts = $starts.append($out.len())
		match sites.find_first(|site| site.load == at) {
			Ok(_) => {}
			Err(_) =>
				match sites.find_first(|site| site.call == at) {
					Ok(site) => {
						# The arguments are on the stack, the last on top.
						var $parameter = site.body.parameters
						while $parameter > 0 {
							$parameter = $parameter - 1
							$out = $out.append({
								instruction: SetLocal(site.base + $parameter),
								target: Nowhere,
							})
						}
						first = $out.len()
						# A result that crosses the end's meeting in a slot, when the
						# caller's next instruction stores it to a slot of its own,
						# crosses in that slot instead (`result_slot`).
						into = result_slot(site.body.result, code.ops.get(at + 1))
						for placed in site.body.instructions {
							moved = slot_renamed(
								slots_moved(placed.instruction, site.base),
								{
									from: into.from + site.base,
									to: into.to,
									renamed: into.renamed,
								},
							)
							target = match placed.target {
								Toward(place) => New(first + place)
								Nowhere => Nowhere
							}
							$out = $out.append({ instruction: moved, target })
						}
					}
					Err(_) => {
						target = match Successors.target_of(Successors.of(instruction, at)) {
							Ok(old) => Old(old)
							Err(NoJump) => Nowhere
						}
						$out = $out.append({ instruction, target })
					}
				}
		}
	}
	$starts = $starts.append($out.len())
	starts = $starts
	instructions = $out.map_with_index(
		|placed, at|
			match placed.target {
				Old(old) => {
					target =
						$starts.get(old)
							?? crash "Inlining.placed_instructions: a jump's old target"
					jump_with_target(placed.instruction, { at, target })
				}
				New(target) => jump_with_target(placed.instruction, { at, target })
				Nowhere => placed.instruction
			},
	)
	{ instructions, starts }
}

## Where an inlined body's result crosses its end's meeting: the caller's
## slot `to` in place of the body's own slot `from` (`renamed`), when the
## body's result crosses in a slot and the instruction after the call (`next`)
## stores the result to the caller's slot `to`. The body sets its result
## slot only at a `return`, just before it jumps to the end or falls there,
## and loads it only at the end, and the callee's code names none of the
## caller's slots, so the caller's slot, which that store sets to the same
## value next anyway, changes only where nothing of the body reads it.
result_slot : [Slot(U64), OnStack],
Try(Bytecode.Op, _) -> {
	from : U64,
	to : U64,
	renamed : Bool,
}
result_slot = |result, next|
	match (result, next) {
		(Slot(from), Ok(StoreLocal(to)))
		| (Slot(from), Ok(SetLocal(to))) => { from, to, renamed: True }
		_ => {
			from: 0,
			to: 0,
			renamed: False,
		}
	}

## The instruction with its load or set of the slot `from` made one of `to`,
## when `renamed`.
slot_renamed : Bytecode.Op,
{
	from : U64,
	to : U64,
	renamed : Bool,
} -> Bytecode.Op
slot_renamed = |instruction, { from, to, renamed }|
	match instruction {
		LoadLocal(slot) if renamed and slot == from => LoadLocal(to)
		SetLocal(slot) if renamed and slot == from => SetLocal(to)
		_ => instruction
	}

## The instruction with each slot it names moved up by `base`.
slots_moved : Bytecode.Op, U64 -> Bytecode.Op
slots_moved = |instruction, base|
	match instruction {
		LoadLocal(slot) => LoadLocal(base + slot)
		StoreLocal(slot) => StoreLocal(base + slot)
		SetLocal(slot) => SetLocal(base + slot)
		UpdateLocal({ slot, step }) => UpdateLocal({ slot: base + slot, step })
		_ => instruction
	}

## The instruction that loads the function a direct call at `call` calls,
## and that function's code: a load of a slot holding a function known
## before the program runs, then a straight run of instructions that leaves
## the call's `count` arguments on top of it, which no other jump lands in,
## and whether it sits inside a loop. Once the load is found and its
## function known, a rule that refuses the site says which (`Refused`);
## before then, `Builtin` for a load of a builtin or of a name declared
## nowhere (kava's `divTrunc`, which calls no function of the program), and
## `Unfound` for any other: a run of arguments the walk doesn't know, or a
## load of no function known before the program runs.
site_at : LoweringBasics.Known,
{
	code : Bytecode.Code,
	index : U64,
	call : U64,
	count : U64,
} -> Try(
	FoundSite,
	[
		Builtin,
		Unfound,
		Refused({ made : U64, outcome : InliningOutcome }),
	],
)
site_at = |known, { code, index, call, count }| {
	# Walk back from the call until the run from here on leaves `count`
	# values: the first such place is where the arguments start, since the
	# instruction before them pushes, and a run that started later would
	# take from below its start. A call of no arguments has none: its load
	# is the instruction before it.
	var $at = call
	var $left = 0
	var $looking = count > 0
	while $looking {
		if $at == 0 {
			return Err(Unfound)
		}
		$at = $at - 1
		instruction = code.ops.get($at) ?? crash "Inlining.site_at: a place before the call"
		effect = match window_effect(instruction) {
			Ok(known_effect) => known_effect
			Err(Unknown) => return Err(Unfound)
		}
		$left = $left + effect.given.to_i64_wrap() - effect.taken.to_i64_wrap()
		if $left == count.to_i64_wrap() {
			$looking = False
		}
	}
	if $at == 0 {
		return Err(Unfound)
	}
	load = $at - 1
	slot = match code.ops.get(load) {
		Ok(LoadLocal(held)) => held
		Ok(
			LoadBoxed(
				{
					slot: held,
					name: _,
					at: _,
				},
			),
		) => held
		Ok(LoadBuiltin(_)) | Ok(MissingName(_)) => return Err(Builtin)
		_ => return Err(Unfound)
	}
	made = match KnownFunctions.held_function(known, { code: index, slot }) {
		Ok(found) => found
		_ => return Err(Unfound)
	}
	refused = |outcome| Err(Refused({ made, outcome }))
	# Each instruction of the run must find what it takes above the load.
	var $depth = 0
	for place in $at..<call {
		instruction = code.ops.get(place) ?? crash "Inlining.site_at: a place in the run"
		effect = window_effect(instruction) ?? crash "Inlining.site_at: a known effect"
		if effect.taken > $depth {
			return refused(Missed(ArgumentsNotStraight))
		}
		$depth = $depth - effect.taken + effect.given
	}
	if $depth != count {
		return refused(Missed(ArgumentsNotStraight))
	}
	landed = code.ops.map_with_index(|instruction, at| (instruction, at)).any(
		|(instruction, at)|
			match Successors.target_of(Successors.of(instruction, at)) {
				Ok(target) => target > load and target <= call
				Err(NoJump) => False
			},
	)
	looped = code.ops.map_with_index(|instruction, at| (instruction, at)).any(
		|(instruction, at)|
			match instruction {
				Loop(back) => at > call and at + 1 - back <= load
				_ => False
			},
	)
	if landed {
		return refused(Missed(JumpIntoArguments))
	}
	# A call outside a loop is weighed by its callee (`code_inlined`); a
	# call of the caller itself is no constructor, so it is declined there.
	if looped and made == index {
		return refused(Declined(CallsItself))
	}
	Ok({ load, made, looped })
}

## A site `site_at` found: the place of the load of its callee, the callee,
## and whether the call sits inside a loop.
FoundSite : {
	load : U64,
	made : U64,
	looped : Bool,
}

## A leaf's body, placed from its own place 0: each instruction some way
## reaches, each captured number read as the number, each `return` a jump
## to the place after the body (and the last, which falls there, left out).
## When a `return` other than the last jumps there, two ways meet at the
## end, and the result crosses that meeting in a slot, not on the stack:
## each `return` sets it into the slot past the callee's frame (and jumps,
## but the last), and the body ends with its load. The lowering carries an
## `Integer` across a meeting in a slot (two meet as the `Integer` of both
## ranges) but never on the stack (x86/README.md, "Where two ways meet"),
## so an inlined `step` whose every `return` is an `Integer` gives one.
## Not a leaf says which rule refused it, a call of `count` arguments to a
## callee of another count of parameters among them.
leaf_body : LoweringBasics.Known, { made : U64, count : U64 } -> Try(Body, [NotLeaf(Refusal)])
leaf_body = |known, { made, count }| {
	code = known.program.codes.get(made) ?? crash "Inlining.leaf_body: a code"
	refused = |outcome| Err(NotLeaf({ outcome, budget: NoBudget }))
	parameters = match code.arguments {
		Each(taken) => taken
		Packed(_) => return refused(Missed(ArgumentsPacked))
	}
	if parameters != count {
		return refused(Missed(ParameterCountDiffers))
	}
	numbers = KnownFunctions.constant_numbers(known, made)
	if code.entry.any(
		|step| match step {
			CapturedBox(_) => False
			_ => True
		},
	) {
		return refused(Missed(CalleeMakesCell))
	}
	depths = match reached_depths(code) {
		Ok(found) => found
		Err(Uneven(outcome)) => return refused(outcome)
	}
	kept = depths.map_with_index(
		|
			depth,
			at,
		| (depth, at),
	).keep_if(|(depth, _)| depth != Unreached).map(|(_, at)| at)
	# A constructor's own instructions (`body_effect`): a literal's two, or a
	# property read.
	constructs = kept.any(
		|at|
			match code.ops.get(at) {
				Ok(NewObject) | Ok(SetField(_)) | Ok(GetProperty(_, _)) => True
				_ => False
			},
	)
	if constructs and !is_constructor(code.ops, kept) {
		return refused(Declined(CalleeNotLeaf))
	}
	if kept.len() > Inlining.most_leaf_instructions {
		return Err(
			NotLeaf({
				outcome: Declined(CalleeTooBig),
				budget: Budget({ used: kept.len(), most: Inlining.most_leaf_instructions }),
			}),
		)
	}
	# The last `return` falls to the end; any other is a jump there.
	last_return = match kept.last() {
		Ok(at) =>
			match code.ops.get(at) {
				Ok(Return) => Ok(at)
				_ => Err(NoReturn)
			}
		Err(_) => Err(NoReturn)
	}
	is_return = |at|
		match code.ops.get(at) {
			Ok(Return) => True
			_ => False
		}
	# Two ways or more meet at the end when a `return` other than the last
	# jumps there: then each `return` sets the result into a slot of its own,
	# past the callee's frame, and the end loads it.
	meets = kept.any(|at| is_return(at) and last_return != Ok(at))
	result = code.frame_size
	# How many instructions each kept place becomes.
	width = |at|
		if is_return(at) {
			match (meets, last_return == Ok(at)) {
				(True, True) => 1
				(True, False) => 2
				(False, True) => 0
				(False, False) => 1
			}
		} else {
			1
		}
	var $starts = []
	var $placed_count = 0
	for at in kept {
		$starts = $starts.append($placed_count)
		$placed_count = $placed_count + width(at)
	}
	starts = $starts
	end = $placed_count
	placed_at = |old|
		match kept.find_first_index(|at| at == old) {
			Ok(index) => starts.get(index) ?? crash "Inlining.leaf_body: a kept place's start"
			Err(_) => crash "Inlining.leaf_body: a jump to a place no way reaches"
		}
	var $instructions = []
	for at in kept {
		instruction = code.ops.get(at) ?? crash "Inlining.leaf_body: a kept place"
		set = { instruction: SetLocal(result), target: Nowhere }
		to_end = { instruction: Jump(0), target: Toward(end) }
		placed = match instruction {
			Return =>
				match (meets, last_return == Ok(at)) {
					(True, True) => [set]
					(True, False) => [set, to_end]
					(False, True) => []
					(False, False) => [to_end]
				}
			LoadBoxed({ slot, name: _, at: _ }) =>
				match numbers.get(slot) {
					Ok(number) => [{ instruction: PushNumber(number), target: Nowhere }]
					Err(_) => return refused(Missed(CalleeCaptures))
				}
			_ =>
				match Successors.target_of(Successors.of(instruction, at)) {
					Ok(target) => [{ instruction, target: Toward(placed_at(target)) }]
					Err(NoJump) => [{ instruction: instruction, target: Nowhere }]
				}
		}
		$instructions = $instructions.concat(placed)
	}
	if meets {
		Ok({
			instructions: $instructions.append({ instruction: LoadLocal(result), target: Nowhere }),
			reached: kept.len(),
			parameters,
			frame_size: code.frame_size + 1,
			constructs,
			result: Slot(result),
		})
	} else {
		Ok({
			instructions: $instructions,
			reached: kept.len(),
			parameters,
			frame_size: code.frame_size,
			constructs,
			result: OnStack,
		})
	}
}

## Whether a leaf's reached places (`kept`, in order) are a constructor's
## (the header's "CONSTRUCTORS"): a straight run with no jump, one
## `NewObject` whose literal ObjectLiterals builds in line, and that
## literal taken by the `return`.
is_constructor : List(Bytecode.Op), List(U64) -> Bool
is_constructor = |instructions, kept| {
	jumps = kept.any(
		|at|
			match instructions.get(at) {
				Ok(Jump(_)) | Ok(JumpIfFalse(_)) | Ok(SkipIfFalsy(_)) | Ok(SkipIfTruthy(_)) => True
				_ => False
			},
	)
	made = kept.keep_if(
		|at|
			match instructions.get(at) {
				Ok(NewObject) => True
				_ => False
			},
	)
	# With one literal and no jump, every `SetField` is the literal's, so
	# the instruction after the last is the one that takes the object.
	last_set = kept.keep_if(
		|at|
			match instructions.get(at) {
				Ok(SetField(_)) => True
				_ => False
			},
	).last()
	returned = match last_set {
		Ok(at) =>
			match instructions.get(at + 1) {
				Ok(Return) => True
				_ => False
			}
		Err(_) => False
	}
	match made {
		[at] if !jumps and returned =>
			match ObjectLiterals.plan_at(instructions, at) {
				InLine(_) => True
				General => False
			}
		_ => False
	}
}

## The stack's depth at each instruction of a leaf, from its entry, or
## `Unreached`; not a leaf when an instruction isn't one `leaf_effect`
## knows, takes what isn't there, two ways bring two depths, a `return`
## leaves more than its result, or a way runs past the code's end, each its
## own outcome.
reached_depths : Bytecode.Code -> Try(List([Reached(U64), Unreached]), [Uneven(InliningOutcome)])
reached_depths = |code| {
	var $depths = List.repeat(Unreached, code.ops.len())
	var $waiting = [(0, 0)]
	while !$waiting.is_empty() {
		(at, depth) = $waiting.last() ?? crash "Inlining.reached_depths: a place waiting"
		$waiting = $waiting.drop_last(1)
		match $depths.get(at) {
			Ok(Reached(before)) =>
				if before != depth {
					return Err(Uneven(Missed(DepthsDisagree)))
				}
			Ok(Unreached) => {
				$depths = $depths.set(
					at,
					Reached(depth),
				) ?? crash "Inlining.reached_depths: a place"
				instruction = code.ops.get(at) ?? crash "Inlining.reached_depths: an instruction"
				effect = match body_effect(instruction) {
					Ok(found) => found
					Err(NotLeaf) => return Err(Uneven(Declined(CalleeNotLeaf)))
				}
				if effect.taken > depth {
					return Err(Uneven(Missed(TakesBelowEntry)))
				}
				after = depth - effect.taken + effect.given
				match instruction {
					Return =>
						if depth != 1 {
							return Err(Uneven(Missed(ReturnLeavesMore)))
						}
					Jump(skip) => {
						$waiting = $waiting.append((at + 1 + skip, depth))
					}
					JumpIfFalse(skip) => {
						$waiting = $waiting.append((at + 1 + skip, after))
						$waiting = $waiting.append((at + 1, after))
					}
					SkipIfFalsy(skip) | SkipIfTruthy(skip) => {
						$waiting = $waiting.append((at + 1 + skip, depth))
						$waiting = $waiting.append((at + 1, after))
					}
					_ => {
						$waiting = $waiting.append((at + 1, after))
					}
				}
			}
			Err(_) => return Err(Uneven(Missed(RunsPastEnd)))
		}
	}
	Ok($depths)
}

## How a leaf's instruction moves the stack, for the instructions a leaf
## may hold: loads, stores, literals, operators, forward jumps and
## `return`. A jump's is its way on; a skip's kept value is the walk's.
leaf_effect : Bytecode.Op -> Try(Effect, [NotLeaf])
leaf_effect = |instruction|
	match instruction {
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined => Ok({
			taken: 0,
			given: 1,
		})
		LoadLocal(_) | LoadBoxed(_) | UpdateLocal(_) => Ok({ taken: 0, given: 1 })
		StoreLocal(_) | Unary(_, _) => Ok({ taken: 1, given: 1 })
		SetLocal(_) | Pop | JumpIfFalse(_) | SkipIfFalsy(_) | SkipIfTruthy(_) | Return => Ok({
			taken: 1,
			given: 0,
		})
		Duplicate => Ok({ taken: 1, given: 2 })
		Swap => Ok({ taken: 2, given: 2 })
		Nip | Binary(_, _) => Ok({ taken: 2, given: 1 })
		Jump(_) => Ok({ taken: 0, given: 0 })
		_ => Err(NotLeaf)
	}

## How an instruction of a leaf's body moves the stack: `leaf_effect`'s,
## and a constructor's own (`is_constructor`): `NewObject`, a literal's
## `SetField` (it takes the value and keeps the object below it) and a
## property read. `leaf_body` refuses these three in a body that isn't a
## constructor's.
body_effect : Bytecode.Op -> Try(Effect, [NotLeaf])
body_effect = |instruction|
	match instruction {
		NewObject => Ok({ taken: 0, given: 1 })
		SetField(_) => Ok({ taken: 1, given: 0 })
		GetProperty(_, _) => Ok({ taken: 1, given: 1 })
		_ => leaf_effect(instruction)
	}

## How an instruction that may make a call's arguments moves the stack:
## a leaf's straight instructions, and the builtins, names declared nowhere
## (kava's `divTrunc` and its kin, which a call after them takes), methods,
## calls, properties and array literals an argument is made of.
window_effect : Bytecode.Op -> Try(Effect, [Unknown])
window_effect = |instruction|
	match instruction {
		JumpIfFalse(_) | SkipIfFalsy(_) | SkipIfTruthy(_) | Return | Jump(_) => Err(Unknown)
		LoadBuiltin(_) | MissingName(_) => Ok({ taken: 0, given: 1 })
		MethodLookup(_, _) => Ok({ taken: 1, given: 2 })
		CallMethod(
			{ name: _, site: { count, written: _, at: _ } },
		) => Ok({ taken: count + 2, given: 1 })
		Call({ count, written: _, at: _ }) => Ok({ taken: count + 1, given: 1 })
		GetProperty(_, _) => Ok({ taken: 1, given: 1 })
		GetIndex(_) => Ok({ taken: 2, given: 1 })
		MakeArray({ count, at: _ }) => Ok({ taken: count, given: 1 })
		_ =>
			match leaf_effect(instruction) {
				Ok(effect) => Ok(effect)
				Err(NotLeaf) => Err(Unknown)
			}
	}

## The jump at `at` aimed at `target`.
jump_with_target : Bytecode.Op, { at : U64, target : U64 } -> Bytecode.Op
jump_with_target = |instruction, { at, target }| {
	match instruction {
		Loop(_) => Loop(at + 1 - target)
		_ => forward_jump_with_skip(instruction, target - (at + 1))
	}
}

## The forward jump made a skip of `ahead` instructions.
forward_jump_with_skip : Bytecode.Op, U64 -> Bytecode.Op
forward_jump_with_skip = |instruction, ahead|
	match instruction {
		Jump(_) => Jump(ahead)
		JumpIfFalse(_) => JumpIfFalse(ahead)
		SkipIfFalsy(_) => SkipIfFalsy(ahead)
		SkipIfTruthy(_) => SkipIfTruthy(ahead)
		SkipIfDefined(_) => SkipIfDefined(ahead)
		SkipIfNotUndefined(_) => SkipIfNotUndefined(ahead)
		JumpIfSame(_) => JumpIfSame(ahead)
		ShortIfNullish(_) => ShortIfNullish(ahead)
		IterNext({ slot, exit: _ }) => IterNext({ slot, exit: ahead })
		EnterTry({ handler: _, kind }) => EnterTry({ handler: ahead, kind })
		_ => crash "Inlining.forward_jump_with_skip: an instruction that is no forward jump"
	}

## An inlined body's instructions placed at `base` with its result slot renamed as
## `result_slot` says for the caller's `next` instruction, for the expects.
renamed_body : List(Bytecode.Op),
{
	result : [Slot(U64), OnStack],
	base : U64,
	next : Bytecode.Op,
} -> List(Bytecode.Op)
renamed_body = |instructions, { result, base, next }| {
	into = result_slot(result, Ok(next))
	instructions.map(
		|instruction| slot_renamed(
			slots_moved(instruction, base),
			{
				from: into.from + base,
				to: into.to,
				renamed: into.renamed,
			},
		),
	)
}

## A body whose two `return`s meet at its end in its slot 2, placed at slot
## 10, followed by the caller's store to its slot 4: each `return` sets slot
## 4 and the end loads slot 4; the parameter's slot (10) is left alone.
expect {
	body = [
		Bytecode.Op.LoadLocal(0),
		SetLocal(2),
		Jump(2),
		LoadLocal(1),
		SetLocal(2),
		LoadLocal(2),
	]
	renamed_body(
		body,
		{
			result: Slot(2),
			base: 10,
			next: StoreLocal(4),
		},
	)
		== [
			LoadLocal(10),
			SetLocal(4),
			Jump(2),
			LoadLocal(11),
			SetLocal(4),
			LoadLocal(4),
		]
		and renamed_body(
			body,
			{
				result: Slot(2),
				base: 10,
				next: SetLocal(4),
			},
		)
			== [
				LoadLocal(10),
				SetLocal(4),
				Jump(2),
				LoadLocal(11),
				SetLocal(4),
				LoadLocal(4),
			]
}

## The near misses: the caller's next instruction takes the result some
## other way (a `Pop`, a `Return`), or the result crosses on the stack: the
## body's slots are only moved by the base.
expect {
	body = [
		Bytecode.Op.LoadLocal(0),
		SetLocal(2),
		Jump(2),
		LoadLocal(1),
		SetLocal(2),
		LoadLocal(2),
	]
	moved = [
		Bytecode.Op.LoadLocal(10),
		SetLocal(12),
		Jump(2),
		LoadLocal(11),
		SetLocal(12),
		LoadLocal(12),
	]
	renamed_body(
		body,
		{
			result: Slot(2),
			base: 10,
			next: Pop,
		},
	) == moved
		and renamed_body(
			body,
			{
				result: Slot(2),
				base: 10,
				next: Return,
			},
		) == moved
		and renamed_body(
			body,
			{
				result: OnStack,
				base: 10,
				next: StoreLocal(4),
			},
		) == moved
}
