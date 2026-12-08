## This module holds the escape facts of a program's allocation sites and the
## parameter summaries they rest on. Both backends read it for scalar
## replacement through ScalarSites.roc, which decides each site (js-x86's
## ScalarReplacement.roc, js-to-wasm's `Scalar`), and js-to-wasm for its
## frees (wasm/roc/Kinds.roc's `is_owned`). Facts.roc prints
## it in the facts dump (`f2 alloc 31 object local`), and
## `x86/cost.shale counted=1 allocs=1` joins each site with its count.
##
## **A SITE** is an instruction that makes a new value on the heap: an object
## literal's `NewObject`, an array literal's `MakeArray` or `NewArray`, a
## class's `NewInstance`, a `MakeClosure` of a code that isn't known before
## the program runs (a known one's record is read-only data, made by
## nothing), and a string's concatenation: a `TemplatePart`, and a `Binary`
## `+` or an `AppendLocal` the settled kinds say has a string operand (a
## `Value` that may be a string is no site: its count would be a guess).
##
## **THE OUTCOMES.** Each site has one (`EscapeOutcome`):
##
## - `Local`: no value it makes leaves the function that made it. It is only
##   read (its fields or items, its length, a test or an operator, which in
##   this language run no program code), kept in plain slots, and moved on
##   the stack, and every place that reads it reads it alone.
## - `PassedDown(callees)`: as `Local`, but also passed as an argument to
##   known functions whose summary says they keep no argument there, read
##   or passed on in turn under the same rule (`Summary`).
## - `Escapes(reason)`: anything else, with the first of the reasons found,
##   in `all_reasons`' order: `Returned`; `StoredInto` an object, an array or
##   a `push`; `Captured` in a cell (a boxed variable, which closures share);
##   `PassedToUnknown`, a call not known to keep it to itself (an unknown
##   callee, a method, a constructor, a spread, or a known callee whose
##   summary keeps it); `Thrown`; `Unanalyzed`, a code the walk can't follow
##   (a `try`, a jump past its end, two ways with two depths of stack).
##
## **WRITTEN IS A FACT OF ITS OWN** (`Allocation.written`): a site is
## written when any of its values' properties or items may be written (a
## store, an update, an append, `push`, `pop`, `shift` or `unshift`, or a pass
## to a known code whose summary writes it), whatever its outcome. A site
## neither written nor escaped keeps the shape it was made with for good: an
## array literal's length is its count of items (Unrolling.roc reads it).
##
## **THE ARGUMENTS** (`arguments_of`): for each code, what every direct call
## of it passes each of its parameters, by the caller and the argument's
## sources there. A code's value the walk loses (handed to anything but a
## direct call's callee or a plain move: stored, passed, returned, tested,
## met at a join with another value, or a call of another form) may be
## called some other way, so its arguments are `Unknown`; so is every code's
## when any code's walk can't be followed, since that code may call any.
##
## **MERGED IS A FACT OF ITS OWN** (`Allocation.merged`): a site is merged
## when some read of its value may see another value there (a join of two
## ways, or a parameter's). It says nothing of where the value goes, since a
## read hands it to nothing, so it is no escape and never moves the outcome:
## `s += "x"` in a loop reads `s`, the first string or the site's last, and
## the site stays `Local`. A reader that needs each read to see the site's
## value alone (scalar replacement, ScalarSites.roc's `is_replaceable`)
## reads both facts; one that asks whether a value outlives its code (wasm's
## frees, Kinds.roc's `is_owned`) reads the outcome. The facts dump prints a
## merged site that doesn't escape as it did before the split, `escapes
## merged-with-unknown` (`site_text`), so js-x86's output is unchanged.
##
## **THE WALK.** Each code is walked once its abstract states settle: every
## slot and stack place holds a `Provenance`, the sites (by their place) and
## parameters (by their index) it may be, and whether it may be any other
## value. Two ways meet by the union of each place, and a way that brings
## another depth of stack is `Unanalyzed`. After the states settle, every
## reached instruction is read once more for its events: each value it takes
## is read, stored, captured, passed, returned or thrown. `step_of` gives
## each instruction's `Move`: on each way on, what it takes from the stack
## and gives back, the slot it writes, and its events. It names every
## instruction of `Bytecode.Op`, so a new one can't go unruled.
##
## **THE SUMMARIES** (`Summary`, `summaries_of`): for each code, for each of
## its parameters, whether the code may keep the argument (any escape of the
## parameter's value, a merge being none) and whether it may
## write a property or an item of it (`written`: a store, an update, a
## method that may change it, or a pass to a code that may). They are a
## fixed point over the program's codes, from "keeps nothing, writes
## nothing": each round reads every code's events under the last round's
## summaries, and a round that changes nothing ends it. A summary changes
## only a call's events, never a way on, so each code's walk settles once
## and every round reads that settled walk. A callee is known only by the
## slot it is loaded from (`KnownFunctions.held_function`, the lowering's own
## rule for a direct call), of the `Ordinary` form (no receiver) and called
## with as many arguments as it has parameters, each its own slot (`Each`). A
## code the walk can't follow keeps and writes every parameter. `written` is
## the SAT study's "may this callee reshape an object": it lives here so
## both summaries come from one walk.
##
## **WHY IT IS SOUND.** A value leaves a function only through a way the
## frame's code makes: a return, a throw, a store into the heap (a property,
## an item, a cell), or an argument, a receiver or a `this` handed to other
## code. The walk follows every way of the code (every jump's both ways and
## every slot and stack place, by union), and every instruction that hands a
## value to the heap or to other code is ruled an escape, unless it is a
## call of a known code whose summary, a fixed point, says it keeps nothing.
## Plain slots are the frame's alone: a closure sees only cells, and a value
## put in a cell escapes there. Reads can't run code here: the language has
## no getters, setters, proxies or user conversions (`ValueRules.binary`
## reads only the heap), so a read hands the value to nothing. A `try` is
## refused (`Unanalyzed`), since a throw's landing joins states the walk
## doesn't follow. A site whose code the walk refuses escapes, and so does
## every parameter of that code, so the doubt only ever widens `Escapes`.
import js.Bytecode
import js.Compile
import js.Parser
import KnownFunctions
import LoweringBasics

Escapes :: [].{

	## What may become of the values a site makes (the header's outcomes).
	EscapeOutcome : [
		Local,
		PassedDown(List(U64)),
		Escapes(Escapes.Reason),
	]

	## Why a site's values escape (the header's outcomes).
	Reason : [
		Returned,
		StoredInto,
		Captured,
		PassedToUnknown,
		Thrown,
		Unanalyzed,
	]

	## What a site makes.
	AllocationKind : [Object, Array, Instance, Closure, String]

	## A site: its code, its place there, what it makes, its outcome,
	## whether a read of its value may see another value (the header's
	## "MERGED IS A FACT OF ITS OWN"), and whether its values may be written
	## (the header's "WRITTEN IS A FACT OF ITS OWN").
	Allocation : {
		code : U64,
		at : U64,
		kind : Escapes.AllocationKind,
		outcome : Escapes.EscapeOutcome,
		merged : Bool,
		written : Bool,
	}

	## What a code may do to each of its parameters' arguments, by index.
	Summary : { kept : List(Bool), written : List(Bool) }

	## Every site of the program, by code then place, with its outcome; each
	## code's settled states (`states`, by the code's index) give the kinds
	## that tell a string's `+` from a number's.
	sites_of : {
		known : LoweringBasics.Known,
		states : List(Dict(U64, LoweringBasics.State)),
	} -> List(Escapes.Allocation)
	sites_of = |{ known, states }| {
		kinds = known.program.codes.map_with_index(
			|code, index| {
				# A code with no settled states (none were given) types no `+`.
				settled = states.get(index) ?? Dict.empty()
				site_kinds(known, { code, states: settled })
			},
		)
		walks = settled_walks(known, kinds)
		summaries = settled_summaries(known, { kinds, walks })
		known.program.codes.map_with_index(
			|code, index| {
				found = kinds.get(index) ?? crash "Escapes.sites_of: each code's sites"
				context = {
					known,
					summaries,
					sites: found,
					code,
					index,
				}
				settled = walks.get(index) ?? crash "Escapes.sites_of: each code's walk"
				# Each site's events, gathered once rather than searched for each site.
				by_site = match walk_events(context, settled) {
					Ok(events) =>
						Ok(
							events.fold(
								Dict.empty(),
								|gathered, event|
									match event.origin {
										Site(at) => gathered.insert(
											at,
											(gathered.get(at) ?? []).append(event),
										)
										Parameter(_) => gathered
									},
							),
						)
					Err(Unknown) => Err(Unknown)
				}
				places = found.to_list().sort_with(|(one, _), (other, _)| place_order(one, other))
				places.map(
					|(at, kind)| {
						# A code the walk refuses: its sites escape, and no
						# read of theirs is known, so none is merged.
						{ outcome, merged, written } = match by_site {
							Ok(gathered) => {
								mine = gathered.get(at) ?? []
								{
									outcome: outcome_of(mine, at),
									merged: mine.any(|event| event.what == Merged),
									written: mine.any(|event| event.what == Written),
								}
							}
							Err(Unknown) => {
								outcome: Escapes(Unanalyzed),
								merged: False,
								written: True,
							}
						}
						{
							code: index,
							at,
							kind,
							outcome,
							merged,
							written,
						}
					},
				)
			},
		).join()
	}

	## Each code's walk (the header's "THE WALK"), with `sites` its places
	## whose values the walk follows (any instruction's, here, not only an
	## allocation's: LaidOut.roc follows the values kava's types prove a
	## `boolean[]`): at each reached place, every stack place's sources, the
	## top last, each the places of `sites` it may be, the parameters (by
	## index) it may be, whether it may be any other value, and the code it
	## is when it is a function the walk knows. `Unknown` for a code the
	## walk can't follow.
	sources_of : LoweringBasics.Known,
	{
		index : U64,
		sites : List(U64),
	} -> Try(Dict(U64, List(Escapes.StackSource)), [Unknown])
	sources_of = |known, { index, sites }| {
		code = known.program.codes.get(index).map_err(|_| Unknown)?
		context = {
			known,
			summaries: Dict.empty(),
			sites: Dict.from_list(sites.map(|at| (at, Array))),
			code,
			index,
		}
		{ states, entry_events: _ } = settled_walk(context)?
		Ok(states.map(|_, walk| walk.stack_values.map(source_of)))
	}

	## One direct call's argument at a parameter: the calling code, and the
	## argument's sources there (its sites are places of the caller's code).
	Given : { caller : U64, source : Escapes.StackSource }

	## Each code's arguments, by index (the header's "THE ARGUMENTS"): for
	## each of its parameters, every reached direct call's argument there.
	arguments_of : LoweringBasics.Known -> List(Try(List(List(Escapes.Given)), [Unknown]))
	arguments_of = |known| {
		codes = known.program.codes
		kinds = codes.map(|code| site_kinds(known, { code, states: Dict.empty() }))
		walks = settled_walks(known, kinds)
		unknown_all = codes.map(|_| Err(Unknown))
		var $given = codes.map(|code| List.repeat([], parameter_count(code)))
		var $lost = []
		for index in 0..<codes.len() {
			code = codes.get(index) ?? crash "Escapes.arguments_of: a code's index"
			states = match walks.get(index) ?? crash "Escapes.arguments_of: each code's walk" {
				Ok(settled) => settled.states
				Err(Unknown) => return unknown_all
			}
			sites = kinds.get(index) ?? Dict.empty()
			context = { known, summaries: Dict.empty(), sites, code, index }
			for (at, walk) in states.to_list() {
				found = match calls_seen(context, { at, walk, states }) {
					Ok(seen) => seen
					Err(Unknown) => return unknown_all
				}
				for lost in found.lost {
					$lost = $lost.append(lost)
				}
				for call in found.calls {
					parameters = $given.get(call.callee) ?? []
					if parameters.len() != call.arguments.len() {
						$lost = $lost.append(call.callee)
					} else {
						given = parameters.map2(
							call.arguments,
							|before, argument| before.append({ caller: index, source: source_of(argument) }),
						)
						$given = $given.set(call.callee, given) ?? $given
					}
				}
			}
		}
		lost = $lost
		$given.map_with_index(
			|parameters, index|
				if lost.contains(index) {
					Err(Unknown)
				} else {
					Ok(parameters)
				},
		)
	}

	## A stack place's sources, as `sources_of` gives them.
	StackSource : {
		sites : List(U64),
		parameters : List(U64),
		unknown : Bool,
		function : Try(U64, [NoCode]),
	}

	## Each code's summary (the header's "THE SUMMARIES"), by its index;
	## `kinds` are the codes' sites, by index, a code past its end having none.
	summaries_of : LoweringBasics.Known,
	List(
		Dict(U64, Escapes.AllocationKind),
	) -> Dict(U64, Escapes.Summary)
	summaries_of = |known, kinds| settled_summaries(
		known,
		{ kinds, walks: settled_walks(known, kinds) },
	)

	## An outcome's words: `local`, `passed-down to=f3,f5`, `escapes returned`.
	outcome_text : Escapes.EscapeOutcome -> Str
	outcome_text = |outcome|
		match outcome {
			Local => "local"
			PassedDown(callees) => {
				named = callees.map(|callee| "f${callee.to_str()}")
				"passed-down to=${Str.join_with(named, ",")}"
			}
			Escapes(reason) => "escapes ${reason_word(reason)}"
		}

	## A site's outcome as the facts dump words it: a merged site that doesn't
	## escape is `escapes merged-with-unknown`, its words from before merged
	## was a fact of its own (the header), so the dump is unchanged.
	site_text : Escapes.Allocation -> Str
	site_text = |site|
		match site.outcome {
			Escapes(_) => Escapes.outcome_text(site.outcome)
			_ if site.merged => "escapes merged-with-unknown"
			_ => Escapes.outcome_text(site.outcome)
		}

	## What a site makes, as a word.
	allocation_word : Escapes.AllocationKind -> Str
	allocation_word = |kind|
		match kind {
			Object => "object"
			Array => "array"
			Instance => "instance"
			Closure => "closure"
			String => "string"
		}
}

## The reasons in the order a site's first is taken.
all_reasons : List(Escapes.Reason)
all_reasons = [
	Returned,
	StoredInto,
	Captured,
	PassedToUnknown,
	Thrown,
	Unanalyzed,
]

reason_word : Escapes.Reason -> Str
reason_word = |reason|
	match reason {
		Returned => "returned"
		StoredInto => "stored-into"
		Captured => "captured"
		PassedToUnknown => "passed-to-unknown"
		Thrown => "thrown"
		Unanalyzed => "unanalyzed"
	}

## Where a value on the walk may come from: a site, by its place, or a
## parameter, by its index.
Seed : [Site(U64), Parameter(U64)]

## What a slot or stack place may hold on the walk: the origins it may be,
## and, when `unknown`, any other value too; and the code it is, when it is
## a function the walk knows.
Provenance : {
	origins : List(Seed),
	unknown : Bool,
	function : [Code(U64), NoCode],
}

## The walk's state at a place: each slot's provenance, and each stack
## place's, the top last.
Walk : { slots : List(Provenance), stack_values : List(Provenance) }

## What an instruction does with a value of one origin.
## `Merged` is a read where the value may be another (the header's "MERGED
## IS A FACT OF ITS OWN"): no escape.
Event : {
	origin : Seed,
	what : [
		Escaped(Escapes.Reason),
		PassedTo(U64),
		Written,
		Merged,
	],
}

## What an instruction takes and gives: on each of its ways on, the place it
## goes to, how many values it takes from the stack's top and the values it
## gives back there; a slot it writes; and its events.
Move : {
	ways : List(Way),
	slot : [Writes({ slot : U64, held : Provenance }), KeepsSlots],
	events : List(Event),
}

Way : {
	to : U64,
	taken : U64,
	given : List(Provenance),
}

## What one code's walk reads: the program, the summaries, the code's sites
## and the code itself, with its index.
CodeWalk : {
	known : LoweringBasics.Known,
	summaries : Dict(U64, Escapes.Summary),
	sites : Dict(U64, Escapes.AllocationKind),
	code : Bytecode.Code,
	index : U64,
}

## A value the walk knows nothing of.
plain : Provenance
plain = { origins: [], unknown: True, function: NoCode }

## A summary of `count` parameters, each kept and written or neither.
uniform_summary : U64, Bool -> Escapes.Summary
uniform_summary = |count, kept| {
	kept: List.repeat(kept, count),
	written: List.repeat(kept, count),
}

## `summaries_of`'s fixed point, over the codes' walks settled already.
settled_summaries : LoweringBasics.Known,
{
	kinds : List(Dict(U64, Escapes.AllocationKind)),
	walks : List(SettledWalk),
} -> Dict(U64, Escapes.Summary)
settled_summaries = |known, { kinds, walks }| {
	counts = known.program.codes.map_with_index(|code, index| (index, parameter_count(code)))
	start = counts.map(|(index, count)| (index, uniform_summary(count, False)))
	var $summaries = Dict.from_list(start)
	var $round = 0
	# Each round only adds to a summary, so the rounds end; the cap is a
	# guard, past which every parameter is kept and written.
	most_rounds = 2 * known.program.codes.len() + 4
	while $round < most_rounds {
		settled = summary_round({ known, kinds, walks, summaries: $summaries })
		if settled == $summaries {
			return settled
		}
		$summaries = settled
		$round = $round + 1
	}
	guarded = counts.map(|(index, count)| (index, uniform_summary(count, True)))
	Dict.from_list(guarded)
}

## Every code walked once under `summaries`: each code's summary after it.
summary_round : {
	known : LoweringBasics.Known,
	kinds : List(Dict(U64, Escapes.AllocationKind)),
	walks : List(SettledWalk),
	summaries : Dict(U64, Escapes.Summary),
} -> Dict(U64, Escapes.Summary)
summary_round = |{ known, kinds, walks, summaries }| {
	var $next = Dict.empty()
	for index in 0..<known.program.codes.len() {
		code = known.program.codes.get(index) ?? crash "Escapes.summary_round: a code's index"
		# A code past the end of `kinds` has no sites.
		sites = kinds.get(index) ?? Dict.empty()
		context = { known, summaries, sites, code, index }
		count = parameter_count(code)
		walked = walks.get(index) ?? crash "Escapes.summary_round: each code's walk"
		# A code with no parameters (the program's own, the largest) has the
		# empty summary whatever its events, so its events aren't read.
		summary =
			if count == 0 {
				uniform_summary(0, False)
			} else {
				match walk_events(context, walked) {
					Ok(events) => summary_of(events, count)
					Err(Unknown) => uniform_summary(count, True)
				}
			}
		$next = $next.insert(index, summary)
	}
	$next
}

## The sites of one code, by place, with what each makes.
site_kinds : LoweringBasics.Known,
{
	code : Bytecode.Code,
	states : Dict(U64, LoweringBasics.State),
} -> Dict(U64, Escapes.AllocationKind)
site_kinds = |known, { code, states }| {
	var $found = Dict.empty()
	for at in 0..<code.ops.len() {
		instruction = code.ops.get(at) ?? crash "Escapes.site_kinds: an instruction"
		match site_kind(known, { instruction, state: states.get(at) }) {
			Ok(made) => {
				$found = $found.insert(at, made)
			}
			Err(NoSite) => {}
		}
	}
	$found
}

## What an instruction makes, by its settled state where it has one.
site_kind : LoweringBasics.Known,
{
	instruction : Bytecode.Op,
	state : Try(LoweringBasics.State, [KeyNotFound]),
} -> Try(Escapes.AllocationKind, [NoSite])
site_kind = |known, { instruction, state }|
	match instruction {
		NewObject => Ok(Object)
		MakeArray(_) | NewArray => Ok(Array)
		NewInstance(_) => Ok(Instance)
		MakeClosure(
			{
				code: made,
				captures: _,
				definition: _,
			},
		) =>
			if known.statics.contains(made) {
				Err(NoSite)
			} else {
				Ok(Closure)
			}
		TemplatePart(_, _) => Ok(String)
		Binary(Add, _) =>
			match state {
				Ok(settled) if settled.stack_kinds.take_last(2).contains(String) => Ok(String)
				_ => Err(NoSite)
			}
		AppendLocal({ slot, at: _ }) =>
			match state {
				Ok(settled) if settled.slots.get(slot) == Ok(Ready(String)) => Ok(String)
				_ => Err(NoSite)
			}
		_ => Err(NoSite)
	}

parameter_count : Bytecode.Code -> U64
parameter_count = |code|
	match code.arguments {
		Each(count) => count
		Packed(_) => 0
	}

## A code's summary from its events.
summary_of : List(Event), U64 -> Escapes.Summary
summary_of = |events, count| {
	kept = List.repeat(False, count).map_with_index(
		|_, parameter| events.any(|event| is_kept(event, parameter)),
	)
	written = kept.map_with_index(
		|was_kept, parameter|
			was_kept or events.contains({ origin: Parameter(parameter), what: Written }),
	)
	{ kept, written }
}

## Whether an event keeps a parameter's argument: any escape (a merge is
## none).
is_kept : Event, U64 -> Bool
is_kept = |event, parameter|
	event.origin
		== Parameter(parameter)
		and match event.what {
			Escaped(_) => True
			_ => False
		}

## A site's outcome from its code's events.
outcome_of : List(Event), U64 -> Escapes.EscapeOutcome
outcome_of = |events, at| {
	mine = events.keep_if(|event| event.origin == Site(at))
	reasons = mine.keep_oks(
		|event|
			match event.what {
				Escaped(reason) => Ok(reason)
				_ => Err(NoReason)
			},
	)
	match all_reasons.find_first(|reason| reasons.contains(reason)) {
		Ok(reason) => Escapes(reason)
		Err(_) => {
			var $callees = []
			for event in mine {
				match event.what {
					PassedTo(callee) if !$callees.contains(callee) => {
						$callees = $callees.append(callee)
					}
					_ => {}
				}
			}
			if $callees.is_empty() {
				Local
			} else {
				PassedDown($callees.sort_with(place_order))
			}
		}
	}
}

## A code's walk, settled: the walk at each reached place and the events
## at its entry, or `Unknown` when the walk can't follow the code. The
## summaries change only a call's events, never a way on, so a code settles
## once and each round of the summaries reads its events again.
SettledWalk : Try({ states : Dict(U64, Walk), entry_events : List(Event) }, [Unknown])

## Every code's walk, settled, by its index.
settled_walks : LoweringBasics.Known, List(Dict(U64, Escapes.AllocationKind)) -> List(SettledWalk)
settled_walks = |known, kinds|
	known.program.codes.map_with_index(
		|code, index| {
			sites = kinds.get(index) ?? Dict.empty()
			settled_walk({
				known,
				summaries: Dict.empty(),
				sites,
				code,
				index,
			})
		},
	)

## Every reached instruction's events, under `context`'s summaries.
walk_events : CodeWalk, SettledWalk -> Try(List(Event), [Unknown])
walk_events = |context, settled| {
	{ states, entry_events } = settled?
	var $events = entry_events
	for (at, walk) in states.to_list() {
		instruction = context.code.ops.get(at) ?? crash "Escapes.walk_events: a reached place"
		move = step_of(context, { at, instruction, walk })?
		$events = $events.concat(move.events)
	}
	Ok($events)
}

## A code's walk to its fixed point (the header's "THE WALK").
settled_walk : CodeWalk -> SettledWalk
settled_walk = |context| {
	start = entry_walk(context.code)?
	var $states = Dict.empty().insert(0, start.walk)
	var $waiting = [0]
	while !$waiting.is_empty() {
		at = $waiting.last() ?? crash "Escapes.settled_walk: a place waiting"
		$waiting = $waiting.drop_last(1)
		walk = $states.get(at) ?? crash "Escapes.settled_walk: a waiting place's walk"
		for (to, after) in ways_after(context, { at, walk })? {
			match $states.get(to) {
				Ok(before) => {
					union = walk_union(before, after)?
					if union != before {
						$states = $states.insert(to, union)
						$waiting = $waiting.append(to)
					}
				}
				Err(_) => {
					$states = $states.insert(to, after)
					$waiting = $waiting.append(to)
				}
			}
		}
	}
	Ok({ states: $states, entry_events: start.events })
}

## The walk at a code's entry: each parameter its own origin, each box a
## value the walk knows nothing of, and a boxed parameter captured.
entry_walk : Bytecode.Code -> Try({ walk : Walk, events : List(Event) }, [Unknown])
entry_walk = |code| {
	count = parameter_count(code)
	var $slots = List.repeat(plain, code.frame_size)
	if count > code.frame_size {
		return Err(Unknown)
	}
	for parameter in 0..<count {
		# Its argument, which no read here can tell from another value: a
		# parameter alone, as a site is (`reads_of` reads `unknown` only with
		# a site among the origins).
		given = {
			..plain,
			origins: [Parameter(parameter)],
			unknown: False,
		}
		$slots = $slots.set(parameter, given) ?? crash "Escapes.entry_walk: a parameter's slot"
	}
	var $events = []
	for step in code.entry {
		slot = match step {
			FreshBox(held) => held
			FilledBox(held) => held
			CapturedBox({ slot: held, capture: _ }) => held
		}
		if slot >= code.frame_size {
			return Err(Unknown)
		}
		if step == FilledBox(slot) and slot < count {
			$events = $events.append({ origin: Parameter(slot), what: Escaped(Captured) })
		}
		$slots = $slots.set(slot, plain) ?? crash "Escapes.entry_walk: a box's slot"
	}
	Ok({ walk: { slots: $slots, stack_values: [] }, events: $events })
}

## The walks an instruction's ways go on with, by the places they go to.
ways_after : CodeWalk, { at : U64, walk : Walk } -> Try(List((U64, Walk)), [Unknown])
ways_after = |context, { at, walk }| {
	instruction = context.code.ops.get(at).map_err(|_| Unknown)?
	move = step_of(context, { at, instruction, walk })?
	moved = slots_moved(walk, move.slot)?
	var $after = []
	for way in move.ways {
		if way.taken > moved.stack_values.len() {
			return Err(Unknown)
		}
		kept = moved.stack_values.drop_last(way.taken)
		$after = $after.append((way.to, { ..moved, stack_values: kept.concat(way.given) }))
	}
	Ok($after)
}

## The walk with the slot a move writes written.
slots_moved : Walk, [Writes({ slot : U64, held : Provenance }), KeepsSlots] -> Try(Walk, [Unknown])
slots_moved = |walk, slot_move|
	match slot_move {
		KeepsSlots => Ok(walk)
		Writes({ slot, held }) =>
			if slot < walk.slots.len() {
				slots = walk.slots.set(
					slot,
					held,
				) ?? crash "Escapes.slots_moved: a slot in the frame"
				Ok({ ..walk, slots })
			} else {
				Err(Unknown)
			}
	}

## Two walks met: each place's union, or `Unknown` for two depths of stack.
walk_union : Walk, Walk -> Try(Walk, [Unknown])
walk_union = |one, other| {
	same_depth = one.stack_values.len() == other.stack_values.len()
	if !same_depth or one.slots.len() != other.slots.len() {
		Err(Unknown)
	} else {
		slots = one.slots.map2(other.slots, provenance_union)
		stack_values = one.stack_values.map2(other.stack_values, provenance_union)
		Ok({ slots, stack_values })
	}
}

## Two values met: each origin of either, kept in `one`'s order first, so a
## union that adds nothing is `one` itself.
provenance_union : Provenance, Provenance -> Provenance
provenance_union = |one, other| {
	added = other.origins.keep_if(|origin| !one.origins.contains(origin))
	function =
		if one.function == other.function {
			one.function
		} else {
			NoCode
		}
	{
		origins: one.origins.concat(added),
		unknown: one.unknown or other.unknown,
		function,
	}
}

## The `count` values on top, the deepest first.
top_values : Walk, U64 -> Try(List(Provenance), [Unknown])
top_values = |walk, count| {
	depth = walk.stack_values.len()
	if count > depth {
		Err(Unknown)
	} else {
		Ok(walk.stack_values.drop_first(depth - count))
	}
}

## A provenance as `Escapes.sources_of` gives it.
source_of : Provenance -> Escapes.StackSource
source_of = |value| {
	sites: value.origins.keep_oks(
		|origin|
			match origin {
				Site(at) => Ok(at)
				Parameter(_) => Err(NotSite)
			},
	),
	parameters: value.origins.keep_oks(
		|origin|
			match origin {
				Parameter(index) => Ok(index)
				Site(_) => Err(NotParameter)
			},
	),
	unknown: value.unknown,
	function: match value.function {
		Code(code) => Ok(code)
		NoCode => Err(NoCode)
	},
}

## Each origin of the value escaped, for `reason`.
escapes_of : Provenance, Escapes.Reason -> List(Event)
escapes_of = |value, reason| value.origins.map(|origin| { origin, what: Escaped(reason) })

## The value read: a site's merge where the read may see another value.
reads_of : Provenance -> List(Event)
reads_of = |value| {
	sites = value.origins.keep_if(
		|origin|
			match origin {
				Site(_) => True
				Parameter(_) => False
			},
	)
	if !sites.is_empty() and (value.unknown or value.origins.len() > 1) {
		sites.map(|origin| { origin, what: Merged })
	} else {
		[]
	}
}

## The value's properties or items may be written.
writes_of : Provenance -> List(Event)
writes_of = |value| value.origins.map(|origin| { origin, what: Written })

## The array methods that keep the array to themselves, and those of them
## that change it.
array_methods : List(Str)
array_methods = [
	"push",
	"pop",
	"shift",
	"unshift",
	"join",
	"indexOf",
	"lastIndexOf",
	"includes",
	"slice",
	"at",
]

array_writers : List(Str)
array_writers = ["push", "pop", "shift", "unshift"]

## The code a call of `function` with `count` arguments runs, with its
## summary, when the walk knows it: `Ordinary`, one slot an argument.
known_callee : CodeWalk,
{
	function : [Code(U64), NoCode],
	count : U64,
} -> Try({ callee : U64, summary : Escapes.Summary }, [Unknown])
known_callee = |context, { function, count }| {
	callee = match function {
		Code(made) => made
		NoCode => return Err(Unknown)
	}
	summary = context.summaries.get(callee).map_err(|_| Unknown)?
	maker = context.known.makers.get(callee).map_err(|_| Unknown)?
	code = context.known.program.codes.get(callee).map_err(|_| Unknown)?
	if maker.form == Ordinary and code.arguments == Each(count) {
		Ok({ callee, summary })
	} else {
		Err(Unknown)
	}
}

## A call's arguments handed to `function`: kept to it when it is a known
## code whose summary keeps none of them, else escaped.
call_events : CodeWalk,
{
	function : [Code(U64), NoCode],
	arguments : List(Provenance),
} -> List(Event)
call_events = |context, { function, arguments }|
	match known_callee(context, { function, count: arguments.len() }) {
		Ok(found) =>
			arguments
				.map_with_index(
					|value, parameter| argument_events(found, { argument: value, parameter }),
				)
				.join()
		Err(Unknown) => arguments.join_map(|value| escapes_of(value, PassedToUnknown))
	}

## One argument handed to a known callee, by its summary.
argument_events : {
	callee : U64,
	summary : Escapes.Summary,
},
{ argument : Provenance, parameter : U64 } -> List(Event)
argument_events = |{ callee, summary }, { argument: value, parameter }| {
	kept = summary.kept.get(parameter) ?? crash "Escapes.argument_events: a kept parameter"
	changes = summary.written.get(parameter) ?? crash "Escapes.argument_events: a written one"
	if kept {
		escapes_of(value, PassedToUnknown)
	} else {
		passed = value.origins.map(|origin| { origin, what: PassedTo(callee) })
		changed =
			if changes {
				writes_of(value)
			} else {
				[]
			}
		[passed, reads_of(value), changed].join()
	}
}

## A method call's receiver and arguments: a site's string, and a site's
## array to one of `array_methods`, kept; every other receiver, and every
## argument (stored, for a `push` or an `unshift`), escaped.
method_events : CodeWalk,
{
	name : Str,
	receiver : Provenance,
	arguments : List(Provenance),
} -> List(Event)
method_events = |context, { name, receiver, arguments }| {
	kept = receiver.origins.all(
		|origin|
			match origin {
				Site(at) =>
					match context.sites.get(at) {
						Ok(String) => True
						Ok(Array) => array_methods.contains(name)
						_ => False
					}
				Parameter(_) => False
			},
	)
	changed =
		if kept and array_writers.contains(name) {
			writes_of(receiver)
		} else {
			[]
		}
	held =
		if kept {
			reads_of(receiver)
		} else {
			escapes_of(receiver, PassedToUnknown)
		}
	reason =
		if name == "push" or name == "unshift" {
			StoredInto
		} else {
			PassedToUnknown
		}
	handed = arguments.join_map(|value| escapes_of(value, reason))
	[held, changed, handed].join()
}

## One instruction's move (the header's "THE WALK"): what it takes and gives
## on each way on, the slot it writes, and its events.
step_of : CodeWalk,
{
	at : U64,
	instruction : Bytecode.Op,
	walk : Walk,
} -> Try(Move, [Unknown])
step_of = |context, { at, instruction, walk }| {
	# The value at `depth` from the stack's top (1 is the top).
	depth_now = walk.stack_values.len()
	seen = |depth|
		if depth == 0 or depth > depth_now {
			Err(Unknown)
		} else {
			walk.stack_values.get(depth_now - depth).map_err(|_| Unknown)
		}
	# On to the next instruction, taking `taken` and giving `given`.
	onward = |{ taken, given, events }|
		Ok({
			ways: [{ to: at + 1, taken, given }],
			slot: KeepsSlots,
			events,
		})
	# On to the next instruction, writing `slot`.
	writing = |{ slot, held, taken, given }|
		Ok({
			ways: [{ to: at + 1, taken, given }],
			slot: Writes({ slot, held }),
			events: [],
		})
	# Ways on of their own.
	branching = |{ ways, events }| Ok({ ways, slot: KeepsSlots, events })
	ended = |events| Ok({ ways: [], slot: KeepsSlots, events })
	# What the instruction makes at a site: its site, or nothing known.
	made =
		if context.sites.contains(at) {
			{
				..plain,
				origins: [Site(at)],
				unknown: False,
			}
		} else {
			plain
		}
	match instruction {
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined =>
			onward({ taken: 0, given: [plain], events: [] })
		LoadBuiltin(_) | PeekBoxed(_) | MissingName(_) | UpdateBoxed(_) =>
			onward({ taken: 0, given: [plain], events: [] })
		LoadBoxed({ slot, name: _, at: _ }) => {
			held = KnownFunctions.held_function(context.known, { code: context.index, slot })
			function = match held {
				Ok(code) => Code(code)
				Err(Unheld) => NoCode
			}
			onward({
				taken: 0,
				given: [{ ..made, function }],
				events: [],
			})
		}
		UpdateLocal({ slot, step: _ }) => writing({
			slot,
			held: plain,
			taken: 0,
			given: [plain],
		})
		NewBox(slot) | CopyBox(slot) => writing({
			slot,
			held: plain,
			taken: 0,
			given: [],
		})
		Pop => onward({ taken: 1, given: [], events: [] })
		Duplicate => {
			value = seen(1)?
			onward({ taken: 0, given: [value], events: [] })
		}
		DuplicatePair => {
			lower = seen(2)?
			upper = seen(1)?
			onward({
				taken: 0,
				given: [lower, upper],
				events: [],
			})
		}
		Nip => {
			upper = seen(1)?
			onward({ taken: 2, given: [upper], events: [] })
		}
		Swap => {
			lower = seen(2)?
			upper = seen(1)?
			onward({
				taken: 2,
				given: [upper, lower],
				events: [],
			})
		}
		Rotate => {
			bottom = seen(3)?
			middle = seen(2)?
			upper = seen(1)?
			onward({
				taken: 3,
				given: [middle, upper, bottom],
				events: [],
			})
		}
		LoadLocal(slot) => {
			value = walk.slots.get(slot).map_err(|_| Unknown)?
			onward({ taken: 0, given: [value], events: [] })
		}
		StoreLocal(slot) => {
			value = seen(1)?
			writing({
				slot,
				held: value,
				taken: 0,
				given: [],
			})
		}
		SetLocal(slot) => {
			value = seen(1)?
			writing({
				slot,
				held: value,
				taken: 1,
				given: [],
			})
		}
		StoreBoxed(_) => {
			value = seen(1)?
			onward({
				taken: 0,
				given: [],
				events: escapes_of(value, Captured),
			})
		}
		SetBoxed(_) => {
			value = seen(1)?
			onward({
				taken: 1,
				given: [],
				events: escapes_of(value, Captured),
			})
		}
		ThrowUnready(_) | ThrowConstant(_) | Refuse(_) | UpdateFixed(_) | Finish => ended([])
		AppendLocal({ slot, at: _ }) => {
			piece = seen(1)?
			old = walk.slots.get(slot).map_err(|_| Unknown)?
			events = [reads_of(piece), reads_of(old)].join()
			Ok({
				ways: [
					{
						to: at + 1,
						taken: 1,
						given: [made],
					},
				],
				slot: Writes({ slot, held: made }),
				events,
			})
		}
		UpdateProperty(_) => {
			holder = seen(1)?
			events = [reads_of(holder), writes_of(holder)].join()
			onward({ taken: 1, given: [plain], events })
		}
		UpdateIndex(_) => {
			holder = seen(2)?
			key = seen(1)?
			events = [
				reads_of(holder),
				writes_of(holder),
				reads_of(key),
			].join()
			onward({ taken: 2, given: [plain], events })
		}
		Unary(_, _) => {
			value = seen(1)?
			onward({
				taken: 1,
				given: [plain],
				events: reads_of(value),
			})
		}
		Binary(_, _) | TemplatePart(_, _) => {
			left = seen(2)?
			right = seen(1)?
			events = [reads_of(left), reads_of(right)].join()
			onward({ taken: 2, given: [made], events })
		}
		Jump(skip) => branching({
			ways: [
				{
					to: at + 1 + skip,
					taken: 0,
					given: [],
				},
			],
			events: [],
		})
		Loop(back) =>
			if back > at + 1 {
				Err(Unknown)
			} else {
				branching({
					ways: [
						{
							to: at + 1 - back,
							taken: 0,
							given: [],
						},
					],
					events: [],
				})
			}
		JumpIfFalse(skip) => {
			test = seen(1)?
			ways = [
				{
					to: at + 1 + skip,
					taken: 1,
					given: [],
				},
				{
					to: at + 1,
					taken: 1,
					given: [],
				},
			]
			branching({ ways, events: reads_of(test) })
		}
		SkipIfFalsy(skip) | SkipIfTruthy(skip) | SkipIfDefined(skip) | SkipIfNotUndefined(skip) => {
			test = seen(1)?
			ways = [
				{
					to: at + 1 + skip,
					taken: 0,
					given: [],
				},
				{
					to: at + 1,
					taken: 1,
					given: [],
				},
			]
			branching({ ways, events: reads_of(test) })
		}
		JumpIfSame(skip) => {
			left = seen(2)?
			right = seen(1)?
			ways = [
				{
					to: at + 1 + skip,
					taken: 2,
					given: [],
				},
				{
					to: at + 1,
					taken: 2,
					given: [],
				},
			]
			branching({ ways, events: [reads_of(left), reads_of(right)].join() })
		}
		ShortIfNullish(skip) => {
			test = seen(1)?
			ways = [
				{
					to: at + 1 + skip,
					taken: 1,
					given: [plain],
				},
				{
					to: at + 1,
					taken: 0,
					given: [],
				},
			]
			branching({ ways, events: reads_of(test) })
		}
		MakeArray({ count, at: _ }) => {
			items = top_values(walk, count)?
			events = items.join_map(|value| escapes_of(value, StoredInto))
			onward({ taken: count, given: [made], events })
		}
		NewArray | NewObject => onward({ taken: 0, given: [made], events: [] })
		NewInstance(_) => onward({ taken: 1, given: [made], events: [] })
		AppendItem | SetField(_) => {
			holder = seen(2)?
			value = seen(1)?
			events = [escapes_of(value, StoredInto), writes_of(holder)].join()
			onward({ taken: 1, given: [], events })
		}
		AppendSpread(_) | SpreadFields(_) => {
			holder = seen(2)?
			source = seen(1)?
			events = [reads_of(source), writes_of(holder)].join()
			onward({ taken: 1, given: [], events })
		}
		InstanceOf(_) | GetIndex(_) => {
			left = seen(2)?
			right = seen(1)?
			events = [reads_of(left), reads_of(right)].join()
			onward({ taken: 2, given: [made], events })
		}
		GetProperty(_, _) => {
			holder = seen(1)?
			onward({
				taken: 1,
				given: [made],
				events: reads_of(holder),
			})
		}
		SetProperty(_, _) => {
			holder = seen(2)?
			value = seen(1)?
			events = [
				reads_of(holder),
				writes_of(holder),
				escapes_of(value, StoredInto),
			].join()
			onward({ taken: 2, given: [value], events })
		}
		SetIndex(_) => {
			holder = seen(3)?
			key = seen(2)?
			value = seen(1)?
			events = [
				reads_of(holder),
				writes_of(holder),
				reads_of(key),
				escapes_of(value, StoredInto),
			].join()
			onward({ taken: 3, given: [value], events })
		}
		MakeClosure(
			{
				code: closed,
				captures: _,
				definition: _,
			},
		) => {
			closure = { ..made, function: Code(closed) }
			onward({ taken: 0, given: [closure], events: [] })
		}
		Call({ count, written: _, at: _ }) => {
			arguments = top_values(walk, count)?
			callee = seen(count + 1)?
			handed = call_events(context, { function: callee.function, arguments })
			events = [handed, reads_of(callee)].join()
			onward({
				taken: count + 1,
				given: [made],
				events,
			})
		}
		CallMethod({ name, site: { count, written: _, at: _ } }) => {
			arguments = top_values(walk, count)?
			receiver = seen(count + 2)?
			events = method_events(context, { name, receiver, arguments })
			onward({
				taken: count + 2,
				given: [made],
				events,
			})
		}
		MethodLookup(_, _) => {
			receiver = seen(1)?
			onward({
				taken: 0,
				given: [plain],
				events: reads_of(receiver),
			})
		}
		CallIndexed({ count, written: _, at: _ }) => {
			arguments = top_values(walk, count)?
			receiver = seen(count + 2)?
			key = seen(count + 1)?
			events = [
				escapes_of(receiver, PassedToUnknown),
				reads_of(key),
				arguments.join_map(|value| escapes_of(value, PassedToUnknown)),
			].join()
			onward({
				taken: count + 2,
				given: [plain],
				events,
			})
		}
		Construct({ count, callee: _, at: _ }) => {
			arguments = top_values(walk, count)?
			maker = seen(count + 1)?
			handed = arguments.join_map(|value| escapes_of(value, PassedToUnknown))
			events = [reads_of(maker), handed].join()
			onward({
				taken: count + 1,
				given: [plain],
				events,
			})
		}
		CallSpread(_) => {
			callee = seen(2)?
			spread = seen(1)?
			events = [escapes_of(spread, PassedToUnknown), reads_of(callee)].join()
			onward({ taken: 2, given: [plain], events })
		}
		CallMethodSpread(_) => {
			receiver = seen(3)?
			spread = seen(1)?
			events = [
				escapes_of(spread, PassedToUnknown),
				escapes_of(receiver, PassedToUnknown),
			].join()
			onward({ taken: 3, given: [plain], events })
		}
		# An array is walked as it is; a string's characters are a new array.
		IterStart(_) | DestructureItems(_) | CheckDestructurable(_) => {
			value = seen(1)?
			onward({
				taken: 0,
				given: [],
				events: reads_of(value),
			})
		}
		IterNext({ slot, exit }) => {
			walked = walk.slots.get(slot).map_err(|_| Unknown)?
			ways = [
				{
					to: at + 1,
					taken: 0,
					given: [plain],
				},
				{
					to: at + 1 + exit,
					taken: 0,
					given: [],
				},
			]
			Ok({
				ways,
				slot: Writes({ slot: slot + 1, held: plain }),
				events: reads_of(walked),
			})
		}
		ItemOf(_) | ItemsFrom(_) | PropertiesLeft(_) => {
			value = seen(1)?
			onward({
				taken: 1,
				given: [plain],
				events: reads_of(value),
			})
		}
		Return => {
			value = seen(1)?
			ended(escapes_of(value, Returned))
		}
		Throw(_) => {
			value = seen(1)?
			ended(escapes_of(value, Thrown))
		}
		# A throw's landing joins states the walk doesn't follow.
		EnterTry(_) | LeaveTry | Rethrow => Err(Unknown)
	}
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

## The program a text compiles to, with what the walk knows of it, for the
## expects.
known_of : List(Str) -> LoweringBasics.Known
known_of = |source_lines| {
	src = Str.join_with(source_lines, "\n")
	tree = Parser.program_of(src, Core) ?? crash "Escapes.known_of: a program that parses"
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "Escapes.known_of: a program that compiles"
	}
	makers = KnownFunctions.makers_of(program) ?? crash "Escapes.known_of: its makers"
	statics = KnownFunctions.statics_of(program, makers)
	{ program, makers, statics }
}

## The sites of a program's text, each as `<kind> <outcome>`, the function
## numbers left out of a `passed-down`, for the expects. No kinds are
## settled here, so a string's `+` is no site.
outcomes_of : List(Str) -> List(Str)
outcomes_of = |source_lines| {
	known = known_of(source_lines)
	Escapes.sites_of({ known, states: [] }).map(
		|site| {
			outcome = match site.outcome {
				PassedDown(_) if !site.merged => "passed-down"
				_ => Escapes.site_text(site)
			}
			"${Escapes.allocation_word(site.kind)} ${outcome}"
		},
	)
}

## An object only read where it is made is local.
expect outcomes_of([
	"function f() { const o = { x: 1, y: 2 }; return o.x + o.y; }",
	"console.log(f());",
]) == ["object local"]

## Returned.
expect outcomes_of(["function f() { return { x: 1 }; }", "console.log(f().x);"])
	== ["object escapes returned"]

## Stored into an array that is then dropped: still stored, the array local.
expect outcomes_of([
	"function f() { const o = { x: 1 }; const a = [o]; return o.x; }",
	"console.log(f());",
]) == ["object escapes stored-into", "array local"]

## Captured by a closure: the variable is a cell, and so is the closure's.
expect outcomes_of([
	"function f() { const o = { x: 1 }; const g = () => o.x; return g(); }",
	"console.log(f());",
]) == ["object escapes captured", "closure escapes captured"]

## Passed to a function the walk doesn't know (the arrow, known before the
## program runs, is no site).
expect outcomes_of([
	"function f(h) { const o = { x: 1 }; return h(o); }",
	"console.log(f((p) => p.x));",
]) == ["object escapes passed-to-unknown"]

## Thrown.
expect outcomes_of(["function f() { throw { x: 1 }; }", "f();"]) == ["object escapes thrown"]

## Merged at a join with another object, then read; the other, passed to
## `f`, which only reads it, is passed down.
expect outcomes_of([
	"function f(c, p) { const o = c ? { x: 1 } : p; return o.x; }",
	"console.log(f(true, { x: 2 }));",
]) == ["object escapes merged-with-unknown", "object passed-down"]

## The same join: its site is merged, but it doesn't escape; returned, or
## stored, it escapes for that reason, the merge beside it (the adversary's
## O1 probes 02 and 03: a ternary returned, a reassignment returned).
expect {
	known = known_of([
		"function f(c, p) { const o = c ? { x: 1 } : p; return o.x; }",
		"function g(c, p) { const o = c ? { x: 1 } : p; return o; }",
		"function h(c, p, a) { const o = c ? { x: 1 } : p; a.push(o); return o.x; }",
		"function k(c, n) { const a = { x: n }; const b = { x: 2 }; let r = b;",
		"if (c && n > 2) r = a; return r; }",
		"console.log(f(true, { x: 2 }), g(true, { x: 2 }).x, h(true, { x: 2 }, []), k(true, 3).x);",
	])
	sites = Escapes.sites_of({ known, states: [] }).keep_if(|site| site.code != known.program.main)
	outcomes = sites.map(|site| site.outcome)
	read_merged = sites.first().map_ok(|site| site.merged) == Ok(True)
	read_merged
		and outcomes
			== [
				Local,
				Escapes(Returned),
				Escapes(StoredInto),
				Escapes(Returned),
				Escapes(Returned),
			]
}

## Passed down through two known callees that only read it.
expect outcomes_of([
	"function h(q) { return q.x; }",
	"function g(p) { return h(p) + p.y; }",
	"function f() { const o = { x: 1, y: 2 }; return g(o); }",
	"console.log(f());",
]) == ["object passed-down"]

## Returned through a chain of known callees: it escapes.
expect outcomes_of([
	"function k(q) { return q; }",
	"function g(p) { return k(p); }",
	"function f() { const o = { x: 1 }; return g(o).x; }",
	"console.log(f());",
]) == ["object escapes passed-to-unknown"]

## Made in a callee and returned up the chain: returned where it is made.
expect outcomes_of([
	"function inner() { return { x: 1 }; }",
	"function outer() { return inner(); }",
	"console.log(outer().x);",
]) == ["object escapes returned"]

## A code with a `try` isn't walked: its sites escape.
expect outcomes_of([
	"function f() { const o = { x: 1 };",
	"try { return o.x; } catch (e) { return 0; } }",
	"console.log(f());",
]) == ["object escapes unanalyzed"]

## The summaries: `g` keeps nothing and writes its parameter; `k` keeps it.
expect {
	known = known_of([
		"function g(p) { p.x = 2; return p.y; }",
		"function k(q) { return q; }",
		"console.log(g({ x: 1, y: 2 }), k(3));",
	])
	summaries = Escapes.summaries_of(known, [])
	named = |name| {
		found = known.makers.to_list().find_first(|(_, maker)| maker.name == name)
		match found {
			Ok((made, _)) => made
			Err(_) => crash "a function named so"
		}
	}
	summaries.get(named("g")) == Ok({ kept: [False], written: [True] })
		and summaries.get(named("k")) == Ok({ kept: [True], written: [True] })
}

## Every reason has its own word.
expect {
	words = all_reasons.map(reason_word)
	words.all(|word| words.count_if(|other| other == word) == 1)
}

## Two walks of two depths don't meet; two of one depth meet place by place.
expect {
	site = {
		..plain,
		origins: [Site(4)],
		unknown: False,
	}
	deep = { slots: [site], stack_values: [plain] }
	shallow = { slots: [plain], stack_values: [] }
	met = walk_union(deep, { slots: [plain], stack_values: [site] })
	walk_union(deep, shallow) == Err(Unknown)
		and met.map_ok(|walk| walk.slots.map(|held| held.origins)) == Ok([[Site(4)]])
}

## A merge keeps nothing; a write is a write.
expect {
	events = [{ origin: Parameter(0), what: Merged }, { origin: Parameter(1), what: Written }]
	summary_of(events, 2) == { kept: [False, False], written: [False, True] }
}

## An object literal and an array literal are sites; a number is none.
expect {
	known = known_of(["const o = { x: 1 };", "const a = [o, 2];", "console.log(a.length);"])
	code = known.program.codes.get(known.program.main) ?? crash "the program's own code"
	kinds = site_kinds(known, { code, states: Dict.empty() }).to_list().map(|(_, kind)| kind)
	kinds.contains(Object) and kinds.contains(Array) and kinds.len() == 2
}

## A call through a value the walk doesn't know hands each argument away.
expect {
	known = known_of(["console.log(1);"])
	code = known.program.codes.get(known.program.main) ?? crash "the program's own code"
	context = {
		known,
		summaries: Dict.empty(),
		sites: Dict.empty(),
		code,
		index: known.program.main,
	}
	site = {
		..plain,
		origins: [Site(3)],
		unknown: False,
	}
	handed = call_events(context, { function: NoCode, arguments: [site] })
	handed == [{ origin: Site(3), what: Escaped(PassedToUnknown) }]
}

## One round from "keeps nothing" finds a code that returns its parameter.
expect {
	known = known_of(["function k(q) { return q; }", "console.log(k(3));"])
	start = Dict.from_list(
		known.program.codes.map_with_index(
			|code, index| (index, uniform_summary(parameter_count(code), False)),
		),
	)
	walks = settled_walks(known, [])
	after = summary_round({ known, kinds: [], walks, summaries: start })
	after.to_list().any(|(_, summary)| summary.kept == [True])
}

## A place followed as a site reaches the `return` that gives it, through a
## slot, and nothing else is that site (`Escapes.sources_of`).
expect {
	known = known_of(["function f() {", "  const a = [];", "  return a;", "}", "console.log(f());"])
	found = known.program.codes.map_with_index(|code, index| (code, index)).keep_oks(
		|(code, index)| {
			made = code.ops.find_first_index(
				|instruction|
					match instruction {
						MakeArray(_) => True
						_ => False
					},
			)?
			returned = code.ops.find_first_index(|instruction| instruction == Return)?
			states = Escapes.sources_of(known, { index, sites: [made] }).map_err(|_| Unknown)?
			stack = states.get(returned).map_err(|_| Unknown)?
			top = stack.last().map_err(|_| Unknown)?
			Ok(top.sites == [made] and !top.unknown)
		},
	)
	found == [True]
}

## What one reached instruction does with code values (`arguments_of`): the
## direct calls it makes, each with its callee and its arguments, and the
## codes whose values it loses: a value of a known code taken by anything but
## a call's callee or a plain move, or one that a way on meets with another
## value at its target, where the walk's union forgets the code.
CallsSeen : {
	calls : List({ callee : U64, arguments : List(Provenance) }),
	lost : List(U64),
}

calls_seen : CodeWalk,
{
	at : U64,
	walk : Walk,
	states : Dict(U64, Walk),
} -> Try(CallsSeen, [Unknown])
calls_seen = |context, { at, walk, states }| {
	instruction = context.code.ops.get(at).map_err(|_| Unknown)?
	codes_of = |values| values.keep_oks(
		|value|
			match value.function {
				Code(made) => Ok(made)
				NoCode => Err(NoCode)
			},
	)
	# The codes a join forgets: each way's walk against its target's settled one.
	var $lost = []
	for (to, after) in ways_after(context, { at, walk })? {
		settled = states.get(to).map_err(|_| Unknown)?
		pairs = after.slots.concat(after.stack_values).map2(
			settled.slots.concat(settled.stack_values),
			|mine, met| (mine, met),
		)
		for (mine, met) in pairs {
			match (mine.function, met.function) {
				(Code(made), NoCode) => {
					$lost = $lost.append(made)
				}
				_ => {}
			}
		}
	}
	joined = $lost
	match instruction {
		Call({ count, written: _, at: _ }) => {
			arguments = top_values(walk, count)?
			callee = top_values(walk, count + 1)?.first().map_err(|_| Unknown)?
			passed = joined.concat(codes_of(arguments))
			match callee.function {
				Code(made) => {
					maker = context.known.makers.get(made).map_err(|_| Unknown)?
					called = context.known.program.codes.get(made).map_err(|_| Unknown)?
					if maker.form == Ordinary and called.arguments == Each(count) {
						Ok({ calls: [{ callee: made, arguments }], lost: passed })
					} else {
						Ok({ calls: [], lost: passed.append(made) })
					}
				}
				NoCode => Ok({ calls: [], lost: passed })
			}
		}
		LoadLocal(_) | SetLocal(_) | StoreLocal(_) | LoadBoxed(_) => Ok({ calls: [], lost: joined })
		Pop | Duplicate | DuplicatePair | Nip | Swap | Rotate => Ok({ calls: [], lost: joined })
		# A cell that holds the function for good is read back as it.
		SetBoxed(slot) | StoreBoxed({ slot, .. }) => {
			value = top_values(walk, 1)?
			held = KnownFunctions.held_function(context.known, { code: context.index, slot })
			kept = codes_of(value).keep_if(|made| held != Ok(made))
			Ok({ calls: [], lost: joined.concat(kept) })
		}
		Return | Throw(_) => {
			value = top_values(walk, 1)?
			Ok({ calls: [], lost: joined.concat(codes_of(value)) })
		}
		_ => {
			move = step_of(context, { at, instruction, walk })?
			taken = move.ways.fold(0, |most, way| U64.max(most, way.taken))
			# What it reads without taking: a method's receiver, a walk's start.
			peeked = match instruction {
				MethodLookup(_, _) | IterStart(_) | DestructureItems(_) | CheckDestructurable(_) =>
					U64.max(taken, 1)
				_ => taken
			}
			depth = walk.stack_values.len()
			values = walk.stack_values.drop_first(depth - U64.min(peeked, depth))
			Ok({ calls: [], lost: joined.concat(codes_of(values)) })
		}
	}
}

## What `arguments_of` gives a program's text, for the expects: each code
## that has a parameter, by its name, its arguments' sites and whether one
## may be unknown, or `lost`.
arguments_text : List(Str) -> List(Str)
arguments_text = |source_lines| {
	known = known_of(source_lines)
	given = Escapes.arguments_of(known)
	known.makers.to_list().sort_with(|(one, _), (other, _)| place_order(one, other)).keep_oks(
		|(made, maker)| {
			code = known.program.codes.get(made).map_err(|_| NoCode)?
			if parameter_count(code) == 0 {
				return Err(NoParameter)
			}
			words = match given.get(made) ?? Err(Unknown) {
				Ok(parameters) => parameters.map(
					|arguments| {
						sites = arguments.join_map(|argument| argument.source.sites).len()
						unknown =
							if arguments.any(|argument| argument.source.unknown) {
								" unknown"
							} else {
								""
							}
						"${arguments.len().to_str()} calls ${sites.to_str()} sites${unknown}"
					},
				)
				Err(Unknown) => ["lost"]
			}
			Ok("${maker.name}: ${Str.join_with(words, "; ")}")
		},
	)
}

## A literal passed by two direct calls; a function passed as a value, or
## met at a join with another, is lost.
expect {
	direct = arguments_text([
		"function f(a) { return a.length; }",
		"function main() { const xs = [1, 2]; return f(xs) + f(xs); }",
		"console.log(main());",
	])
	passed = arguments_text([
		"function f(a) { return a.length; }",
		"function g(h) { return h([1]); }",
		"console.log(g(f));",
	])
	joined = arguments_text([
		"function f(a) { return a.length; }",
		"function k(a) { return 0; }",
		"const h = process.argv.length > 5 ? f : k;",
		"console.log(h([1, 2]), f([3]));",
	])
	direct == ["f: 2 calls 2 sites"] and passed.contains("f: lost") and joined.contains("f: lost")
}

## A literal pushed to is written; one only read is not.
expect {
	known = known_of([
		"const a = [1, 2]; const b = [3]; b.push(4);",
		"console.log(a.length, b.length);",
	])
	Escapes.sites_of({ known, states: [] }).map(|site| site.written) == [False, True]
}
