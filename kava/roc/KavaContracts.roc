## This module proves each function's `requires` and `ensures` statically,
## over integer intervals and the differences of pairs of variables
## (LANGUAGE.md, "Contracts"). A program whose contracts it proves compiles,
## and no check of them is written in any mode: the proof is the
## enforcement. One it can't prove is refused, with the reason and the fix.
##
## - **What is known** at a place: each integer variable's interval (`low`
##   to `high`, from constants and top-level literal `const`s, its declared
##   type (a parameter's or a typed `let`'s), `toI32`/`toI64`, an array's or
##   string's `.length`, and assignments through `+ - *`, `%` and `divTrunc`
##   by a positive value, `&` by a mask at least 0, `Math.min` and
##   `Math.max`; `x - y` also by the pair's bound), and bounds on the differences
##   of pairs (`x - y <= c`), from the conditions of each `if`, loop and
##   `&&` on the path and from assignments like `from = to - 1`. A pair's
##   bound is read directly, from the two intervals, or through one
##   variable between (`x - z` and `z - y`), so a proof costs the facts
##   held, which are capped (`most_differences`): the prover is linear in
##   the program.
## - **A loop** forgets, at its head, what its body writes, except that a
##   variable the body only counts up keeps its lower bound (and one it only
##   counts down, its upper bound): `for (let i = 0; i < n; i++)` knows
##   `0 <= i` and `i < n` inside. One the body only moves toward zero
##   (`x = divTrunc(x, c)` or `x = x % c`, `c` a literal at least 1) keeps
##   its interval, widened to take 0.
## - **A `requires`** is assumed at its function's entry and proved at every
##   call, the call's arguments in place of the parameters. **An `ensures`**
##   is proved at every `return`, `result` the value returned and `old(p)`
##   the parameter `p` at entry, and a caller takes it as a fact about the
##   call's value.
## - What is outside that (a number that isn't an integer, a call whose
##   result has no `ensures` or integer type, a variable another function
##   writes) is unknown, and a proof that needs it is refused, naming it.
##
## Every function here takes what is known (`Knowledge`), which carries the
## program's context and the clause's substitution, so none takes them apart.
import js.Ast
import js.Lexer
import js.Parser
import KavaBindings
import KavaLengths
import KavaState
import KavaTypes
import KavaTypingShapes
import KavaTypingSyntax

KavaContracts :: [].{

	## What an expression's value is known to be: an integer between `low`
	## and `high`, and, when it is a variable plus a constant, which
	## (`base`); or unknown, and why.
	Estimate : [Whole(KavaContracts.Interval), Outside(Str)]

	Interval : {
		low : I64,
		high : I64,
		base : [Variable(Str, I64), NoBase],
	}

	Bounds : { low : I64, high : I64 }

	## A bound on a pair's difference: `left - right <= bound`.
	Difference : {
		left : Str,
		right : Str,
		bound : I64,
	}

	## What is known at a place, with the program's context and the names a
	## clause's parameters stand for there.
	Knowledge : {
		ranges : Dict(Str, KavaContracts.Bounds),
		differences : Dict(Str, KavaContracts.Difference),
		context : KavaContracts.Context,
		subst : KavaContracts.Subst,
	}

	## Whether control falls out of a statement, and with what known.
	Way : [Falls(KavaContracts.Knowledge), Ends]

	## A clause as written and as parsed, and its keyword's place.
	ParsedClause : {
		text : Str,
		expression : Ast.Expression,
		line : U64,
		column : U64,
	}

	ProvedContract : {
		name : Str,
		parameters : List(Str),
		required : List(KavaContracts.ParsedClause),
		ensured : List(KavaContracts.ParsedClause),
	}

	## The estimates a clause's names stand for: a callee's parameters at a
	## call (`closed`, where any other name is unknown), or `result` at a
	## return; and what is read: code, whose names the bindings place, or a
	## clause, read apart from the program, with the parameters whose
	## `.length` is a length (its function's typed as arrays or strings at
	## its entry and its returns; none at a call, where they are the
	## callee's).
	Subst : {
		values : Dict(Str, KavaContracts.Estimate),
		closed : Bool,
		reading : [Code, Clause(Set(Str))],
	}

	## How a loop's body writes a variable: only counting up, only counting
	## down, only toward zero (`x = divTrunc(x, c)` or `x = x % c`, `c` a
	## literal at least 1), or any other way.
	Write : [Up, Down, TowardZero, Any]

	## What a stretch of code writes and declares, whether it may `break`, and
	## the functions written inside it (whose bodies are not gathered).
	Footprint : {
		writes : Dict(Str, KavaContracts.Write),
		declared : Set(Str),
		breaks : Bool,
		functions : List({ definition : Ast.FunctionDefinition, declared : Bool }),
	}

	Context : {
		## Each contract by the variable its function's declaration binds, so
		## a call finds its callee's by binding: a nested or shadowing
		## function of the same name has another variable.
		contracts : Dict(KavaBindings.Variable, KavaContracts.ProvedContract),
		by_site : Dict(Str, KavaContracts.ProvedContract),
		signatures : Dict(
			Str,
			List(
				{
					name : Str,
					shape : [Typed(KavaTypes.Shape, Str), Untyped],
					rest : Bool,
				},
			),
		),

		## Each declared function's integer result range, by its variable.
		results : Dict(KavaBindings.Variable, KavaContracts.Bounds),
		bindings : KavaBindings.Bindings,

		## Which `.length` reads in code are lengths (KavaLengths).
		lengths : KavaLengths.Lengths,

		## The current function's parameters typed as arrays or strings.
		lengthed : Set(Str),

		## The names of the functions that carry a contract: a call by one
		## that no binding places is refused, never resolved by its name.
		contracted_names : Set(Str),
		volatile : Set(Str),
		current : Str,
		ensured : List(KavaContracts.ParsedClause),
		typed : Dict(Str, KavaContracts.Bounds),

		## Each typed `let` or `const` of an integer type, by its name's place:
		## its type's range, which it keeps whatever is written to it.
		declared : Dict(Str, KavaContracts.Bounds),

		## Each top-level `const` whose value is one known integer, not
		## shadowed where the facts are.
		constants : Dict(Str, { value : I64, site : Str }),
	}

	most : I64
	most = 9223372036854775807

	least : I64
	least = -9223372036854775807 - 1

	## The cap on the differences held at once: past it a new one is
	## dropped, which loses a fact and never claims one.
	most_differences : U64
	most_differences = 64

	whole32 : KavaContracts.Bounds
	whole32 = KavaTypes.i32_range

	whole64 : KavaContracts.Bounds
	whole64 = { low: KavaContracts.least, high: KavaContracts.most }

	lengths : KavaContracts.Bounds
	lengths = { low: 0, high: KavaTypes.safe_integer_range.high }

	open_subst : KavaContracts.Subst
	open_subst = {
		values: Dict.empty(),
		closed: False,
		reading: Code,
	}

	## Nothing known yet, in a context.
	knowing_nothing : KavaContracts.Context -> KavaContracts.Knowledge
	knowing_nothing = |context| {
		ranges: Dict.empty(),
		differences: Dict.empty(),
		context,
		subst: KavaContracts.open_subst,
	}

	outside_why : Str
	outside_why = Str.concat(
		"is outside what kava proves (integers through `+ - *`, comparisons, ",
		"`Math.min` and `Math.max`)",
	)

	# ---- the entry -------------------------------------------------------------

	## Each integer parameter's interval at its function's entry that a
	## proved `requires` narrows (`entry_ranges`), by its function's
	## definition's place and the parameter's name.
	RequiredRanges : Dict(Ast.Where, KavaContracts.ParameterRanges)

	## Each integer parameter's interval at its function's entry, by its
	## name (`entry_ranges`).
	ParameterRanges : Dict(Str, KavaContracts.Bounds)

	## Each contract of the program proved, with the intervals its
	## `requires` give its parameters at entry, or the first refusal.
	proved_in : {
		reader : KavaState.State,
		tree : Ast.Program,
		bindings : KavaBindings.Bindings,
	} -> Try(KavaContracts.RequiredRanges, Lexer.Fault)
	proved_in = |{ reader, tree, bindings }| {
		if reader.contracted_functions.is_empty() {
			return Ok(Dict.empty())
		}
		placed = |index| {
			here = KavaState.token_at(reader, index)
			"${here.line.to_str()}:${here.column.to_str()}"
		}
		# Every function in the tree, and what each writes that it doesn't
		# declare (another function's write, which no fact survives).
		top = KavaContracts.gather_statements(KavaContracts.footprint_none, tree.statements)
		var $pending = top.functions
		var $declared_at = Dict.empty()
		var $volatile = Set.empty()
		var $shadowing = Dict.empty()
		# A worklist read by its index, so no item is moved as it is taken.
		var $at = 0
		while $at < $pending.len() {
			next = $pending.get($at) ?? crash "KavaContracts.proved_in: an index in range holds one"
			$at = $at + 1
			definition = next.definition
			if next.declared {
				key = KavaContracts.site_key(definition.at)
				$declared_at = $declared_at.insert(key, definition.name)
			}
			inner = KavaContracts.gather_statements(
				KavaContracts.footprint_none,
				definition.statements,
			)
			own_names = Set.from_list(definition.names).union(Set.from_list(definition.parameters))
			own = inner.declared.union(own_names)
			# The names its body declares, its nested functions' among them.
			nested = Set.from_list(inner.functions.map(|function| function.definition.name))
			site = KavaContracts.site_key(definition.at)
			$shadowing = $shadowing.insert(site, inner.declared.union(nested))
			for (name, _) in inner.writes.to_list() {
				# A length's fact is about its array: `b` for `b.length`.
				root = match name.split_first(".") {
					Ok({ before, after: _ }) => before
					Err(_) => name
				}
				# Every length is forgotten at each call, where another function's
				# change could happen, so it makes nothing volatile.
				if !own.contains(root) and name != KavaContracts.every_length {
					$volatile = $volatile.insert(name)
				}
			}
			$pending = $pending.concat(inner.functions)
		}
		declared_at = $declared_at
		shadowing = $shadowing
		variables = KavaContracts.declared_variables(bindings, declared_at)
		var $signatures = Dict.empty()
		var $results = Dict.empty()
		for signature in reader.signatures {
			key = placed(signature.site)
			$signatures = $signatures.insert(key, signature.parameters)
			# A result is trusted only while the function's name is never
			# written, so each call of the name reaches it.
			is_kept = |variable| KavaBindings.is_declared_function(bindings, variable)
			match (variables.get(key), signature.result) {
				(
					Ok(variable),
					Typed(shape, _),
				) if is_kept(variable) => match KavaContracts.range_of_shape(shape) {
					Ok(range) => {
						$results = $results.insert(variable, range)
					}
					Err(NotWhole) => {}
				}
				_ => {}
			}
		}
		var $contracts = Dict.empty()
		var $by_site = Dict.empty()
		var $contracted_names = Set.empty()
		for contracted in reader.contracted_functions {
			var $required = []
			var $ensured = []
			for written in contracted.clauses {
				clause = KavaContracts.clause_of(reader, written)?
				if written.word == Requires {
					$required = $required.append(clause)
				} else {
					$ensured = $ensured.append(clause)
				}
			}
			first = $required.concat($ensured).first() ?? crash "a contract has a clause"
			key = placed(contracted.site)
			name = match declared_at.get(key) {
				Ok(found) if found == contracted.name and found != "" => found
				_ => {
					fix = "declare it `function name(...) { ... }`, or take the clause off"
					return Err({
						why: "a contract is proved on a declared function alone: ${fix}",
						line: first.line,
						column: first.column,
					})
				}
			}
			variable = match variables.get(key) {
				Ok(found) => found
				Err(KeyNotFound) => {
					twice = "`${name}` is declared twice in one scope"
					unbound = "${twice}, so no one declaration is its binding"
					fix = "give it a name no other function in its scope has"
					return Err({
						why: "${unbound}, so its calls can't be found: ${fix}",
						line: first.line,
						column: first.column,
					})
				}
			}
			if !KavaBindings.is_declared_function(bindings, variable) {
				written = "`${name}` is written elsewhere"
				reach = "so a call of it may reach another function"
				stands = "a contract stands on a function whose name is never written"
				fix = "take the write out, or the clause off"
				return Err({
					why: "${written}, ${reach}: ${stands}: ${fix}",
					line: first.line,
					column: first.column,
				})
			}
			parameters = contracted.parameters.map(|parameter| parameter.name)
			# An `ensures` is proved at each `return`, its names read there, so
			# a body that declares a parameter's name again would have the
			# clause read the other variable.
			declared_inside = match shadowing.get(key) {
				Ok(names) => names
				Err(KeyNotFound) => Set.empty()
			}
			shadowed = parameters.keep_if(|parameter| declared_inside.contains(parameter))
			match shadowed.first() {
				Ok(parameter) if !$ensured.is_empty() => {
					again = "`${name}` declares its parameter `${parameter}` again in its body"
					read = "so its `ensures` could read the other `${parameter}` at a `return`"
					return Err({
						why: "${again}, ${read}: rename the inner one",
						line: first.line,
						column: first.column,
					})
				}
				_ => {}
			}
			contract = {
				name,
				parameters,
				required: $required,
				ensured: $ensured,
			}
			$contracts = $contracts.insert(variable, contract)
			$by_site = $by_site.insert(key, contract)
			$contracted_names = $contracted_names.insert(name)
		}
		var $declared = Dict.empty()
		for named in reader.typed_names {
			match KavaContracts.range_of_shape(named.shape) {
				Ok(range) => {
					$declared = $declared.insert(placed(named.index), range)
				}
				Err(NotWhole) => {}
			}
		}
		unconstant = {
			contracts: $contracts,
			by_site: $by_site,
			signatures: $signatures,
			results: $results,
			bindings,
			lengths: KavaLengths.of(reader, bindings),
			lengthed: Set.empty(),
			contracted_names: $contracted_names,
			volatile: $volatile,
			current: "",
			ensured: [],
			typed: Dict.empty(),
			declared: $declared,
			constants: Dict.empty(),
		}
		context = {
			..unconstant,
			constants: KavaContracts.constants_of(unconstant, tree.statements),
		}
		_ = KavaContracts.walk_statements(KavaContracts.knowing_nothing(context), tree.statements)?
		# Every call of each was proved above, so each entry's interval holds.
		var $narrowed = Dict.empty()
		for written in $pending {
			definition = written.definition
			match context.by_site.get(KavaContracts.site_key(definition.at)) {
				Ok(contract) if !contract.required.is_empty() => {
					ranges = KavaContracts.entry_ranges(context, definition)
					if !ranges.is_empty() {
						$narrowed = $narrowed.insert(definition.at, ranges)
					}
				}
				_ => {}
			}
		}
		Ok($narrowed)
	}

	## Each top-level `const` whose value is one integer, from literals and
	## the constants above it: `const K: i64 = 16;`.
	constants_of : KavaContracts.Context,
	List(Ast.Statement) -> Dict(
		Str,
		{ value : I64, site : Str },
	)
	constants_of = |context, statements| {
		var $constants = Dict.empty()
		for statement in statements {
			match statement {
				Declare(Const, declarators) => {
					for declarator in declarators {
						match (declarator.pattern, declarator.init) {
							(Leaf(ToName(name, _, at)), Initialized(initial)) => {
								ranges = $constants.map(
									|_, held| { low: held.value, high: held.value },
								)
								known = { ..KavaContracts.knowing_nothing(context), ranges }
								match KavaContracts.estimate_of(known, initial) {
									Whole(interval) if interval.low == interval.high => {
										site = KavaContracts.site_key(at)
										$constants = $constants.insert(
											name,
											{ value: interval.low, site },
										)
									}
									_ => {}
								}
							}
							_ => {}
						}
					}
				}
				_ => {}
			}
		}
		$constants
	}

	site_key : Ast.Where -> Str
	site_key = |at| "${at.line.to_str()}:${at.column.to_str()}"

	## Each declared function's variable, by its declaration's place: the
	## variable its `function name(...)` binds in the scope around the
	## function's own (KavaBindings keeps each declaration's variable with
	## its name, and each function's scope with the one around it). Matching
	## the name within that one scope is the binding itself; a name two
	## declarations of one scope share is left out, and so refused if a
	## contract needs it.
	## `declared_at` holds the declarations' places, so a function expression
	## that happens to share a name is no declaration.
	declared_variables : KavaBindings.Bindings, Dict(Str, Str) -> Dict(Str, KavaBindings.Variable)
	declared_variables = |bindings, declared_at| {
		var $in_scope = Dict.empty()
		var $twice = Set.empty()
		for (variable, name) in bindings.declarations.to_list() {
			key = "${variable.scope.to_str()} ${name}"
			if $in_scope.contains(key) {
				$twice = $twice.insert(key)
			}
			$in_scope = $in_scope.insert(key, variable)
		}
		var $by_site = Dict.empty()
		# How many declarations bind each variable: JavaScript lets a scope
		# declare one name twice, one variable whose function is the last.
		var $declaring = Dict.empty()
		for function in bindings.functions {
			site = KavaContracts.site_key(function.at)
			match bindings.parents.get(function.serial) {
				Ok(around) if declared_at.contains(site) => {
					key = "${around.to_str()} ${function.name}"
					match $in_scope.get(key) {
						Ok(variable) if !$twice.contains(key) => {
							$by_site = $by_site.insert(site, variable)
							count = if $declaring.contains(variable) {
								Twice
							} else {
								Once
							}
							$declaring = $declaring.insert(variable, count)
						}
						_ => {}
					}
				}
				_ => {}
			}
		}
		declarations_of = $declaring
		$by_site.keep_if(|(_, variable)| declarations_of.get(variable) == Ok(Once))
	}

	## The function a call's name stands for, by its binding.
	callee_variable : KavaContracts.Knowledge,
	{ name : Str, at : Ast.Where } -> Try(
		KavaBindings.Variable,
		[Unbound],
	)
	callee_variable = |known, { name, at }| match KavaBindings.place_at(
		known.context.bindings,
		{ at, name },
	) {
		Bound(variable) => Ok(variable)
		Free(_) => Err(Unbound)
	}

	## A call of a name no binding places, refused when a function of that
	## name carries a contract: kava never finds a contract by spelling.
	unbound_call : KavaContracts.Knowledge, { name : Str, at : Ast.Where } -> Try({}, Lexer.Fault)
	unbound_call = |known, { name, at }| {
		if known.context.contracted_names.contains(name) {
			unbound = "this call of `${name}` is tied to no binding"
			why = "${unbound}, so no `${name}`'s contract can be found for it"
			Err(KavaContracts.fault_at(at, why))
		} else {
			Ok({})
		}
	}

	range_of_shape : KavaTypes.Shape -> Try(KavaContracts.Bounds, [NotWhole])
	range_of_shape = |shape| match shape {
		Whole32 => Ok(KavaContracts.whole32)
		Whole64 => Ok(KavaContracts.whole64)
		_ => Err(NotWhole)
	}

	## A clause's expression, parsed by the subset's own parser.
	clause_of : KavaState.State,
	KavaState.ProvedClause -> Try(
		KavaContracts.ParsedClause,
		Lexer.Fault,
	)
	clause_of = |reader, written| {
		here = KavaState.token_at(reader, written.at)
		refused = Err({
			why: "this clause's expression isn't one kava proves",
			line: here.line,
			column: here.column,
		})
		match Parser.program_of("(${written.text});", Core) {
			Ok(block) => match block.statements {
				[Expression(expression)] => Ok({
					text: written.text,
					expression,
					line: here.line,
					column: here.column,
				})
				_ => refused
			}
			Err(_) => refused
		}
	}

	# ---- bounds ----------------------------------------------------------------

	## A sum for lower bounds: `least` is minus infinity.
	plus_low : I64, I64 -> I64
	plus_low = |bound, step| {
		if bound == KavaContracts.least or step == KavaContracts.least {
			KavaContracts.least
		} else {
			KavaContracts.saturated_sum(bound, step)
		}
	}

	## A sum for upper bounds: `most` is infinity.
	plus_high : I64, I64 -> I64
	plus_high = |bound, step| {
		if bound == KavaContracts.most or step == KavaContracts.most {
			KavaContracts.most
		} else {
			KavaContracts.saturated_sum(bound, step)
		}
	}

	saturated_sum : I64, I64 -> I64
	saturated_sum = |bound, step| {
		if step > 0 and bound > KavaContracts.most - step {
			KavaContracts.most
		} else if step < 0 and bound < KavaContracts.least - step {
			KavaContracts.least
		} else {
			bound + step
		}
	}

	negation_of : I64 -> I64
	negation_of = |bound| {
		if bound == KavaContracts.most {
			KavaContracts.least
		} else if bound == KavaContracts.least {
			KavaContracts.most
		} else {
			-bound
		}
	}

	product_of : I64, I64 -> I64
	product_of = |first, second| {
		infinite = if (first > 0) == (second > 0) {
			KavaContracts.most
		} else {
			KavaContracts.least
		}
		edges = [KavaContracts.least, KavaContracts.most]
		if first == 0 or second == 0 {
			0
		} else if edges.contains(first) or edges.contains(second) {
			infinite
		} else {
			first_size = if first < 0 {
				-first
			} else {
				first
			}
			second_size = if second < 0 {
				-second
			} else {
				second
			}
			if first_size > KavaContracts.most // second_size {
				infinite
			} else {
				first * second
			}
		}
	}

	smaller : I64, I64 -> I64
	smaller = |first, second| if first < second {
		first
	} else {
		second
	}

	larger : I64, I64 -> I64
	larger = |first, second| if first > second {
		first
	} else {
		second
	}

	description_of : KavaContracts.Bounds -> Str
	description_of = |range| {
		if range.low == KavaContracts.least and range.high == KavaContracts.most {
			"any integer"
		} else if range.low == KavaContracts.least {
			"at most ${range.high.to_str()}"
		} else if range.high == KavaContracts.most {
			"at least ${range.low.to_str()}"
		} else {
			"${range.low.to_str()}..${range.high.to_str()}"
		}
	}

	constant : I64 -> KavaContracts.Estimate
	constant = |number| Whole({
		low: number,
		high: number,
		base: NoBase,
	})

	# ---- facts -----------------------------------------------------------------

	## A variable's interval: what is known, or a length's or nothing's.
	range_in : KavaContracts.Knowledge, Str -> Try(KavaContracts.Bounds, [Unknown])
	range_in = |known, name| match known.ranges.get(name) {
		Ok(range) => Ok(range)
		Err(KeyNotFound) => {
			if name.ends_with(".length") {
				Ok(KavaContracts.lengths)
			} else {
				Err(Unknown)
			}
		}
	}

	with_range : KavaContracts.Knowledge,
	{
		name : Str,
		range : KavaContracts.Bounds,
	} -> KavaContracts.Knowledge
	with_range = |known, { name, range }| { ..known, ranges: known.ranges.insert(name, range) }

	with_difference : KavaContracts.Knowledge, KavaContracts.Difference -> KavaContracts.Knowledge
	with_difference = |known, difference| {
		if difference.left == difference.right or difference.bound == KavaContracts.most {
			return known
		}
		key = "${difference.left} ${difference.right}"
		match known.differences.get(key) {
			Ok(held) => {
				if held.bound <= difference.bound {
					known
				} else {
					{ ..known, differences: known.differences.insert(key, difference) }
				}
			}
			Err(KeyNotFound) => {
				if known.differences.len() >= KavaContracts.most_differences {
					known
				} else {
					{ ..known, differences: known.differences.insert(key, difference) }
				}
			}
		}
	}

	## Every fact about `name` forgotten (its type's range kept).
	forget : KavaContracts.Knowledge, Str -> KavaContracts.Knowledge
	forget = |known, name| {
		if name == KavaContracts.every_length {
			# Every length's facts: `b.length` for each array `b`.
			is_length = |held_name| held_name.ends_with(".length")
			kept = known.differences.keep_if(
				|(_, difference)| !(is_length(difference.left) or is_length(difference.right)),
			)
			lengthless = known.ranges.keep_if(|(held_name, _)| !is_length(held_name))
			return { ..known, ranges: lengthless, differences: kept }
		}
		var $differences = known.differences
		for (key, difference) in known.differences.to_list() {
			if difference.left == name or difference.right == name {
				$differences = $differences.remove(key)
			}
		}
		ranges = match known.context.typed.get(name) {
			Ok(range) => known.ranges.insert(name, range)
			Err(KeyNotFound) => known.ranges.remove(name)
		}
		{ ..known, ranges, differences: $differences }
	}

	forget_all : KavaContracts.Knowledge, List(Str) -> KavaContracts.Knowledge
	forget_all = |known, names| names.fold(known, KavaContracts.forget)

	## `name` moved by `by`: `x = x + c`, every fact about it kept, moved.
	shift : KavaContracts.Knowledge, { name : Str, by : I64 } -> KavaContracts.Knowledge
	shift = |known, { name, by }| {
		ranges = match known.ranges.get(name) {
			Ok(range) => {
				moved = {
					low: KavaContracts.plus_low(range.low, by),
					high: KavaContracts.plus_high(range.high, by),
				}
				known.ranges.insert(name, moved)
			}
			Err(KeyNotFound) => known.ranges
		}
		back = KavaContracts.negation_of(by)
		var $differences = known.differences
		for (key, difference) in known.differences.to_list() {
			if difference.left == name {
				moved = { ..difference, bound: KavaContracts.plus_high(difference.bound, by) }
				$differences = $differences.insert(key, moved)
			} else if difference.right == name {
				moved = { ..difference, bound: KavaContracts.plus_high(difference.bound, back) }
				$differences = $differences.insert(key, moved)
			}
		}
		{ ..known, ranges, differences: $differences }
	}

	## What both of two paths know.
	join_knowledge : KavaContracts.Knowledge, KavaContracts.Knowledge -> KavaContracts.Knowledge
	join_knowledge = |one, other| {
		var $ranges = Dict.empty()
		for (name, range) in one.ranges.to_list() {
			match other.ranges.get(name) {
				Ok(that) => {
					hull = {
						low: KavaContracts.smaller(range.low, that.low),
						high: KavaContracts.larger(range.high, that.high),
					}
					$ranges = $ranges.insert(name, hull)
				}
				Err(KeyNotFound) => {}
			}
		}
		# A pair's bound held on one path is kept at the larger of it and what
		# the other path knows of the pair (from its intervals, say).
		var $differences = Dict.empty()
		for (key, difference) in one.differences.to_list() {
			there = KavaContracts.difference_bound(other, difference)
			bound = KavaContracts.larger(difference.bound, there)
			if bound != KavaContracts.most {
				$differences = $differences.insert(key, { ..difference, bound })
			}
		}
		for (key, difference) in other.differences.to_list() {
			if !one.differences.contains(key) {
				here = KavaContracts.difference_bound(one, difference)
				bound = KavaContracts.larger(difference.bound, here)
				if bound != KavaContracts.most {
					$differences = $differences.insert(key, { ..difference, bound })
				}
			}
		}
		{ ..one, ranges: $ranges, differences: $differences }
	}

	join_reaches : KavaContracts.Way, KavaContracts.Way -> KavaContracts.Way
	join_reaches = |one, other| match (one, other) {
		(Falls(first), Falls(second)) => Falls(KavaContracts.join_knowledge(first, second))
		(Falls(first), Ends) => Falls(first)
		(Ends, Falls(second)) => Falls(second)
		(Ends, Ends) => Ends
	}

	## The facts once `name` is declared at `at`: its type's range, when it
	## has an integer type, is what it holds whatever is written to it.
	declared_type : KavaContracts.Knowledge,
	{
		name : Str,
		at : Ast.Where,
	} -> KavaContracts.Knowledge
	declared_type = |known, { name, at }| {
		context = known.context
		typed = match context.declared.get(KavaContracts.site_key(at)) {
			Ok(range) => context.typed.insert(name, range)
			Err(KeyNotFound) => context.typed.remove(name)
		}
		# A declaration of the name but the constant's own shadows it.
		site = KavaContracts.site_key(at)
		constants = match context.constants.get(name) {
			Ok(held) if held.site == site => context.constants
			_ => context.constants.remove(name)
		}
		{ ..known, context: { ..context, typed, constants } }
	}

	## The names a block declared, as `outer` knew them: its scope ends.
	restore_scope : KavaContracts.Knowledge,
	{
		outer : KavaContracts.Knowledge,
		names : List(Str),
	} -> KavaContracts.Knowledge
	restore_scope = |known, { outer, names }| {
		var $known = { ..known, context: outer.context }
		for name in names {
			$known = KavaContracts.forget($known, name)
			$known = match outer.ranges.get(name) {
				Ok(range) => KavaContracts.with_range($known, { name, range })
				Err(KeyNotFound) => $known
			}
		}
		$known
	}

	## The facts at a loop's head: what its body writes forgotten, but the
	## bound a counting variable keeps.
	loop_head : KavaContracts.Knowledge, Dict(Str, KavaContracts.Write) -> KavaContracts.Knowledge
	loop_head = |known, writes| {
		var $known = known
		for (name, write) in writes.to_list() {
			typed = known.context.typed.get(name) ?? KavaContracts.whole64
			$known = match (write, $known.ranges.get(name)) {
				(Up, Ok(range)) => {
					kept = KavaContracts.differences_kept(
						$known.differences,
						|difference| difference.left != name,
					)
					ranges = $known.ranges.insert(name, { low: range.low, high: typed.high })
					{ ..$known, ranges, differences: kept }
				}
				(TowardZero, Ok(range)) => {
					# Each write lies between 0 and the value before it, so the
					# interval widened to take 0 holds at every pass.
					low = KavaContracts.smaller(range.low, 0)
					high = KavaContracts.larger(range.high, 0)
					forgotten = KavaContracts.forget($known, name)
					KavaContracts.with_range(forgotten, { name, range: { low, high } })
				}
				(Down, Ok(range)) => {
					kept = KavaContracts.differences_kept(
						$known.differences,
						|difference| difference.right != name,
					)
					ranges = $known.ranges.insert(name, { low: typed.low, high: range.high })
					{ ..$known, ranges, differences: kept }
				}
				_ => KavaContracts.forget($known, name)
			}
		}
		$known
	}

	differences_kept : Dict(
		Str,
		KavaContracts.Difference,
	),
	(KavaContracts.Difference -> Bool) -> Dict(Str, KavaContracts.Difference)
	differences_kept = |differences, keep| {
		var $kept = differences
		for (key, difference) in differences.to_list() {
			if !keep(difference) {
				$kept = $kept.remove(key)
			}
		}
		$kept
	}

	## The least known bound on `left - right`: held directly, through one
	## variable between, or from the two intervals (`pair`'s bound unread).
	difference_bound : KavaContracts.Knowledge, KavaContracts.Difference -> I64
	difference_bound = |known, pair| {
		direct = |first, second| match known.differences.get("${first} ${second}") {
			Ok(difference) => difference.bound
			Err(KeyNotFound) => KavaContracts.most
		}
		var $best = direct(pair.left, pair.right)
		match (
			KavaContracts.range_in(known, pair.left),
			KavaContracts.range_in(known, pair.right),
		) {
			(Ok(left), Ok(right)) => {
				by_ranges = KavaContracts.plus_high(left.high, KavaContracts.negation_of(right.low))
				$best = KavaContracts.smaller($best, by_ranges)
			}
			_ => {}
		}
		for (_, difference) in known.differences.to_list() {
			if difference.left == pair.left and difference.right != pair.right {
				onward = direct(difference.right, pair.right)
				$best = KavaContracts.smaller(
					$best,
					KavaContracts.plus_high(difference.bound, onward),
				)
			}
		}
		$best
	}

	# ---- estimates -------------------------------------------------------------

	## What an expression's value is known to be.
	estimate_of : KavaContracts.Knowledge, Ast.Expression -> KavaContracts.Estimate
	estimate_of = |known, expression| match expression {
		Number(number, spelling) => {
			if KavaTypingShapes.is_integer_literal(number, spelling) {
				match number.floor_to_i64_try() {
					Ok(whole) => KavaContracts.constant(whole)
					Err(_) => {
						spelled = KavaTypingSyntax.number_text(number)
						Outside("`${spelled}` is no integer kava bounds")
					}
				}
			} else {
				Outside("`${number.to_str()}` isn't an integer")
			}
		}
		Name(name, _, _) => KavaContracts.name_estimate(known, name)
		Member(_, _, _) => KavaContracts.length_estimate(known, expression)
		Unary(Negate, inner, _) => match KavaContracts.estimate_of(known, inner) {
			Whole(interval) => {
				Whole({
					low: KavaContracts.negation_of(interval.high),
					high: KavaContracts.negation_of(interval.low),
					base: NoBase,
				})
			}
			Outside(why) => Outside(why)
		}
		Unary(Plus, inner, _) => KavaContracts.estimate_of(known, inner)
		Binary(operator, left, right, _) => {
			one = KavaContracts.estimate_of(known, left)
			other = KavaContracts.estimate_of(known, right)
			match operator {
				# `x & c` is ToInt32's bits, so a mask `c >= 0` bounds it whatever
				# `x` is.
				BitAnd => KavaContracts.mask_of({ one, other }, expression)
				Subtract => KavaContracts.difference_of(known, { one, other, expression })
				_ => KavaContracts.arithmetic({ operator, one, other }, expression)
			}
		}
		Call(
			Name("divTrunc", _, _),
			[Single(dividend), Single(divisor)],
			_,
		) => {
			one = KavaContracts.estimate_of(known, dividend)
			other = KavaContracts.estimate_of(known, divisor)
			KavaContracts.quotient_of({ one, other }, expression)
		}
		Conditional(test, yes, no) => {
			one = KavaContracts.estimate_of(KavaContracts.assume(known, test), yes)
			other = KavaContracts.estimate_of(KavaContracts.assume_not(known, test), no)
			match (one, other) {
				(Whole(first), Whole(second)) => {
					base = if first.base == second.base {
						first.base
					} else {
						NoBase
					}
					Whole({
						low: KavaContracts.smaller(first.low, second.low),
						high: KavaContracts.larger(first.high, second.high),
						base,
					})
				}
				(Outside(why), _) => Outside(why)
				(_, Outside(why)) => Outside(why)
			}
		}
		Call(
			Name("old", _, _),
			[Single(Name(name, _, _))],
			_,
		) => {
			KavaContracts.name_estimate(known, "old ${name}")
		}
		Call(
			Name(conversion, _, _),
			[Single(inner)],
			_,
		) if conversion == "toI32" or conversion == "toI64" => {
			bounds = if conversion == "toI32" {
				KavaContracts.whole32
			} else {
				KavaContracts.whole64
			}
			match KavaContracts.estimate_of(known, inner) {
				Whole(interval) => {
					Whole({
						low: KavaContracts.larger(interval.low, bounds.low),
						high: KavaContracts.smaller(interval.high, bounds.high),
						base: interval.base,
					})
				}
				Outside(_) => Whole({
					low: bounds.low,
					high: bounds.high,
					base: NoBase,
				})
			}
		}
		Call(
			Member(
				Name("Math", _, _),
				which,
				_,
			),
			[Single(first), Single(second)],
			_,
		) if which == "min" or which == "max" => {
			one = KavaContracts.estimate_of(known, first)
			other = KavaContracts.estimate_of(known, second)
			KavaContracts.extreme_of({ which, one, other })
		}
		Call(
			Name(callee, _, callee_at),
			arguments,
			_,
		) => KavaContracts.call_estimate(known, { callee, callee_at, arguments })
		_ => Outside("`${KavaContracts.spelling_of(expression)}` ${KavaContracts.outside_why}")
	}

	## A property read's estimate: an array's or a string's length, from 0 up,
	## its facts kept by its array's name (`b.length`) unless another function
	## writes it; any other property is outside. A length in code is one by
	## KavaLengths.receiver_of; in a clause, by the parameters the reading
	## names (KavaLengths.parameter_of).
	length_estimate : KavaContracts.Knowledge, Ast.Expression -> KavaContracts.Estimate
	length_estimate = |known, expression| {
		named = match known.subst.reading {
			Code => match KavaLengths.receiver_of(known.context.lengths, expression) {
				Ok(Name(name, _, _)) => Ok(Named(name))
				Ok(_) => Ok(Unnamed)
				Err(why) => Err(why)
			}
			Clause(lengthed) => KavaLengths.parameter_of(
				lengthed,
				expression,
			).map_ok(|name| Named(name))
		}
		whole = Whole({
			low: 0,
			high: KavaContracts.lengths.high,
			base: NoBase,
		})
		match named {
			Ok(Named(name)) => {
				key = "${name}.length"
				volatile = known.context.volatile
				if volatile.contains(key) or volatile.contains(name) {
					whole
				} else {
					range = KavaContracts.range_in(known, key) ?? KavaContracts.lengths
					Whole({
						low: range.low,
						high: range.high,
						base: Variable(key, 0),
					})
				}
			}
			Ok(Unnamed) => whole
			Err(NotLength) => {
				Outside("`${KavaContracts.spelling_of(expression)}` ${KavaContracts.outside_why}")
			}
			Err(Unknown) => {
				spelled = KavaContracts.spelling_of(expression)
				known_only = "kava bounds an array's or a string's length alone"
				unknown = "isn't known to be an array's or a string's length"
				Outside("`${spelled}` ${unknown}: ${known_only}")
			}
		}
	}

	## `Math.min` or `Math.max` of two estimates.
	extreme_of : {
		which : Str,
		one : KavaContracts.Estimate,
		other : KavaContracts.Estimate,
	} -> KavaContracts.Estimate
	extreme_of = |{ which, one, other }| match (one, other) {
		(Whole(first), Whole(second)) => {
			pick = if which == "min" {
				KavaContracts.smaller
			} else {
				KavaContracts.larger
			}
			Whole({
				low: pick(first.low, second.low),
				high: pick(first.high, second.high),
				base: NoBase,
			})
		}
		(Outside(why), _) => Outside(why)
		(_, Outside(why)) => Outside(why)
	}

	name_estimate : KavaContracts.Knowledge, Str -> KavaContracts.Estimate
	name_estimate = |known, name| {
		match known.subst.values.get(name) {
			Ok(estimate) => estimate
			Err(KeyNotFound) => {
				if known.subst.closed {
					# A clause names its own parameters and the top-level constants.
					match known.context.constants.get(name) {
						Ok(top) => KavaContracts.constant(top.value)
						Err(KeyNotFound) => {
							Outside("`${name}` is no parameter, so a call can't prove it")
						}
					}
				} else if known.context.volatile.contains(name) {
					Outside("`${name}` is written by another function, so nothing here bounds it")
				} else {
					match known.ranges.get(name) {
						Ok(range) => Whole({
							low: range.low,
							high: range.high,
							base: Variable(name, 0),
						})
						Err(KeyNotFound) => {
							shown = match name.split_first(" ") {
								Ok({ before: "old", after }) => "old(${after})"
								_ => name
							}
							Outside("nothing here bounds `${shown}`")
						}
					}
				}
			}
		}
	}

	## A call's estimate: its callee's result type's range, narrowed by its
	## `ensures`, the call's arguments in place of the parameters.
	call_estimate : KavaContracts.Knowledge,
	{
		callee : Str,
		callee_at : Ast.Where,
		arguments : List(Ast.Element),
	} -> KavaContracts.Estimate
	call_estimate = |known, { callee, callee_at, arguments }| {
		variable = match KavaContracts.callee_variable(known, { name: callee, at: callee_at }) {
			Ok(found) => found
			Err(Unbound) => {
				unbound = "isn't tied to a binding kava can follow"
				return Outside("`${callee}(...)` ${unbound}")
			}
		}
		match known.context.results.get(variable) {
			Err(KeyNotFound) => Outside("`${callee}(...)` has no integer result type")
			Ok(range) => match known.context.contracts.get(variable) {
				Err(KeyNotFound) => Whole({
					low: range.low,
					high: range.high,
					base: NoBase,
				})
				Ok(contract) => {
					given = KavaContracts.arguments_given(known, { contract, arguments })
					returned = "$result"
					result = Whole({
						low: range.low,
						high: range.high,
						base: Variable(returned, 0),
					})
					with_olds = contract.parameters.fold(
						given.insert("result", result),
						|held, parameter| match given.get(parameter) {
							Ok(estimate) => held.insert("old ${parameter}", estimate)
							Err(KeyNotFound) => held
						},
					)
					scratch = {
						..KavaContracts.with_range(known, { name: returned, range }),
						subst: {
							values: with_olds,
							closed: True,
							reading: Clause(Set.empty()),
						},
					}
					narrowed_knowledge = contract.ensured.fold(
						scratch,
						|held, clause| KavaContracts.assume(held, clause.expression),
					)
					narrowed = KavaContracts.range_in(narrowed_knowledge, returned) ?? range
					Whole({
						low: narrowed.low,
						high: narrowed.high,
						base: NoBase,
					})
				}
			}
		}
	}

	arguments_given : KavaContracts.Knowledge,
	{
		contract : KavaContracts.ProvedContract,
		arguments : List(Ast.Element),
	} -> Dict(Str, KavaContracts.Estimate)
	arguments_given = |known, { contract, arguments }| {
		var $values = Dict.empty()
		var $index = 0
		for parameter in contract.parameters {
			estimate = match arguments.get($index) {
				Ok(Single(argument)) => KavaContracts.estimate_of(known, argument)
				Ok(Spread(_, _)) => Outside("a spread argument can't be proved")
				Err(OutOfBounds) => Outside("`${parameter}` is not given")
			}
			$values = $values.insert(parameter, estimate)
			$index = $index + 1
		}
		$values
	}

	arithmetic : {
		operator : Ast.BinaryOperator,
		one : KavaContracts.Estimate,
		other : KavaContracts.Estimate,
	},
	Ast.Expression -> KavaContracts.Estimate
	arithmetic = |{ operator, one, other }, expression| match (one, other) {
		(Outside(why), _) => Outside(why)
		(_, Outside(why)) => Outside(why)
		(Whole(first), Whole(second)) => {
			is_constant = |interval| interval.low == interval.high
			match operator {
				Add => {
					base = match (first.base, second.base) {
						(Variable(name, offset), _) if is_constant(second) => {
							Variable(name, KavaContracts.plus_high(offset, second.low))
						}
						(_, Variable(name, offset)) if is_constant(first) => {
							Variable(name, KavaContracts.plus_high(offset, first.low))
						}
						_ => NoBase
					}
					Whole({
						low: KavaContracts.plus_low(first.low, second.low),
						high: KavaContracts.plus_high(first.high, second.high),
						base,
					})
				}
				Subtract => {
					base = match first.base {
						Variable(name, offset) if is_constant(second) => {
							Variable(
								name,
								KavaContracts.plus_high(
									offset,
									KavaContracts.negation_of(second.low),
								),
							)
						}
						_ => NoBase
					}
					Whole({
						low: KavaContracts.plus_low(
							first.low,
							KavaContracts.negation_of(second.high),
						),
						high: KavaContracts.plus_high(
							first.high,
							KavaContracts.negation_of(second.low),
						),
						base,
					})
				}
				Multiply => {
					corners = [
						KavaContracts.product_of(first.low, second.low),
						KavaContracts.product_of(first.low, second.high),
						KavaContracts.product_of(first.high, second.low),
						KavaContracts.product_of(first.high, second.high),
					]
					low = corners.fold(KavaContracts.most, KavaContracts.smaller)
					high = corners.fold(KavaContracts.least, KavaContracts.larger)
					Whole({ low, high, base: NoBase })
				}
				Remainder if is_constant(second) and second.low > 0 => {
					top = second.low - 1
					if first.low >= 0 {
						Whole({
							low: 0,
							high: KavaContracts.smaller(top, first.high),
							base: NoBase,
						})
					} else {
						Whole({
							low: -top,
							high: top,
							base: NoBase,
						})
					}
				}
				_ => {
					spelled = KavaContracts.spelling_of(expression)
					Outside("`${spelled}` ${KavaContracts.outside_why}")
				}
			}
		}
	}

	## `x - y`, its interval narrowed by what is known of the pair: `requires
	## a <= b` knows `0 <= b - a`.
	difference_of : KavaContracts.Knowledge,
	{
		one : KavaContracts.Estimate,
		other : KavaContracts.Estimate,
		expression : Ast.Expression,
	} -> KavaContracts.Estimate
	difference_of = |known, { one, other, expression }| {
		combined = KavaContracts.arithmetic({ operator: Subtract, one, other }, expression)
		match (one, other, combined) {
			(
				Whole(first),
				Whole(second),
				Whole(value),
			) => {
				above = KavaContracts.upper_difference(known, { left: first, right: second })
				below = KavaContracts.upper_difference(known, { left: second, right: first })
				Whole({
					..value,
					low: KavaContracts.larger(value.low, KavaContracts.negation_of(below)),
					high: KavaContracts.smaller(value.high, above),
				})
			}
			_ => combined
		}
	}

	## `x & y`: within `0..c` when either is a constant `c >= 0` (whatever
	## the other is, since `&` works on ToInt32's bits), and within `0..`
	## the smaller top when both are at least 0.
	mask_of : {
		one : KavaContracts.Estimate,
		other : KavaContracts.Estimate,
	},
	Ast.Expression -> KavaContracts.Estimate
	mask_of = |{ one, other }, expression| {
		mask = |estimate| match estimate {
			Whole(interval) if interval.low == interval.high and interval.low >= 0 => {
				Ok(interval.low)
			}
			_ => Err(NoMask)
		}
		match (
			mask(one),
			mask(other),
			one,
			other,
		) {
			(
				Ok(first),
				Ok(second),
				_,
				_,
			) => Whole({
				low: 0,
				high: KavaContracts.smaller(first, second),
				base: NoBase,
			})
			(
				Ok(top),
				Err(NoMask),
				_,
				_,
			) => Whole({
				low: 0,
				high: top,
				base: NoBase,
			})
			(
				Err(NoMask),
				Ok(top),
				_,
				_,
			) => Whole({
				low: 0,
				high: top,
				base: NoBase,
			})
			(
				_,
				_,
				Whole(first),
				Whole(second),
			) if first.low >= 0 and second.low >= 0 => {
				Whole({
					low: 0,
					high: KavaContracts.smaller(first.high, second.high),
					base: NoBase,
				})
			}
			_ => {
				spelled = KavaContracts.spelling_of(expression)
				bounded = "`&` is bounded by a constant mask at least 0"
				Outside("`${spelled}` is outside what kava proves: ${bounded}")
			}
		}
	}

	## `divTrunc(a, b)` with `b` known to be at least 1: rounding toward zero
	## is monotone in `a`, so the corners bound it.
	quotient_of : {
		one : KavaContracts.Estimate,
		other : KavaContracts.Estimate,
	},
	Ast.Expression -> KavaContracts.Estimate
	quotient_of = |{ one, other }, expression| match (one, other) {
		(Outside(why), _) => Outside(why)
		(_, Outside(why)) => Outside(why)
		(Whole(first), Whole(second)) if second.low > 0 => {
			divided = |number, by| {
				if number == KavaContracts.least or number == KavaContracts.most {
					number
				} else if by == KavaContracts.most {
					0
				} else {
					number // by
				}
			}
			low = KavaContracts.smaller(
				divided(first.low, second.low),
				divided(first.low, second.high),
			)
			high = KavaContracts.larger(
				divided(first.high, second.low),
				divided(first.high, second.high),
			)
			Whole({ low, high, base: NoBase })
		}
		_ => {
			spelled = KavaContracts.spelling_of(expression)
			unknown = "its divisor isn't known to be at least 1"
			Outside("`${spelled}` is outside what kava proves: ${unknown}")
		}
	}

	## A short spelling of an expression, for a refusal.
	spelling_of : Ast.Expression -> Str
	spelling_of = |expression| match expression {
		Name(name, _, _) => name
		Number(number, _) => KavaTypingSyntax.number_text(number)
		Binary(operator, left, right, _) => {
			spelled = KavaTypingSyntax.operator_spelling(operator)
			"${KavaContracts.spelling_of(left)} ${spelled} ${KavaContracts.spelling_of(right)}"
		}
		Member(inner, field, _) => "${KavaContracts.spelling_of(inner)}.${field}"
		Call(callee, _, _) => "${KavaContracts.spelling_of(callee)}(...)"
		Unary(Negate, inner, _) => "-${KavaContracts.spelling_of(inner)}"
		Unary(Not, inner, _) => "!${KavaContracts.spelling_of(inner)}"
		Text(_) => "a string"
		Boolean(True) => "true"
		Boolean(False) => "false"
		_ => "an expression"
	}

	# ---- conditions ------------------------------------------------------------

	## The facts once `left - right <= bound` is known.
	bound_difference : KavaContracts.Knowledge,
	{
		left : KavaContracts.Estimate,
		right : KavaContracts.Estimate,
		bound : I64,
	} -> KavaContracts.Knowledge
	bound_difference = |known, { left, right, bound }| match (left, right) {
		(Whole(first), Whole(second)) => {
			var $known = known
			match first.base {
				Variable(name, offset) => match KavaContracts.range_in($known, name) {
					Ok(range) => {
						limit = KavaContracts.plus_high(second.high, bound)
						high = KavaContracts.plus_high(limit, KavaContracts.negation_of(offset))
						narrowed = { ..range, high: KavaContracts.smaller(range.high, high) }
						$known = KavaContracts.with_range($known, { name, range: narrowed })
					}
					Err(Unknown) => {}
				}
				NoBase => {}
			}
			match second.base {
				Variable(name, offset) => match KavaContracts.range_in($known, name) {
					Ok(range) => {
						limit = KavaContracts.plus_low(first.low, KavaContracts.negation_of(bound))
						low = KavaContracts.plus_low(limit, KavaContracts.negation_of(offset))
						narrowed = { ..range, low: KavaContracts.larger(range.low, low) }
						$known = KavaContracts.with_range($known, { name, range: narrowed })
					}
					Err(Unknown) => {}
				}
				NoBase => {}
			}
			match (first.base, second.base) {
				(Variable(left_name, left_offset), Variable(right_name, right_offset)) => {
					less_left = KavaContracts.plus_high(
						bound,
						KavaContracts.negation_of(left_offset),
					)
					between = KavaContracts.plus_high(less_left, right_offset)
					difference = {
						left: left_name,
						right: right_name,
						bound: between,
					}
					$known = KavaContracts.with_difference($known, difference)
				}
				_ => {}
			}
			$known
		}
		_ => known
	}

	## The facts once a comparison holds.
	assume_comparison : KavaContracts.Knowledge,
	{
		operator : Ast.BinaryOperator,
		left : KavaContracts.Estimate,
		right : KavaContracts.Estimate,
	} -> KavaContracts.Knowledge
	assume_comparison = |known, { operator, left, right }| match operator {
		Less => KavaContracts.bound_difference(known, { left, right, bound: -1 })
		LessOrEqual => KavaContracts.bound_difference(known, { left, right, bound: 0 })
		Greater => KavaContracts.bound_difference(
			known,
			{
				left: right,
				right: left,
				bound: -1,
			},
		)
		GreaterOrEqual => KavaContracts.bound_difference(
			known,
			{
				left: right,
				right: left,
				bound: 0,
			},
		)
		StrictEqual => {
			once = KavaContracts.bound_difference(known, { left, right, bound: 0 })
			KavaContracts.bound_difference(
				once,
				{
					left: right,
					right: left,
					bound: 0,
				},
			)
		}
		_ => known
	}

	opposite : Ast.BinaryOperator -> Ast.BinaryOperator
	opposite = |operator| match operator {
		Less => GreaterOrEqual
		LessOrEqual => Greater
		Greater => LessOrEqual
		GreaterOrEqual => Less
		StrictEqual => StrictNotEqual
		StrictNotEqual => StrictEqual
		other => other
	}

	## The facts once `condition` holds.
	assume : KavaContracts.Knowledge, Ast.Expression -> KavaContracts.Knowledge
	assume = |known, condition| match condition {
		Logical(And, one, other) => KavaContracts.assume(KavaContracts.assume(known, one), other)
		Logical(Or, one, other) => {
			KavaContracts.join_knowledge(
				KavaContracts.assume(known, one),
				KavaContracts.assume(KavaContracts.assume_not(known, one), other),
			)
		}
		Unary(Not, inner, _) => KavaContracts.assume_not(known, inner)
		Binary(operator, left, right, _) => {
			KavaContracts.assume_comparison(
				known,
				{
					operator,
					left: KavaContracts.estimate_of(known, left),
					right: KavaContracts.estimate_of(known, right),
				},
			)
		}
		_ => known
	}

	## The facts once `condition` fails.
	assume_not : KavaContracts.Knowledge, Ast.Expression -> KavaContracts.Knowledge
	assume_not = |known, condition| match condition {
		Logical(And, one, other) => {
			KavaContracts.join_knowledge(
				KavaContracts.assume_not(known, one),
				KavaContracts.assume_not(KavaContracts.assume(known, one), other),
			)
		}
		Logical(Or, one, other) => KavaContracts.assume_not(
			KavaContracts.assume_not(known, one),
			other,
		)
		Unary(Not, inner, _) => KavaContracts.assume(known, inner)
		Binary(operator, left, right, _) => {
			KavaContracts.assume_comparison(
				known,
				{
					operator: KavaContracts.opposite(operator),
					left: KavaContracts.estimate_of(known, left),
					right: KavaContracts.estimate_of(known, right),
				},
			)
		}
		_ => known
	}

	## The least known bound on the difference of two intervals' values.
	upper_difference : KavaContracts.Knowledge,
	{
		left : KavaContracts.Interval,
		right : KavaContracts.Interval,
	} -> I64
	upper_difference = |known, { left, right }| {
		by_ranges = KavaContracts.plus_high(left.high, KavaContracts.negation_of(right.low))
		by_relation = match (left.base, right.base) {
			(Variable(left_name, left_offset), Variable(right_name, right_offset)) => {
				if left_name == right_name {
					# Saturated, not `left_offset - right_offset`: that overflowed
					# I64 and crashed kava on offsets near its ends (`w + 3000000000
					# * 3000000000 <= w - 3000000000 * 3000000000`). A saturated
					# `most` reads as unbounded, so the clause is not proved.
					# An offset that is itself a sentinel (an overflowed product,
					# `w + 4000000000 * 4000000000`) is no number to subtract:
					# `most - most` once came out -1 and proved `x < x`, so the
					# difference is unbounded.
					edges = [KavaContracts.least, KavaContracts.most]
					if edges.contains(left_offset) or edges.contains(right_offset) {
						KavaContracts.most
					} else {
						KavaContracts.saturated_sum(
							left_offset,
							KavaContracts.negation_of(right_offset),
						)
					}
				} else {
					pair = {
						left: left_name,
						right: right_name,
						bound: KavaContracts.most,
					}
					held = KavaContracts.difference_bound(known, pair)
					with_left = KavaContracts.plus_high(held, left_offset)
					KavaContracts.plus_high(with_left, KavaContracts.negation_of(right_offset))
				}
			}
			_ => KavaContracts.most
		}
		KavaContracts.smaller(by_ranges, by_relation)
	}

	## Nothing when `condition` holds wherever the facts do, or why not.
	prove : KavaContracts.Knowledge, Ast.Expression -> Try({}, Str)
	prove = |known, condition| match condition {
		Boolean(True) => Ok({})
		Logical(And, one, other) => {
			KavaContracts.prove(known, one)?
			KavaContracts.prove(KavaContracts.assume(known, one), other)
		}
		Logical(Or, one, other) => match KavaContracts.prove(known, one) {
			Ok({}) => Ok({})
			Err(_) => KavaContracts.prove(KavaContracts.assume_not(known, one), other)
		}
		Binary(operator, left, right, _) => {
			one = KavaContracts.estimate_of(known, left)
			other = KavaContracts.estimate_of(known, right)
			match (one, other) {
				(Outside(why), _) => Err(why)
				(_, Outside(why)) => Err(why)
				(Whole(first), Whole(second)) => {
					at_most = |pair, bound| KavaContracts.upper_difference(known, pair) <= bound
					forward = { left: first, right: second }
					backward = { left: second, right: first }
					holds = match operator {
						Less => at_most(forward, -1)
						LessOrEqual => at_most(forward, 0)
						Greater => at_most(backward, -1)
						GreaterOrEqual => at_most(backward, 0)
						StrictEqual => at_most(forward, 0) and at_most(backward, 0)
						StrictNotEqual => at_most(forward, -1) or at_most(backward, -1)
						_ => False
					}
					if holds {
						Ok({})
					} else {
						Err(KavaContracts.why_unproved({ left, right, first, second }))
					}
				}
			}
		}
		_ => {
			fixed = "is outside what kava proves: integer comparisons, joined by `&&` and `||`"
			Err("`${KavaContracts.spelling_of(condition)}` ${fixed}")
		}
	}

	why_unproved : {
		left : Ast.Expression,
		right : Ast.Expression,
		first : KavaContracts.Interval,
		second : KavaContracts.Interval,
	} -> Str
	why_unproved = |{ left, right, first, second }| {
		first_range = KavaContracts.description_of({ low: first.low, high: first.high })
		second_range = KavaContracts.description_of({ low: second.low, high: second.high })
		one = "`${KavaContracts.spelling_of(left)}` is known only as ${first_range}"
		other = "`${KavaContracts.spelling_of(right)}` as ${second_range}"
		if second.low == second.high {
			"here ${one}"
		} else if first.low == first.high {
			"here `${KavaContracts.spelling_of(right)}` is known only as ${second_range}"
		} else {
			"here ${one} and ${other}, and nothing relates them enough"
		}
	}

	# ---- gathering -------------------------------------------------------------

	footprint_none : KavaContracts.Footprint
	footprint_none = {
		writes: Dict.empty(),
		declared: Set.empty(),
		breaks: False,
		functions: [],
	}

	## Whether `target = assigned` moves the target's own value toward zero:
	## `divTrunc(x, c)` or `x % c` of the target `x`, by a literal `c >= 1`,
	## lies between 0 and `x` whatever `x`'s sign.
	is_toward_zero : Ast.Target, Ast.Expression -> Bool
	is_toward_zero = |target, assigned| match target {
		ToName(name, _, _) => match assigned {
			Call(
				Name("divTrunc", _, _),
				[Single(dividend), Single(divisor)],
				_,
			) => KavaContracts.is_shrinking(name, { dividend, divisor })
			Binary(Remainder, dividend, divisor, _) => {
				KavaContracts.is_shrinking(name, { dividend, divisor })
			}
			_ => False
		}
		_ => False
	}

	## Whether a quotient or remainder is of the name itself by a literal at
	## least 1.
	Quotient : { dividend : Ast.Expression, divisor : Ast.Expression }

	is_shrinking : Str, KavaContracts.Quotient -> Bool
	is_shrinking = |name, { dividend, divisor }| match (dividend, divisor) {
		(Name(source, _, _), Number(number, _)) => source == name and number >= 1.0
		_ => False
	}

	with_write : KavaContracts.Footprint,
	{
		name : Str,
		write : KavaContracts.Write,
	} -> KavaContracts.Footprint
	with_write = |footprint, { name, write }| {
		merged = match footprint.writes.get(name) {
			Ok(held) if held == write => write
			Ok(_) => Any
			Err(KeyNotFound) => write
		}
		{ ..footprint, writes: footprint.writes.insert(name, merged) }
	}

	## A length's write: `b.length` may change.
	with_length_write : KavaContracts.Footprint, Str -> KavaContracts.Footprint
	with_length_write = |footprint, name| {
		KavaContracts.with_write(footprint, { name: "${name}.length", write: Any })
	}

	## The write that stands for every array's length: a call may change an
	## array that other names reach (an alias, a record's field, a capture),
	## so after one no length's fact is kept.
	every_length : Str
	every_length = "*.length"

	with_every_length_write : KavaContracts.Footprint -> KavaContracts.Footprint
	with_every_length_write = |footprint| {
		KavaContracts.with_write(footprint, { name: KavaContracts.every_length, write: Any })
	}

	## Whether a call's callee changes no array: `Math`'s functions and the
	## integer conversions.
	changes_no_array : Ast.Expression -> Bool
	changes_no_array = |callee| match callee {
		Member(
			Name("Math", _, _),
			_,
			_,
		) => True
		Name(name, _, _) => ["toI32", "toI64", "toNumber", "divTrunc"].contains(name)
		_ => False
	}

	target_written : KavaContracts.Footprint,
	{
		target : Ast.Target,
		write : KavaContracts.Write,
	} -> KavaContracts.Footprint
	target_written = |footprint, { target, write }| match target {
		ToName(name, _, _) => {
			KavaContracts.with_length_write(
				KavaContracts.with_write(footprint, { name, write }),
				name,
			)
		}
		ToIndex(Name(name, _, _), _) => KavaContracts.with_length_write(footprint, name)
		ToMember(Name(name, _, _), _) => KavaContracts.with_length_write(footprint, name)
		_ => footprint
	}

	pattern_written : KavaContracts.Footprint, Ast.Pattern -> KavaContracts.Footprint
	pattern_written = |footprint, pattern| match pattern {
		Leaf(target) => KavaContracts.target_written(footprint, { target, write: Any })
		ArrayPattern(items, _) => {
			items.fold(
				footprint,
				|held, item| match item {
					Item(inner, _) => KavaContracts.pattern_written(held, inner)
					Hole => held
				},
			)
		}
		ObjectPattern(properties, _) => {
			properties.fold(
				footprint,
				|held, property| KavaContracts.pattern_written(held, property.pattern),
			)
		}
	}

	## The names handed to a call: the call may change their lengths.
	with_handed_names : KavaContracts.Footprint, List(Ast.Element) -> KavaContracts.Footprint
	with_handed_names = |footprint, elements| {
		elements.fold(
			footprint,
			|held, element| match element {
				Single(Name(name, _, _)) => KavaContracts.with_length_write(held, name)
				Spread(Name(name, _, _), _) => KavaContracts.with_length_write(held, name)
				_ => held
			},
		)
	}

	target_parts : Ast.Target -> List(Ast.Expression)
	target_parts = |target| match target {
		ToName(_, _, _) => []
		ToMember(inner, _) => [inner]
		ToIndex(inner, index) => [inner, index]
	}

	elements_parts : List(Ast.Element) -> List(Ast.Expression)
	elements_parts = |elements| {
		elements.map(
			|element| match element {
				Single(inner) => inner
				Spread(inner, _) => inner
			},
		)
	}

	## An expression's own parts, not entering a function written in it.
	expression_parts : Ast.Expression -> List(Ast.Expression)
	expression_parts = |expression| match expression {
		Template(_, inner, _) => inner
		ArrayLit(elements, _) => KavaContracts.elements_parts(elements)
		ObjectLit(parts) => {
			parts.map(
				|part| match part {
					Field(property) => property.value
					Spread(inner, _) => inner
				},
			)
		}
		Unary(_, inner, _) => [inner]
		Binary(_, left, right, _) => [left, right]
		Logical(_, left, right) => [left, right]
		Conditional(test, yes, no) => [test, yes, no]
		Assign(target, _, assigned, _) => KavaContracts.target_parts(target).append(assigned)
		Update(target, _, _, _) => KavaContracts.target_parts(target)
		Member(inner, _, _) => [inner]
		Index(inner, index, _) => [inner, index]
		Call(callee, arguments, _) => [callee].concat(KavaContracts.elements_parts(arguments))
		OptionalMember(inner, _, _) => [inner]
		OptionalIndex(inner, index, _) => [inner, index]
		OptionalCall(
			callee,
			arguments,
			_,
		) => [callee].concat(KavaContracts.elements_parts(arguments))
		Chain(inner) => [inner]
		Destructure(_, assigned, _) => [assigned]
		New(callee, arguments, _) => [callee].concat(KavaContracts.elements_parts(arguments))
		Instance(_, inner) => [inner]
		InstanceOf(inner, class, _, _) => [inner, class]
		_ => []
	}

	gather_expression : KavaContracts.Footprint, Ast.Expression -> KavaContracts.Footprint
	gather_expression = |footprint, expression| {
		marked = match expression {
			Assign(target, operator, assigned, _) => {
				write = match (operator, assigned) {
					(Combine(Add), Number(number, _)) if number >= 0.0 => Up
					(Combine(Subtract), Number(number, _)) if number >= 0.0 => Down
					(Set, shrunk) if KavaContracts.is_toward_zero(target, shrunk) => TowardZero
					_ => Any
				}
				KavaContracts.target_written(footprint, { target, write })
			}
			Update(target, Increment, _, _) => KavaContracts.target_written(
				footprint,
				{ target, write: Up },
			)
			Update(target, Decrement, _, _) => KavaContracts.target_written(
				footprint,
				{ target, write: Down },
			)
			Destructure(pattern, _, _) => KavaContracts.pattern_written(footprint, pattern)
			Call(callee, arguments, _) if KavaContracts.changes_no_array(callee) => {
				KavaContracts.with_handed_names(footprint, arguments)
			}
			Call(
				Member(
					Name(name, _, _),
					_,
					_,
				),
				arguments,
				_,
			) => {
				KavaContracts.with_every_length_write(
					KavaContracts.with_handed_names(
						KavaContracts.with_length_write(footprint, name),
						arguments,
					),
				)
			}
			Call(_, arguments, _) => {
				KavaContracts.with_every_length_write(
					KavaContracts.with_handed_names(footprint, arguments),
				)
			}
			New(_, arguments, _) => {
				KavaContracts.with_every_length_write(
					KavaContracts.with_handed_names(footprint, arguments),
				)
			}
			Function(definition) => {
				written = { definition: Box.unbox(definition), declared: False }
				{ ..footprint, functions: footprint.functions.append(written) }
			}
			_ => footprint
		}
		KavaContracts.expression_parts(expression).fold(marked, KavaContracts.gather_expression)
	}

	gather_statements : KavaContracts.Footprint, List(Ast.Statement) -> KavaContracts.Footprint
	gather_statements = |footprint, statements| statements.fold(
		footprint,
		KavaContracts.gather_statement,
	)

	declaring : KavaContracts.Footprint, List(Str) -> KavaContracts.Footprint
	declaring = |footprint, names| {
		{ ..footprint, declared: footprint.declared.union(Set.from_list(names)) }
	}

	scoped_names : Ast.Scoping -> List(Str)
	scoped_names = |scoping| match scoping {
		Scoped(names) => names
		Unscoped => []
	}

	gather_statement : KavaContracts.Footprint, Ast.Statement -> KavaContracts.Footprint
	gather_statement = |footprint, statement| match statement {
		Expression(expression) => KavaContracts.gather_expression(footprint, expression)
		Declare(_, declarators) => {
			declarators.fold(
				footprint,
				|held, declarator| {
					named = KavaContracts.declaring(held, Ast.pattern_names(declarator.pattern))
					match declarator.init {
						Initialized(initial) => KavaContracts.gather_expression(named, initial)
						Uninitialized => named
					}
				},
			)
		}
		FunctionDeclaration(definition, _) => {
			unboxed = Box.unbox(definition)
			named = KavaContracts.declaring(footprint, [unboxed.name])
			{ ..named, functions: named.functions.append({ definition: unboxed, declared: True }) }
		}
		If(test, yes, no) => {
			tested = KavaContracts.gather_expression(footprint, test)
			KavaContracts.gather_statement(KavaContracts.gather_statement(tested, yes), no)
		}
		While(loop) => {
			KavaContracts.gather_statement(
				KavaContracts.gather_expression(footprint, loop.test),
				loop.body,
			)
		}
		For(loop) => {
			named = KavaContracts.gather_statement(
				KavaContracts.declaring(footprint, loop.names),
				loop.init,
			)
			tested = match loop.test {
				Tested(test) => KavaContracts.gather_expression(named, test)
				Always => named
			}
			updated = match loop.update {
				Updated(update) => KavaContracts.gather_expression(tested, update)
				NoUpdate => tested
			}
			KavaContracts.gather_statement(updated, loop.body)
		}
		ForOf(loop) => {
			named = KavaContracts.declaring(footprint, loop.names)
			KavaContracts.gather_statement(
				KavaContracts.gather_expression(named, loop.iterable),
				loop.body,
			)
		}
		BlockStatement(block) => {
			named = KavaContracts.declaring(footprint, KavaContracts.scoped_names(block.scoping))
			KavaContracts.gather_statements(named, block.statements)
		}
		Return(returned) => KavaContracts.gather_expression(footprint, returned)
		Throw(thrown, _) => KavaContracts.gather_expression(footprint, thrown)
		Try(attempt) => {
			tried = KavaContracts.gather_statements(footprint, attempt.block.statements)
			caught = match attempt.handler {
				Caught(clause) => {
					KavaContracts.gather_statements(
						KavaContracts.declaring(tried, clause.names),
						clause.body.statements,
					)
				}
				Uncaught => tried
			}
			match attempt.finalizer {
				Finally(block) => KavaContracts.gather_statements(caught, block.statements)
				NoFinally => caught
			}
		}
		Switch(switch) => {
			named = KavaContracts.declaring(footprint, KavaContracts.scoped_names(switch.scoping))
			tested = KavaContracts.gather_expression(named, switch.discriminant)
			switch.cases.fold(
				tested,
				|held, case| {
					matched = match case.test {
						Matches(test) => KavaContracts.gather_expression(held, test)
						Otherwise => held
					}
					KavaContracts.gather_statements(matched, case.statements)
				},
			)
		}
		Break(_) => { ..footprint, breaks: True }
		Labelled(_, inner) => KavaContracts.gather_statement(footprint, inner)
		_ => footprint
	}

	writes_of : Ast.Expression -> List(Str)
	writes_of = |expression| {
		KavaContracts.gather_expression(KavaContracts.footprint_none, expression).writes.keys()
	}

	# ---- the walk --------------------------------------------------------------

	fault_at : Ast.Where, Str -> Lexer.Fault
	fault_at = |at, why| { why, line: at.line, column: at.column }

	## Each function's body proved from what its entry knows.
	function_proved : KavaContracts.Context, Ast.FunctionDefinition -> Try({}, Lexer.Fault)
	function_proved = |context, definition| {
		known = KavaContracts.entry_known(context, definition)
		name = known.context.current
		first_ensured = known.context.ensured.first()
		reach = KavaContracts.walk_statements(known, definition.statements)?
		match (reach, first_ensured) {
			(Falls(_), Ok(clause)) => {
				fix = "end each way out with a `return`"
				unproved = "where `ensures ${clause.text}` goes unproved"
				Err({
					why: "`${name}` can reach its end with no `return`, ${unproved}: ${fix}",
					line: clause.line,
					column: clause.column,
				})
			}
			_ => Ok({})
		}
	}

	## What a function's entry knows, its context the function's own: each
	## typed parameter's type range, the top-level constants it doesn't
	## shadow, and, for a function with a contract, its `requires` assumed.
	## It is the one home of that fact: the body's proof starts from it, and
	## `entry_ranges` hands its parameters' intervals to the backends.
	entry_known : KavaContracts.Context, Ast.FunctionDefinition -> KavaContracts.Knowledge
	entry_known = |context, definition| {
		key = KavaContracts.site_key(definition.at)
		var $typed = Dict.empty()
		var $lengthed = Set.empty()
		for parameter in context.signatures.get(key) ?? [] {
			match parameter.shape {
				Typed(shape, _) => {
					match KavaContracts.range_of_shape(shape) {
						Ok(range) => {
							$typed = $typed.insert(parameter.name, range)
						}
						Err(NotWhole) => {}
					}
					if KavaLengths.is_lengthed_shape(shape) {
						$lengthed = $lengthed.insert(parameter.name)
					}
				}
				Untyped => {}
			}
		}
		typed = $typed
		lengthed = $lengthed
		contract = context.by_site.get(key)
		ensured = match contract {
			Ok(found) => found.ensured
			Err(KeyNotFound) => []
		}
		name = match contract {
			Ok(found) => found.name
			Err(KeyNotFound) => definition.name
		}
		# A top-level constant is known here unless this function names its own.
		body = KavaContracts.gather_statements(KavaContracts.footprint_none, definition.statements)
		named = Set.from_list(definition.names).union(Set.from_list(definition.parameters))
		own_names = body.declared.union(named)
		constants = context.constants.keep_if(|(held_name, _)| !own_names.contains(held_name))
		inner = {
			..context,
			current: name,
			ensured,
			typed,
			lengthed,
			constants,
		}
		known_ranges = constants.fold(
			typed,
			|held, held_name, top| held.insert(held_name, { low: top.value, high: top.value }),
		)
		var $known = { ..KavaContracts.knowing_nothing(inner), ranges: known_ranges }
		match contract {
			Ok(found) => {
				for parameter in found.parameters {
					match typed.get(parameter) {
						Ok(range) => {
							old = "old ${parameter}"
							$known = KavaContracts.with_range($known, { name: old, range })
							$known = KavaContracts.with_difference(
								$known,
								{
									left: old,
									right: parameter,
									bound: 0,
								},
							)
							$known = KavaContracts.with_difference(
								$known,
								{
									left: parameter,
									right: old,
									bound: 0,
								},
							)
						}
						Err(KeyNotFound) => {}
					}
				}
				# A `requires` is a clause, its names this function's parameters.
				$known = { ..$known, subst: { ..$known.subst, reading: Clause(lengthed) } }
				for clause in found.required {
					$known = KavaContracts.assume($known, clause.expression)
				}
				$known = { ..$known, subst: { ..$known.subst, reading: Code } }
			}
			Err(KeyNotFound) => {}
		}
		$known
	}

	## Each integer parameter's interval at a contracted function's entry
	## (`entry_known`, its `requires` assumed), by name, where it is
	## narrower than its type's range as the backends hold it
	## (KavaTypes.integer_range), met with that range. A clause that names
	## two parameters, an `||` or a parameter of no integer type leaves the
	## type's range, so it gives none.
	entry_ranges : KavaContracts.Context, Ast.FunctionDefinition -> KavaContracts.ParameterRanges
	entry_ranges = |context, definition| {
		known = KavaContracts.entry_known(context, definition)
		key = KavaContracts.site_key(definition.at)
		var $ranges = Dict.empty()
		for parameter in context.signatures.get(key) ?? [] {
			typed = match parameter.shape {
				Typed(Whole32, _) => Ok(KavaTypes.integer_range(Whole32))
				Typed(Whole64, _) => Ok(KavaTypes.integer_range(Whole64))
				_ => Err(NotWhole)
			}
			match (typed, known.ranges.get(parameter.name)) {
				(Ok(range), Ok(held)) => {
					met = {
						low: if held.low > range.low {
							held.low
						} else {
							range.low
						},
						high: if held.high < range.high {
							held.high
						} else {
							range.high
						},
					}
					if met != range and met.low <= met.high {
						$ranges = $ranges.insert(parameter.name, met)
					}
				}
				_ => {}
			}
		}
		$ranges
	}

	walk_statements : KavaContracts.Knowledge,
	List(Ast.Statement) -> Try(
		KavaContracts.Way,
		Lexer.Fault,
	)
	walk_statements = |known, statements| {
		var $reach = Falls(known)
		for statement in statements {
			match $reach {
				Falls(here) => {
					$reach = KavaContracts.walk_statement(here, statement)?
				}
				Ends => match statement {
					# A declaration after a `return` is still hoisted.
					FunctionDeclaration(definition, _) => {
						KavaContracts.function_proved(known.context, Box.unbox(definition))?
					}
					_ => {}
				}
			}
		}
		Ok($reach)
	}

	## The calls in an expression proved, from the facts with what it writes
	## forgotten (a write in it may come before a call).
	expression_checked : KavaContracts.Knowledge, Ast.Expression -> Try({}, Lexer.Fault)
	expression_checked = |known, expression| {
		checked = match expression {
			Assign(
				ToName(_, _, _),
				_,
				assigned,
				_,
			) => assigned
			_ => expression
		}
		# The call itself changes arrays only after its `requires` is proved,
		# so every length is forgotten only for a call among its parts.
		inner = KavaContracts.expression_parts(checked).fold(
			KavaContracts.footprint_none,
			KavaContracts.gather_expression,
		).writes.keys()
		writes = KavaContracts.writes_of(checked).keep_if(
			|name| name != KavaContracts.every_length or inner.contains(name),
		)
		KavaContracts.calls_proved(KavaContracts.forget_all(known, writes), checked)
	}

	calls_proved : KavaContracts.Knowledge, Ast.Expression -> Try({}, Lexer.Fault)
	calls_proved = |known, expression| match expression {
		Function(definition) => KavaContracts.function_proved(known.context, Box.unbox(definition))
		Name(name, _, at) => match KavaContracts.callee_variable(known, { name, at }) {
			Ok(variable) => match known.context.contracts.get(variable) {
				Ok(contract) if !contract.required.is_empty() => {
					fix = "call it directly"
					called = "so it is only called by name, where each call proves it"
					why = "`${name}` has a `requires`, ${called}: ${fix}"
					Err(KavaContracts.fault_at(at, why))
				}
				_ => Ok({})
			}
			Err(Unbound) => KavaContracts.unbound_call(known, { name, at })
		}
		Logical(And, one, other) => {
			KavaContracts.calls_proved(known, one)?
			KavaContracts.calls_proved(KavaContracts.assume(known, one), other)
		}
		Logical(Or, one, other) => {
			KavaContracts.calls_proved(known, one)?
			KavaContracts.calls_proved(KavaContracts.assume_not(known, one), other)
		}
		Conditional(test, yes, no) => {
			KavaContracts.calls_proved(known, test)?
			KavaContracts.calls_proved(KavaContracts.assume(known, test), yes)?
			KavaContracts.calls_proved(KavaContracts.assume_not(known, test), no)
		}
		Call(
			Name(callee, _, callee_at),
			arguments,
			at,
		) => {
			for argument in KavaContracts.elements_parts(arguments) {
				KavaContracts.calls_proved(known, argument)?
			}
			match KavaContracts.callee_variable(known, { name: callee, at: callee_at }) {
				Ok(variable) => match known.context.contracts.get(variable) {
					Ok(contract) => KavaContracts.requires_proved(
						known,
						{ contract, arguments, at },
					)
					Err(KeyNotFound) => Ok({})
				}
				Err(Unbound) => KavaContracts.unbound_call(known, { name: callee, at })
			}
		}
		_ => {
			for part in KavaContracts.expression_parts(expression) {
				KavaContracts.calls_proved(known, part)?
			}
			Ok({})
		}
	}

	## A call's `requires`, each proved with the call's arguments for the
	## parameters.
	requires_proved : KavaContracts.Knowledge,
	{
		contract : KavaContracts.ProvedContract,
		arguments : List(Ast.Element),
		at : Ast.Where,
	} -> Try({}, Lexer.Fault)
	requires_proved = |known, { contract, arguments, at }| {
		given = KavaContracts.arguments_given(known, { contract, arguments })
		calling = {
			..known,
			subst: {
				values: given,
				closed: True,
				reading: Clause(Set.empty()),
			},
		}
		current = known.context.current
		for clause in contract.required {
			match KavaContracts.prove(calling, clause.expression) {
				Ok({}) => {}
				Err(reason) => {
					from = "an `ensures` to what the value comes from"
					fix = if current == "" {
						"add an `if` before the call, or ${from}"
					} else {
						"add an `if` before the call, a `requires` to `${current}`, or ${from}"
					}
					named = KavaContracts.names_in(clause.expression)
					passes = KavaContracts.passes_said(contract, { arguments, named })
					clause_said = "`${contract.name}`'s `requires ${clause.text}`"
					unproved = "${clause_said} isn't proved at this call"
					return Err(
						KavaContracts.fault_at(at, "${unproved}${passes}: ${reason}: ${fix}"),
					)
				}
			}
		}
		Ok({})
	}

	## The names an expression reads.
	names_in : Ast.Expression -> Set(Str)
	names_in = |expression| match expression {
		Name(name, _, _) => Set.empty().insert(name)
		_ => {
			KavaContracts.expression_parts(expression).fold(
				Set.empty(),
				|held, part| held.union(KavaContracts.names_in(part)),
			)
		}
	}

	## What a call passes for each parameter `named` reads whose argument is
	## spelled otherwise: ` (it passes `i` for `n`)`, or "".
	passes_said : KavaContracts.ProvedContract,
	{
		arguments : List(Ast.Element),
		named : Set(Str),
	} -> Str
	passes_said = |contract, { arguments, named }| {
		var $said = []
		var $index = 0
		for parameter in contract.parameters {
			match arguments.get($index) {
				Ok(Single(argument)) => {
					spelled = KavaContracts.spelling_of(argument)
					if spelled != parameter and named.contains(parameter) {
						$said = $said.append("`${spelled}` for `${parameter}`")
					}
				}
				_ => {}
			}
			$index = $index + 1
		}
		if $said.is_empty() {
			""
		} else {
			" (it passes ${Str.join_with($said, ", ")})"
		}
	}

	## The facts once `name` holds the value `known` estimates.
	assign : KavaContracts.Knowledge,
	{
		name : Str,
		estimate : KavaContracts.Estimate,
	} -> KavaContracts.Knowledge
	assign = |known, { name, estimate }| {
		# Read before `forget` hands the facts on, so they are not kept alive.
		volatile = known.context.volatile.contains(name)
		types = known.context.typed
		length_forgotten = KavaContracts.forget(known, "${name}.length")
		if volatile {
			return KavaContracts.forget(length_forgotten, name)
		}
		match estimate {
			Whole(
				{
					low: _,
					high: _,
					base: Variable(same, offset),
				},
			) if same == name => {
				KavaContracts.shift(length_forgotten, { name, by: offset })
			}
			Whole(interval) => {
				cleared = KavaContracts.forget(length_forgotten, name)
				typed = types.get(name) ?? KavaContracts.whole64
				range = {
					low: KavaContracts.larger(interval.low, typed.low),
					high: KavaContracts.smaller(interval.high, typed.high),
				}
				ranged = KavaContracts.with_range(cleared, { name, range })
				match interval.base {
					Variable(other, offset) => {
						back = KavaContracts.negation_of(offset)
						once = KavaContracts.with_difference(
							ranged,
							{
								left: name,
								right: other,
								bound: offset,
							},
						)
						KavaContracts.with_difference(
							once,
							{
								left: other,
								right: name,
								bound: back,
							},
						)
					}
					NoBase => ranged
				}
			}
			Outside(_) => KavaContracts.forget(length_forgotten, name)
		}
	}

	## The facts once `name` holds `expression`'s value, which is a
	## `Math.min` or `Math.max` of variables: `x = Math.min(a, b)` knows
	## `x <= a` and `x <= b`, and `Math.max` the other way.
	assign_extreme : KavaContracts.Knowledge,
	{
		name : Str,
		expression : Ast.Expression,
	} -> KavaContracts.Knowledge
	assign_extreme = |known, { name, expression }| match expression {
		Call(
			Member(
				Name("Math", _, _),
				which,
				_,
			),
			[Single(first), Single(second)],
			_,
		) if which == "min" or which == "max" => {
			[first, second].fold(
				known,
				|held, argument| match KavaContracts.estimate_of(known, argument) {
					Whole(
						{
							low: _,
							high: _,
							base: Variable(other, offset),
						},
					) if other != name => {
						if which == "min" {
							KavaContracts.with_difference(
								held,
								{
									left: name,
									right: other,
									bound: offset,
								},
							)
						} else {
							back = KavaContracts.negation_of(offset)
							KavaContracts.with_difference(
								held,
								{
									left: other,
									right: name,
									bound: back,
								},
							)
						}
					}
					_ => held
				},
			)
		}
		_ => known
	}

	## The facts after an expression statement runs.
	effect : KavaContracts.Knowledge, Ast.Expression -> KavaContracts.Knowledge
	effect = |known, expression| match expression {
		Assign(
			ToName(name, _, _),
			operator,
			assigned,
			_,
		) => {
			before = KavaContracts.forget_all(known, KavaContracts.writes_of(assigned))
			given = KavaContracts.estimate_of(before, assigned)
			current = KavaContracts.name_estimate(before, name)
			combined = |combining| KavaContracts.arithmetic(
				{
					operator: combining,
					one: current,
					other: given,
				},
				expression,
			)
			estimate = match operator {
				Set => given
				Combine(Add) => combined(Add)
				Combine(Subtract) => {
					KavaContracts.difference_of(before, { one: current, other: given, expression })
				}
				Combine(Multiply) => combined(Multiply)
				_ => Outside("")
			}
			assigned_known = KavaContracts.assign(before, { name, estimate })
			if operator == Set {
				KavaContracts.assign_extreme(assigned_known, { name, expression: assigned })
			} else {
				assigned_known
			}
		}
		Update(
			ToName(name, _, _),
			step,
			_,
			_,
		) => {
			current = KavaContracts.name_estimate(known, name)
			by = if step == Increment {
				1
			} else {
				-1
			}
			stepped = {
				operator: Add,
				one: current,
				other: KavaContracts.constant(by),
			}
			KavaContracts.assign(
				known,
				{ name, estimate: KavaContracts.arithmetic(stepped, expression) },
			)
		}
		_ => KavaContracts.forget_all(known, KavaContracts.writes_of(expression))
	}

	walk_statement : KavaContracts.Knowledge, Ast.Statement -> Try(KavaContracts.Way, Lexer.Fault)
	walk_statement = |known, statement| match statement {
		Expression(expression) => {
			KavaContracts.expression_checked(known, expression)?
			Ok(Falls(KavaContracts.effect(known, expression)))
		}
		Declare(_, declarators) => {
			var $known = known
			for declarator in declarators {
				$known = match (declarator.pattern, declarator.init) {
					(Leaf(ToName(name, _, at)), Initialized(initial)) => {
						KavaContracts.expression_checked($known, initial)?
						before = KavaContracts.forget_all($known, KavaContracts.writes_of(initial))
						estimate = KavaContracts.estimate_of(before, initial)
						typed = KavaContracts.declared_type(before, { name, at })
						assigned_known = KavaContracts.assign(
							KavaContracts.forget(typed, name),
							{ name, estimate },
						)
						KavaContracts.assign_extreme(assigned_known, { name, expression: initial })
					}
					(pattern, Initialized(initial)) => {
						KavaContracts.expression_checked($known, initial)?
						names = KavaContracts.writes_of(initial).concat(Ast.pattern_names(pattern))
						KavaContracts.forget_all($known, names)
					}
					(Leaf(ToName(name, _, at)), Uninitialized) => {
						KavaContracts.forget(
							KavaContracts.declared_type($known, { name, at }),
							name,
						)
					}
					(pattern, Uninitialized) => KavaContracts.forget_all(
						$known,
						Ast.pattern_names(pattern),
					)
				}
			}
			Ok(Falls($known))
		}
		FunctionDeclaration(definition, _) => {
			KavaContracts.function_proved(known.context, Box.unbox(definition))?
			Ok(Falls(known))
		}
		If(test, yes, no) => {
			KavaContracts.expression_checked(known, test)?
			after_test = KavaContracts.effect(known, test)
			one = KavaContracts.walk_statement(KavaContracts.assume(after_test, test), yes)?
			other = KavaContracts.walk_statement(KavaContracts.assume_not(after_test, test), no)?
			Ok(KavaContracts.join_reaches(one, other))
		}
		While(loop) => {
			tested = KavaContracts.gather_expression(KavaContracts.footprint_none, loop.test)
			footprint = KavaContracts.gather_statement(tested, loop.body)
			head = KavaContracts.loop_head(known, footprint.writes)
			KavaContracts.expression_checked(head, loop.test)?
			inside = match loop.order {
				TestFirst => KavaContracts.assume(head, loop.test)
				TestAfter => head
			}
			_ = KavaContracts.walk_statement(inside, loop.body)?
			Ok(
				KavaContracts.loop_ended(
					head,
					{ test: Tested(loop.test), breaks: footprint.breaks },
				),
			)
		}
		For(loop) => {
			started = KavaContracts.walk_statement(known, loop.init)?
			match started {
				Ends => Ok(Ends)
				Falls(entered) => {
					footprint = KavaContracts.gather_statement(
						KavaContracts.footprint_none,
						statement,
					)
					head = KavaContracts.loop_head(entered, footprint.writes)
					inside = match loop.test {
						Tested(test) => {
							KavaContracts.expression_checked(head, test)?
							KavaContracts.assume(head, test)
						}
						Always => head
					}
					_ = KavaContracts.walk_statement(inside, loop.body)?
					match loop.update {
						Updated(update) => KavaContracts.expression_checked(head, update)?
						NoUpdate => {}
					}
					match KavaContracts.loop_ended(
						head,
						{ test: loop.test, breaks: footprint.breaks },
					) {
						Falls(after) => {
							Ok(
								Falls(
									KavaContracts.restore_scope(
										after,
										{ outer: known, names: loop.names },
									),
								),
							)
						}
						Ends => Ok(Ends)
					}
				}
			}
		}
		ForOf(loop) => {
			KavaContracts.expression_checked(known, loop.iterable)?
			footprint = KavaContracts.gather_statement(KavaContracts.footprint_none, loop.body)
			head = KavaContracts.forget_all(
				KavaContracts.loop_head(known, footprint.writes),
				loop.names,
			)
			_ = KavaContracts.walk_statement(head, loop.body)?
			Ok(Falls(KavaContracts.restore_scope(head, { outer: known, names: loop.names })))
		}
		BlockStatement(block) => {
			reach = KavaContracts.walk_statements(known, block.statements)?
			names = KavaContracts.scoped_names(block.scoping)
			match reach {
				Falls(after) => Ok(
					Falls(KavaContracts.restore_scope(after, { outer: known, names })),
				)
				Ends => Ok(Ends)
			}
		}
		Return(returned) => {
			KavaContracts.expression_checked(known, returned)?
			KavaContracts.ensures_proved(known, returned)?
			Ok(Ends)
		}
		Throw(thrown, _) => {
			KavaContracts.expression_checked(known, thrown)?
			Ok(Ends)
		}
		Try(attempt) => {
			tried = KavaContracts.walk_statements(known, attempt.block.statements)?
			footprint = KavaContracts.gather_statements(
				KavaContracts.footprint_none,
				attempt.block.statements,
			)
			unsure = KavaContracts.loop_head(known, footprint.writes)
			caught = match attempt.handler {
				Caught(clause) => {
					start = KavaContracts.forget_all(unsure, clause.names)
					KavaContracts.walk_statements(start, clause.body.statements)?
				}
				Uncaught => Ends
			}
			match attempt.finalizer {
				Finally(block) => {
					everything = KavaContracts.gather_statement(
						KavaContracts.footprint_none,
						statement,
					)
					start = KavaContracts.loop_head(known, everything.writes)
					finished = KavaContracts.walk_statements(start, block.statements)?
					match (finished, KavaContracts.join_reaches(tried, caught)) {
						(Falls(after), Falls(_)) => Ok(Falls(after))
						_ => Ok(Ends)
					}
				}
				NoFinally => Ok(KavaContracts.join_reaches(tried, caught))
			}
		}
		Switch(switch) => {
			KavaContracts.expression_checked(known, switch.discriminant)?
			footprint = KavaContracts.gather_statement(KavaContracts.footprint_none, statement)
			start = KavaContracts.loop_head(known, footprint.writes)
			for case in switch.cases {
				match case.test {
					Matches(test) => KavaContracts.expression_checked(start, test)?
					Otherwise => {}
				}
				_ = KavaContracts.walk_statements(start, case.statements)?
			}
			Ok(Falls(start))
		}
		Break(_) => Ok(Ends)
		Continue(_) => Ok(Ends)
		Labelled(_, inner) => {
			_ = KavaContracts.walk_statement(known, inner)?
			footprint = KavaContracts.gather_statement(KavaContracts.footprint_none, inner)
			Ok(Falls(KavaContracts.loop_head(known, footprint.writes)))
		}
		Empty => Ok(Falls(known))
	}

	## The function's `ensures`, each proved at a `return` of `returned`.
	ensures_proved : KavaContracts.Knowledge, Ast.Expression -> Try({}, Lexer.Fault)
	ensures_proved = |known, returned| {
		result = KavaContracts.estimate_of(known, returned)
		returning = {
			..known,
			subst: {
				values: Dict.empty().insert("result", result),
				closed: False,
				reading: Clause(known.context.lengthed),
			},
		}
		for clause in known.context.ensured {
			match KavaContracts.prove(returning, clause.expression) {
				Ok({}) => {}
				Err(reason) => {
					fix = "add a `requires`, or an `if` before the `return`"
					clause_said = "`${known.context.current}`'s `ensures ${clause.text}`"
					unproved = "${clause_said} isn't proved at a `return`"
					return Err({
						why: "${unproved}: ${reason}: ${fix}",
						line: clause.line,
						column: clause.column,
					})
				}
			}
		}
		Ok({})
	}

	## What a loop's way out knows: its test failed, unless a `break` can
	## leave it; and none, for a loop that never tests and never breaks.
	loop_ended : KavaContracts.Knowledge, { test : Ast.Test, breaks : Bool } -> KavaContracts.Way
	loop_ended = |head, { test, breaks }| {
		if breaks {
			Falls(head)
		} else {
			match test {
				Tested(Boolean(True)) => Ends
				Tested(condition) => Falls(KavaContracts.assume_not(head, condition))
				Always => Ends
			}
		}
	}
}
