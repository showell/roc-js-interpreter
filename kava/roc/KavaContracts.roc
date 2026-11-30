## This module proves each function's `requires` and `ensures` statically,
## over integer intervals and the differences between pairs of variables
## (LANGUAGE.md, "Contracts"). A program whose contracts it proves compiles,
## and no check of them is written in any mode: the proof is the
## enforcement. One it can't prove is refused, with the reason and the fix.
##
## - **What is known** at a place: each integer variable's interval (`lo` to
##   `hi`, from constants, its parameter's type, `toI32`/`toI64`, an array's
##   or string's `.length`, and assignments through `+ - *`, `%` by a
##   constant, `Math.min` and `Math.max`), and bounds on the differences of
##   pairs (`x - y <= c`), from the conditions of each `if`, loop and `&&`
##   on the path and from assignments like `from = to - 1`. A pair's bound
##   is read directly, from the two intervals, or through one variable
##   between (`x - z` and `z - y`), so a proof costs the facts held, which
##   are capped (`most_differences`): the prover is linear in the program.
## - **A loop** forgets, at its head, what its body writes, except that a
##   variable the body only counts up keeps its lower bound (and one it only
##   counts down, its upper bound): `for (let i = 0; i < n; i++)` knows
##   `0 <= i` and `i < n` inside.
## - **A `requires`** is assumed at its function's entry and proved at every
##   call, the call's arguments in place of the parameters. **An `ensures`**
##   is proved at every `return`, `result` the value returned and `old(p)`
##   the parameter `p` at entry, and a caller takes it as a fact about the
##   call's value.
## - What is outside that (a number that isn't an integer, a call whose
##   result has no `ensures` or integer type, a variable another function
##   writes) is unknown, and a proof that needs it is refused, naming it.
import js.Ast
import js.Lexer
import js.Parser
import KavaState
import KavaTypes
import KavaTyping

KavaContracts :: [].{

	## What a value is known to be: an integer between `lo` and `hi`, and,
	## when it is a variable plus a constant, which (`base`); or unknown, and
	## why.
	Value : [
		Whole(
			{
				lo : I64,
				hi : I64,
				base : [Var(Str, I64), NoBase],
			},
		),
		Outside(Str),
	]

	Bounds : { lo : I64, hi : I64 }

	## A bound on a pair's difference: `left - right <= bound`.
	Difference : {
		left : Str,
		right : Str,
		bound : I64,
	}

	Facts : {
		ranges : Dict(Str, KavaContracts.Bounds),
		differences : Dict(Str, KavaContracts.Difference),
	}

	## Whether control falls out of a statement, and with what known.
	Flow : [Falls(KavaContracts.Facts), Ends]

	## A clause as written and as parsed, and its keyword's place.
	Clause : {
		text : Str,
		expression : Ast.Expression,
		line : U64,
		column : U64,
	}

	Contract : {
		name : Str,
		parameters : List(Str),
		required : List(KavaContracts.Clause),
		ensured : List(KavaContracts.Clause),
	}

	## The values a clause's names stand for: a callee's parameters at a call
	## (`closed`, where any other name is unknown), or `result` at a return.
	Subst : { values : Dict(Str, KavaContracts.Value), closed : Bool }

	Write : [Up, Down, Any]

	## What a stretch of code writes and declares, whether it may `break`, and
	## the functions written inside it (whose bodies are not gathered).
	Gathered : {
		writes : Dict(Str, KavaContracts.Write),
		declared : Set(Str),
		breaks : Bool,
		functions : List({ definition : Ast.FunctionDefinition, declared : Bool }),
	}

	Context : {
		contracts : Dict(Str, KavaContracts.Contract),
		by_site : Dict(Str, KavaContracts.Contract),
		signatures : Dict(
			Str,
			List({ name : Str, shape : [Typed(KavaTypes.Shape, Str), Untyped] }),
		),
		results : Dict(Str, KavaContracts.Bounds),
		volatile : Set(Str),
		current : Str,
		ensured : List(KavaContracts.Clause),
		typed : Dict(Str, KavaContracts.Bounds),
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
	whole32 = { lo: -2147483648, hi: 2147483647 }

	whole64 : KavaContracts.Bounds
	whole64 = { lo: KavaContracts.least, hi: KavaContracts.most }

	lengths : KavaContracts.Bounds
	lengths = { lo: 0, hi: 9007199254740991 }

	nothing_known : KavaContracts.Facts
	nothing_known = { ranges: Dict.empty(), differences: Dict.empty() }

	# ---- the entry -------------------------------------------------------------

	## Each contract of the program proved, or the first refusal.
	proved_in : KavaState.State, Ast.Program -> Try({}, Lexer.Fault)
	proved_in = |reader, tree| {
		if reader.contracted.is_empty() {
			return Ok({})
		}
		placed = |index| {
			here = KavaState.token_at(reader, index)
			"${here.line.to_str()}:${here.column.to_str()}"
		}
		# Every function in the tree, and what each writes that it doesn't
		# declare (another function's write, which no fact survives).
		top = KavaContracts.gather_statements(KavaContracts.gathered_none, tree.statements)
		var $pending = top.functions
		var $declared_at = Dict.empty()
		var $volatile = Set.empty()
		# A worklist read by its index, so no item is moved as it is taken.
		var $at = 0
		while $at < $pending.len() {
			next = $pending.get($at) ?? crash "KavaContracts.proved_in: an index below the length holds an item"
			$at = $at + 1
			definition = next.definition
			if next.declared {
				key = KavaContracts.site_key(definition.at)
				$declared_at = $declared_at.insert(key, definition.name)
			}
			inner = KavaContracts.gather_statements(
				KavaContracts.gathered_none,
				definition.statements,
			)
			own = inner.declared.union(Set.from_list(definition.names)).union(Set.from_list(definition.parameters))
			for (name, _) in inner.writes.to_list() {
				root = KavaContracts.root_of(name)
				if !own.contains(root) {
					$volatile = $volatile.insert(name)
				}
			}
			$pending = $pending.concat(inner.functions)
		}
		declared_at = $declared_at
		var $signatures = Dict.empty()
		var $results = Dict.empty()
		for signature in reader.signatures {
			key = placed(signature.site)
			$signatures = $signatures.insert(key, signature.parameters)
			match (declared_at.get(key), signature.result) {
				(Ok(name), Typed(shape, _)) => match KavaContracts.range_of_shape(shape) {
					Ok(range) => {
						$results = $results.insert(name, range)
					}
					Err(NotWhole) => {}
				}
				_ => {}
			}
		}
		var $contracts = Dict.empty()
		var $by_site = Dict.empty()
		for contracted in reader.contracted {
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
			first = $required.concat($ensured).first() ?? crash "KavaContracts: a contract has a clause"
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
			contract = {
				name,
				parameters: contracted.parameters.map(|parameter| parameter.name),
				required: $required,
				ensured: $ensured,
			}
			$contracts = $contracts.insert(name, contract)
			$by_site = $by_site.insert(key, contract)
		}
		context = {
			contracts: $contracts,
			by_site: $by_site,
			signatures: $signatures,
			results: $results,
			volatile: $volatile,
			current: "",
			ensured: [],
			typed: Dict.empty(),
		}
		_ = KavaContracts.walk_statements(
			context,
			Falls(KavaContracts.nothing_known),
			tree.statements,
		)?
		Ok({})
	}

	site_key : Ast.Where -> Str
	site_key = |at| "${at.line.to_str()}:${at.column.to_str()}"

	## The variable a name's fact is about: `b` for `b.length`.
	root_of : Str -> Str
	root_of = |name| match name.split_first(".") {
		Ok({ before, after: _ }) => before
		Err(_) => name
	}

	range_of_shape : KavaTypes.Shape -> Try(KavaContracts.Bounds, [NotWhole])
	range_of_shape = |shape| match shape {
		Whole32 => Ok(KavaContracts.whole32)
		Whole64 => Ok(KavaContracts.whole64)
		_ => Err(NotWhole)
	}

	## A clause's expression, parsed by the subset's own parser.
	clause_of : KavaState.State, KavaState.ProvedClause -> Try(KavaContracts.Clause, Lexer.Fault)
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

	## `a + b` for lower bounds: `least` is minus infinity.
	plus_low : I64, I64 -> I64
	plus_low = |a, b| {
		if a == KavaContracts.least or b == KavaContracts.least {
			KavaContracts.least
		} else if b > 0 and a > KavaContracts.most - b {
			KavaContracts.most
		} else if b < 0 and a < KavaContracts.least - b {
			KavaContracts.least
		} else {
			a + b
		}
	}

	## `a + b` for upper bounds: `most` is infinity.
	plus_high : I64, I64 -> I64
	plus_high = |a, b| {
		if a == KavaContracts.most or b == KavaContracts.most {
			KavaContracts.most
		} else if b > 0 and a > KavaContracts.most - b {
			KavaContracts.most
		} else if b < 0 and a < KavaContracts.least - b {
			KavaContracts.least
		} else {
			a + b
		}
	}

	negated : I64 -> I64
	negated = |a| {
		if a == KavaContracts.most {
			KavaContracts.least
		} else if a == KavaContracts.least {
			KavaContracts.most
		} else {
			-a
		}
	}

	times : I64, I64 -> I64
	times = |a, b| {
		sign_positive = (a > 0) == (b > 0)
		infinite = if sign_positive {
			KavaContracts.most
		} else {
			KavaContracts.least
		}
		if a == 0 or b == 0 {
			0
		} else if a == KavaContracts.least or b == KavaContracts.least or a == KavaContracts.most or b == KavaContracts.most {
			infinite
		} else {
			magnitude_a = if a < 0 {
				-a
			} else {
				a
			}
			magnitude_b = if b < 0 {
				-b
			} else {
				b
			}
			if magnitude_a > KavaContracts.most // magnitude_b {
				infinite
			} else {
				a * b
			}
		}
	}

	smaller : I64, I64 -> I64
	smaller = |a, b| if a < b {
		a
	} else {
		b
	}

	larger : I64, I64 -> I64
	larger = |a, b| if a > b {
		a
	} else {
		b
	}

	described : KavaContracts.Bounds -> Str
	described = |range| {
		if range.lo == KavaContracts.least and range.hi == KavaContracts.most {
			"any integer"
		} else if range.lo == KavaContracts.least {
			"at most ${range.hi.to_str()}"
		} else if range.hi == KavaContracts.most {
			"at least ${range.lo.to_str()}"
		} else {
			"${range.lo.to_str()}..${range.hi.to_str()}"
		}
	}

	constant : I64 -> KavaContracts.Value
	constant = |n| Whole({
		lo: n,
		hi: n,
		base: NoBase,
	})

	# ---- facts -----------------------------------------------------------------

	## A variable's interval: what is known, or a length's or nothing's.
	range_in : KavaContracts.Facts, Str -> Try(KavaContracts.Bounds, [Unknown])
	range_in = |facts, name| match facts.ranges.get(name) {
		Ok(range) => Ok(range)
		Err(KeyNotFound) => {
			if name.ends_with(".length") {
				Ok(KavaContracts.lengths)
			} else {
				Err(Unknown)
			}
		}
	}

	with_range : KavaContracts.Facts, Str, KavaContracts.Bounds -> KavaContracts.Facts
	with_range = |facts, name, range| { ..facts, ranges: facts.ranges.insert(name, range) }

	with_difference : KavaContracts.Facts, KavaContracts.Difference -> KavaContracts.Facts
	with_difference = |facts, difference| {
		if difference.left == difference.right or difference.bound == KavaContracts.most {
			return facts
		}
		key = "${difference.left} ${difference.right}"
		match facts.differences.get(key) {
			Ok(held) => {
				if held.bound <= difference.bound {
					facts
				} else {
					{ ..facts, differences: facts.differences.insert(key, difference) }
				}
			}
			Err(KeyNotFound) => {
				if facts.differences.len() >= KavaContracts.most_differences {
					facts
				} else {
					{ ..facts, differences: facts.differences.insert(key, difference) }
				}
			}
		}
	}

	## Every fact about `name` forgotten (its type's range kept).
	forgotten : KavaContracts.Context, KavaContracts.Facts, Str -> KavaContracts.Facts
	forgotten = |context, facts, name| {
		var $differences = facts.differences
		for (key, difference) in facts.differences.to_list() {
			if difference.left == name or difference.right == name {
				$differences = $differences.remove(key)
			}
		}
		ranges = match context.typed.get(name) {
			Ok(range) => facts.ranges.insert(name, range)
			Err(KeyNotFound) => facts.ranges.remove(name)
		}
		{ ranges, differences: $differences }
	}

	forgotten_all : KavaContracts.Context, KavaContracts.Facts, List(Str) -> KavaContracts.Facts
	forgotten_all = |context, facts, names| {
		var $facts = facts
		for name in names {
			$facts = KavaContracts.forgotten(context, $facts, name)
		}
		$facts
	}

	## `name` moved by `c`: `x = x + c`, every fact about it kept, moved.
	shifted : KavaContracts.Facts, Str, I64 -> KavaContracts.Facts
	shifted = |facts, name, c| {
		ranges = match facts.ranges.get(name) {
			Ok(range) => facts.ranges.insert(
				name,
				{
					lo: KavaContracts.plus_low(range.lo, c),
					hi: KavaContracts.plus_high(range.hi, c),
				},
			)
			Err(KeyNotFound) => facts.ranges
		}
		var $differences = facts.differences
		for (key, difference) in facts.differences.to_list() {
			if difference.left == name {
				moved = { ..difference, bound: KavaContracts.plus_high(difference.bound, c) }
				$differences = $differences.insert(key, moved)
			} else if difference.right == name {
				moved = {
					..difference,
					bound: KavaContracts.plus_high(difference.bound, KavaContracts.negated(c)),
				}
				$differences = $differences.insert(key, moved)
			}
		}
		{ ranges, differences: $differences }
	}

	## What both of two paths know.
	joined : KavaContracts.Facts, KavaContracts.Facts -> KavaContracts.Facts
	joined = |one, other| {
		var $ranges = Dict.empty()
		for (name, range) in one.ranges.to_list() {
			match other.ranges.get(name) {
				Ok(that) => {
					hull = {
						lo: KavaContracts.smaller(range.lo, that.lo),
						hi: KavaContracts.larger(range.hi, that.hi),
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
			there = KavaContracts.difference_bound(other, difference.left, difference.right)
			bound = KavaContracts.larger(difference.bound, there)
			if bound != KavaContracts.most {
				$differences = $differences.insert(key, { ..difference, bound })
			}
		}
		for (key, difference) in other.differences.to_list() {
			if !one.differences.contains(key) {
				here = KavaContracts.difference_bound(one, difference.left, difference.right)
				bound = KavaContracts.larger(difference.bound, here)
				if bound != KavaContracts.most {
					$differences = $differences.insert(key, { ..difference, bound })
				}
			}
		}
		{ ranges: $ranges, differences: $differences }
	}

	joined_flows : KavaContracts.Flow, KavaContracts.Flow -> KavaContracts.Flow
	joined_flows = |one, other| match (one, other) {
		(Falls(a), Falls(b)) => Falls(KavaContracts.joined(a, b))
		(Falls(a), Ends) => Falls(a)
		(Ends, Falls(b)) => Falls(b)
		(Ends, Ends) => Ends
	}

	## The names `inner` declared, as `outer` knew them: a block's scope ends.
	restored : KavaContracts.Context,
	KavaContracts.Facts,
	{
		outer : KavaContracts.Facts,
		names : List(Str),
	} -> KavaContracts.Facts
	restored = |context, facts, { outer, names }| {
		var $facts = facts
		for name in names {
			$facts = KavaContracts.forgotten(context, $facts, name)
			$facts = match outer.ranges.get(name) {
				Ok(range) => KavaContracts.with_range($facts, name, range)
				Err(KeyNotFound) => $facts
			}
		}
		$facts
	}

	## The facts at a loop's head: what its body writes forgotten, but the
	## bound a counting variable keeps.
	havocked : KavaContracts.Context,
	KavaContracts.Facts,
	Dict(
		Str,
		KavaContracts.Write,
	) -> KavaContracts.Facts
	havocked = |context, facts, writes| {
		var $facts = facts
		for (name, write) in writes.to_list() {
			ceiling = (context.typed.get(name) ?? KavaContracts.whole64).hi
			floor = (context.typed.get(name) ?? KavaContracts.whole64).lo
			$facts = match (write, $facts.ranges.get(name)) {
				(Up, Ok(range)) => {
					kept = KavaContracts.differences_kept(
						$facts.differences,
						|difference| difference.left != name,
					)
					{
						ranges: $facts.ranges.insert(name, { lo: range.lo, hi: ceiling }),
						differences: kept,
					}
				}
				(Down, Ok(range)) => {
					kept = KavaContracts.differences_kept(
						$facts.differences,
						|difference| difference.right != name,
					)
					{
						ranges: $facts.ranges.insert(name, { lo: floor, hi: range.hi }),
						differences: kept,
					}
				}
				_ => KavaContracts.forgotten(context, $facts, name)
			}
		}
		$facts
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
	## variable between, or from the two intervals.
	difference_bound : KavaContracts.Facts, Str, Str -> I64
	difference_bound = |facts, left, right| {
		direct = |l, r| match facts.differences.get("${l} ${r}") {
			Ok(difference) => difference.bound
			Err(KeyNotFound) => KavaContracts.most
		}
		var $best = direct(left, right)
		match (KavaContracts.range_in(facts, left), KavaContracts.range_in(facts, right)) {
			(Ok(l), Ok(r)) => {
				$best = KavaContracts.smaller(
					$best,
					KavaContracts.plus_high(l.hi, KavaContracts.negated(r.lo)),
				)
			}
			_ => {}
		}
		for (_, difference) in facts.differences.to_list() {
			if difference.left == left and difference.right != right {
				onward = direct(difference.right, right)
				$best = KavaContracts.smaller(
					$best,
					KavaContracts.plus_high(difference.bound, onward),
				)
			}
		}
		$best
	}

	# ---- values ----------------------------------------------------------------

	## What an expression's value is known to be.
	value_of : KavaContracts.Context, KavaContracts.Facts, KavaContracts.Subst, Ast.Expression -> KavaContracts.Value
	value_of = |context, facts, subst, expression| match expression {
		Number(number) => {
			is_whole = number.div_trunc_by(1.0) == number and number <= 9007199254740991.0 and number >= -9007199254740991.0
			if is_whole {
				match number.floor_to_i64_try() {
					Ok(n) => KavaContracts.constant(n)
					Err(_) => Outside("`${KavaTyping.number_text(number)}` is no integer kava bounds")
				}
			} else {
				Outside("`${number.to_str()}` isn't an integer")
			}
		}
		Name(name, _, _) => KavaContracts.name_value(context, facts, subst, name)
		Member(
			Name(name, _, _),
			"length",
			_,
		) => {
			key = "${name}.length"
			if context.volatile.contains(key) or context.volatile.contains(name) {
				Whole({
					lo: 0,
					hi: KavaContracts.lengths.hi,
					base: NoBase,
				})
			} else {
				range = KavaContracts.range_in(facts, key) ?? KavaContracts.lengths
				Whole({
					lo: range.lo,
					hi: range.hi,
					base: Var(key, 0),
				})
			}
		}
		Member(_, "length", _) => Whole({
			lo: 0,
			hi: KavaContracts.lengths.hi,
			base: NoBase,
		})
		Unary(Negate, inner, _) => match KavaContracts.value_of(context, facts, subst, inner) {
			Whole(v) => Whole({
				lo: KavaContracts.negated(v.hi),
				hi: KavaContracts.negated(v.lo),
				base: NoBase,
			})
			Outside(why) => Outside(why)
		}
		Unary(Plus, inner, _) => KavaContracts.value_of(context, facts, subst, inner)
		Binary(operator, left, right, _) => {
			one = KavaContracts.value_of(context, facts, subst, left)
			other = KavaContracts.value_of(context, facts, subst, right)
			KavaContracts.arithmetic(operator, one, other, expression)
		}
		Conditional(test, yes, no) => {
			one = KavaContracts.value_of(
				context,
				KavaContracts.assumed(context, facts, subst, test),
				subst,
				yes,
			)
			other = KavaContracts.value_of(
				context,
				KavaContracts.assumed_not(context, facts, subst, test),
				subst,
				no,
			)
			match (one, other) {
				(Whole(a), Whole(b)) => {
					base = if a.base == b.base {
						a.base
					} else {
						NoBase
					}
					Whole({
						lo: KavaContracts.smaller(a.lo, b.lo),
						hi: KavaContracts.larger(a.hi, b.hi),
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
			KavaContracts.name_value(context, facts, subst, "old ${name}")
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
			match KavaContracts.value_of(context, facts, subst, inner) {
				Whole(v) => Whole({
					lo: KavaContracts.larger(v.lo, bounds.lo),
					hi: KavaContracts.smaller(v.hi, bounds.hi),
					base: v.base,
				})
				Outside(_) => Whole({
					lo: bounds.lo,
					hi: bounds.hi,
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
			[Single(a), Single(b)],
			_,
		) if which == "min" or which == "max" => {
			match (
				KavaContracts.value_of(context, facts, subst, a),
				KavaContracts.value_of(context, facts, subst, b),
			) {
				(Whole(x), Whole(y)) => {
					if which == "min" {
						Whole({
							lo: KavaContracts.smaller(x.lo, y.lo),
							hi: KavaContracts.smaller(x.hi, y.hi),
							base: NoBase,
						})
					} else {
						Whole({
							lo: KavaContracts.larger(x.lo, y.lo),
							hi: KavaContracts.larger(x.hi, y.hi),
							base: NoBase,
						})
					}
				}
				(Outside(why), _) => Outside(why)
				(_, Outside(why)) => Outside(why)
			}
		}
		Call(
			Name(callee, _, _),
			arguments,
			_,
		) => KavaContracts.call_value(context, facts, subst, { callee, arguments })
		_ => Outside("`${KavaContracts.spoken(expression)}` is outside what kava proves (integers through `+ - *`, comparisons, `Math.min` and `Math.max`)")
	}

	name_value : KavaContracts.Context, KavaContracts.Facts, KavaContracts.Subst, Str -> KavaContracts.Value
	name_value = |context, facts, subst, name| {
		match subst.values.get(name) {
			Ok(value) => value
			Err(KeyNotFound) => {
				if subst.closed {
					Outside("`${name}` is no parameter, so a call can't prove it")
				} else if context.volatile.contains(name) {
					Outside("`${name}` is written by another function, so nothing here bounds it")
				} else {
					match facts.ranges.get(name) {
						Ok(range) => Whole({
							lo: range.lo,
							hi: range.hi,
							base: Var(name, 0),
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

	## A call's value: its callee's result type's range, narrowed by its
	## `ensures`, the call's arguments in place of the parameters.
	call_value : KavaContracts.Context,
	KavaContracts.Facts,
	KavaContracts.Subst,
	{
		callee : Str,
		arguments : List(Ast.Element),
	} -> KavaContracts.Value
	call_value = |context, facts, subst, { callee, arguments }| {
		match context.results.get(callee) {
			Err(KeyNotFound) => Outside("`${callee}(...)` has no integer result type")
			Ok(range) => match context.contracts.get(callee) {
				Err(KeyNotFound) => Whole({
					lo: range.lo,
					hi: range.hi,
					base: NoBase,
				})
				Ok(contract) => {
					given = KavaContracts.arguments_given(
						context,
						facts,
						subst,
						{ contract, arguments },
					)
					returned = "$result"
					scratch = KavaContracts.with_range(facts, returned, range)
					values = given.insert(
						"result",
						Whole({
							lo: range.lo,
							hi: range.hi,
							base: Var(returned, 0),
						}),
					)
					with_olds = contract.parameters.fold(
						values,
						|held, parameter| match given.get(parameter) {
							Ok(value) => held.insert("old ${parameter}", value)
							Err(KeyNotFound) => held
						},
					)
					var $scratch = scratch
					for clause in contract.ensured {
						$scratch = KavaContracts.assumed(
							context,
							$scratch,
							{ values: with_olds, closed: True },
							clause.expression,
						)
					}
					narrowed = KavaContracts.range_in($scratch, returned) ?? range
					Whole({
						lo: narrowed.lo,
						hi: narrowed.hi,
						base: NoBase,
					})
				}
			}
		}
	}

	arguments_given : KavaContracts.Context,
	KavaContracts.Facts,
	KavaContracts.Subst,
	{
		contract : KavaContracts.Contract,
		arguments : List(Ast.Element),
	} -> Dict(Str, KavaContracts.Value)
	arguments_given = |context, facts, subst, { contract, arguments }| {
		var $values = Dict.empty()
		var $index = 0
		for parameter in contract.parameters {
			value = match arguments.get($index) {
				Ok(Single(argument)) => KavaContracts.value_of(context, facts, subst, argument)
				Ok(Spread(_, _)) => Outside("a spread argument can't be proved")
				Err(OutOfBounds) => Outside("`${parameter}` is not given")
			}
			$values = $values.insert(parameter, value)
			$index = $index + 1
		}
		$values
	}

	arithmetic : Ast.BinaryOperator, KavaContracts.Value, KavaContracts.Value, Ast.Expression -> KavaContracts.Value
	arithmetic = |operator, one, other, expression| match (one, other) {
		(Outside(why), _) => Outside(why)
		(_, Outside(why)) => Outside(why)
		(Whole(a), Whole(b)) => {
			is_constant = |v| v.lo == v.hi
			match operator {
				Add => {
					base = match (a.base, b.base) {
						(Var(x, c), _) if is_constant(b) => Var(x, KavaContracts.plus_high(c, b.lo))
						(_, Var(y, c)) if is_constant(a) => Var(y, KavaContracts.plus_high(c, a.lo))
						_ => NoBase
					}
					Whole({
						lo: KavaContracts.plus_low(a.lo, b.lo),
						hi: KavaContracts.plus_high(a.hi, b.hi),
						base,
					})
				}
				Subtract => {
					base = match a.base {
						Var(x, c) if is_constant(b) => Var(
							x,
							KavaContracts.plus_high(c, KavaContracts.negated(b.lo)),
						)
						_ => NoBase
					}
					Whole({
						lo: KavaContracts.plus_low(a.lo, KavaContracts.negated(b.hi)),
						hi: KavaContracts.plus_high(a.hi, KavaContracts.negated(b.lo)),
						base,
					})
				}
				Multiply => {
					corners = [
						KavaContracts.times(a.lo, b.lo),
						KavaContracts.times(a.lo, b.hi),
						KavaContracts.times(a.hi, b.lo),
						KavaContracts.times(a.hi, b.hi),
					]
					low = corners.fold(KavaContracts.most, KavaContracts.smaller)
					high = corners.fold(KavaContracts.least, KavaContracts.larger)
					Whole({
						lo: low,
						hi: high,
						base: NoBase,
					})
				}
				Remainder if is_constant(b) and b.lo > 0 => {
					top = b.lo - 1
					if a.lo >= 0 {
						Whole({
							lo: 0,
							hi: KavaContracts.smaller(top, a.hi),
							base: NoBase,
						})
					} else {
						Whole({
							lo: -top,
							hi: top,
							base: NoBase,
						})
					}
				}
				_ => Outside("`${KavaContracts.spoken(expression)}` is outside what kava proves (integers through `+ - *`, comparisons, `Math.min` and `Math.max`)")
			}
		}
	}

	## A short spelling of an expression, for a refusal.
	spoken : Ast.Expression -> Str
	spoken = |expression| match expression {
		Name(name, _, _) => name
		Number(number) => KavaTyping.number_text(number)
		Binary(operator, left, right, _) => {
			"${KavaContracts.spoken(left)} ${KavaTyping.operator_spelling(operator)} ${KavaContracts.spoken(right)}"
		}
		Member(inner, field, _) => "${KavaContracts.spoken(inner)}.${field}"
		Call(callee, _, _) => "${KavaContracts.spoken(callee)}(...)"
		Unary(Negate, inner, _) => "-${KavaContracts.spoken(inner)}"
		Unary(Not, inner, _) => "!${KavaContracts.spoken(inner)}"
		Text(_) => "a string"
		Boolean(True) => "true"
		Boolean(False) => "false"
		_ => "an expression"
	}

	# ---- conditions ------------------------------------------------------------

	## The facts once `left - right <= bound` is known.
	bounded : KavaContracts.Facts,
	{
		left : KavaContracts.Value,
		right : KavaContracts.Value,
		bound : I64,
	} -> KavaContracts.Facts
	bounded = |facts, { left, right, bound }| match (left, right) {
		(Whole(a), Whole(b)) => {
			var $facts = facts
			match a.base {
				Var(x, c) => match KavaContracts.range_in($facts, x) {
					Ok(range) => {
						high = KavaContracts.plus_high(
							KavaContracts.plus_high(b.hi, bound),
							KavaContracts.negated(c),
						)
						$facts = KavaContracts.with_range(
							$facts,
							x,
							{ ..range, hi: KavaContracts.smaller(range.hi, high) },
						)
					}
					Err(Unknown) => {}
				}
				NoBase => {}
			}
			match b.base {
				Var(y, c) => match KavaContracts.range_in($facts, y) {
					Ok(range) => {
						low = KavaContracts.plus_low(
							KavaContracts.plus_low(a.lo, KavaContracts.negated(bound)),
							KavaContracts.negated(c),
						)
						$facts = KavaContracts.with_range(
							$facts,
							y,
							{ ..range, lo: KavaContracts.larger(range.lo, low) },
						)
					}
					Err(Unknown) => {}
				}
				NoBase => {}
			}
			match (a.base, b.base) {
				(Var(x, c1), Var(y, c2)) => {
					between = KavaContracts.plus_high(
						KavaContracts.plus_high(bound, KavaContracts.negated(c1)),
						c2,
					)
					$facts = KavaContracts.with_difference(
						$facts,
						{
							left: x,
							right: y,
							bound: between,
						},
					)
				}
				_ => {}
			}
			$facts
		}
		_ => facts
	}

	## The facts once a comparison holds.
	compared : KavaContracts.Facts,
	{
		operator : Ast.BinaryOperator,
		left : KavaContracts.Value,
		right : KavaContracts.Value,
	} -> KavaContracts.Facts
	compared = |facts, { operator, left, right }| match operator {
		Less => KavaContracts.bounded(facts, { left, right, bound: -1 })
		LessOrEqual => KavaContracts.bounded(facts, { left, right, bound: 0 })
		Greater => KavaContracts.bounded(
			facts,
			{
				left: right,
				right: left,
				bound: -1,
			},
		)
		GreaterOrEqual => KavaContracts.bounded(
			facts,
			{
				left: right,
				right: left,
				bound: 0,
			},
		)
		StrictEqual => {
			once = KavaContracts.bounded(facts, { left, right, bound: 0 })
			KavaContracts.bounded(
				once,
				{
					left: right,
					right: left,
					bound: 0,
				},
			)
		}
		_ => facts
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
	assumed : KavaContracts.Context, KavaContracts.Facts, KavaContracts.Subst, Ast.Expression -> KavaContracts.Facts
	assumed = |context, facts, subst, condition| match condition {
		Logical(And, one, other) => {
			first = KavaContracts.assumed(context, facts, subst, one)
			KavaContracts.assumed(context, first, subst, other)
		}
		Logical(Or, one, other) => {
			KavaContracts.joined(
				KavaContracts.assumed(context, facts, subst, one),
				KavaContracts.assumed(
					context,
					KavaContracts.assumed_not(context, facts, subst, one),
					subst,
					other,
				),
			)
		}
		Unary(Not, inner, _) => KavaContracts.assumed_not(context, facts, subst, inner)
		Binary(operator, left, right, _) => {
			KavaContracts.compared(
				facts,
				{
					operator,
					left: KavaContracts.value_of(context, facts, subst, left),
					right: KavaContracts.value_of(context, facts, subst, right),
				},
			)
		}
		_ => facts
	}

	## The facts once `condition` fails.
	assumed_not : KavaContracts.Context, KavaContracts.Facts, KavaContracts.Subst, Ast.Expression -> KavaContracts.Facts
	assumed_not = |context, facts, subst, condition| match condition {
		Logical(And, one, other) => {
			KavaContracts.joined(
				KavaContracts.assumed_not(context, facts, subst, one),
				KavaContracts.assumed_not(
					context,
					KavaContracts.assumed(context, facts, subst, one),
					subst,
					other,
				),
			)
		}
		Logical(Or, one, other) => {
			first = KavaContracts.assumed_not(context, facts, subst, one)
			KavaContracts.assumed_not(context, first, subst, other)
		}
		Unary(Not, inner, _) => KavaContracts.assumed(context, facts, subst, inner)
		Binary(operator, left, right, _) => {
			KavaContracts.compared(
				facts,
				{
					operator: KavaContracts.opposite(operator),
					left: KavaContracts.value_of(context, facts, subst, left),
					right: KavaContracts.value_of(context, facts, subst, right),
				},
			)
		}
		_ => facts
	}

	## The least known bound on `left - right`'s value.
	upper_difference : KavaContracts.Facts,
	{
		lo : I64,
		hi : I64,
		base : [Var(Str, I64), NoBase],
	},
	{
		lo : I64,
		hi : I64,
		base : [Var(Str, I64), NoBase],
	} -> I64
	upper_difference = |facts, a, b| {
		by_ranges = KavaContracts.plus_high(a.hi, KavaContracts.negated(b.lo))
		by_relation = match (a.base, b.base) {
			(Var(x, c1), Var(y, c2)) => {
				if x == y {
					c1 - c2
				} else {
					KavaContracts.plus_high(
						KavaContracts.plus_high(KavaContracts.difference_bound(facts, x, y), c1),
						KavaContracts.negated(c2),
					)
				}
			}
			_ => KavaContracts.most
		}
		KavaContracts.smaller(by_ranges, by_relation)
	}

	## Nothing when `condition` holds wherever the facts do, or why not.
	proved : KavaContracts.Context,
	KavaContracts.Facts,
	KavaContracts.Subst,
	Ast.Expression -> Try(
		{},
		Str,
	)
	proved = |context, facts, subst, condition| match condition {
		Boolean(True) => Ok({})
		Logical(And, one, other) => {
			KavaContracts.proved(context, facts, subst, one)?
			KavaContracts.proved(
				context,
				KavaContracts.assumed(context, facts, subst, one),
				subst,
				other,
			)
		}
		Logical(Or, one, other) => match KavaContracts.proved(context, facts, subst, one) {
			Ok({}) => Ok({})
			Err(_) => KavaContracts.proved(
				context,
				KavaContracts.assumed_not(context, facts, subst, one),
				subst,
				other,
			)
		}
		Binary(operator, left, right, _) => {
			one = KavaContracts.value_of(context, facts, subst, left)
			other = KavaContracts.value_of(context, facts, subst, right)
			match (one, other) {
				(Outside(why), _) => Err(why)
				(_, Outside(why)) => Err(why)
				(Whole(a), Whole(b)) => {
					at_most = |x, y, bound| KavaContracts.upper_difference(facts, x, y) <= bound
					holds = match operator {
						Less => at_most(a, b, -1)
						LessOrEqual => at_most(a, b, 0)
						Greater => at_most(b, a, -1)
						GreaterOrEqual => at_most(b, a, 0)
						StrictEqual => at_most(a, b, 0) and at_most(b, a, 0)
						StrictNotEqual => at_most(a, b, -1) or at_most(b, a, -1)
						_ => False
					}
					if holds {
						Ok({})
					} else {
						Err(KavaContracts.why_unproved({ left, right, a, b }))
					}
				}
			}
		}
		_ => Err("`${KavaContracts.spoken(condition)}` is outside what kava proves: integer comparisons, joined by `&&` and `||`")
	}

	why_unproved : {
		left : Ast.Expression,
		right : Ast.Expression,
		a : {
			lo : I64,
			hi : I64,
			base : [Var(Str, I64), NoBase],
		},
		b : {
			lo : I64,
			hi : I64,
			base : [Var(Str, I64), NoBase],
		},
	} -> Str
	why_unproved = |{ left, right, a, b }| {
		one = "`${KavaContracts.spoken(left)}` is known only as ${KavaContracts.described({ lo: a.lo, hi: a.hi })}"
		other = "`${KavaContracts.spoken(right)}` as ${KavaContracts.described({ lo: b.lo, hi: b.hi })}"
		if b.lo == b.hi {
			"here ${one}"
		} else if a.lo == a.hi {
			"here `${KavaContracts.spoken(right)}` is known only as ${KavaContracts.described({ lo: b.lo, hi: b.hi })}"
		} else {
			"here ${one} and ${other}, and nothing relates them enough"
		}
	}

	# ---- gathering -------------------------------------------------------------

	gathered_none : KavaContracts.Gathered
	gathered_none = {
		writes: Dict.empty(),
		declared: Set.empty(),
		breaks: False,
		functions: [],
	}

	with_write : KavaContracts.Gathered, Str, KavaContracts.Write -> KavaContracts.Gathered
	with_write = |gathered, name, write| {
		merged = match gathered.writes.get(name) {
			Ok(held) if held == write => write
			Ok(_) => Any
			Err(KeyNotFound) => write
		}
		{ ..gathered, writes: gathered.writes.insert(name, merged) }
	}

	target_written : KavaContracts.Gathered, Ast.Target, KavaContracts.Write -> KavaContracts.Gathered
	target_written = |gathered, target, write| match target {
		ToName(name, _, _) => KavaContracts.with_write(
			KavaContracts.with_write(gathered, name, write),
			"${name}.length",
			Any,
		)
		ToIndex(Name(name, _, _), _) => KavaContracts.with_write(gathered, "${name}.length", Any)
		ToMember(Name(name, _, _), _) => KavaContracts.with_write(gathered, "${name}.length", Any)
		_ => gathered
	}

	pattern_written : KavaContracts.Gathered, Ast.Pattern -> KavaContracts.Gathered
	pattern_written = |gathered, pattern| match pattern {
		Leaf(target) => KavaContracts.target_written(gathered, target, Any)
		ArrayPattern(items, _) => items.fold(
			gathered,
			|held, item| match item {
				Item(inner, _) => KavaContracts.pattern_written(held, inner)
				Hole => held
			},
		)
		ObjectPattern(properties, _) => properties.fold(
			gathered,
			|held, property| KavaContracts.pattern_written(held, property.pattern),
		)
	}

	## A name handed to a call: the call may change its length.
	handed : KavaContracts.Gathered, List(Ast.Element) -> KavaContracts.Gathered
	handed = |gathered, elements| elements.fold(
		gathered,
		|held, element| match element {
			Single(Name(name, _, _)) => KavaContracts.with_write(held, "${name}.length", Any)
			Spread(Name(name, _, _), _) => KavaContracts.with_write(held, "${name}.length", Any)
			_ => held
		},
	)

	target_parts : Ast.Target -> List(Ast.Expression)
	target_parts = |target| match target {
		ToName(_, _, _) => []
		ToMember(inner, _) => [inner]
		ToIndex(inner, index) => [inner, index]
	}

	elements_parts : List(Ast.Element) -> List(Ast.Expression)
	elements_parts = |elements| elements.map(
		|element| match element {
			Single(inner) => inner
			Spread(inner, _) => inner
		},
	)

	## An expression's own parts, not entering a function written in it.
	expression_parts : Ast.Expression -> List(Ast.Expression)
	expression_parts = |expression| match expression {
		Template(_, inner) => inner
		ArrayLit(elements) => KavaContracts.elements_parts(elements)
		ObjectLit(parts) => parts.map(
			|part| match part {
				Field(property) => property.value
				Spread(inner, _) => inner
			},
		)
		Unary(_, inner, _) => [inner]
		Binary(_, left, right, _) => [left, right]
		Logical(_, left, right) => [left, right]
		Conditional(test, yes, no) => [test, yes, no]
		Assign(target, _, value, _) => KavaContracts.target_parts(target).append(value)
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
		Destructure(_, value, _) => [value]
		New(callee, arguments, _) => [callee].concat(KavaContracts.elements_parts(arguments))
		Instance(_, inner) => [inner]
		InstanceOf(inner, class, _, _) => [inner, class]
		_ => []
	}

	gather_expression : KavaContracts.Gathered, Ast.Expression -> KavaContracts.Gathered
	gather_expression = |gathered, expression| {
		marked = match expression {
			Assign(target, operator, value, _) => {
				write = match (operator, value) {
					(Combine(Add), Number(n)) if n >= 0.0 => Up
					(Combine(Subtract), Number(n)) if n >= 0.0 => Down
					_ => Any
				}
				KavaContracts.target_written(gathered, target, write)
			}
			Update(target, Increment, _, _) => KavaContracts.target_written(gathered, target, Up)
			Update(target, Decrement, _, _) => KavaContracts.target_written(gathered, target, Down)
			Destructure(pattern, _, _) => KavaContracts.pattern_written(gathered, pattern)
			Call(
				Member(
					Name(name, _, _),
					_,
					_,
				),
				arguments,
				_,
			) => {
				KavaContracts.handed(
					KavaContracts.with_write(gathered, "${name}.length", Any),
					arguments,
				)
			}
			Call(_, arguments, _) => KavaContracts.handed(gathered, arguments)
			New(_, arguments, _) => KavaContracts.handed(gathered, arguments)
			Function(definition) => {
				{
					..gathered,
					functions: gathered.functions.append({
						definition: Box.unbox(definition),
						declared: False,
					}),
				}
			}
			_ => gathered
		}
		KavaContracts.expression_parts(expression).fold(marked, KavaContracts.gather_expression)
	}

	gather_statements : KavaContracts.Gathered, List(Ast.Statement) -> KavaContracts.Gathered
	gather_statements = |gathered, statements| statements.fold(
		gathered,
		KavaContracts.gather_statement,
	)

	declaring : KavaContracts.Gathered, List(Str) -> KavaContracts.Gathered
	declaring = |gathered, names| {
		..gathered,
		declared: gathered.declared.union(Set.from_list(names)),
	}

	scoped_names : Ast.Scoping -> List(Str)
	scoped_names = |scoping| match scoping {
		Scoped(names) => names
		Unscoped => []
	}

	gather_statement : KavaContracts.Gathered, Ast.Statement -> KavaContracts.Gathered
	gather_statement = |gathered, statement| match statement {
		Expression(expression) => KavaContracts.gather_expression(gathered, expression)
		Declare(_, declarators) => declarators.fold(
			gathered,
			|held, declarator| {
				named = KavaContracts.declaring(held, Ast.pattern_names(declarator.pattern))
				match declarator.init {
					Initialized(value) => KavaContracts.gather_expression(named, value)
					Uninitialized => named
				}
			},
		)
		FunctionDeclaration(definition, _) => {
			unboxed = Box.unbox(definition)
			named = KavaContracts.declaring(gathered, [unboxed.name])
			{ ..named, functions: named.functions.append({ definition: unboxed, declared: True }) }
		}
		If(test, yes, no) => {
			tested = KavaContracts.gather_expression(gathered, test)
			KavaContracts.gather_statement(KavaContracts.gather_statement(tested, yes), no)
		}
		While(loop) => KavaContracts.gather_statement(
			KavaContracts.gather_expression(gathered, loop.test),
			loop.body,
		)
		For(loop) => {
			named = KavaContracts.gather_statement(
				KavaContracts.declaring(gathered, loop.names),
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
			named = KavaContracts.declaring(gathered, loop.names)
			KavaContracts.gather_statement(
				KavaContracts.gather_expression(named, loop.iterable),
				loop.body,
			)
		}
		BlockStatement(block) => {
			KavaContracts.gather_statements(
				KavaContracts.declaring(gathered, KavaContracts.scoped_names(block.scoping)),
				block.statements,
			)
		}
		Return(value) => KavaContracts.gather_expression(gathered, value)
		Throw(value, _) => KavaContracts.gather_expression(gathered, value)
		Try(attempt) => {
			tried = KavaContracts.gather_statements(gathered, attempt.block.statements)
			caught = match attempt.handler {
				Caught(clause) => KavaContracts.gather_statements(
					KavaContracts.declaring(tried, clause.names),
					clause.body.statements,
				)
				Uncaught => tried
			}
			match attempt.finalizer {
				Finally(block) => KavaContracts.gather_statements(caught, block.statements)
				NoFinally => caught
			}
		}
		Switch(switch) => {
			tested = KavaContracts.gather_expression(
				KavaContracts.declaring(gathered, KavaContracts.scoped_names(switch.scoping)),
				switch.discriminant,
			)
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
		Break(_) => { ..gathered, breaks: True }
		Labelled(_, inner) => KavaContracts.gather_statement(gathered, inner)
		_ => gathered
	}

	# ---- the walk --------------------------------------------------------------

	open_subst : KavaContracts.Subst
	open_subst = { values: Dict.empty(), closed: False }

	fault_at : Ast.Where, Str -> Lexer.Fault
	fault_at = |at, why| { why, line: at.line, column: at.column }

	## Each function's body proved from what its entry knows.
	function_proved : KavaContracts.Context, Ast.FunctionDefinition -> Try({}, Lexer.Fault)
	function_proved = |context, definition| {
		key = KavaContracts.site_key(definition.at)
		var $typed = Dict.empty()
		for parameter in context.signatures.get(key) ?? [] {
			match parameter.shape {
				Typed(shape, _) => match KavaContracts.range_of_shape(shape) {
					Ok(range) => {
						$typed = $typed.insert(parameter.name, range)
					}
					Err(NotWhole) => {}
				}
				Untyped => {}
			}
		}
		typed = $typed
		var $facts = { ranges: typed, differences: Dict.empty() }
		contract = context.by_site.get(key)
		ensured = match contract {
			Ok(found) => found.ensured
			Err(KeyNotFound) => []
		}
		name = match contract {
			Ok(found) => found.name
			Err(KeyNotFound) => definition.name
		}
		inner = { ..context, current: name, ensured, typed }
		match contract {
			Ok(found) => {
				for parameter in found.parameters {
					match typed.get(parameter) {
						Ok(range) => {
							old = "old ${parameter}"
							$facts = KavaContracts.with_range($facts, old, range)
							$facts = KavaContracts.with_difference(
								$facts,
								{
									left: old,
									right: parameter,
									bound: 0,
								},
							)
							$facts = KavaContracts.with_difference(
								$facts,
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
				for clause in found.required {
					$facts = KavaContracts.assumed(
						inner,
						$facts,
						KavaContracts.open_subst,
						clause.expression,
					)
				}
			}
			Err(KeyNotFound) => {}
		}
		flow = KavaContracts.walk_statements(inner, Falls($facts), definition.statements)?
		match (flow, ensured.first()) {
			(Falls(_), Ok(clause)) => {
				fix = "end each way out with a `return`"
				Err({
					why: "`${name}` can reach its end with no `return`, where `ensures ${clause.text}` goes unproved: ${fix}",
					line: clause.line,
					column: clause.column,
				})
			}
			_ => Ok({})
		}
	}

	walk_statements : KavaContracts.Context,
	KavaContracts.Flow,
	List(Ast.Statement) -> Try(
		KavaContracts.Flow,
		Lexer.Fault,
	)
	walk_statements = |context, flow, statements| {
		var $flow = flow
		for statement in statements {
			match $flow {
				Falls(facts) => {
					$flow = KavaContracts.walk_statement(context, facts, statement)?
				}
				Ends => match statement {
					# A declaration after a `return` is still hoisted.
					FunctionDeclaration(definition, _) => KavaContracts.function_proved(
						context,
						Box.unbox(definition),
					)?
					_ => {}
				}
			}
		}
		Ok($flow)
	}

	## The calls in an expression proved, from the facts with what it writes
	## forgotten (a write in it may come before a call).
	expression_checked : KavaContracts.Context,
	KavaContracts.Facts,
	Ast.Expression -> Try(
		{},
		Lexer.Fault,
	)
	expression_checked = |context, facts, expression| {
		checked = match expression {
			Assign(
				ToName(_, _, _),
				_,
				value,
				_,
			) => value
			_ => expression
		}
		writes = KavaContracts.gather_expression(KavaContracts.gathered_none, checked).writes.keys()
		KavaContracts.calls_proved(
			context,
			KavaContracts.forgotten_all(context, facts, writes),
			checked,
		)
	}

	calls_proved : KavaContracts.Context,
	KavaContracts.Facts,
	Ast.Expression -> Try(
		{},
		Lexer.Fault,
	)
	calls_proved = |context, facts, expression| match expression {
		Function(definition) => KavaContracts.function_proved(context, Box.unbox(definition))
		Name(name, _, at) => match context.contracts.get(name) {
			Ok(contract) if !contract.required.is_empty() => {
				why = "`${name}` has a `requires`, so it is only called by name, where each call proves it: call it directly"
				Err(KavaContracts.fault_at(at, why))
			}
			_ => Ok({})
		}
		Logical(And, one, other) => {
			KavaContracts.calls_proved(context, facts, one)?
			KavaContracts.calls_proved(
				context,
				KavaContracts.assumed(context, facts, KavaContracts.open_subst, one),
				other,
			)
		}
		Logical(Or, one, other) => {
			KavaContracts.calls_proved(context, facts, one)?
			KavaContracts.calls_proved(
				context,
				KavaContracts.assumed_not(context, facts, KavaContracts.open_subst, one),
				other,
			)
		}
		Conditional(test, yes, no) => {
			KavaContracts.calls_proved(context, facts, test)?
			KavaContracts.calls_proved(
				context,
				KavaContracts.assumed(context, facts, KavaContracts.open_subst, test),
				yes,
			)?
			KavaContracts.calls_proved(
				context,
				KavaContracts.assumed_not(context, facts, KavaContracts.open_subst, test),
				no,
			)
		}
		Call(
			Name(callee, _, _),
			arguments,
			at,
		) => {
			for argument in KavaContracts.elements_parts(arguments) {
				KavaContracts.calls_proved(context, facts, argument)?
			}
			match context.contracts.get(callee) {
				Ok(contract) => {
					given = KavaContracts.arguments_given(
						context,
						facts,
						KavaContracts.open_subst,
						{ contract, arguments },
					)
					subst = { values: given, closed: True }
					for clause in contract.required {
						match KavaContracts.proved(context, facts, subst, clause.expression) {
							Ok({}) => {}
							Err(reason) => {
								fix = if context.current == "" {
									"add an `if` before the call, or an `ensures` to what the value comes from"
								} else {
									"add an `if` before the call, a `requires` to `${context.current}`, or an `ensures` to what the value comes from"
								}
								passes = KavaContracts.passed(
									contract,
									{ arguments, named: KavaContracts.names_in(clause.expression) },
								)
								why = "`${callee}`'s `requires ${clause.text}` isn't proved at this call${passes}: ${reason}: ${fix}"
								return Err(KavaContracts.fault_at(at, why))
							}
						}
					}
					Ok({})
				}
				Err(KeyNotFound) => Ok({})
			}
		}
		_ => {
			for part in KavaContracts.expression_parts(expression) {
				KavaContracts.calls_proved(context, facts, part)?
			}
			Ok({})
		}
	}

	## The names an expression reads.
	names_in : Ast.Expression -> Set(Str)
	names_in = |expression| match expression {
		Name(name, _, _) => Set.empty().insert(name)
		_ => KavaContracts.expression_parts(expression).fold(
			Set.empty(),
			|held, part| held.union(KavaContracts.names_in(part)),
		)
	}

	## What a call passes for each parameter whose argument is spelled
	## otherwise: ` (it passes `i` for `n`)`, or "".
	passed : KavaContracts.Contract, { arguments : List(Ast.Element), named : Set(Str) } -> Str
	passed = |contract, { arguments, named }| {
		var $said = []
		var $index = 0
		for parameter in contract.parameters {
			match arguments.get($index) {
				Ok(Single(argument)) => {
					spelled = KavaContracts.spoken(argument)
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

	## The facts once `name` holds `value`.
	assigned : KavaContracts.Context,
	KavaContracts.Facts,
	{
		name : Str,
		value : KavaContracts.Value,
	} -> KavaContracts.Facts
	assigned = |context, facts, { name, value }| {
		length_forgotten = KavaContracts.forgotten(context, facts, "${name}.length")
		if context.volatile.contains(name) {
			return KavaContracts.forgotten(context, length_forgotten, name)
		}
		match value {
			Whole(
				{
					lo: _,
					hi: _,
					base: Var(same, c),
				},
			) if same == name => KavaContracts.shifted(length_forgotten, name, c)
			Whole(v) => {
				cleared = KavaContracts.forgotten(context, length_forgotten, name)
				typed = context.typed.get(name) ?? KavaContracts.whole64
				range = {
					lo: KavaContracts.larger(v.lo, typed.lo),
					hi: KavaContracts.smaller(v.hi, typed.hi),
				}
				ranged = KavaContracts.with_range(cleared, name, range)
				match v.base {
					Var(other, c) => {
						once = KavaContracts.with_difference(
							ranged,
							{
								left: name,
								right: other,
								bound: c,
							},
						)
						KavaContracts.with_difference(
							once,
							{
								left: other,
								right: name,
								bound: KavaContracts.negated(c),
							},
						)
					}
					NoBase => ranged
				}
			}
			Outside(_) => KavaContracts.forgotten(context, length_forgotten, name)
		}
	}

	## The facts after an expression statement runs.
	effect : KavaContracts.Context, KavaContracts.Facts, Ast.Expression -> KavaContracts.Facts
	effect = |context, facts, expression| {
		forget_writes = |held, part| {
			writes = KavaContracts.gather_expression(
				KavaContracts.gathered_none,
				part,
			).writes.keys()
			KavaContracts.forgotten_all(context, held, writes)
		}
		match expression {
			Assign(
				ToName(name, _, _),
				operator,
				value,
				_,
			) => {
				before = forget_writes(facts, value)
				given = KavaContracts.value_of(context, before, KavaContracts.open_subst, value)
				current = KavaContracts.name_value(context, before, KavaContracts.open_subst, name)
				result = match operator {
					Set => given
					Combine(Add) => KavaContracts.arithmetic(Add, current, given, expression)
					Combine(Subtract) => KavaContracts.arithmetic(
						Subtract,
						current,
						given,
						expression,
					)
					Combine(Multiply) => KavaContracts.arithmetic(
						Multiply,
						current,
						given,
						expression,
					)
					_ => Outside("")
				}
				KavaContracts.assigned(context, before, { name, value: result })
			}
			Update(
				ToName(name, _, _),
				step,
				_,
				_,
			) => {
				current = KavaContracts.name_value(context, facts, KavaContracts.open_subst, name)
				by = if step == Increment {
					1
				} else {
					-1
				}
				KavaContracts.assigned(
					context,
					facts,
					{
						name,
						value: KavaContracts.arithmetic(
							Add,
							current,
							KavaContracts.constant(by),
							expression,
						),
					},
				)
			}
			_ => forget_writes(facts, expression)
		}
	}

	walk_statement : KavaContracts.Context,
	KavaContracts.Facts,
	Ast.Statement -> Try(
		KavaContracts.Flow,
		Lexer.Fault,
	)
	walk_statement = |context, facts, statement| match statement {
		Expression(expression) => {
			KavaContracts.expression_checked(context, facts, expression)?
			Ok(Falls(KavaContracts.effect(context, facts, expression)))
		}
		Declare(_, declarators) => {
			var $facts = facts
			for declarator in declarators {
				$facts = match (declarator.pattern, declarator.init) {
					(Leaf(ToName(name, _, _)), Initialized(value)) => {
						KavaContracts.expression_checked(context, $facts, value)?
						writes = KavaContracts.gather_expression(
							KavaContracts.gathered_none,
							value,
						).writes.keys()
						before = KavaContracts.forgotten_all(context, $facts, writes)
						given = KavaContracts.value_of(
							context,
							before,
							KavaContracts.open_subst,
							value,
						)
						KavaContracts.assigned(
							context,
							KavaContracts.forgotten(context, before, name),
							{ name, value: given },
						)
					}
					(pattern, Initialized(value)) => {
						KavaContracts.expression_checked(context, $facts, value)?
						writes = KavaContracts.gather_expression(
							KavaContracts.gathered_none,
							value,
						).writes.keys()
						KavaContracts.forgotten_all(
							context,
							$facts,
							writes.concat(Ast.pattern_names(pattern)),
						)
					}
					(pattern, Uninitialized) => KavaContracts.forgotten_all(
						context,
						$facts,
						Ast.pattern_names(pattern),
					)
				}
			}
			Ok(Falls($facts))
		}
		FunctionDeclaration(definition, _) => {
			KavaContracts.function_proved(context, Box.unbox(definition))?
			Ok(Falls(facts))
		}
		If(test, yes, no) => {
			KavaContracts.expression_checked(context, facts, test)?
			after_test = KavaContracts.effect(context, facts, test)
			one = KavaContracts.walk_statement(
				context,
				KavaContracts.assumed(context, after_test, KavaContracts.open_subst, test),
				yes,
			)?
			other = KavaContracts.walk_statement(
				context,
				KavaContracts.assumed_not(context, after_test, KavaContracts.open_subst, test),
				no,
			)?
			Ok(KavaContracts.joined_flows(one, other))
		}
		While(loop) => {
			gathered = KavaContracts.gather_statement(
				KavaContracts.gather_expression(KavaContracts.gathered_none, loop.test),
				loop.body,
			)
			head = KavaContracts.havocked(context, facts, gathered.writes)
			KavaContracts.expression_checked(context, head, loop.test)?
			inside = match loop.order {
				TestFirst => KavaContracts.assumed(
					context,
					head,
					KavaContracts.open_subst,
					loop.test,
				)
				TestAfter => head
			}
			_ = KavaContracts.walk_statement(context, inside, loop.body)?
			KavaContracts.loop_ended(
				context,
				head,
				{ test: Tested(loop.test), breaks: gathered.breaks },
			)
		}
		For(loop) => {
			started = KavaContracts.walk_statement(context, facts, loop.init)?
			match started {
				Ends => Ok(Ends)
				Falls(entered) => {
					gathered = KavaContracts.gather_statement(
						KavaContracts.gathered_none,
						statement,
					)
					head = KavaContracts.havocked(context, entered, gathered.writes)
					inside = match loop.test {
						Tested(test) => {
							KavaContracts.expression_checked(context, head, test)?
							KavaContracts.assumed(context, head, KavaContracts.open_subst, test)
						}
						Always => head
					}
					_ = KavaContracts.walk_statement(context, inside, loop.body)?
					match loop.update {
						Updated(update) => KavaContracts.expression_checked(context, head, update)?
						NoUpdate => {}
					}
					ended = KavaContracts.loop_ended(
						context,
						head,
						{ test: loop.test, breaks: gathered.breaks },
					)?
					match ended {
						Falls(after) => Ok(
							Falls(
								KavaContracts.restored(
									context,
									after,
									{ outer: facts, names: loop.names },
								),
							),
						)
						Ends => Ok(Ends)
					}
				}
			}
		}
		ForOf(loop) => {
			KavaContracts.expression_checked(context, facts, loop.iterable)?
			gathered = KavaContracts.gather_statement(KavaContracts.gathered_none, loop.body)
			head = KavaContracts.forgotten_all(
				context,
				KavaContracts.havocked(context, facts, gathered.writes),
				loop.names,
			)
			_ = KavaContracts.walk_statement(context, head, loop.body)?
			Ok(
				Falls(
					KavaContracts.restored(
						context,
						head,
						{ outer: facts, names: loop.names },
					),
				),
			)
		}
		BlockStatement(block) => {
			flow = KavaContracts.walk_statements(context, Falls(facts), block.statements)?
			names = KavaContracts.scoped_names(block.scoping)
			match flow {
				Falls(after) => Ok(
					Falls(KavaContracts.restored(context, after, { outer: facts, names })),
				)
				Ends => Ok(Ends)
			}
		}
		Return(value) => {
			KavaContracts.expression_checked(context, facts, value)?
			returned = KavaContracts.value_of(context, facts, KavaContracts.open_subst, value)
			subst = { values: Dict.empty().insert("result", returned), closed: False }
			for clause in context.ensured {
				match KavaContracts.proved(context, facts, subst, clause.expression) {
					Ok({}) => {}
					Err(reason) => {
						fix = "add a `requires`, or an `if` before the `return`"
						return Err({
							why: "`${context.current}`'s `ensures ${clause.text}` isn't proved at a `return`: ${reason}: ${fix}",
							line: clause.line,
							column: clause.column,
						})
					}
				}
			}
			Ok(Ends)
		}
		Throw(value, _) => {
			KavaContracts.expression_checked(context, facts, value)?
			Ok(Ends)
		}
		Try(attempt) => {
			tried = KavaContracts.walk_statements(context, Falls(facts), attempt.block.statements)?
			gathered = KavaContracts.gather_statements(
				KavaContracts.gathered_none,
				attempt.block.statements,
			)
			unsure = KavaContracts.havocked(context, facts, gathered.writes)
			caught = match attempt.handler {
				Caught(clause) => {
					start = KavaContracts.forgotten_all(context, unsure, clause.names)
					KavaContracts.walk_statements(context, Falls(start), clause.body.statements)?
				}
				Uncaught => Ends
			}
			match attempt.finalizer {
				Finally(block) => {
					everything = KavaContracts.gather_statement(
						KavaContracts.gathered_none,
						statement,
					)
					start = KavaContracts.havocked(context, facts, everything.writes)
					finished = KavaContracts.walk_statements(
						context,
						Falls(start),
						block.statements,
					)?
					match (finished, KavaContracts.joined_flows(tried, caught)) {
						(Falls(after), Falls(_)) => Ok(Falls(after))
						_ => Ok(Ends)
					}
				}
				NoFinally => Ok(KavaContracts.joined_flows(tried, caught))
			}
		}
		Switch(switch) => {
			KavaContracts.expression_checked(context, facts, switch.discriminant)?
			gathered = KavaContracts.gather_statement(KavaContracts.gathered_none, statement)
			start = KavaContracts.havocked(context, facts, gathered.writes)
			for case in switch.cases {
				match case.test {
					Matches(test) => KavaContracts.expression_checked(context, start, test)?
					Otherwise => {}
				}
				_ = KavaContracts.walk_statements(context, Falls(start), case.statements)?
			}
			Ok(Falls(start))
		}
		Break(_) => Ok(Ends)
		Continue(_) => Ok(Ends)
		Labelled(_, inner) => {
			_ = KavaContracts.walk_statement(context, facts, inner)?
			gathered = KavaContracts.gather_statement(KavaContracts.gathered_none, inner)
			Ok(Falls(KavaContracts.havocked(context, facts, gathered.writes)))
		}
		Empty => Ok(Falls(facts))
	}

	## What a loop's way out knows: its test failed, unless a `break` can
	## leave it; and none, for a loop that never tests and never breaks.
	loop_ended : KavaContracts.Context,
	KavaContracts.Facts,
	{
		test : Ast.Test,
		breaks : Bool,
	} -> Try(KavaContracts.Flow, Lexer.Fault)
	loop_ended = |context, head, { test, breaks }| {
		if breaks {
			Ok(Falls(head))
		} else {
			match test {
				Tested(Boolean(True)) => Ok(Ends)
				Tested(condition) => Ok(
					Falls(
						KavaContracts.assumed_not(
							context,
							head,
							KavaContracts.open_subst,
							condition,
						),
					),
				)
				Always => Ok(Ends)
			}
		}
	}
}
