## This module holds the escape facts of a program's allocation sites and the
## parameter summaries they rest on. It only records: nothing in the lowering
## reads it yet, so no byte of an executable depends on it. Facts.roc prints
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
## **THE OUTCOMES.** Each site has one (`Outcome`):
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
##   summary keeps it); `Thrown`; `MergedWithUnknown`, read where it may be
##   another value (a join of two ways, or a parameter's); `Unanalyzed`, a
##   code the walk can't follow (a `try`, a jump past its end, two ways with
##   two depths of stack).
##
## **THE WALK.** Each code is walked once its abstract states settle: every
## slot and stack place holds a `Value`, the sites (by their place) and
## parameters (by their index) it may be, and whether it may be any other
## value. Two ways meet by the union of each place, and a way that brings
## another depth of stack is `Unanalyzed`. After the states settle, every
## reached instruction is read once more for its events: each value it takes
## is read, stored, captured, passed, returned or thrown, by its rule in
## `step_of`, which names every instruction of `Bytecode.Op`, so a new one
## can't go unruled.
##
## **THE SUMMARIES** (`Summary`, `summaries_of`): for each code, for each of
## its parameters, whether the code may keep the argument (any escape of the
## parameter's value but a merge, which keeps nothing) and whether it may
## write a property or an item of it (`written`: a store, an update, a
## method that may change it, or a pass to a code that may). They are a
## fixed point over the program's codes, from "keeps nothing, writes
## nothing": each round walks every code under the last round's summaries,
## and a round that changes nothing ends it. A callee is known only by the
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
	Outcome : [Local, PassedDown(List(U64)), Escapes(Escapes.Reason)]

	Reason : [
		Returned,
		StoredInto,
		Captured,
		PassedToUnknown,
		Thrown,
		MergedWithUnknown,
		Unanalyzed,
	]

	AllocationKind : [Object, Array, Instance, Closure, String]

	## A site: its code, its place there, what it makes, and its outcome.
	Site : { code : U64, at : U64, kind : Escapes.AllocationKind, outcome : Escapes.Outcome }

	## What a code may do to each of its parameters' arguments, by index.
	Summary : { kept : List(Bool), written : List(Bool) }

	## Every site of the program, by code then place, with its outcome; each
	## code's settled states (`states`, by the code's index) give the kinds
	## that tell a string's `+` from a number's.
	sites_of : {
		known : LoweringBasics.Known,
		states : List(Dict(U64, LoweringBasics.State)),
	} -> List(Escapes.Site)
	sites_of = |{ known, states }| {
		kinds = known.program.codes.map_with_index(
			|code, index| site_kinds(known, { code, states: states.get(index) ?? Dict.empty() }),
		)
		summaries = Escapes.summaries_of(known, kinds)
		known.program.codes.map_with_index(
			|code, index| {
				found = kinds.get(index) ?? Dict.empty()
				walked = walk_code({ known, summaries, sites: found, code, index })
				found
					.to_list()
					.sort_with(|(one, _), (other, _)| number_order(one, other))
					.map(
						|(at, kind)| {
							outcome = match walked {
								Ok(events) => outcome_of(events, at)
								Err(Unknown) => Escapes(Unanalyzed)
							}
							{ code: index, at, kind, outcome }
						},
					)
			},
		).join()
	}

	## Each code's summary (the header's "THE SUMMARIES"), by its index.
	summaries_of : LoweringBasics.Known, List(Dict(U64, Escapes.AllocationKind)) -> Dict(U64, Escapes.Summary)
	summaries_of = |known, kinds| {
		start = known.program.codes.map_with_index(
			|code, index| {
				count = parameter_count(code)
				(index, { kept: List.repeat(False, count), written: List.repeat(False, count) })
			},
		)
		var $summaries = Dict.from_list(start)
		var $round = 0
		# Each round only adds to a summary, so the rounds end; the cap is a
		# guard, past which every parameter is kept and written.
		most_rounds = 2 * known.program.codes.len() + 4
		while $round < most_rounds {
			next = known.program.codes.map_with_index(
				|code, index| {
					sites = kinds.get(index) ?? Dict.empty()
					count = parameter_count(code)
					summary = match walk_code({ known, summaries: $summaries, sites, code, index }) {
						Ok(events) => summary_of(events, count)
						Err(Unknown) => { kept: List.repeat(True, count), written: List.repeat(True, count) }
					}
					(index, summary)
				},
			)
			settled = Dict.from_list(next)
			if settled == $summaries {
				return settled
			}
			$summaries = settled
			$round = $round + 1
		}
		Dict.from_list(
			start.map(
				|(index, summary)| (
					index,
					{ kept: summary.kept.map(|_| True), written: summary.written.map(|_| True) },
				),
			),
		)
	}

	## An outcome's words: `local`, `passed-down to=f3,f5`, `escapes returned`.
	outcome_word : Escapes.Outcome -> Str
	outcome_word = |outcome|
		match outcome {
			Local => "local"
			PassedDown(callees) => {
				named = callees.map(|callee| "f${callee.to_str()}")
				"passed-down to=${Str.join_with(named, ",")}"
			}
			Escapes(reason) => "escapes ${reason_word(reason)}"
		}

	kind_word : Escapes.AllocationKind -> Str
	kind_word = |kind|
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
all_reasons = [Returned, StoredInto, Captured, PassedToUnknown, Thrown, MergedWithUnknown, Unanalyzed]

reason_word : Escapes.Reason -> Str
reason_word = |reason|
	match reason {
		Returned => "returned"
		StoredInto => "stored-into"
		Captured => "captured"
		PassedToUnknown => "passed-to-unknown"
		Thrown => "thrown"
		MergedWithUnknown => "merged-with-unknown"
		Unanalyzed => "unanalyzed"
	}

## What a value on the walk may be: made at these sites or given as these
## parameters, and, when `unknown`, any other value too; and the code it is,
## when it is a function the walk knows.
Origin : [Site(U64), Parameter(U64)]

Value : { origins : List(Origin), unknown : Bool, function : [Code(U64), NoCode] }

Walk : { slots : List(Value), stack : List(Value) }

Event : { origin : Origin, what : [Escaped(Escapes.Reason), PassedTo(U64), Written] }

Step : { next : List((U64, Walk)), events : List(Event) }

Context : {
	known : LoweringBasics.Known,
	summaries : Dict(U64, Escapes.Summary),
	sites : Dict(U64, Escapes.AllocationKind),
	code : Bytecode.Code,
	index : U64,
}

## A value the walk knows nothing of.
plain : Value
plain = { origins: [], unknown: True, function: NoCode }

## The sites of one code, by place, with what each makes.
site_kinds : LoweringBasics.Known, { code : Bytecode.Code, states : Dict(U64, LoweringBasics.State) } -> Dict(U64, Escapes.AllocationKind)
site_kinds = |known, { code, states }| {
	var $found = Dict.empty()
	for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
		kind = match instruction {
			NewObject => Ok(Object)
			MakeArray(_) | NewArray => Ok(Array)
			NewInstance(_) => Ok(Instance)
			MakeClosure({ code: made, captures: _, definition: _ }) =>
				if known.statics.contains(made) {
					Err(NoSite)
				} else {
					Ok(Closure)
				}
			TemplatePart(_) => Ok(String)
			Binary(Add, _) =>
				match states.get(at) {
					Ok(state) if state.stack_kinds.take_last(2).contains(String) => Ok(String)
					_ => Err(NoSite)
				}
			AppendLocal({ slot, at: _ }) =>
				match states.get(at) {
					Ok(state) if state.slots.get(slot) == Ok(Ready(String)) => Ok(String)
					_ => Err(NoSite)
				}
			_ => Err(NoSite)
		}
		match kind {
			Ok(made) => {
				$found = $found.insert(at, made)
			}
			Err(NoSite) => {}
		}
	}
	$found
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
		|_, k|
			events.any(
				|event|
					event.origin == Parameter(k)
						and match event.what {
							Escaped(MergedWithUnknown) => False
							Escaped(_) => True
							_ => False
						},
			),
	)
	written = List.repeat(False, count).map_with_index(
		|_, k|
			(kept.get(k) ?? True)
				or events.any(|event| event.origin == Parameter(k) and event.what == Written),
	)
	{ kept, written }
}

## A site's outcome from its code's events.
outcome_of : List(Event), U64 -> Escapes.Outcome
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
				PassedDown($callees.sort_with(number_order))
			}
		}
	}
}

## Every reached instruction's events, once the code's states settle, or
## `Unknown` when the walk can't follow the code.
walk_code : Context -> Try(List(Event), [Unknown])
walk_code = |context| {
	code = context.code
	count = parameter_count(code)
	var $slots = List.repeat(plain, code.frame_size)
	for k in 0..<count {
		$slots = $slots.set(k, { origins: [Parameter(k)], unknown: True, function: NoCode }) ?? $slots
	}
	var $entered = []
	for step in code.entry {
		slot = match step {
			FreshBox(held) => held
			FilledBox(held) => held
			CapturedBox({ slot: held, capture: _ }) => held
		}
		match step {
			FilledBox(held) if held < count => {
				$entered = $entered.append({ origin: Parameter(held), what: Escaped(Captured) })
			}
			_ => {}
		}
		$slots = $slots.set(slot, plain) ?? $slots
	}
	var $states = Dict.empty().insert(0, { slots: $slots, stack: [] })
	var $waiting = [0]
	while !$waiting.is_empty() {
		at = $waiting.last() ?? 0
		$waiting = $waiting.drop_last(1)
		walk = $states.get(at) ?? { slots: [], stack: [] }
		instruction = code.ops.get(at).map_err(|_| Unknown)?
		step = step_of(context, { at, instruction, walk })?
		for (to, after) in step.next {
			match $states.get(to) {
				Ok(before) => {
					joined = walks_joined(before, after)?
					if joined != before {
						$states = $states.insert(to, joined)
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
	var $events = $entered
	for (at, walk) in $states.to_list() {
		instruction = code.ops.get(at).map_err(|_| Unknown)?
		$events = $events.concat(step_of(context, { at, instruction, walk })?.events)
	}
	Ok($events)
}

walks_joined : Walk, Walk -> Try(Walk, [Unknown])
walks_joined = |one, other|
	if one.stack.len() != other.stack.len() or one.slots.len() != other.slots.len() {
		Err(Unknown)
	} else {
		Ok({
			slots: one.slots.map2(other.slots, values_joined),
			stack: one.stack.map2(other.stack, values_joined),
		})
	}

## Two values met: each origin of either, kept in `one`'s order first, so a
## join that adds nothing is `one` itself.
values_joined : Value, Value -> Value
values_joined = |one, other| {
	added = other.origins.keep_if(|origin| !one.origins.contains(origin))
	{
		origins: one.origins.concat(added),
		unknown: one.unknown or other.unknown,
		function: if one.function == other.function {
			one.function
		} else {
			NoCode
		},
	}
}

## The value at `depth` from the stack's top (1 is the top).
top : Walk, U64 -> Try(Value, [Unknown])
top = |walk, depth|
	if depth == 0 or depth > walk.stack.len() {
		Err(Unknown)
	} else {
		walk.stack.get(walk.stack.len() - depth).map_err(|_| Unknown)
	}

## The `count` values on top, the deepest first.
tops : Walk, U64 -> Try(List(Value), [Unknown])
tops = |walk, count|
	if count > walk.stack.len() {
		Err(Unknown)
	} else {
		Ok(walk.stack.drop_first(walk.stack.len() - count))
	}

dropped : Walk, U64 -> Try(Walk, [Unknown])
dropped = |walk, count|
	if count > walk.stack.len() {
		Err(Unknown)
	} else {
		Ok({ ..walk, stack: walk.stack.drop_last(count) })
	}

pushed : Walk, Value -> Walk
pushed = |walk, value| { ..walk, stack: walk.stack.append(value) }

slot_value : Walk, U64 -> Try(Value, [Unknown])
slot_value = |walk, slot| walk.slots.get(slot).map_err(|_| Unknown)

with_slot : Walk, U64, Value -> Try(Walk, [Unknown])
with_slot = |walk, slot, value|
	if slot < walk.slots.len() {
		Ok({ ..walk, slots: walk.slots.set(slot, value) ?? walk.slots })
	} else {
		Err(Unknown)
	}

## Each origin of the value escaped, for `reason`.
escaped : Value, Escapes.Reason -> List(Event)
escaped = |value, reason| value.origins.map(|origin| { origin, what: Escaped(reason) })

## The value read: a site's escape where the read may see another value.
used : Value -> List(Event)
used = |value| {
	sites = value.origins.keep_if(
		|origin|
			match origin {
				Site(_) => True
				Parameter(_) => False
			},
	)
	if !sites.is_empty() and (value.unknown or value.origins.len() > 1) {
		sites.map(|origin| { origin, what: Escaped(MergedWithUnknown) })
	} else {
		[]
	}
}

## The value's properties or items may be written.
written : Value -> List(Event)
written = |value| value.origins.map(|origin| { origin, what: Written })

## The array methods that keep the array to themselves, and those of them
## that change it.
array_methods : List(Str)
array_methods = ["push", "pop", "shift", "unshift", "join", "indexOf", "lastIndexOf", "includes", "slice", "at"]

array_writers : List(Str)
array_writers = ["push", "pop", "shift", "unshift"]

## A call's arguments handed to `function`: kept to it when it is a known
## code whose summary keeps none of them, else escaped.
call_events : Context, [Code(U64), NoCode], List(Value) -> List(Event)
call_events = |context, function, arguments| {
	unknown = arguments.join_map(|value| escaped(value, PassedToUnknown))
	match function {
		Code(callee) =>
			match (context.summaries.get(callee), context.known.makers.get(callee), context.known.program.codes.get(callee)) {
				(Ok(summary), Ok(maker), Ok(code)) if maker.form == Ordinary and code.arguments == Each(arguments.len()) =>
					arguments.map_with_index(
						|value, k|
							if summary.kept.get(k) ?? True {
								escaped(value, PassedToUnknown)
							} else {
								passed = value.origins.map(|origin| { origin, what: PassedTo(callee) })
								changed = if summary.written.get(k) ?? True {
									written(value)
								} else {
									[]
								}
								passed.concat(used(value)).concat(changed)
							},
					).join()
				_ => unknown
			}
		NoCode => unknown
	}
}

## A method call's receiver and arguments: a site's string, and a site's
## array to one of `array_methods`, kept; every other receiver, and every
## argument (stored, for a `push` or an `unshift`), escaped.
method_events : Context, { name : Str, receiver : Value, arguments : List(Value) } -> List(Event)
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
	held =
		if kept {
			changed = if array_writers.contains(name) {
				written(receiver)
			} else {
				[]
			}
			used(receiver).concat(changed)
		} else {
			escaped(receiver, PassedToUnknown)
		}
	reason = if name == "push" or name == "unshift" {
		StoredInto
	} else {
		PassedToUnknown
	}
	held.concat(arguments.join_map(|value| escaped(value, reason)))
}

## What an instruction makes at a site: its site, or nothing known.
made_at : Context, U64 -> Value
made_at = |context, at|
	if context.sites.contains(at) {
		{ origins: [Site(at)], unknown: False, function: NoCode }
	} else {
		plain
	}

## One instruction's ways on and events (the header's "THE WALK").
step_of : Context, { at : U64, instruction : Bytecode.Op, walk : Walk } -> Try(Step, [Unknown])
step_of = |context, { at, instruction, walk }| {
	on = |after, events| Ok({ next: [(at + 1, after)], events })
	ended = |events| Ok({ next: [], events })
	match instruction {
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined => on(pushed(walk, plain), [])
		LoadBuiltin(_) | PeekBoxed(_) | MissingName(_) | UpdateBoxed(_) => on(pushed(walk, plain), [])
		LoadBoxed({ slot, name: _, at: _ }) => {
			function = match KnownFunctions.held_function(context.known, { code: context.index, slot }) {
				Ok(made) => Code(made)
				Err(Unheld) => NoCode
			}
			on(pushed(walk, { ..plain, function }), [])
		}
		UpdateLocal({ slot, step: _ }) => on(pushed(with_slot(walk, slot, plain)?, plain), [])
		NewBox(slot) | CopyBox(slot) => on(with_slot(walk, slot, plain)?, [])
		Pop => on(dropped(walk, 1)?, [])
		Duplicate => on(pushed(walk, top(walk, 1)?), [])
		DuplicatePair => {
			a = top(walk, 2)?
			b = top(walk, 1)?
			on(pushed(pushed(walk, a), b), [])
		}
		Nip => on(pushed(dropped(walk, 2)?, top(walk, 1)?), [])
		Swap => {
			a = top(walk, 2)?
			b = top(walk, 1)?
			on(pushed(pushed(dropped(walk, 2)?, b), a), [])
		}
		Rotate => {
			a = top(walk, 3)?
			b = top(walk, 2)?
			c = top(walk, 1)?
			on(pushed(pushed(pushed(dropped(walk, 3)?, b), c), a), [])
		}
		LoadLocal(slot) => on(pushed(walk, slot_value(walk, slot)?), [])
		StoreLocal(slot) => on(with_slot(walk, slot, top(walk, 1)?)?, [])
		SetLocal(slot) => on(with_slot(dropped(walk, 1)?, slot, top(walk, 1)?)?, [])
		StoreBoxed(_) => on(walk, escaped(top(walk, 1)?, Captured))
		SetBoxed(_) => on(dropped(walk, 1)?, escaped(top(walk, 1)?, Captured))
		ThrowUnready(_) | ThrowConstant(_) | Refuse(_) | UpdateFixed(_) | Finish => ended([])
		AppendLocal({ slot, at: _ }) => {
			piece = top(walk, 1)?
			old = slot_value(walk, slot)?
			result = made_at(context, at)
			after = pushed(with_slot(dropped(walk, 1)?, slot, result)?, result)
			on(after, used(piece).concat(used(old)))
		}
		UpdateProperty(_) => {
			holder = top(walk, 1)?
			on(pushed(dropped(walk, 1)?, plain), used(holder).concat(written(holder)))
		}
		UpdateIndex(_) => {
			holder = top(walk, 2)?
			key = top(walk, 1)?
			events = used(holder).concat(written(holder)).concat(used(key))
			on(pushed(dropped(walk, 2)?, plain), events)
		}
		Unary(_, _) => on(pushed(dropped(walk, 1)?, plain), used(top(walk, 1)?))
		Binary(_, _) | TemplatePart(_) => {
			events = used(top(walk, 2)?).concat(used(top(walk, 1)?))
			on(pushed(dropped(walk, 2)?, made_at(context, at)), events)
		}
		Jump(skip) => Ok({ next: [(at + 1 + skip, walk)], events: [] })
		Loop(back) =>
			if back > at + 1 {
				Err(Unknown)
			} else {
				Ok({ next: [(at + 1 - back, walk)], events: [] })
			}
		JumpIfFalse(skip) => {
			rest = dropped(walk, 1)?
			Ok({ next: [(at + 1 + skip, rest), (at + 1, rest)], events: used(top(walk, 1)?) })
		}
		SkipIfFalsy(skip) | SkipIfTruthy(skip) | SkipIfDefined(skip) | SkipIfNotUndefined(skip) => Ok({
			next: [(at + 1 + skip, walk), (at + 1, dropped(walk, 1)?)],
			events: used(top(walk, 1)?),
		})
		JumpIfSame(skip) => {
			rest = dropped(walk, 2)?
			Ok({
				next: [(at + 1 + skip, rest), (at + 1, rest)],
				events: used(top(walk, 2)?).concat(used(top(walk, 1)?)),
			})
		}
		ShortIfNullish(skip) => Ok({
			next: [(at + 1 + skip, pushed(dropped(walk, 1)?, plain)), (at + 1, walk)],
			events: used(top(walk, 1)?),
		})
		MakeArray(count) => {
			events = tops(walk, count)?.join_map(|value| escaped(value, StoredInto))
			on(pushed(dropped(walk, count)?, made_at(context, at)), events)
		}
		NewArray | NewObject => on(pushed(walk, made_at(context, at)), [])
		NewInstance(_) => on(pushed(dropped(walk, 1)?, made_at(context, at)), [])
		AppendItem | SetField(_) => {
			events = escaped(top(walk, 1)?, StoredInto).concat(written(top(walk, 2)?))
			on(dropped(walk, 1)?, events)
		}
		AppendSpread(_) | SpreadFields(_) => {
			events = used(top(walk, 1)?).concat(written(top(walk, 2)?))
			on(dropped(walk, 1)?, events)
		}
		InstanceOf(_) | GetIndex(_) => {
			events = used(top(walk, 2)?).concat(used(top(walk, 1)?))
			on(pushed(dropped(walk, 2)?, plain), events)
		}
		GetProperty(_, _) => on(pushed(dropped(walk, 1)?, plain), used(top(walk, 1)?))
		SetProperty(_, _) => {
			holder = top(walk, 2)?
			value = top(walk, 1)?
			events = used(holder).concat(written(holder)).concat(escaped(value, StoredInto))
			on(pushed(dropped(walk, 2)?, value), events)
		}
		SetIndex(_) => {
			holder = top(walk, 3)?
			key = top(walk, 2)?
			value = top(walk, 1)?
			events = used(holder)
				.concat(written(holder))
				.concat(used(key))
				.concat(escaped(value, StoredInto))
			on(pushed(dropped(walk, 3)?, value), events)
		}
		MakeClosure({ code: made, captures: _, definition: _ }) =>
			on(pushed(walk, { ..made_at(context, at), function: Code(made) }), [])
		Call({ count, written: _, at: _ }) => {
			arguments = tops(walk, count)?
			callee = top(walk, count + 1)?
			events = call_events(context, callee.function, arguments).concat(used(callee))
			on(pushed(dropped(walk, count + 1)?, plain), events)
		}
		CallMethod({ name, site: { count, written: _, at: _ } }) => {
			arguments = tops(walk, count)?
			receiver = top(walk, count + 2)?
			events = method_events(context, { name, receiver, arguments })
			on(pushed(dropped(walk, count + 2)?, plain), events)
		}
		MethodLookup(_, _) => on(pushed(walk, plain), used(top(walk, 1)?))
		CallIndexed({ count, written: _, at: _ }) => {
			arguments = tops(walk, count)?
			events = escaped(top(walk, count + 2)?, PassedToUnknown)
				.concat(used(top(walk, count + 1)?))
				.concat(arguments.join_map(|value| escaped(value, PassedToUnknown)))
			on(pushed(dropped(walk, count + 2)?, plain), events)
		}
		Construct({ count, callee: _, at: _ }) => {
			arguments = tops(walk, count)?
			events = used(top(walk, count + 1)?).concat(
				arguments.join_map(|value| escaped(value, PassedToUnknown)),
			)
			on(pushed(dropped(walk, count + 1)?, plain), events)
		}
		CallSpread(_) => {
			events = escaped(top(walk, 1)?, PassedToUnknown).concat(used(top(walk, 2)?))
			on(pushed(dropped(walk, 2)?, plain), events)
		}
		CallMethodSpread(_) => {
			events = escaped(top(walk, 1)?, PassedToUnknown).concat(escaped(top(walk, 3)?, PassedToUnknown))
			on(pushed(dropped(walk, 3)?, plain), events)
		}
		# An array is walked as it is; a string's characters are a new array.
		IterStart(_) => on(walk, used(top(walk, 1)?))
		IterNext({ slot, exit }) => {
			walked = slot_value(walk, slot)?
			after = with_slot(walk, slot + 1, plain)?
			Ok({ next: [(at + 1, pushed(after, plain)), (at + 1 + exit, after)], events: used(walked) })
		}
		DestructureItems(_) | CheckDestructurable(_) => on(walk, used(top(walk, 1)?))
		ItemOf(_) | ItemsFrom(_) | PropertiesLeft(_) => on(pushed(dropped(walk, 1)?, plain), used(top(walk, 1)?))
		Return => ended(escaped(top(walk, 1)?, Returned))
		Throw(_) => ended(escaped(top(walk, 1)?, Thrown))
		# A throw's landing joins states the walk doesn't follow.
		EnterTry(_) | LeaveTry | Rethrow => Err(Unknown)
	}
}

number_order : U64, U64 -> [Before, Same, After]
number_order = |one, other|
	if one < other {
		Before
	} else if one > other {
		After
	} else {
		Same
	}

## The sites of a program's text, each as `<kind> <outcome>`, the function
## numbers left out of a `passed-down`, for the expects. No kinds are
## settled here, so a string's `+` is no site.
outcomes_of : List(Str) -> List(Str)
outcomes_of = |source_lines| {
	src = Str.join_with(source_lines, "\n")
	tree = Parser.program_of(src, Core) ?? crash "Escapes.outcomes_of: a program that parses"
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "Escapes.outcomes_of: a program that compiles"
	}
	makers = KnownFunctions.makers_of(program) ?? crash "Escapes.outcomes_of: its makers"
	known = { program, makers, statics: KnownFunctions.statics_of(program, makers) }
	Escapes.sites_of({ known, states: [] }).map(
		|site| {
			outcome = match site.outcome {
				PassedDown(_) => "passed-down"
				other => Escapes.outcome_word(other)
			}
			"${Escapes.kind_word(site.kind)} ${outcome}"
		},
	)
}

# An object only read where it is made is local.
expect outcomes_of(
	["function f() { const o = { x: 1, y: 2 }; return o.x + o.y; }", "console.log(f());"],
) == ["object local"]

# Returned.
expect outcomes_of(["function f() { return { x: 1 }; }", "console.log(f().x);"])
	== ["object escapes returned"]

# Stored into an array that is then dropped: still stored, the array local.
expect outcomes_of(
	["function f() { const o = { x: 1 }; const a = [o]; return o.x; }", "console.log(f());"],
) == ["object escapes stored-into", "array local"]

# Captured by a closure: the variable is a cell, and so is the closure's.
expect outcomes_of(
	["function f() { const o = { x: 1 }; const g = () => o.x; return g(); }", "console.log(f());"],
) == ["object escapes captured", "closure escapes captured"]

# Passed to a function the walk doesn't know (the arrow, known before the
# program runs, is no site).
expect outcomes_of(
	["function f(h) { const o = { x: 1 }; return h(o); }", "console.log(f((p) => p.x));"],
) == ["object escapes passed-to-unknown"]

# Thrown.
expect outcomes_of(["function f() { throw { x: 1 }; }", "f();"]) == ["object escapes thrown"]

# Merged at a join with another object, then read; the other, passed to
# `f`, which only reads it, is passed down.
expect outcomes_of(
	["function f(c, p) { const o = c ? { x: 1 } : p; return o.x; }", "console.log(f(true, { x: 2 }));"],
) == ["object escapes merged-with-unknown", "object passed-down"]

# Passed down through two known callees that only read it.
expect outcomes_of([
	"function h(q) { return q.x; }",
	"function g(p) { return h(p) + p.y; }",
	"function f() { const o = { x: 1, y: 2 }; return g(o); }",
	"console.log(f());",
]) == ["object passed-down"]

# Returned through a chain of known callees: it escapes.
expect outcomes_of([
	"function k(q) { return q; }",
	"function g(p) { return k(p); }",
	"function f() { const o = { x: 1 }; return g(o).x; }",
	"console.log(f());",
]) == ["object escapes passed-to-unknown"]

# Made in a callee and returned up the chain: returned where it is made.
expect outcomes_of([
	"function inner() { return { x: 1 }; }",
	"function outer() { return inner(); }",
	"console.log(outer().x);",
]) == ["object escapes returned"]

# A code with a `try` isn't walked: its sites escape.
expect outcomes_of(
	["function f() { const o = { x: 1 }; try { return o.x; } catch (e) { return 0; } }", "console.log(f());"],
) == ["object escapes unanalyzed"]

# The summaries: `g` keeps nothing and writes its parameter; `k` keeps it.
expect {
	src = Str.join_with(
		[
			"function g(p) { p.x = 2; return p.y; }",
			"function k(q) { return q; }",
			"console.log(g({ x: 1, y: 2 }), k(3));",
		],
		"\n",
	)
	tree = Parser.program_of(src, Core) ?? crash "a program that parses"
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "a program that compiles"
	}
	makers = KnownFunctions.makers_of(program) ?? crash "its makers"
	known = { program, makers, statics: KnownFunctions.statics_of(program, makers) }
	summaries = Escapes.summaries_of(known, [])
	named = |name|
		makers.to_list().find_first(|(_, maker)| maker.name == name).map_ok(|(made, _)| made)
			?? crash "a function named so"
	summaries.get(named("g")) == Ok({ kept: [False], written: [True] })
		and summaries.get(named("k")) == Ok({ kept: [True], written: [True] })
}

# Every reason has its own word.
expect {
	words = all_reasons.map(reason_word)
	words.all(|word| words.count_if(|other| other == word) == 1)
}
