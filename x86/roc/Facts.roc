## This module holds what the lowering proved of a program, whatever the
## target, and its text: `Analysis`, collected by Lowering's settled pass and
## handed out on `Lowering.ProgramLowered` (wasm/SPLIT.md, "The seam"), and
## `text_of`, the dump `js-x86 "<program>" facts` prints and
## x86/remarks.shale holds to the goldens x86/kernels/<kernel>.facts.
##
## **WHAT IT HOLDS.** The program actually lowered (after the threaded
## skips, the counted walks, Inlining and, when it was kept, Versioning), the
## rule for arrays of numbers it took, the kinds its passes settled at (each
## function's result and parameters, an `Integer` parameter among them, and
## the functions a value may hold), the codes a direct call reaches, and per
## code (`CodeFacts`) the state each
## reached instruction is lowered with, place by place, with the facts the
## walk planned or found around it. Nothing in it is x86's: slots and places
## are the bytecode's, and a kept array's or field's places are frame slots,
## which a backend reads as more locals.
##
## **WHAT IS LEFT OUT, AND WHY.** The thresholds, widenings and doubts of the
## loops' heads are how the walk gets to its settled kinds, not facts about
## the program: only the settled kinds are kept. The index proofs (`Checked`)
## are in the bounds remarks already (Remarks.roc), place by place. The
## stack places' origins are the walk's own, forgotten where ways meet.
##
## **THE TEXT.** One fact a line, every line starting with what it is about,
## in a fixed order: the program's lines, then each code's by its index, and
## within a code its sets, its slots' summary, its versioned loops, its
## plans and shapes, its loops' heads, then each reached place's state, by
## place, then its allocation sites (Escapes.roc), by place. Every list and
## every key is sorted and nothing holds an address, so
## the text is the same on every run and a lost fact is a diff.
import js.Bytecode
import Escapes
import LoopInvariants
import LoweringBasics

Facts :: [].{

	## What the lowering proved of a program (the header).
	Analysis : {
		program : Bytecode.Program,
		rule : LoweringBasics.ArrayRule,
		settled : Facts.Settled,
		makers : Dict(U64, LoweringBasics.Maker),
		statics : List(U64),
		# The codes a direct call reaches in the settled pass, in the program
		# lowered (after Inlining), sorted: with `escaped`, every code the
		# program may run but its own. One whose every call went in line is in
		# neither, and nothing settles its parameters.
		called : List(U64),
		codes : List(Facts.CodeFacts),
	}

	## The kinds a lowering's passes settled at: each function's result, its
	## parameters' (an `Integer` among them where every call passes one), and
	## the functions a value may hold.
	Settled : {
		returns : Dict(U64, LoweringBasics.Kind),
		parameters : Dict(U64, List(LoweringBasics.Kind)),
		escaped : List(U64),
	}

	## What the settled walk of one code knew.
	CodeFacts : {
		# The state each reached instruction is lowered with, by place: its
		# `Integer`s made doubles where the instruction takes no `Integer`, and
		# its functions known by code made values where it needs values. A
		# place absent is unreached. The state after an instruction is the
		# state at the next place it reaches.
		states : Dict(U64, LoweringBasics.State),
		# The state an instruction arrived with, at the places whose operands
		# the lowering changed first (an `Integer` made a double, a function
		# made a value): with `states`, the conversions.
		arrived : Dict(U64, LoweringBasics.State),
		# The kinds at each loop's head, by the head's place.
		heads : Dict(U64, LoweringBasics.State),
		# The places whose instruction lowers to nothing: the declarations the
		# frame holds already, and the `JumpIfFalse`s a compare before took as
		# its own (the compare is the place before the first of a run).
		skipped : List(U64),
		fused : List(U64),
		# The slots holding a cell's address, and the slots that never hold an
		# `Integer` (each met an `Integer` one way and another kind another).
		cells : List(U64),
		demoted : List(U64),
		# The loops Versioning placed twice, and the loops whose arrays' and
		# objects' facts are kept hoisted (LoopInvariants), and the objects
		# whose shapes the function keeps (ShapeGuards).
		versions : LoweringBasics.Versions,
		plans : List(LoopInvariants.LoopPlan),
		shapes : List(LoweringBasics.KeptShape),
	}

	## The analysis's text (the header's rules), a fact a line.
	text_of : Facts.Analysis -> Str
	text_of = |analysis| {
		program_lines = [
			"rule ${Facts.rule_word(analysis.rule)}",
			"main ${analysis.program.main.to_str()}",
			"statics ${places_text(analysis.statics)}",
			"escaped ${places_text(analysis.settled.escaped)}",
			"called ${places_text(analysis.called)}",
		]
		sites = Facts.allocations(analysis)
		code_lines = analysis.codes.map_with_index(
			|facts, index| code_lines_of(analysis, { facts, index, sites }),
		)
		program_lines
			.concat(code_lines.join())
			.map(|line| "${line}\n")
			.fold("", |text, line| "${text}${line}")
	}

	## Each allocation site of the program lowered, with what may become of
	## its values (Escapes.roc). **A versioned loop's fast copy takes its
	## generic twin's facts:** in the bytecode the loop's guard is a plain
	## `Jump` to the generic copy (Versioning.roc's "THE LAYOUT"), so the walk
	## never reaches a fast copy, whose sites would read `local` for want of
	## any event; the fast copy runs the same instructions on the same
	## values, so its site's twin's outcome is its own.
	allocations : Facts.Analysis -> List(Escapes.Allocation)
	allocations = |analysis| {
		sites = Escapes.sites_of({
			known: {
				program: analysis.program,
				makers: analysis.makers,
				statics: analysis.statics,
			},
			states: analysis.codes.map(|facts| facts.states),
		})
		sites.map(
			|site| {
				code_facts = analysis.codes.get(site.code)
				fast = code_facts.map_ok(|facts| facts.versions.fast) ?? Dict.empty()
				match fast.get(site.at) {
					Ok(place) => {
						is_twin = |twin| twin.code == site.code and twin.at == place.generic
						match sites.find_first(is_twin) {
							Ok(twin) => { ..site, outcome: twin.outcome, merged: twin.merged }
							Err(_) => crash "Facts.allocations: a fast site, no twin"
						}
					}
					Err(_) => site
				}
			},
		)
	}

	## The codes of a pass's calls, each once, ascending: `called`.
	called_of : List(U64) -> List(U64)
	called_of = |codes| {
		var $kept = []
		for code in codes.sort_with(number_order) {
			if $kept.last() != Ok(code) {
				$kept = $kept.append(code)
			}
		}
		$kept
	}

	## A kind's word: lowercase, an `Integer`'s range `int[low..high]`.
	kind_word : LoweringBasics.Kind -> Str
	kind_word = |kind|
		match kind {
			Number => "number"
			Integer({ low, high }) => "int[${low.to_str()}..${high.to_str()}]"
			Boolean => "boolean"
			Undefined => "undefined"
			Null => "null"
			String => "string"
			Array(_) => "array"
			Numbers => "numbers"
			Integers({ low, high, laid: Boxed }) => "ints[${low.to_str()}..${high.to_str()}]"
			Integers({ low, high, laid: Words64 }) => "words[${low.to_str()}..${high.to_str()}]"
			Int32Items => "int32-items"
			Object => "object"
			Value => "value"
			Closure(code) => "closure:${code.to_str()}"
			Function(code) => "function:${code.to_str()}"
			Console => "console"
			Log => "log"
			Method(name) => "method:${name}"
			ErrorClass(name) => "error-class:${name}"
			CollectionClass(name) => "class:${name}"
			TimerFunction(name) => "timer:${name}"
			Static(name) => "static:${name}"
			StaticMethod({ owner, name }) => "static:${owner}.${name}"
			Conversion({ name, at: _ }) => "conversion:${name}"
		}

	## A rule for arrays of numbers's one word, for the facts' `rule` line and
	## the lowering's work (LoweringWork.roc).
	rule_word : LoweringBasics.ArrayRule -> Str
	rule_word = |rule|
		match rule {
			AnyItems => "any-items"
			NumberItems => "number-items"
			IntegerItems => "integer-items"
		}
}

## One code's lines, each starting `f<index>`.
code_lines_of : Facts.Analysis,
{
	facts : Facts.CodeFacts,
	index : U64,
	sites : List(Escapes.Allocation),
} -> List(Str)
code_lines_of = |analysis, { facts, index, sites }| {
	code = "f${index.to_str()}"
	line = |words| Str.join_with([code].concat(words), " ")
	name =
		if index == analysis.program.main {
			"<main>"
		} else {
			match analysis.makers.get(index) {
				Ok(maker) => maker.name
				Err(_) => "<anonymous>"
			}
		}
	returns = match analysis.settled.returns.get(index) {
		Ok(kind) => Facts.kind_word(kind)
		Err(_) => "-"
	}
	parameters = match analysis.settled.parameters.get(index) {
		Ok(kinds) => kinds_text(kinds)
		Err(_) => "-"
	}
	sets = [
		line(["code", "name=${name}", "returns=${returns}", "parameters=${parameters}"]),
		line(["cells", places_text(facts.cells)]),
		line(["skipped", places_text(facts.skipped)]),
		line(["fused", places_text(facts.fused)]),
		line(["demoted", places_text(facts.demoted)]),
	]
	slots = slot_lines(code, facts.states)
	guards = sorted_pairs(facts.versions.guards).map(
		|(at, guard)|
			line([
				"guard",
				at.to_str(),
				"checked=${copies_text(guard.checked)}",
				"arrays=${copies_text(guard.arrays)}",
				"copied=${copies_text(guard.copied)}",
				"generic=${guard.generic.to_str()}",
			]),
	)
	exits = sorted_pairs(facts.versions.exits).map(
		|(at, exit)|
			line([
				"exit",
				at.to_str(),
				"copies=${copies_text(exit.copies)}",
				"dead=${places_text(exit.dead_slots)}",
			]),
	)
	fast = sorted_pairs(facts.versions.fast).map(
		|(at, info)|
			line([
				"fast",
				at.to_str(),
				"generic=${info.generic.to_str()}",
				"copies=${copies_text(info.copies)}",
				"arrays=${places_text(info.arrays)}",
			]),
	)
	plans = facts.plans.map(
		|plan|
			line([
				"plan",
				"head=${plan.head.to_str()}",
				"back=${plan.back.to_str()}",
				"arrays=${list_text(plan.kept.arrays.map(array_text))}",
				"fields=${list_text(plan.kept.fields.map(field_text))}",
			]),
	)
	shapes = facts.shapes.map(
		|shape|
			line([
				"shape",
				"slot=${shape.slot.to_str()}",
				"entries=${shape.entries_seen.to_str()}",
				"count=${shape.count_seen.to_str()}",
				"fields=${list_text(shape.fields.map(field_text))}",
			]),
	)
	heads = sorted_pairs(facts.heads).map(
		|(at, state)| line(["head", at.to_str(), state_text(state)]),
	)
	places = sorted_pairs(facts.states).join_map(
		|(at, state)| {
			here = line(["at", at.to_str(), state_text(state)])
			match facts.arrived.get(at) {
				Ok(before) if before != state => [
					line(["arrived", at.to_str(), state_text(before)]),
					here,
				]
				_ => [here]
			}
		},
	)
	allocations = sites.keep_if(|site| site.code == index).map(
		|site|
			line([
				"alloc",
				site.at.to_str(),
				Escapes.allocation_word(site.kind),
				Escapes.site_text(site),
			]),
	)
	[
		sets,
		slots,
		guards,
		exits,
		fast,
		plans,
		shapes,
		heads,
		places,
		allocations,
	].join()
}

## A line for each slot the states name: the kinds it holds at the places
## reached (an `Integer` as `int`, each other kind by its word, `unready`
## and `unsure`), in the order the places first show them, and the hull of
## its `Integer` ranges, or `-`. A slot whose kinds are `int` alone is an
## `Integer` everywhere it is read.
slot_lines : Str, Dict(U64, LoweringBasics.State) -> List(Str)
slot_lines = |code, states| {
	reached = sorted_pairs(states)
	count = reached.fold(0, |most, (_, state)| U64.max(most, state.slots.len()))
	var $lines = []
	for slot in 0..<count {
		var $kinds = []
		var $hull = Err(NoInteger)
		for (_, state) in reached {
			word = match state.slots.get(slot) {
				Ok(Ready(Integer({ low, high }))) => {
					$hull = match $hull {
						Ok({ low: was_low, high: was_high }) => Ok(
							{ low: I64.min(was_low, low), high: I64.max(was_high, high) },
						)
						Err(_) => Ok({ low, high })
					}
					"int"
				}
				Ok(Ready(kind)) => Facts.kind_word(kind)
				Ok(Unready) => "unready"
				Ok(Unsure) => "unsure"
				Err(_) => "absent"
			}
			if !$kinds.contains(word) {
				$kinds = $kinds.append(word)
			}
		}
		range = match $hull {
			Ok({ low, high }) => "${low.to_str()}..${high.to_str()}"
			Err(_) => "-"
		}
		kinds = Str.join_with($kinds, ",")
		$lines = $lines.append("${code} slot ${slot.to_str()} kinds=${kinds} range=${range}")
	}
	$lines
}

state_text : LoweringBasics.State -> Str
state_text = |state| {
	slots = list_text(state.slots.map(slot_word))
	"slots=${slots} stack=${kinds_text(state.stack_kinds)}"
}

slot_word : LoweringBasics.Slot -> Str
slot_word = |slot|
	match slot {
		Unready => "unready"
		Unsure => "unsure"
		Ready(kind) => Facts.kind_word(kind)
	}

kinds_text : List(LoweringBasics.Kind) -> Str
kinds_text = |kinds| list_text(kinds.map(Facts.kind_word))

array_text : LoweringBasics.KeptArray -> Str
array_text = |array| {
	places = [array.record, array.length, array.items].map(|place| place.to_str())
	"${array.slot.to_str()}:${Str.join_with(places, "/")}"
}

field_text : LoweringBasics.KeptField -> Str
field_text = |field| {
	guesses = Str.join_with(field.guesses.map(|guess| guess.to_str()), "/")
	"${field.slot.to_str()}.${field.key}@${guesses}>${field.value_address.to_str()}"
}

copies_text : List(LoweringBasics.SlotCopy) -> Str
copies_text = |copies| list_text(copies.map(|copy| "${copy.from.to_str()}>${copy.to.to_str()}"))

## Places sorted, `,` between, `-` for none.
places_text : List(U64) -> Str
places_text = |places| list_text(places.sort_with(number_order).map(|place| place.to_str()))

## Words in their order, `,` between, `-` for none.
list_text : List(Str) -> Str
list_text = |words|
	if words.is_empty() {
		"-"
	} else {
		Str.join_with(words, ",")
	}

## A dictionary's entries by their places, in order.
sorted_pairs : Dict(U64, a) -> List((U64, a))
sorted_pairs = |entries|
	entries.to_list().sort_with(|(one, _), (other, _)| number_order(one, other))

number_order : U64, U64 -> [Before, Same, After]
number_order = |one, other|
	if one < other {
		Before
	} else if one > other {
		After
	} else {
		Same
	}

## An `Integer`'s word names its range.
expect Facts.kind_word(Integer({ low: 0, high: 9 })) == "int[0..9]"

## A code called twice is called once, and the codes ascend.
expect Facts.called_of([3, 1, 3]) == [1, 3]

## Places are sorted.
expect places_text([3, 1, 2]) == "1,2,3"

## No places is `-`.
expect places_text([]) == "-"
