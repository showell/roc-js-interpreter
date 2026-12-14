## This module holds a KavaScript program read as a compiler reads it: its
## tokens, the reader's facts (KavaReader.roc), the static rules judged
## (KavaRules.roc, and unless the claims are to be measured the static cost
## check, KavaCostCheck.roc), and the subset's own parse of its text with
## every addition blanked out, each byte where it was, with the ownership
## rules judged on that tree (KavaOwnership.roc), then the type rules
## (KavaTyping.roc), which find each trap an integer's arithmetic makes. kava's own command
## (Kava.roc) writes JavaScript from it, and js-x86 compiles its tree,
## carrying what the rules found (each owned append's place) into its
## lowering: one parser, one tree.
import js.Ast
import js.Lexer
import KavaBindings
import KavaContracts
import KavaCostCheck
import KavaFacts
import KavaOwnership
import KavaOwnershipExpects
import KavaReader
import KavaRules
import KavaState
import KavaTokens
import KavaTypes
import KavaTyping
import KavaTypingProved

KavaProgram :: [].{

	## A program read: the reader's state, the tree of its text with the
	## additions blanked out (each `expect` too: the compilers' tree), and
	## what the ownership rules found on it.
	Read : {
		reader : KavaState.State,
		tree : Ast.Program,
		found : KavaOwnership.Found,
		typing : KavaTypingProved.Proved,
		# Each trap the type rules found, with the messages checked mode
		# throws there (KavaFacts), for js-x86.
		traps : List(KavaFacts.Trapped),
		# Each integer parameter's interval at entry that a proved `requires`
		# narrows (KavaContracts' `entry_ranges`), for the backends.
		required_ranges : KavaContracts.RequiredRanges,
		# The callee's place of each call of kava's own search, `indexOfFrom`,
		# which every build writes as JavaScript's (KavaTypingEdits.search_edits).
		searches : List(Ast.Where),
		# The place of each name that stands for a declared function with an
		# edge guard (KavaOutput.edge_calls), found by its binding, with that
		# guard's index in the reader's `edge_guards`; none unless `read_for`
		# was asked for them (`EdgesFound`).
		edge_callees : Dict(Ast.Where, U64),
	}

	## A program's text and the file it came from; whether an addition whose
	## enforcement isn't built refuses it (`EnforcedOnly`, every mode of kava
	## and js-x86) or is written as checked mode writes it (`Drafts`, the
	## drafts harness alone, KavaDrafts.roc, which keeps that code tested
	## until its enforcement lands); and whether its `cost`
	## claims are checked statically (`Checked`) or left to be measured
	## (`Measured`, the cost runner's counted build, whose measurement is a
	## second opinion of a claim the static check refuses).
	Given : {
		file : Str,
		text : Str,
		claims : [Checked, Measured],
		additions : [EnforcedOnly, Drafts],
	}

	## A step of `read` up to the ownership rules, in `read`'s order: a
	## refusal there is named by it (kava-compiler's `kava-found 1` oracle
	## prints the step). One tag a line: kava-compiler's
	## scripts/found_format.shale reads them.
	Step : [
		Tokens,
		Reader,
		Claims,
		Ghosts,
		Tree,
		Expects,
		Defaults,
		Math,
		Searches,
		Builtins,
		Found,
	]

	## The first refusal up to the ownership rules, and the step that made it.
	Refusal : { step : KavaProgram.Step, fault : Lexer.Fault }

	## A step of `read` after the ownership rules, in `read`'s order: a
	## refusal there is named by it (kava-compiler's `kava-proved 1` oracle
	## prints the step). `Step` stays the steps `found_of` takes, since
	## kava-compiler's found_format.shale holds it to them; these are a
	## second union, held to `read_steps`' calls by its proved_format.shale.
	## One tag a line: that script reads them. `ExpectsCut` is the
	## compilers' tree, read again with each `expect` cut.
	ReadStep : [
		Handovers,
		BlockFunctions,
		EarlyCalls,
		Cost,
		EnforcedOnly,
		Typing,
		Contracts,
		Arity,
		ExpectsCut,
	]

	## The first refusal of `read`, and the step that made it: one of
	## `found_of`'s (`Prefix`) or one after it (`After`).
	ReadRefusal : {
		step : [Prefix(KavaProgram.Step), After(KavaProgram.ReadStep)],
		fault : Lexer.Fault,
	}

	## A program read up to and including the ownership rules: what `read`
	## goes on from.
	Owned : {
		reader : KavaState.State,
		tree : Ast.Program,
		bindings : KavaBindings.Bindings,
		found : KavaOwnership.Found,
	}

	## `read`'s steps up to the ownership rules' `found_in`, the one home of
	## their order: `read` goes on from its answer, and kava-compiler's
	## `kava-found 1` printer prints it.
	found_of : {
		file : Str,
		text : Str,
		additions : [EnforcedOnly, Drafts],
	} -> Try(KavaProgram.Owned, KavaProgram.Refusal)
	found_of = |{ file, text, additions }| {
		src = text.to_utf8()
		tokens = KavaProgram.at_step(KavaTokens.spanned_tokens_of(src), Tokens)?
		reader = KavaProgram.at_step(
			KavaReader.program({
				src: src,
				tokens: tokens,
				file: file,
				contracts: if additions == EnforcedOnly {
					Proved
				} else {
					Guarded
				},
			}),
			Reader,
		)?
		# Each claim's size is held to typed parameters before any other rule
		# reads the program; the drafts harness judges no claim.
		if additions == EnforcedOnly {
			KavaProgram.at_step(KavaRules.claims_measured(reader), Claims)?
		}
		KavaProgram.at_step(KavaRules.ghosts_kept_apart(reader), Ghosts)?
		tree = KavaProgram.at_step(KavaOwnership.tree_of(reader, ExpectsAsCode), Tree)?
		KavaProgram.at_step(KavaOwnershipExpects.expects_read_only(reader), Expects)?
		# The rules that resolve a name find its variable here, read once from
		# the tree. The defaults rule reads them before the ownership rules
		# run, so no program it refuses pays for those, and no default of a
		# parameter reaches them.
		bindings = KavaBindings.of(tree)
		KavaProgram.at_step(KavaRules.defaults_held(bindings), Defaults)?
		KavaProgram.at_step(KavaRules.math_held(bindings), Math)?
		KavaProgram.at_step(KavaRules.searches_held(bindings), Searches)?
		KavaProgram.at_step(KavaRules.builtins_kept(bindings), Builtins)?
		found = KavaProgram.at_step(KavaOwnership.found_in(reader, tree), Found)?
		Ok({ reader, tree, bindings, found })
	}

	## A step's answer, its fault named by the step.
	at_step : Try(a, Lexer.Fault), KavaProgram.Step -> Try(a, KavaProgram.Refusal)
	at_step = |answer, step| match answer {
		Ok(value) => Ok(value)
		Err(fault) => Err({ step, fault })
	}

	## A step's answer after `found_of`, its fault named by the step.
	read_step_answer : Try(a, Lexer.Fault), KavaProgram.ReadStep -> Try(a, KavaProgram.ReadRefusal)
	read_step_answer = |answer, step| match answer {
		Ok(value) => Ok(value)
		Err(fault) => Err({ step: After(step), fault })
	}

	## The program read and judged, or the first refusal, with no edge
	## callees: strip mode and the compilers write no edge guard.
	read : KavaProgram.Given -> Try(KavaProgram.Read, Lexer.Fault)
	read = |given| KavaProgram.read_for(given, EdgesUnused)

	## `read`, with the edge callees found when a checked build will write
	## their guards (`EdgesFound`, KavaOutput.edge_calls), and none
	## otherwise, so a mode that writes none never pays for them.
	read_for : KavaProgram.Given, [EdgesFound, EdgesUnused] -> Try(KavaProgram.Read, Lexer.Fault)
	read_for = |given, edges| match KavaProgram.read_steps(given, edges) {
		Ok(program) => Ok(program)
		Err(refusal) => Err(refusal.fault)
	}

	## `read_for`'s steps, the one home of their order after `found_of`: its
	## first refusal is named by its step, which kava-compiler's
	## `kava-proved 1` printer prints; kava's commands take the fault alone.
	read_steps : KavaProgram.Given,
	[EdgesFound, EdgesUnused] -> Try(
		KavaProgram.Read,
		KavaProgram.ReadRefusal,
	)
	read_steps = |{ file, text, claims, additions }, edges| {
		owned = match KavaProgram.found_of({ file, text, additions }) {
			Ok(prefix) => prefix
			Err(refusal) => return Err({ step: Prefix(refusal.step), fault: refusal.fault })
		}
		{ reader, tree, bindings, found } = owned
		searches = KavaRules.search_calls(bindings)
		edge_callees = match edges {
			EdgesFound => KavaProgram.edge_callees_of(reader, bindings)
			EdgesUnused => Dict.empty()
		}
		written_methods = bindings.written_methods
		# Each call's count has one judge. Where the type rules run, theirs,
		# by each receiver's type; elsewhere KavaRules.arity_held's, by a
		# global's name or a known array's or string's kind, judged here while
		# the bindings are held and reported where the type rules' faults
		# would be.
		is_typing_run = additions == EnforcedOnly and KavaTyping.is_judged(reader)
		arity = if (is_typing_run) Ok({}) else KavaRules.arity_held(bindings)
		KavaProgram.read_step_answer(KavaRules.handovers_held(reader, bindings), Handovers)?
		program_scope = KavaBindings.program_scope(tree)
		KavaProgram.read_step_answer(
			KavaRules.block_functions_held(bindings, program_scope),
			BlockFunctions,
		)?
		KavaProgram.read_step_answer(
			KavaRules.early_calls_held(reader, { bindings, program_scope }),
			EarlyCalls,
		)?
		if claims == Checked {
			KavaProgram.read_step_answer(KavaCostCheck.claims_held(reader, bindings), Cost)?
		}
		# The type rules prove scalar types alone; a draft's other types are
		# never proved, so the drafts harness writes them unjudged.
		contracted_typing = if additions == EnforcedOnly {
			KavaProgram.read_step_answer(KavaRules.enforced_only(reader), EnforcedOnly)?
			# Contracts find each call's callee by its binding. A program with
			# none lets the bindings go here, before the type rules run, so
			# their tables aren't held through them (kava/compile_scaling.shale's
			# methods kernel: 8% of its heap at n = 160).
			contracted = if reader.contracted_functions.is_empty() {
				Uncontracted
			} else {
				Contracted(bindings)
			}
			proved = KavaProgram.read_step_answer(
				KavaTyping.found_in(reader, { tree, written_methods }),
				Typing,
			)?
			required_ranges = match contracted {
				Contracted(kept) =>
					KavaProgram.read_step_answer(
						KavaContracts.proved_in({ reader, tree, bindings: kept }),
						Contracts,
					)?
				Uncontracted => Dict.empty()
			}
			{ typing: proved, required_ranges }
		} else {
			{ typing: KavaTypingProved.nothing_proved, required_ranges: Dict.empty() }
		}
		KavaProgram.read_step_answer(arity, Arity)?
		typing = contracted_typing.typing
		# The passes read each `expect` as ordinary code; the compilers' tree
		# has none, as strip mode writes none, so no compiler meets one.
		compiled = if reader.expects.is_empty() {
			tree
		} else {
			KavaProgram.read_step_answer(KavaOwnership.tree_of(reader, ExpectsCut), ExpectsCut)?
		}
		is_stated = |trap| reader.expects.any(
			|expected| KavaState.is_place_inside(expected.span, trap.at),
		)
		Ok({
			reader: reader,
			tree: compiled,
			found: found,
			typing: typing,
			traps: typing.traps.drop_if(is_stated).map(
				|trap| KavaFacts.trap_messages(reader, trap),
			),
			required_ranges: contracted_typing.required_ranges,
			searches,
			edge_callees,
		})
	}

	## The places of the names that stand for a declared function with an
	## edge guard, read while the bindings are held. The bug this fixes:
	## checked mode guarded every call spelled as such a function's name, so
	## an untyped body's own `half` (a local, a parameter) took the global
	## `half`'s guard and failed where node runs. A name is guarded only
	## where its binding is that declaration's, and takes that declaration's
	## own guard: every guarded declaration is registered, so a later one of
	## a name keeps its guard. Two declarations of one name in one scope bind
	## one variable, which JavaScript gives the later function, so its guard
	## is the later one's.
	##
	## A `size` generator's body and a ghost statement are code a checked
	## build keeps, but the program's tree blanks them whole, as strip mode
	## deletes them, so the names in them had no binding there and their
	## calls lost their guards (kava/lib/raster.kava's `span_fill`). With
	## either, the names are bound on KavaOwnership.edge_tree_of's tree,
	## which keeps them as a checked build writes them, a generator's header
	## moved as KavaOwnership.size_headers says.
	##
	## A KNOWN GAP: edge_tree_of's text is parsed by the subset's parser,
	## which the code inside a ghost or a generator was never held to (a
	## ghost's `==`). Where it refuses, nothing is refused: the program's own
	## bindings are taken, and a call inside those bodies stays unguarded,
	## as before the fix, so no mode accepts or refuses differently.
	edge_callees_of : KavaState.State, KavaBindings.Bindings -> Dict(Ast.Where, U64)
	edge_callees_of = |reader, program_bindings| {
		if reader.edge_guards.is_empty() {
			return Dict.empty()
		}
		is_kept = !reader.size_cuts.is_empty() or !reader.ghost_statements.is_empty()
		kept = if is_kept {
			match KavaOwnership.edge_tree_of(reader) {
				Ok(tree) => Kept(tree)
				Err(_) => Unkept
			}
		} else {
			Unkept
		}
		# The places edge_tree_of's tree moves: none on the program's own.
		{ bindings, headers } = match kept {
			Kept(tree) => {
				bindings: KavaBindings.of(tree),
				headers: KavaOwnership.size_headers(reader),
			}
			Unkept => { bindings: program_bindings, headers: [] }
		}
		# A place in the program, as the bound tree places it.
		tree_place = |at| {
			var $column = at.column
			for header in headers {
				if header.line == at.line and header.column < at.column {
					edit = header.edit
					$column = $column + edit.text.to_utf8().len() - (edit.end - edit.start)
				}
			}
			{ line: at.line, column: $column }
		}
		placed = |index| {
			here = KavaState.token_at(reader, index)
			moved = tree_place({ line: here.line, column: here.column })
			"${moved.line.to_str()}:${moved.column.to_str()}"
		}
		var $guard_at = Dict.empty()
		var $names = Set.empty()
		var $index = 0
		for guarded in reader.edge_guards {
			$names = $names.insert(guarded.name)
			$guard_at = $guard_at.insert(
				placed(guarded.site),
				{ index: $index, site: guarded.site },
			)
			$index = $index + 1
		}
		names = $names
		guard_at = $guard_at
		var $in_scope = Dict.empty()
		for (variable, name) in bindings.declarations.to_list() {
			$in_scope = $in_scope.insert("${variable.scope.to_str()} ${name}", variable)
		}
		in_scope = $in_scope
		var $guard_of = Dict.empty()
		for function in bindings.functions {
			match (
				guard_at.get(KavaContracts.site_key(function.at)),
				bindings.parents.get(function.serial),
			) {
				(Ok(guard), Ok(around)) =>
					match in_scope.get("${around.to_str()} ${function.name}") {
						Ok(variable) => {
							is_later = match $guard_of.get(variable) {
								Ok(held) => guard.site > held.site
								Err(_) => True
							}
							if is_later {
								$guard_of = $guard_of.insert(variable, guard)
							}
						}
						Err(_) => {}
					}
				_ => {}
			}
		}
		guard_of = $guard_of
		var $places = Dict.empty()
		for token in reader.tokens {
			match token.kind {
				Name(word) if names.contains(word) => {
					at = { line: token.line, column: token.column }
					match KavaBindings.place_at(bindings, { at: tree_place(at), name: word }) {
						Bound(variable) =>
							match guard_of.get(variable) {
								Ok(guard) => {
									$places = $places.insert(at, guard.index)
								}
								Err(_) => {}
							}
						_ => {}
					}
				}
				_ => {}
			}
		}
		$places
	}

	## What the type rules hand on for a small program (kava/README.md's
	## "What the type rules hand on"), nothing when it is refused.
	proved_of : Str -> KavaTypingProved.Proved
	proved_of = |text| match KavaProgram.read({
		file: "proved.kava",
		text,
		claims: Checked,
		additions: EnforcedOnly,
	}) {
		Ok(program) => program.typing
		Err(_) => KavaTypingProved.nothing_proved
	}

	## Typed functions, an untyped one, and a call of each, the places the
	## expects below name by line and column.
	proved_program : Str
	proved_program = Str.join_with(
		[
			"function sum(n: i32): i32 {",
			"  let total: i32 = 0;",
			"  for (let i: i32 = 0; i < n; i++) {",
			"    total += i;",
			"  }",
			"  return total;",
			"}",
			"function size(s: string): i64 {",
			"  return s.length + 1;",
			"}",
			"function show(v) {",
			"  return v;",
			"}",
			"console.log(sum(4), size(\"ab\"), show(1));",
		],
		"\n",
	)

	## Item reads of typed arrays, of an untyped parameter and of an array
	## written with no type, the places an expect below names by line and
	## column.
	proved_items_program : Str
	proved_items_program = Str.join_with(
		[
			"function first(cells: boolean[], i: i64): boolean {",
			"  return cells[i];",
			"}",
			"function head(xs) {",
			"  return xs[0];",
			"}",
			"const totals: i64[] = [3, 4];",
			"const names = [\"a\", \"b\"];",
			"console.log(first([true], 0), head([1]), totals[1], names[0]);",
		],
		"\n",
	)

	## Arrays written out in typed places, and two in untyped ones, the
	## places an expect below names by line and column: `?:`'s arms under a
	## `return`, an argument, a nested literal and its empty item, an empty
	## literal under a typed `const`; an untyped `const`'s literal of agreed
	## items, and an untyped parameter's argument.
	proved_literals_program : Str
	proved_literals_program = Str.join_with(
		[
			"function pick(flag: boolean): boolean[] {",
			"  return flag ? [true, false] : [];",
			"}",
			"function count(cells: boolean[]): i64 {",
			"  return cells.length;",
			"}",
			"function rows(): boolean[][] {",
			"  return [[true], []];",
			"}",
			"function show(v) {",
			"  return v;",
			"}",
			"const totals: i64[] = [];",
			"const names = [\"a\", \"b\"];",
			"console.log(count([false, true]), pick(true), rows(), totals, names, show([1]));",
		],
		"\n",
	)

	## An array written out in a typed place keeps its type at its `[`,
	## wherever the place is: a `?:` arm under a `return` (an empty one
	## too), an argument, a nested literal and each of its items, an empty
	## literal under a typed `const`. One with no typed place keeps none,
	## even when its items agree on a type: an untyped `const`'s, and an
	## untyped parameter's argument.
	expect {
		proved = KavaProgram.proved_of(KavaProgram.proved_literals_program)
		literal = |line, column| proved.expressions.get({ node: ArrayLit, at: { line, column } })
		booleans = Items(Boolean)
		arms = literal(2, 17) == Ok(booleans) and literal(2, 33) == Ok(booleans)
		argument = literal(15, 19) == Ok(booleans)
		nested = literal(8, 10) == Ok(Items(booleans))
			and literal(8, 11) == Ok(booleans)
			and literal(8, 19) == Ok(booleans)
		empty = literal(13, 23) == Ok(Items(Whole64))
		untyped = literal(14, 15).is_err() and literal(15, 75).is_err()
		arms and argument and nested and empty and untyped
	}

	## A typed array's copies and a typed literal's readers, the places an
	## expect below names by line and column: a destructuring's rest, a
	## Set's source, a spread literal's source, and two literals kept beside
	## them (a `push` takes one plain value, so it spreads none).
	proved_copies_program : Str
	proved_copies_program = Str.join_with(
		[
			"const cells: boolean[] = [true, false, true];",
			"const [first, ...rest] = cells;",
			"const seen: Set<i32> = new Set([1, 2]);",
			"const more: boolean[] = [...[false], true];",
			"more.push(true);",
			"const kept: boolean[] = [false];",
			"console.log(first, rest, seen.size, more, kept);",
		],
		"\n",
	)

	## A destructuring's rest is a typed array made there, so its type is
	## kept at the rest's name (`Rest`). A literal whose place only reads
	## its items (a Set's source, a spread's source) keeps no site, so it is
	## made as an untyped literal is; the literals that are kept beside them
	## (a declaration's, the spread's own outer literal) keep theirs.
	expect {
		proved = KavaProgram.proved_of(KavaProgram.proved_copies_program)
		literal = |line, column| proved.expressions.get({ node: ArrayLit, at: { line, column } })
		booleans = Items(Boolean)
		rest = proved.expressions.get({ node: Rest, at: { line: 2, column: 18 } }) == Ok(booleans)
		kept = literal(
			1,
			26,
		) == Ok(booleans) and literal(4, 25) == Ok(booleans) and literal(6, 25) == Ok(booleans)
		consumed = literal(3, 32).is_err() and literal(4, 29).is_err() and literal(5, 14).is_err()
		rest and kept and consumed
	}

	## `indexOfFrom` read as a value is refused, and a call of it is a search
	## call, a property of that name none.
	expect {
		bindings_of = |text| {
			src = text.to_utf8()
			tokens = KavaTokens.spanned_tokens_of(src) ?? crash "KavaProgram: the expect's tokens"
			program = KavaReader.program({
				src,
				tokens,
				file: "s.kava",
				contracts: Proved,
			})
			reader = program ?? crash "KavaProgram: the expect's program reads"
			tree = KavaOwnership.tree_of(reader, ExpectsAsCode) ?? crash "KavaProgram: its tree"
			KavaBindings.of(tree)
		}
		aliased = bindings_of("const f = indexOfFrom;\nconsole.log(f);")
		declared = "const o = { indexOfFrom: 1 };\n"
		logged = "console.log(indexOfFrom(\"ab\", \"b\", 1), o.indexOfFrom);"
		called = bindings_of("${declared}${logged}")
		refused = KavaRules.searches_held(aliased).is_err()
		held = KavaRules.searches_held(called) == Ok({})
		refused and held and KavaRules.search_calls(called) == [{ line: 2, column: 13 }]
	}

	## A typed place refuses a literal whose item doesn't fit it, where the
	## same literal of fitting items is read, its type kept at its `[`.
	expect {
		read_of = |text| KavaProgram.read({
			file: "l.kava",
			text,
			claims: Checked,
			additions: EnforcedOnly,
		})
		fitting = "const cells: boolean[] = [true];\nconsole.log(cells);"
		misfit = "const cells: boolean[] = [1];\nconsole.log(cells);"
		kept = KavaProgram.proved_of(fitting).expressions.get({
			node: ArrayLit,
			at: { line: 1, column: 26 },
		}) == Ok(Items(Boolean))
		kept and read_of(fitting).is_ok() and read_of(misfit).is_err()
	}

	## A local typed where it is declared keeps its type: `total` is an i32,
	## and so is its `+=` with `i` an i32.
	expect {
		proved = KavaProgram.proved_of(KavaProgram.proved_program)
		agreed = proved.bindings.get({ line: 2, column: 7 }) == Ok(Whole32)
		added = proved.expressions.get({ node: Binary, at: { line: 4, column: 5 } }) == Ok(Whole32)
		agreed and added
	}

	## Typed parameters and a loop's typed `let` by their names' places,
	## and the loop's `i++` by its target's, as its bytecode places it.
	expect {
		proved = KavaProgram.proved_of(KavaProgram.proved_program)
		parameter = proved.bindings.get({ line: 1, column: 14 }) == Ok(Whole32)
		text = proved.bindings.get({ line: 8, column: 15 }) == Ok(Text)
		counter = proved.bindings.get({ line: 3, column: 12 }) == Ok(Whole32)
		stepped = proved.expressions.get({ node: Step, at: { line: 3, column: 31 } }) == Ok(Whole32)
		parameter and text and counter and stepped
	}

	## A literal takes its type from its context: `s.length + 1` is an i64,
	## kept at the `+`; the literal itself has no place of its own.
	expect {
		proved = KavaProgram.proved_of(KavaProgram.proved_program)
		proved.expressions.get({ node: Binary, at: { line: 9, column: 19 } }) == Ok(Whole64)
	}

	## A string's `.length` is an i64, kept at its `.`.
	expect {
		proved = KavaProgram.proved_of(KavaProgram.proved_program)
		proved.expressions.get({ node: Member, at: { line: 9, column: 11 } }) == Ok(Whole64)
	}

	## An item read of a typed array has its item type, kept at its `[`: a
	## `boolean[]`'s a boolean, an `i64[]`'s an i64. One of an untyped
	## parameter, or of an array written with no type, has none.
	expect {
		proved = KavaProgram.proved_of(KavaProgram.proved_items_program)
		item = |line, column| proved.expressions.get({ node: Index, at: { line, column } })
		booleans = item(2, 15) == Ok(Boolean)
		wholes = item(9, 48) == Ok(Whole64)
		untyped = item(5, 12).is_err()
		inferred = item(9, 58).is_err()
		booleans and wholes and untyped and inferred
	}

	## A comparison of two i32s is a boolean; a call of a typed function has
	## its result's type, one of an untyped function none.
	expect {
		proved = KavaProgram.proved_of(KavaProgram.proved_program)
		compared = proved.expressions.get({
			node: Binary,
			at: { line: 3, column: 26 },
		}) == Ok(Boolean)
		called = proved.expressions.get({ node: Call, at: { line: 14, column: 16 } }) == Ok(Whole32)
		untyped = proved.expressions.get({ node: Call, at: { line: 14, column: 37 } }).is_err()
		compared and called and untyped
	}

	## A `requires` the caller's `if` proves is read; one it doesn't, refused
	## (KavaContracts).
	expect {
		read_of = |text| KavaProgram.read({
			file: "c.kava",
			text,
			claims: Checked,
			additions: EnforcedOnly,
		})
		callee = "function f(n: i32): i32 requires 0 <= n { return n; }\n"
		proved = Str.concat(
			"function g(m: i32): i32 { if (m >= 0) return f(m); return 0; }\n",
			"console.log(g(1));",
		)
		unproved = "function g(m: i32): i32 { return f(m); }\nconsole.log(g(1));"
		read_of(Str.concat(callee, proved)).is_ok() and read_of(
			Str.concat(callee, unproved),
		).is_err()
	}

	## The intervals a proved `requires` gives a function's integer
	## parameters at entry (KavaContracts' `entry_ranges`), by name, for a
	## function whose definition starts the program.
	required_ranges_of_program : Str -> List((Str, { low : I64, high : I64 }))
	required_ranges_of_program = |text| match KavaProgram.read({
		file: "e.kava",
		text,
		claims: Checked,
		additions: EnforcedOnly,
	}) {
		Ok(program) =>
			match program.required_ranges.get({ line: 1, column: 1 }) {
				Ok(ranges) => ranges.to_list()
				Err(_) => []
			}
		Err(fault) => crash "KavaProgram.required_ranges_of_program: refused: ${fault.why}"
	}

	## `f(x, y)` with `clause` as its `requires`, called once, as its
	## entry's intervals give them.
	required_ranges_of_clause : Str -> List((Str, { low : I64, high : I64 }))
	required_ranges_of_clause = |clause| KavaProgram.required_ranges_of_program(
		Str.join_with(
			[
				"function f(x: i64, y: i64): i64 requires ${clause} {",
				"  return x;",
				"}",
				"const N: i64 = 10;",
				"console.log(f(1, 2));",
			],
			"\n",
		),
	)

	## Each accepted shape bounds its parameter at entry, met with its type's
	## range (KavaTypes.integer_range: an `i64` is a safe integer): below
	## (`0 <= x`, `x > 0`), above by a constant (`x < 10`, a top-level
	## `const`), and both (`&&`), which leaves `y` alone.
	expect {
		safe = KavaTypes.safe_integer_range.high
		ranges = |clause| KavaProgram.required_ranges_of_clause(clause)
		ranges("0 <= x") == [("x", { low: 0, high: safe })]
			and ranges("x > 0") == [("x", { low: 1, high: safe })]
			and ranges("x < 10") == [("x", { low: -safe, high: 9 })]
			and ranges("x < N") == [("x", { low: -safe, high: 9 })]
			and ranges("0 <= x && x < 10") == [("x", { low: 0, high: 9 })]
			and ranges("0 <= x && 0 <= y") == [
				("x", { low: 0, high: safe }),
				("y", { low: 0, high: safe }),
			]
	}

	## Each near miss gives no interval: two parameters compared (no
	## interval past the type's), an `||` (its two sides joined), and a
	## `number` parameter or an untyped one (no integer type).
	expect {
		untyped = "function f(x) requires 0 <= x { return x; }\nconsole.log(f(1));"
		number = Str.join_with(
			[
				"function f(x: number): number requires 0 <= x {",
				"  return x;",
				"}",
				"console.log(f(1));",
			],
			"\n",
		)
		ranges = |clause| KavaProgram.required_ranges_of_clause(clause)
		ranges("x < y") == []
			and ranges("0 <= x || x < -5") == []
			and KavaProgram.required_ranges_of_program(number) == []
			and KavaProgram.required_ranges_of_program(untyped) == []
	}

	## Whether the static cost check alone refuses a program: refused with
	## its claims checked, it is read with them left to be measured.
	is_cost_refused : Str -> Bool
	is_cost_refused = |text| {
		read_with = |claims| KavaProgram.read({
			file: "c.kava",
			text,
			claims,
			additions: EnforcedOnly,
		})
		read_with(Checked).is_err() and read_with(Measured).is_ok()
	}

	## The loop forms the cost check judges: a countdown and a bound written
	## the other way round walk their claimed array; `!==` is no form it
	## judges.
	expect {
		read_of = |text| KavaProgram.read({
			file: "c.kava",
			text,
			claims: Checked,
			additions: EnforcedOnly,
		})
		source = |loop| Str.join_with(
			[
				"function f(xs: i64[]): i64 cost linear(xs.length) {",
				"  let s: i64 = 0;",
				"  ${loop} s++;",
				"  return s;",
				"}",
				"size f(n) {",
				"  return [[n]];",
				"}",
			],
			"\n",
		)
		walked = |loop| read_of(source(loop))
		down = walked("for (let i: i64 = xs.length; i > 0; i--)").is_ok()
		reversed = walked("for (let i: i64 = 0; xs.length > i; i++)").is_ok()
		unequal = KavaProgram.is_cost_refused(source("for (let i: i64 = 0; i !== xs.length; i++)"))
		down and reversed and unequal
	}

	## A variable step and a start are held to the function's own
	## `requires`: at least 1 for the step, at least 0 for the start.
	expect {
		read_of = |text| KavaProgram.read({
			file: "c.kava",
			text,
			claims: Checked,
			additions: EnforcedOnly,
		})
		source = |head, loop| Str.join_with(
			[
				"function f(n: i32, k: i32): i32 requires ${head} cost linear(n) {",
				"  let t: i32 = 0;",
				"  ${loop} t++;",
				"  return t;",
				"}",
				"size f(n) {",
				"  return [n, 1];",
				"}",
				"console.log(f(4, 1));",
			],
			"\n",
		)
		counted = |head, loop| read_of(source(head, loop))
		stepped = counted("0 <= n && k >= 1", "for (let i: i32 = 0; i < n; i += k)").is_ok()
		unstepped = KavaProgram.is_cost_refused(
			source("0 <= n && k >= 0", "for (let i: i32 = 0; i < n; i += k)"),
		)
		floored = counted("0 <= k && k <= n", "for (let i: i32 = k; i < n; i++)").is_ok()
		unfloored = KavaProgram.is_cost_refused(
			source("k <= n", "for (let i: i32 = k; i < n; i++)"),
		)
		stepped and unstepped and floored and unfloored
	}

	## A local that reads itself in its initializer, `const a = a + 1`, is
	## no proved floor: the proof meets its own variable again and ends,
	## "not proved", rather than going round. The cost check reads it before
	## the type rules, whose forward-read rule would refuse it, so the
	## refusal is the floor's.
	expect {
		text = Str.join_with(
			[
				"function scan(n: i64): i64 cost linear(n) {",
				"  let count: i64 = 0;",
				"  const a = a + 1;",
				"  for (let j = a; j < n; j++) count++;",
				"  return count;",
				"}",
				"size scan(n) {",
				"  return [n];",
				"}",
			],
			"\n",
		)
		floor = Str.join_with(
			[
				"cost: the loop at line 4 counts from `a`, which kava can't prove is at least 0, ",
				"so it can run more times than its bound: ",
				"count from what kava proves is at least 0: a number at least 0, ",
				"an array's or a string's length, a parameter its `requires` bounds below, ",
				"the counter of a loop counting up from one of these, a `+` of these, ",
				"a `%` whose left side is one, ",
				"or a local given one of these once and never written again",
			],
			"",
		)
		judged = KavaProgram.read({
			file: "floor.kava",
			text,
			claims: Checked,
			additions: EnforcedOnly,
		})
		match judged {
			Err(fault) => fault.why == floor and fault.line == 4 and fault.column == 3
			Ok(_) => False
		}
	}

	## The walked array's length written by a destructuring, an array's or an
	## object's pattern, inside the loop, may grow it: the cost check refuses
	## the loop. The type rules refuse the same write (a pattern can't hold
	## what it writes to a typed array's length), and a program's other
	## type faults (`const z: i64 = "s"`) after it too; the cost check reads
	## the program first, so the refusal is the loop's.
	expect {
		source = |extra, write| Str.join_with(
			[
				"function f(xs: i64[]): i64 cost linear(xs.length) {",
				"  const n0 = xs.length;",
				"  let s: i64 = 0;${extra}",
				"  for (let i: i64 = 0; i < xs.length; i++) {",
				"    s += 1;",
				"    if (xs.length < n0 * n0) ${write};",
				"  }",
				"  return s;",
				"}",
				"size f(n) {",
				"  return [Array.from({ length: n }, (_, i) => i)];",
				"}",
			],
			"\n",
		)
		grows = Str.join_with(
			[
				"cost: the loop at line 4 walks `xs`, ",
				"which its body writes in a destructuring at line 6, ",
				"so kava can't bound its trips by the claim `xs.length`: ",
				"grow a fresh array instead, and walk it after the loop",
			],
			"",
		)
		is_grown = |text| match KavaProgram.read({
			file: "grows.kava",
			text,
			claims: Checked,
			additions: EnforcedOnly,
		}) {
			Err(fault) => fault.why == grows and fault.line == 4 and fault.column == 3
			Ok(_) => False
		}
		listed = is_grown(source("", "[xs.length] = [xs.length + 1]"))
		object = is_grown(source("", "({ v: xs.length } = { v: xs.length + 1 })"))
		mistyped = is_grown(source(" const z: i64 = \"s\";", "[xs.length] = [xs.length + 1]"))
		listed and object and mistyped
	}

	## Every function has a signature, an untyped one's types `Unknown`.
	expect {
		proved = KavaProgram.proved_of(KavaProgram.proved_program)
		shown = proved.signatures.values().find_first(|signature| signature.name == "show")
		summed = proved.signatures.values().find_first(|signature| signature.name == "sum")
		untyped = {
			name: "show",
			parameters: [{ name: "v", proof: Unknown }],
			result: Unknown,
		}
		typed = {
			name: "sum",
			parameters: [{ name: "n", proof: Proved(Whole32) }],
			result: Proved(Whole32),
		}
		shown == Ok(untyped) and summed == Ok(typed) and proved.signatures.len() == 3
	}
}
