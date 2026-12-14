## This module holds KavaScript's ownership rules, judged on the program's
## tree: the subset's own parse of the program with every addition blanked
## out (`tree_of`), each byte where it was, so a name's line and column are
## the ones the reader saw. The reader's facts (KavaOwnershipTypes.Facts)
## say where the annotations stood; the rules follow every value they touch.
##
## **THE MODEL IS MUTABLE VALUE SEMANTICS, WITH NO LIFETIMES.** A variable
## is held one of four ways (KavaOwnershipTypes.Mode): plainly, as today's
## JavaScript holds it; owned (`own let s`, `own const s`, an `own`
## parameter), a value with one owner; lent for change (an `inout`
## parameter), an exclusive loan the callee changes in place; or lent (a
## `lent` parameter), a read-only loan.
## A loan never escapes, so no lifetime is needed.
##
## **A USE OF AN OWNED VARIABLE IS ONE OF THREE THINGS**
## (KavaOwnershipTypes.Handling):
##
## - a lend, which reads the value in place and keeps nothing of it: a
##   property or an item read (`s.length`, `s[i]`), a method called on it
##   that can't give the value itself back (`s.indexOf(x)`, not `s.slice()`),
##   an operator whose answer is a new value (`s === t`, `!s`, `"a" + s`), a
##   test, console.log's argument, a `lent` argument, and its own append,
##   `s = s + e` or `s += e`;
## - a hand-over, after which the variable is **spent**: `let t = s`,
##   `t = s`, `return s`, `[s]`, `{ k: s }`, `o.k = s`, a call's `own s`,
##   and a closure that captures it (the closure takes it);
## - anything else, which would share the value, and is refused.
##
## A spent variable is used again only after a plain assignment gives it a
## new value. **The rule holds on every path:** each statement is walked
## with the state of every variable it can reach (KavaOwnershipTypes.Flow),
## the states joined where two ways meet (an `if`'s, a loop's head, a
## `switch`, a `catch`), so a use after a hand-over on some way there is
## refused (`MaybeSpent`). A plain variable handed over with `own a` is held
## to the same rule in its own function; a closure's use of one is the
## checked build's poison's to catch.
##
## An `inout` parameter is read and changed in place, never given a new
## value (code would not carry it back), handed over, shared or captured;
## an `inout a` argument is a variable the call uses nowhere else. A call
## of a function declared in the program is held to its parameters' holds:
## an `own` parameter takes `own a` or a new value, an `inout` one
## `inout a`, a `lent` one lends a bare name.
##
## **OWNERSHIP IS DEEP.** A held variable (owned, lent or lent for change)
## holds its items: what `xs[i]`, `o.k` (but `length` and `size`) and the
## methods that give an item back (KavaOwnershipHolds.part_methods:
## `m.get(k)`, `xs.find(f)`) reach is lent by it (KavaOwnershipHolds.part_of),
## read or changed in place and never kept, handed over or spread into a
## copy; it leaves only by `take`, kava's method on a Map and an Array
## (`m.take(k)`, which changes its receiver and so is refused on a lent
## one). A loop's item over a held container, and a callback's over its
## items (KavaOwnershipHolds.visited_parameters, the callback written in
## place), is held as an item it lends (`Part`), kept or captured nowhere.
## An item whose declared type is a value (a number, a string, a boolean, a
## bigint) is shared freely, since nothing changes it in place. `own` after
## `=` (`o.k = own v`) hands the name over as a call's `own v` does.
##
## It answers where each owned variable was handed over by a hand-over the
## reader didn't write (`moves`, the checked build's poison goes there) and
## each owned append (`appends`), which costs O(1) amortized and which
## js-x86 is to make in place, and each `take` (`takes`), which the modes
## write as kava's method (KavaChecks.take_method).
##
## **THE PARTS.** This module reads the program and judges it
## (`tree_of`, `found_in`, `findings`); its parts, lowest first:
## - KavaOwnershipTypes.roc: the shared types, and a place's small facts;
## - KavaOwnershipPaths.roc: a path's variables, ways joined, a loop's head;
## - KavaOwnershipNames.roc: a name's variable, its uses judged, a fault;
## - KavaOwnershipHolds.roc: what a held container lends, what changes it;
## - KavaOwnershipHandlings.roc: how an operator or a call handles a value;
## - KavaOwnershipScopes.roc: what a scope or a function declares first;
## - KavaOwnershipExpects.roc: an `expect` only reads;
## - KavaOwnershipWalk.roc: the walk over the tree, whose functions call
##   each other, so it is one module.
import js.Ast
import js.Lexer
import js.Parser
import Edits
import KavaState
import KavaOwnershipTypes
import KavaOwnershipWalk

KavaOwnership :: [].{

	## What the rules found in a program they let be.
	## Each `take` is placed by the `.` or `?.` before it, which checked and
	## strip modes write as kava's method (`m[$kava_take()](k)`), and by its
	## call's place, which js-x86's bytecode carries (`take_calls`).
	Found : {
		moves : List(KavaOwnershipTypes.Place),
		appends : List(KavaOwnershipTypes.Append),
		takes : List(KavaOwnershipTypes.Place),
		take_calls : List(KavaOwnershipTypes.Place),
	}

	## The refusal of a program whose text without its additions the subset's
	## parser refuses.
	not_in_subset : Str
	not_in_subset = "the program without its additions is not in the JavaScript subset"

	## The program a reader read, as the compiler reads it: the subset's
	## parse of its text with every addition blanked out, each byte where it
	## was, so the reader's tokens place the facts. Each `expect` is read as
	## ordinary code of the top level, its keyword alone blanked out
	## (`ExpectsAsCode`, the tree the passes judge), or deleted whole
	## (`ExpectsCut`, the compilers' tree, as strip mode writes none).
	tree_of : KavaState.State, [ExpectsAsCode, ExpectsCut] -> Try(Ast.Program, Lexer.Fault)
	tree_of = |reader, expects| {
		blank = KavaOwnership.blanked_text(reader, expects)
		match Parser.program_of(blank, Core) {
			Ok(parsed) => Ok(parsed)
			Err(fault) => Err({ ..fault, why: "${KavaOwnership.not_in_subset}: ${fault.why}" })
		}
	}

	## The tree checked mode's edge guards find their callees' bindings on
	## (KavaProgram.edge_callees_of): `tree_of`'s, with the code strip mode
	## deletes whole but a checked build keeps kept here too: each `size`
	## generator, as the function checked mode writes, `function
	## $kava_size_<name>(...) { ... }`, and each ghost statement, its `ghost`
	## alone blanked. The bug this fixes: the guards were found on
	## `tree_of`'s tree, which blanks both whole, so a call in them had no
	## binding and lost its guard. Each generator's header is written here
	## as `size_headers` says. A text the subset's parser refuses is the
	## caller's to answer (KavaProgram.edge_callees_of).
	edge_tree_of : KavaState.State -> Try(Ast.Program, Lexer.Fault)
	edge_tree_of = |reader| {
		wholes = List.concat(
			reader.size_cuts.map(|generator| generator.whole),
			reader.ghost_statements.map(|ghost| ghost.whole),
		)
		inside = [
			reader.strip_edits,
			reader.size_cuts.map(|generator| generator.inner_edits).join(),
			reader.ghost_strip_edits,
		].join().drop_if(|edit| wholes.contains(edit))
		words = reader.ghost_statements.map(|ghost| ghost.word)
		blank = Edits.blank_additions(
			reader.src,
			[inside, words, reader.tree_cuts, KavaOwnership.expect_keywords(reader)].join(),
		) ?? crash "KavaOwnership.edge_tree_of: strip mode's edits only take text out"
		headers = KavaOwnership.size_headers(reader).map(|header| header.edit)
		apart = "KavaOwnership.edge_tree_of: a generator's header is its own"
		text = Edits.text_with(blank.to_utf8(), headers) ?? crash apart
		match Parser.program_of(text, Core) {
			Ok(parsed) => Ok(parsed)
			Err(fault) => Err({ ..fault, why: "${KavaOwnership.not_in_subset}: ${fault.why}" })
		}
	}

	## Each generator's header in `edge_tree_of`'s text, the one home of its
	## shift: `size name` written `function $kava_size_name`, as a checked
	## build writes it (`edit`), with the place of its `size` (`line`,
	## `column`). A name after the header on its line stands right of its
	## place in the program by the edit's text's width less its span's.
	size_headers : KavaState.State -> List(
		{
			edit : Edits.Edit,
			line : U64,
			column : U64,
		},
	)
	size_headers = |reader| reader.size_cuts.map(
		|generator| {
			word = KavaState.token_at(reader, generator.keyword)
			named = KavaState.token_at(reader, generator.keyword + 1)
			name = match named.kind {
				Name(spelled) => spelled
				_ => crash "KavaOwnership.size_headers: a generator is named"
			}
			{
				edit: {
					start: word.start,
					end: named.end,
					text: "function $kava_size_${name}",
				},
				line: word.line,
				column: word.column,
			}
		},
	)

	## Each `expect`'s keyword cut, the rest read as ordinary code of the top
	## level (`ExpectsAsCode`).
	expect_keywords : KavaState.State -> List(Edits.Edit)
	expect_keywords = |reader| reader.expects.map(
		|expected| {
			word = KavaState.token_at(reader, expected.keyword)
			Edits.deletion(
				reader.src,
				{
					start: word.start,
					end: word.end,
					side: SpacesAfter,
				},
			)
		},
	)

	## The text `tree_of` hands the parser: the reader's text with every
	## addition blanked out, and each `expect` read as `expects` says. kava's
	## `blanked` mode prints it.
	blanked_text : KavaState.State, [ExpectsAsCode, ExpectsCut] -> Str
	blanked_text = |reader, expects| {
		cuts = match expects {
			ExpectsAsCode => KavaOwnership.expect_keywords(reader)
			ExpectsCut => KavaState.expect_statements(reader)
		}
		match Edits.blank_additions(
			reader.src,
			[reader.strip_edits, reader.tree_cuts, cuts].join(),
		) {
			Ok(text) => text
			# Strip mode's edits only take text out, so each blanks.
			Err(Unblankable(at)) => {
				who = "KavaOwnership.blanked_text"
				crash "${who}: strip mode's edit at byte ${at.to_str()} writes text"
			}
		}
	}

	## The ownership rules judged on a reader's tree (`tree_of`), the
	## reader's facts placed by its tokens.
	found_in : KavaState.State, Ast.Program -> Try(KavaOwnership.Found, Lexer.Fault)
	found_in = |reader, tree| {
		placed = |index| {
			here = KavaState.token_at(reader, index)
			{ line: here.line, column: here.column }
		}
		facts = {
			owned: reader.owned_declared.map(
				|declared| {
					here = placed(declared.index)
					is_this = |typed| typed.index == declared.index
					shape = match reader.typed_names.find_first(is_this) {
						Ok(typed) => Typed(typed.shape)
						Err(NotFound) => Untyped
					}
					{
						line: here.line,
						column: here.column,
						fixed: declared.fixed,
						shape: shape,
					}
				},
			),
			parameters: reader.parameter_holds.map(
				|held| {
					here = placed(held.site)
					typed = match reader.signatures.find_first(|signed| signed.site == held.site) {
						Ok(signed) => signed.parameters
						Err(NotFound) => []
					}
					shapes = typed.map(KavaOwnership.parameter_typing)
					{
						line: here.line,
						column: here.column,
						holds: held.holds,
						shapes: shapes,
					}
				},
			),
			arguments: reader.argument_holds.map(
				|held| {
					here = placed(held.index)
					{
						line: here.line,
						column: here.column,
						hold: held.hold,
					}
				},
			),
		}
		KavaOwnership.findings(tree, facts)
	}

	## A typed function's parameter's name and its declared type, if any.
	parameter_typing : KavaState.TypedParameter -> KavaOwnershipTypes.ParameterTyping
	parameter_typing = |parameter| {
		typing = match parameter.shape {
			Typed(declared, _) => Typed(declared)
			Untyped => Untyped
		}
		{ name: parameter.name, shape: typing }
	}

	## The program's ownership rules judged: what they found, or the first
	## fault.
	findings : Ast.Program, KavaOwnershipTypes.Facts -> Try(KavaOwnership.Found, Lexer.Fault)
	findings = |tree, facts| {
		start = {
			path: [],
			gathered: {
				serial: 0,
				moves: [],
				appends: [],
				captured: [],
				callees: Dict.empty(),
				matched: [],
				spent: [],
				takes: [],
				take_calls: [],
			},
			walk: {
				facts: facts,
				scopes: [],
				function: 0,
				declaring: False,
			},
		}
		out = KavaOwnershipWalk.block({ code: tree, flow: start })?
		for parameters in facts.parameters {
			place = { line: parameters.line, column: parameters.column }
			if !out.gathered.matched.contains(place) {
				line = parameters.line.to_str()
				unmatched = "the parameters' holds at line ${line} match no function"
				why = "${unmatched}, a fault of kava's own"
				return Err({
					why: why,
					line: parameters.line,
					column: parameters.column,
				})
			}
		}
		Ok({
			moves: out.gathered.moves,
			appends: out.gathered.appends,
			takes: out.gathered.takes,
			take_calls: out.gathered.take_calls,
		})
	}
}
