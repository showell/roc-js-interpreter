## This module holds KavaScript's static rules, judged once the program is
## read, from the names it met (`KavaState.Use`), each broken one a fault at
## its line and column:
##
## - **Non-interference:** ordinary code never names a ghost (a `ghost let`'s
##   or `ghost const`'s name, or a class's ghost field), and declares no name
##   a ghost has; and a ghost writes only ghosts. Deleting every ghost then
##   can't change what the program does. A ghost's name is one name in the
##   whole file, so the rule needs no scopes. A ghost's calls are trusted:
##   a ghost that calls a method that writes ordinary state isn't seen.
## - **Only what is enforced:** an addition whose enforcement isn't built
##   (a type KavaTyping doesn't prove, `requires`, `ensures`, `invariant`, a loop's `cost`, a `cost`
##   claim with no `size` generator to measure it) refuses the program, in
##   every mode (`enforced_only`, kava/README.md's "The principles").
## - `own` hands over a `let` or a parameter: a `const` can't be poisoned
##   (an owned `const` is written as a `let` in a checked build, and so may
##   be). The rules of what is spent where are KavaOwnership's, on every
##   path.
##
## It also writes the checked build's reads of a handed-over name, each
## through `$kava_live`, which throws when the name holds the poison, and
## the poison at each hand-over KavaOwnership found that the reader didn't
## write (`let t = s` of an owned `s`).
import js.Ast
import js.Lexer
import Edits
import KavaBindings
import KavaChecks
import KavaCoercions
import KavaCost
import KavaCostSize
import KavaState
import KavaTypes

KavaRules :: [].{
	fault_at : KavaState.Use, Str -> Lexer.Fault
	fault_at = |met, why| {
		why: why,
		line: met.line,
		column: met.column,
	}

	## Each `cost` claim, in the order the program writes them, held to what
	## a claim may measure, before any other rule reads the program, so no
	## loop is judged against a size that is a guess. In order, so the first
	## refusal's fix leads to a program the next rule passes:
	## - a claim on a method, a constructor or an arrow isn't enforced yet;
	## - a claim needs its function's `size` generator, which measures it;
	## - each name of its size is a parameter of its function: a body's
	##   local, a top-level value or a name nothing declares is no size;
	## - that parameter carries a type (a defaulted parameter is left to
	##   `defaults_held`, a rest one to the cost check's shape rule, whose
	##   fixes come first);
	## - the type fits its use: a `.length` is an array's or a string's, and
	##   a name by itself is a number's.
	claims_measured : KavaState.State -> Try({}, Lexer.Fault)
	claims_measured = |reader| {
		# An addition whose enforcement isn't built is refused by its place,
		# as `enforced_only` refuses: a drafted one before the claim comes
		# first, whatever the claim's own fault.
		drafted_first = reader.drafted.map(|drafted| drafted.index).min()
		for costed in reader.cost_claims {
			at = KavaState.token_at(reader, costed.claim.token)
			refuse = |why| match drafted_first {
				Ok(index) if index < costed.claim.token => KavaRules.enforced_only(reader)
				_ => Err({ why, line: at.line, column: at.column })
			}
			named = if costed.name != "" {
				"`${costed.name}`"
			} else if costed.bound_to != "" {
				"the function expression given to `${costed.bound_to}`"
			} else {
				"a function with no name"
			}
			unbuilt = match costed.kind {
				Function => ""
				Method => "a method"
				Constructor => "a constructor"
				Arrow => "an arrow function"
			}
			unusable = "isn't enforced yet, so a program can't use it"
			if unbuilt != "" {
				return refuse("a `cost` claim on ${unbuilt} ${unusable}")
			}
			if costed.name == "" and costed.bound_to != "" {
				declare = "declare it, `function ${costed.bound_to}(...)`"
				return refuse("a `cost` claim on ${named} ${unusable}: ${declare}")
			}
			if costed.name == "" or !reader.sizes.contains(costed.name) {
				unmeasured = "a `cost` claim on ${named}, which has no `size` generator,"
				return refuse("${unmeasured} ${unusable}")
			}
			match costed.claim.over {
				Over({ size, .. }) => {
					for (root, measure) in KavaRules.measured_roots(size) {
						fault = KavaRules.root_fault(reader, { costed, named, root, measure })
						if fault != "" {
							return refuse("cost: ${fault}")
						}
					}
				}
				Constant => {}
			}
		}
		Ok({})
	}

	## Each name a claim's size measures, and how: `xs` of `xs.length` by its
	## length, `n` by itself, and a difference `a - b`'s `b`, which is
	## subtracted, a number.
	measured_roots : KavaCostSize.ClaimSize -> List((Str, KavaRules.RootUse))
	measured_roots = |size| {
		var $roots = []
		for term in size.terms {
			$roots = match term {
				Plain(atom) => $roots.append((atom.root, KavaRules.measure_of(atom.measure)))
				Difference({ larger, smaller }) => {
					with_larger = $roots.append((larger.root, KavaRules.measure_of(larger.measure)))
					with_larger.append((smaller, Subtracted))
				}
			}
		}
		$roots
	}

	## How a claim's size uses a name: by its length, by itself, or
	## subtracted, a difference's smaller side.
	RootUse : [Length, Value, Subtracted]

	measure_of : [Value, Length] -> KavaRules.RootUse
	measure_of = |measure| match measure {
		Value => Value
		Length => Length
	}

	## A sum's names by their measure, and a difference's two names.
	expect {
		parsed = KavaCostSize.parse("xs.length + n + to - from")
		size = parsed ?? crash "KavaRules: the expect's size parses"
		KavaRules.measured_roots(size) == [
			("xs", Length),
			("n", Value),
			("to", Value),
			("from", Subtracted),
		]
	}

	## Why a name of a claim's size is no size of a typed parameter, or ""
	## when it is one. A defaulted or a rest parameter is judged too: the
	## rule that refuses it after (`defaults_held`, or the cost check's
	## shape rule, which runs in no counted build) comes later.
	root_fault : KavaState.State,
	{
		costed : KavaState.Costed,
		named : Str,
		root : Str,
		measure : KavaRules.RootUse,
	} -> Str
	root_fault = |reader, { costed, named, root, measure }| {
		example = match measure {
			Length => "`${root}: T[]` for an array of T, or `${root}: string`"
			Value | Subtracted => "`${root}: i64`"
		}
		said = if costed.result_said {
			""
		} else {
			"; give ${named} its result's type too"
		}
		match costed.parameters.find_first(|parameter| parameter.name == Named(root)) {
			Err(NotFound) if KavaRules.is_destructured(reader, { costed, root }) => {
				destructured = "a field of a destructured parameter of ${named}"
				field = "the claim's size names `${root}`, ${destructured}"
				alone = "a claim's size comes from its function's typed parameters alone"
				own = "take `${root}` as a parameter of its own, ${example}, and claim it there"
				"${field}: ${alone}: ${own}${said}"
			}
			Err(NotFound) => {
				none = "the claim's size names `${root}`, which is no parameter of ${named}"
				alone = "a claim's size comes from its function's typed parameters alone"
				passed = "pass `${root}` as a typed parameter, ${example}, and claim it there"
				"${none}: ${alone}: ${passed}${said}"
			}
			Ok(parameter) =>
				match parameter.shape {
					Untyped => {
						parameter_of = "a parameter of ${named} with no type"
						untyped = "the claim's size names `${root}`, ${parameter_of}"
						alone = "a claim measures typed parameters alone"
						"${untyped}, and ${alone}: type it by what it holds, ${example}${said}"
					}
					Typed(shape, text) => KavaRules.shape_fault({ shape, text, root, measure })
				}
		}
	}

	## Whether a name is bound by a pattern parameter of the claimed
	## function: a name token between the pattern's first token and its
	## close.
	is_destructured : KavaState.State, { costed : KavaState.Costed, root : Str } -> Bool
	is_destructured = |reader, { costed, root }| {
		for parameter in costed.parameters {
			if parameter.name == Patterned {
				past = KavaState.past_closing(reader, parameter.index)
				var $at = parameter.index
				while $at < past {
					if KavaState.token_at(reader, $at).kind == Name(root) {
						return True
					}
					$at = $at + 1
				}
			}
		}
		False
	}

	## Why a typed parameter's type doesn't fit the claim's use of it, or "".
	shape_fault : {
		shape : KavaTypes.Shape,
		text : Str,
		root : Str,
		measure : KavaRules.RootUse,
	} -> Str
	shape_fault = |{ shape, text, root, measure }| {
		is_number = match shape {
			Whole32 | Whole64 | Number => True
			_ => False
		}
		is_lengthed = match shape {
			Items(_) | Text => True
			_ => False
		}
		measures = "a claim measures an array's or a string's length, or a number"
		match measure {
			Length if is_lengthed => ""
			Length if is_number => {
				claimed = "the claim measures `${root}.length`, but `${root}` is ${text}"
				"${claimed}, a number, which has no length: claim the number itself, `${root}`"
			}
			Length => {
				claimed = "the claim measures `${root}.length`, but `${root}` is ${text}"
				"${claimed}, whose `length` is no size: ${measures}"
			}
			Value | Subtracted if is_number => ""
			Value if is_lengthed => {
				claimed = "the claim measures `${root}`, but `${root}` is ${text}"
				read = "which a size would read as a number made from its items"
				"${claimed}, ${read}: claim its length, `${root}.length`"
			}
			Value => {
				claimed = "the claim measures `${root}`, but `${root}` is ${text}"
				"${claimed}, which is no size: ${measures}"
			}
			Subtracted => {
				claimed = "the claim subtracts `${root}`, but `${root}` is ${text}"
				smaller = "a difference's smaller side is a number its `requires` bounds"
				"${claimed}: ${smaller}: take it as a number parameter, `${root}: i64`"
			}
		}
	}

	## The first addition the program uses whose enforcement isn't built, by
	## its place, refused: each the reader marked (`drafted`). A claim with
	## no `size` generator is refused before, by `claims_measured`.
	enforced_only : KavaState.State -> Try({}, Lexer.Fault)
	enforced_only = |reader| {
		first = reader.drafted.sort_with(
			|one, other|
				if one.index < other.index {
					Before
				} else if one.index > other.index {
					After
				} else {
					Same
				},
		).get(0)
		match first {
			Ok({ what, index }) => {
				token = KavaState.token_at(reader, index)
				Err({
					why: "${what} isn't enforced yet, so a program can't use it",
					line: token.line,
					column: token.column,
				})
			}
			Err(OutOfBounds) => Ok({})
		}
	}

	ghosts_kept_apart : KavaState.State -> Try({}, Lexer.Fault)
	ghosts_kept_apart = |reader| {
		names = reader.ghost_names
		fields = reader.ghost_fields
		for met in reader.uses {
			is_ghost = names.contains(met.name)
			is_ghost_field = fields.contains(met.name)
			named = "`${met.name}`"
			ordinary = "ordinary code may not"
			broken = match (met.code, met.role) {
				(
					Ordinary,
					Bound,
				) if is_ghost => Err("${named} is a ghost's name, and ${ordinary} declare it")
				(
					Ordinary,
					Field,
				) if is_ghost_field => Err("${ordinary} read the ghost field ${named}")
				(
					Ordinary,
					FieldWritten,
				) if is_ghost_field => Err("${ordinary} write the ghost field ${named}")
				(Ordinary, Bound) => Ok({})
				(Ordinary, Field) => Ok({})
				(Ordinary, FieldWritten) => Ok({})
				(
					Ordinary,
					_,
				) if is_ghost => Err("ordinary code may not read or write the ghost `${met.name}`")
				(
					Ghostly,
					Assigned,
				) if !is_ghost => Err("a ghost may not write `${met.name}`, which is no ghost")
				(
					Ghostly,
					Updated,
				) if !is_ghost => Err("a ghost may not write `${met.name}`, which is no ghost")
				(Ghostly, FieldWritten) if !is_ghost_field => {
					Err("a ghost may not write the field ${named}, which is no ghost field")
				}
				_ => Ok({})
			}
			match broken {
				Ok({}) => {}
				Err(why) => {
					return Err(KavaRules.fault_at(met, why))
				}
			}
		}
		Ok({})
	}

	## The variable a use of a name stands for, by the tree's bindings.
	variable_at : KavaBindings.Bindings,
	{
		line : U64,
		column : U64,
		name : Str,
	} -> Try(KavaBindings.Variable, [Unbound])
	variable_at = |bindings, { line, column, name }| match KavaBindings.place_at(
		bindings,
		{ at: { line, column }, name },
	) {
		Bound(variable) => Ok(variable)
		Free(_) => Err(Unbound)
	}

	## Each `own x` of a `const` refused. The `x` is the variable the name
	## binds there (KavaBindings), not any `const` of its name in the
	## program: another function's `const edges` is no reason to refuse `own
	## edges` here (the raster port, now kava/lib/raster.kava, met that).
	handovers_held : KavaState.State, KavaBindings.Bindings -> Try({}, Lexer.Fault)
	handovers_held = |reader, bindings| {
		# The variables the program's `const`s bind.
		var $constants = Set.empty()
		for index in reader.constants {
			here = KavaState.token_at(reader, index)
			declared = {
				line: here.line,
				column: here.column,
				name: KavaState.one_line(reader, { first: index, past: index + 1 }),
			}
			match KavaRules.variable_at(bindings, declared) {
				Ok(variable) => {
					$constants = $constants.insert(variable)
				}
				Err(Unbound) => {}
			}
		}
		constants = $constants
		for met in reader.uses {
			if met.role == Handed {
				used = {
					line: met.line,
					column: met.column,
					name: met.name,
				}
				is_constant = match KavaRules.variable_at(bindings, used) {
					Ok(variable) => constants.contains(variable)
					Err(Unbound) => False
				}
				if is_constant {
					named = "`${met.name}`"
					hands_over = "`own` hands over a variable it can then poison"
					fix = "declare it `own let ${met.name}`, or pass it without `own`"
					return Err(
						KavaRules.fault_at(met, "${hands_over}, and ${named} is a `const`: ${fix}"),
					)
				}
			}
		}
		Ok({})
	}

	## The first use of the global `Math` kava refuses, in every program,
	## typed or not. **The allow-list:** a member read `Math.<name>`, `<name>`
	## one of KavaCost.math_members; any other use (an alias, a computed
	## member, a pattern's source, `Math` passed on, any other member) is
	## refused, so no power of numbers gets in by another spelling.
	math_held : KavaBindings.Bindings -> Try({}, Lexer.Fault)
	math_held = |bindings| {
		allowed = KavaCost.math_members
		is_allowed = |found| match found.use {
			Read(name) => allowed.contains(name)
			Other => False
		}
		match bindings.math_uses.drop_if(is_allowed).first() {
			Ok(found) => {
				listed = Str.join_with(allowed.map(|name| "`${name}`"), ", ")
				what = match found.use {
					Read(name) => "`Math.${name}` isn't one of kava's `Math` members"
					Other => "`Math` is read only as a member, `Math.<name>`"
				}
				powers = "`**` is the integer power, and any other power is a function of your own"
				Err({
					why: "math: ${what}, which are ${listed}: ${powers}",
					line: found.at.line,
					column: found.at.column,
				})
			}
			Err(ListWasEmpty) => Ok({})
		}
	}

	## The first use of the global `indexOfFrom`, kava's own search from a
	## position, that is no call's callee, in every program: each build writes
	## a call as JavaScript's search (KavaTypingEdits.search_edits), and no
	## other use has a JavaScript to be written as. A property of that name,
	## `o.indexOfFrom`, is an object's own, and no use of the global.
	searches_held : KavaBindings.Bindings -> Try({}, Lexer.Fault)
	searches_held = |bindings| {
		called = KavaRules.search_calls(bindings)
		match bindings.search_names.drop_if(|at| called.contains(at)).first() {
			Ok(at) => {
				called_only = "written only as a call, `indexOfFrom(s, t, start)`"
				fix = "call it where the search is made"
				search = "`indexOfFrom` is kava's own search from a position"
				Err({
					why: "search: ${search}, ${called_only}: ${fix}",
					line: at.line,
					column: at.column,
				})
			}
			Err(ListWasEmpty) => Ok({})
		}
	}

	## The first write kava refuses because it replaces a builtin, in every
	## program: any write to a global's prototype (`Array.prototype.slice =
	## f`, `String.prototype.myHelper = f`), and a write of a builtin method's
	## name (KavaCoercions.signature) as a property of a known array or string
	## (KavaBindings.receiver_kind). kava's builtins are fixed, so a call of
	## one means what the table says.
	builtins_kept : KavaBindings.Bindings -> Try({}, Lexer.Fault)
	builtins_kept = |bindings| {
		fixed = "kava's builtins are fixed: name your own function instead"
		for member_write in bindings.member_writes {
			replaced = match member_write.written {
				OfPrototype(name) => Ok("into `${name}.prototype`")
				PropertyOf({ key, receiver }) => {
					builtin = match KavaBindings.receiver_kind(bindings, receiver) {
						OfArrays => Ok((OfArray(key), "an array's"))
						OfTexts => Ok((OfText(key), "a string's"))
						Unknown => Err(Unjudged)
					}
					match builtin {
						Ok((called, owner)) => match KavaCoercions.signature(called) {
							Ok(_) => Ok("over ${owner} `${key}`")
							Err(Unlisted) => Err(Unjudged)
						}
						Err(Unjudged) => Err(Unjudged)
					}
				}
			}
			match replaced {
				Ok(said) => {
					at = member_write.at
					return Err({
						why: "builtins: this writes ${said}, and ${fixed}",
						line: at.line,
						column: at.column,
					})
				}
				Err(Unjudged) => {}
			}
		}
		Ok({})
	}

	## The place of each call of the global `indexOfFrom`'s name, which every
	## build writes as JavaScript's search (KavaTypingEdits.search_edits).
	search_calls : KavaBindings.Bindings -> List(Ast.Where)
	search_calls = |bindings| {
		is_search = |site| site.callee == GlobalNamed("indexOfFrom")
		bindings.builtin_calls.keep_if(is_search).map(|site| site.callee_at)
	}

	## The first call of a builtin that doesn't pass its one arity
	## (KavaCoercions.signature), in a program the type rules don't judge
	## (KavaTyping.is_judged). A judged program's calls are the type rules'
	## alone, by each receiver's type, so a number's `toString(16)` is never
	## held to a string's arity. A global and a member of `Math` are held by
	## their names. A method is held only when its receiver is known to be an
	## array or a string (KavaBindings.receiver_kind), by that kind's arity:
	## an allow-list, so a receiver of any other kind, or of none kava can
	## read, is never judged by the method's name alone.
	arity_held : KavaBindings.Bindings -> Try({}, Lexer.Fault)
	arity_held = |bindings| {
		for site in bindings.builtin_calls {
			given = {
				count: site.count,
				spread: site.spread,
				receiver: Unspelled,
			}
			fault = match site.callee {
				MethodNamed({ method, receiver, spelled }) => {
					called = { ..given, receiver: spelled }
					kind = KavaBindings.receiver_kind(bindings, receiver)
					match kind {
						OfArrays => KavaCoercions.arity_fault(OfArray(method), called)
						OfTexts => KavaCoercions.arity_fault(OfText(method), called)
						Unknown => Ok({})
					}
				}
				MathNamed(member) => KavaCoercions.arity_fault(OfMath(member), given)
				GlobalNamed(name) => KavaCoercions.arity_fault(OfGlobal(name), given)
			}
			match fault {
				Ok({}) => {}
				Err(why) => return Err({ why, line: site.at.line, column: site.at.column })
			}
		}
		Ok({})
	}

	## The first default value kava refuses (KavaBindings.Defaulted), in
	## every mode: a parameter's, since a function takes exactly the
	## parameters it declares and every call passes them all; and a
	## pattern's that is no literal, since it runs, unseen, each time its
	## pattern is given `undefined` (on every trip of a loop whose head holds
	## it), where no rule (a contract's, a cost's) reads it.
	defaults_held : KavaBindings.Bindings -> Try({}, Lexer.Fault)
	defaults_held = |bindings| match bindings.defaults.first() {
		Ok({ at, kind: ParameterDefault({ function, parameter }) }) => {
			function_said = match function {
				Named(name) => "`${name}`"
				ConstructorOf(class_name) => "class `${class_name}`'s constructor"
				Unnamed => "a function"
			}
			owner = match parameter {
				Ok(name) => "${function_said}'s parameter `${name}`"
				Err(NoName) => "a parameter of ${function_said}"
			}
			exactly = "a function takes exactly the parameters it declares"
			fix = "drop the default and pass the value at the call"
			Err({
				why: "defaults: ${owner} has a default value, but ${exactly}: ${fix}",
				line: at.line,
				column: at.column,
			})
		}
		Ok({ at, kind: PatternDefault }) => {
			literal = "a number, a string, a boolean, `null` or `undefined`"
			only = "a pattern's default is a literal (${literal}) or nothing"
			fix = "read the item, then test it: `const v = a === undefined ? d : a`"
			Err({
				why: "defaults: this default value is no literal, and ${only}: ${fix}",
				line: at.line,
				column: at.column,
			})
		}
		Err(ListWasEmpty) => Ok({})
	}

	## A function declared inside a block refused: JavaScript outside strict
	## mode lets its name reach past the block (Annex B), so a later call by
	## that name may run it, while every pass binds the name to the block. A
	## declaration is in a block when the scope its name binds in is neither
	## the program's nor a function's own (a function's body shares its
	## scope, KavaBindings.function).
	block_functions_held : KavaBindings.Bindings, U64 -> Try({}, Lexer.Fault)
	block_functions_held = |bindings, program_scope| {
		serials = bindings.functions.map(|function| function.serial)
		own_scopes = Set.from_list(serials).insert(program_scope)
		# Each declaration's scope and name, so a function expression of the
		# same name is no declaration.
		declared_names = Set.from_list(
			bindings.declarations.to_list().map(
				|
					(variable, name),
				| "${variable.scope.to_str()} ${name}",
			),
		)
		for function in bindings.functions {
			match bindings.parents.get(function.serial) {
				Ok(around) if !own_scopes.contains(around) => {
					if declared_names.contains("${around.to_str()} ${function.name}") {
						declared = "`${function.name}` is a function declared inside a block"
						placed = "at the top of a function or the program"
						fix = "declare it ${placed}, or bind it with `const`"
						return Err({
							why: "${declared}: ${fix}",
							line: function.at.line,
							column: function.at.column,
						})
					}
				}
				_ => {}
			}
		}
		Ok({})
	}

	## A top-level read of a function (its call, or its name handed on)
	## refused when it comes before a top-level `const` that the function
	## reads, directly or through the functions it calls: JavaScript throws
	## there (general policy). A read counts only when the tree's bindings
	## place it at a variable of the program's own scope (`program_scope`,
	## KavaBindings' number for the program's block), where one
	## name is one variable, so a function's parameters, its locals and a
	## block's names never hide a read or stand for one. The calls are
	## followed through `functions`, the declared functions' bodies the
	## reader recorded.
	early_calls_held : KavaState.State,
	{
		bindings : KavaBindings.Bindings,
		program_scope : U64,
	} -> Try({}, Lexer.Fault)
	early_calls_held = |reader, { bindings, program_scope }| {
		is_top_level = |met| match KavaRules.variable_at(
			bindings,
			{
				line: met.line,
				column: met.column,
				name: met.name,
			},
		) {
			Ok(variable) => variable.scope == program_scope
			Err(Unbound) => False
		}
		outer_stretches_list = KavaRules.outer_stretches(reader.bodies)
		var $top_names = Dict.empty()
		for declared in reader.functions {
			match KavaRules.holder_of(outer_stretches_list, declared.first) {
				Ok(stretch) if stretch.first == declared.first => {
					$top_names = $top_names.insert(declared.first, declared.name)
				}
				_ => {}
			}
		}
		top_names = $top_names
		function_names = Set.from_list(top_names.values())
		constant_tokens = Set.from_list(reader.constants)
		# One pass over the uses: each top-level function's reads of the
		# program's own variables, the program's own `const`s, and the
		# top-level reads of a function's name.
		var $reads = Dict.empty()
		var $constants = Dict.empty()
		var $called = []
		for met in reader.uses {
			match KavaRules.holder_of(outer_stretches_list, met.index) {
				Ok(stretch) => {
					match top_names.get(stretch.first) {
						Ok(name) => {
							is_read = met.role == Read or met.role == Shorthand
							if is_read and is_top_level(met) {
								# The list is taken out of the Dict before it grows, so it
								# has one owner and grows in place: grown while the Dict
								# still held it, it was copied at every read, quadratic in
								# a function's reads (QUADRATIC.md, entry 11).
								held = $reads.get(name) ?? []
								$reads = $reads.insert(name, [])
								$reads = $reads.insert(name, held.append(met.name))
							}
						}
						Err(KeyNotFound) => {}
					}
				}
				Err(Outside) => {
					# A parameter may share a function's name (`draw` in
					# `emit_draw(cam, draw, ...)` beside a function `draw`): its
					# binding is its function's, so it is no top-level `const` or
					# call.
					is_constant = met.role == Bound and constant_tokens.contains(met.index)
					if is_constant and is_top_level(met) {
						$constants = $constants.insert(met.name, met)
					}
					is_call = met.role == Read and function_names.contains(met.name)
					if is_call and is_top_level(met) {
						$called = $called.append(met)
					}
				}
			}
		}
		constants = $constants
		# Each function's graph: the program's own `const`s it reads and the
		# functions it calls (its reads were each placed in the program's scope above).
		var $graph = Dict.empty()
		for name in function_names.to_list() {
			var $reached = Set.empty()
			var $callees = Set.empty()
			for read in $reads.get(name) ?? [] {
				if constants.contains(read) {
					$reached = $reached.insert(read)
				}
				if function_names.contains(read) and read != name {
					$callees = $callees.insert(read)
				}
			}
			$graph = $graph.insert(name, { reached: $reached, callees: $callees })
		}
		graph = $graph
		var $memo = Dict.empty()
		for met in $called {
			following = {
				name: met.name,
				memo: $memo,
				visiting: Set.empty(),
			}
			$memo = KavaRules.constants_reached(graph, following)
			reached = $memo.get(met.name) ?? Set.empty()
			var $first = Err(NoneLater)
			for constant_name in reached.to_list() {
				match constants.get(constant_name) {
					Ok(constant) if constant.index > met.index => {
						$first = match $first {
							Ok(earlier) if earlier.index < constant.index => Ok(earlier)
							_ => Ok(constant)
						}
					}
					_ => {}
				}
			}
			match $first {
				Ok(constant) => {
					named = "`${met.name}`"
					place = "line ${constant.line.to_str()}"
					why = Str.join_with(
						[
							"${named} reads `${constant.name}`, ",
							"which is declared at ${place}; ",
							"JavaScript throws if it's read before then: ",
							"move the declaration above this call",
						],
						"",
					)
					return Err(KavaRules.fault_at(met, why))
				}
				Err(NoneLater) => {}
			}
		}
		Ok({})
	}

	## The `const`s a function reads, directly or through the functions it
	## calls, each function's found once (`memo`); a function already being
	## followed (`visiting`, a recursion) adds nothing more.
	constants_reached : Dict(Str, { reached : Set(Str), callees : Set(Str) }),
	{
		name : Str,
		memo : Dict(Str, Set(Str)),
		visiting : Set(Str),
	} -> Dict(Str, Set(Str))
	constants_reached = |graph, { name, memo, visiting }| {
		if memo.contains(name) or visiting.contains(name) {
			return memo
		}
		node = graph.get(name) ?? { reached: Set.empty(), callees: Set.empty() }
		inside = visiting.insert(name)
		var $memo = memo
		var $reached = node.reached
		for callee in node.callees.to_list() {
			following = {
				name: callee,
				memo: $memo,
				visiting: inside,
			}
			$memo = KavaRules.constants_reached(graph, following)
			$reached = $reached.union($memo.get(callee) ?? Set.empty())
		}
		$memo.insert(name, $reached)
	}

	## The stretches no other holds, in the order they start.
	outer_stretches : List(KavaState.Stretch) -> List(KavaState.Stretch)
	outer_stretches = |stretches| {
		sorted = stretches.sort_with(
			|one, other|
				if one.first < other.first {
					Before
				} else if one.first > other.first {
					After
				} else {
					Same
				},
		)
		var $outer_stretches_list = []
		var $reach = 0
		for stretch in sorted {
			if stretch.first >= $reach {
				$outer_stretches_list = $outer_stretches_list.append(stretch)
				$reach = stretch.past
			}
		}
		$outer_stretches_list
	}

	## How many of the stretches, in the order they start, start at the
	## token `index` or before it, found by halving.
	starting_by : List(KavaState.Stretch), U64 -> U64
	starting_by = |outer_stretches_list, index| {
		var $low = 0
		var $high = outer_stretches_list.len()
		while $low < $high {
			middle = ($low + $high) // 2
			starts = match outer_stretches_list.get(middle) {
				Ok(stretch) => stretch.first
				Err(OutOfBounds) => 0
			}
			if starts <= index {
				$low = middle + 1
			} else {
				$high = middle
			}
		}
		$low
	}

	## The outer stretch that holds the token `index`.
	holder_of : List(KavaState.Stretch), U64 -> Try(KavaState.Stretch, [Outside])
	holder_of = |outer_stretches_list, index| {
		low = KavaRules.starting_by(outer_stretches_list, index)
		match outer_stretches_list.get(low.minus_saturated(1)) {
			Ok(stretch) if low > 0 and index >= stretch.first and index < stretch.past => {
				Ok(stretch)
			}
			_ => Err(Outside)
		}
	}

	## A checked build's reads of each handed-over name, each through
	## `$kava_live`, and its hand-over at each token of `moved`.
	live_reads : KavaState.State, List(U64) -> List(Edits.Edit)
	live_reads = |reader, moved| {
		moved_names = moved.map(
			|index| KavaState.one_line(reader, { first: index, past: index + 1 }),
		)
		handed_names = reader.uses.keep_if(|met| met.role == Handed).map(|met| met.name)
		handed = handed_names.concat(moved_names)
		var $edits = moved.map(
			|index| {
				here = KavaState.token_at(reader, index)
				name = KavaState.one_line(reader, { first: index, past: index + 1 })
				{
					start: here.start,
					end: here.end,
					text: KavaChecks.handed_over({
						file: reader.file,
						name: name,
						line: here.line,
					}),
				}
			},
		)
		for met in reader.uses {
			if handed.contains(met.name) and met.code != Clausal and !moved.contains(met.index) {
				here = KavaState.token_at(reader, met.index)
				match met.role {
					Read => {
						$edits = $edits.append({
							start: here.start,
							end: here.end,
							text: "$kava_live(${met.name})",
						})
					}
					Shorthand => {
						$edits = $edits.append({
							start: here.start,
							end: here.end,
							text: "${met.name}: $kava_live(${met.name})",
						})
					}
					_ => {}
				}
			}
		}
		$edits
	}
}
