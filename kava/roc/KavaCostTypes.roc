## This module is the static cost check's vocabulary (KavaCostCheck.roc and
## its KavaCost* parts): the types every part shares (a `Degree`, a `Span`,
## a `Point` and its `Repeat`s, a function's `Summary`, the `Judging` every
## judgment reads, the program's `ProgramFlow`), each in its one home here,
## and the small facts of them: the degrees' arithmetic, their words, and a
## function's summary by its name.

import js.Ast
import KavaBindings
import KavaCost
import KavaLengths
import KavaState

KavaCostTypes :: [].{

	## A span of tokens, by index.
	Span : { first : U64, past : U64 }

	## A cost's degree in n: n^power log^logs n.
	Degree : { power : U64, logs : U64 }

	## A span a function runs again and again: a loop's body, or a callback
	## builtin's arguments; `trips` is how often, as a degree, `line` the
	## loop's (or the call's) line, and `kind` which of the two it is, the
	## callback's by its method, so a fault names what runs again.
	Repeat : {
		first : U64,
		past : U64,
		trips : KavaCostTypes.Degree,
		line : U64,
		kind : [Loop, Callback(Str)],
	}

	## A place that costs, by its token: its own degree, and what it is.
	Point : {
		index : U64,
		degree : KavaCostTypes.Degree,
		kind : KavaCostTypes.PointKind,
	}

	## What a point is: a walking builtin, a spread, a grown string, a loop's
	## trips, a call of a declared function, a `new Set(v)` or `new Map(v)`,
	## or a call the cost table doesn't price.
	PointKind : [
		Walked(Str),
		Spread,
		Grown(Str),
		Trips,
		Calls(Str),
		Built(Str),
		Unpriced(KavaCostTypes.Unpriced),
	]

	## A call the cost table doesn't price: as a fault names it (`` `xs.flatMap` ``),
	## its line, and what it calls, a method or a function.
	Unpriced : {
		text : Str,
		line : U64,
		what : [Method, Function, Receiver, Value],
	}

	## An array outside a function that a size in its body reaches: its name,
	## whether the size is its length (`const m = ys.length`), and the line of
	## the local's declaration that reaches it (`Itself` for the name itself).
	SourceLine : [Itself, DeclaredAt(U64)]

	SizeSource : {
		name : Str,
		lengthed : Bool,
		line : KavaCostTypes.SourceLine,
		# Whether it is a parameter of the claimed function, whether it is
		# one of a function nested in it (a callback's item, which no claim
		# can name), and whether the body writes it.
		is_parameter : Bool,
		is_inner_parameter : Bool,
		is_written : Bool,
	}

	## The claimed function whose sizes are traced: its scope in the
	## bindings, its parameters' names, its tree's place (none for one the
	## bindings don't hold) and its body's tokens.
	Owner : {
		serial : U64,
		parameters : List(Str),
		at : Try(Ast.Where, [NoScope]),
		span : KavaCostTypes.Span,
	}

	## A declared function, by its name and its body's tokens.
	FunctionSpan : {
		name : Str,
		first : U64,
		past : U64,
	}

	## A declared function's cost, as its callers take it.
	Summary : [
		Claimed(KavaState.Claim),
		Inferred(KavaCostTypes.Degree, Str),
		Recursive(Str),
		Unknown(KavaCostTypes.Unpriced),
	]

	## The reader's lists a span is looked up in, each sorted by its token
	## once a program, so a function's share of one is found by a binary
	## search, not a scan of the whole program; and the declared names.
	Index : {
		uses : List(KavaState.Use),
		sites : List(KavaState.ChargedSite),
		bodies : List(KavaState.LoopBody),
		loops : List(KavaState.Stretch),
		declared : Set(Str),
	}

	## What every judgment needs: the program, each declared function's
	## summary by its name, the functions each one's calls reach, and the
	## reader's lists by token.
	Judging : {
		reader : KavaState.State,
		summaries : Dict(Str, KavaCostTypes.Summary),
		reaches : Dict(Str, Set(Str)),
		index : KavaCostTypes.Index,
		bindings : KavaBindings.Bindings,
		flow : KavaCostTypes.ProgramFlow,
		# Each unclaimed function's walks, in its parameters' terms.
		walked : Dict(Str, KavaCostTypes.ParameterWalks),
	}

	## What an unclaimed function walks, read once a program: the sizes of
	## its parameters its loops and walks (and its callees', at its calls)
	## run over, each a parameter's name and whether it is the length; or,
	## when it walks something no parameter gives or kava can't trace, why.
	## A call of it walks each one through the argument the call passes.
	ParameterWalks : [Parameters(List({ parameter : Str, lengthed : Bool })), Unbounded(Str)]

	## A constant's cost: n^0.
	constant : KavaCostTypes.Degree
	constant = { power: 0, logs: 0 }

	## n, once.
	linear : KavaCostTypes.Degree
	linear = { power: 1, logs: 0 }

	## log n, a binary search's.
	logarithmic : KavaCostTypes.Degree
	logarithmic = { power: 0, logs: 1 }

	## n log n, a sort's.
	linearithmic : KavaCostTypes.Degree
	linearithmic = { power: 1, logs: 1 }

	## Two costs, one inside the other.
	plus : KavaCostTypes.Degree, KavaCostTypes.Degree -> KavaCostTypes.Degree
	plus = |one, other| { power: one.power + other.power, logs: one.logs + other.logs }

	## Whether one cost grows faster than another: by its power, then its logs.
	is_past : KavaCostTypes.Degree, KavaCostTypes.Degree -> Bool
	is_past = |one, other|
		one.power > other.power or (one.power == other.power and one.logs > other.logs)

	is_free : KavaCostTypes.Degree -> Bool
	is_free = |degree| degree == KavaCostTypes.constant

	## A claim's degree, for a class the check enforces.
	claimed_degree : KavaState.Claim -> Try(KavaCostTypes.Degree, [Drafted])
	claimed_degree = |claim| match claim.over {
		Constant => Ok(KavaCostTypes.constant)
		Over({ class: Logarithmic, .. }) => Ok(KavaCostTypes.logarithmic)
		Over({ class: Linear, .. }) => Ok(KavaCostTypes.linear)
		Over({ class: Linearithmic, .. }) => Ok(KavaCostTypes.linearithmic)
		Over({ class: Quadratic, .. }) => Ok(quadratic)
		Over({ class: Cubic, .. }) => Err(Drafted)
	}

	## The cheapest class the check enforces that holds a degree, or none
	## past quadratic.
	class_holding : KavaCostTypes.Degree -> Try(KavaCostTypes.Degree, [PastQuadratic])
	class_holding = |degree| {
		classes = [
			KavaCostTypes.constant,
			KavaCostTypes.logarithmic,
			KavaCostTypes.linear,
			KavaCostTypes.linearithmic,
			quadratic,
		]
		match classes.find_first(|class| !KavaCostTypes.is_past(degree, class)) {
			Ok(class) => Ok(class)
			Err(_) => Err(PastQuadratic)
		}
	}

	## A class as a fault writes it: `linear(xs.length)`.
	class_text : KavaState.Claim -> Str
	class_text = |claim| match claim.over {
		Constant => "constant"
		Over({ class, size }) => "${KavaCost.sized_word(class)}(${size.text})"
	}

	## A degree as a fault names it.
	degree_word : KavaCostTypes.Degree -> Str
	degree_word = |degree| {
		power = match degree.power {
			0 => "constant"
			1 => "linear"
			2 => "quadratic"
			3 => "cubic"
			_ => "n^${degree.power.to_str()}"
		}
		match (degree.power, degree.logs) {
			(_, 0) => power
			(0, 1) => "logarithmic"
			(1, 1) => "linearithmic"
			(_, 1) => "${power} times log n"
			(_, logs) => "${power} times log^${logs.to_str()} n"
		}
	}

	is_within : KavaCostTypes.Span, U64 -> Bool
	is_within = |span, index| span.first <= index and index < span.past

	summary_of : KavaCostTypes.Judging, Str -> Try(KavaCostTypes.Summary, [NotDeclared])
	summary_of = |judging, name| match judging.summaries.get(name) {
		Ok(summary) => Ok(summary)
		Err(_) => Err(NotDeclared)
	}

	summary_degree : KavaCostTypes.Summary -> KavaCostTypes.Degree
	summary_degree = |summary| match summary {
		# A drafted class (`cubic`) is taken as n^3, the power that bounds it.
		Claimed(claim) => match KavaCostTypes.claimed_degree(claim) {
			Ok(degree) => degree
			Err(Drafted) => { power: 3, logs: 0 }
		}
		Inferred(degree, _) => degree
		Recursive(_) => KavaCostTypes.constant
		Unknown(_) => KavaCostTypes.constant
	}

	## What the growth and escape rules read of the program, made once a
	## program (`KavaCostFlow.flow_of`) so no judgment rescans it: each variable's writes
	## with the keys of the names each reads, the variables that read each
	## key, the numbers, the top-level variables, the typed containers, the
	## arrays and strings whose `.length` is a length (KavaLengths), the
	## functions by their names, and each top-level function's summaries,
	## whether it keeps (`keeps`, by `callee@position`) and holds (`holds`,
	## by `callee#position`) what a parameter is given.
	ProgramFlow : {
		writes : Dict(Str, List(FlowWrite)),
		readers : Dict(Str, List(Str)),
		numeric : Set(Str),
		top_level : Set(Str),
		typed : Set(Str),
		lengths : KavaLengths.Lengths,
		scopes : Dict(Str, List(KavaBindings.FunctionScope)),
		spans : Dict(Str, List(KavaCostTypes.Span)),
		top_functions : Set(Str),
		# The keys of the variables declared functions bind, which a call
		# must name to reach one; a name declared more than once binds none.
		functions : Set(Str),
		keeps : Dict(Str, Bool),
		holds : Dict(Str, Bool),
	}
}

## n^2.
quadratic : KavaCostTypes.Degree
quadratic = { power: 2, logs: 0 }

## A write of a variable, and the keys of the names its value reads.
FlowWrite : { assigned : KavaBindings.Assigned, reads : List(Str) }

## A degree is named by its class, and past cubic by its power.
expect {
	fourth = { power: 4, logs: 0 }
	KavaCostTypes.degree_word(quadratic) == "quadratic"
		and KavaCostTypes.degree_word(fourth) == "n^4"
}

## n log n is its own class, between linear and quadratic, and a loop
## round a sort makes it quadratic times log n, past every class.
expect {
	sorted_in_loop = KavaCostTypes.plus(KavaCostTypes.linear, KavaCostTypes.linearithmic)
	KavaCostTypes.degree_word(KavaCostTypes.linearithmic) == "linearithmic"
		and KavaCostTypes.is_past(KavaCostTypes.linearithmic, KavaCostTypes.linear)
		and KavaCostTypes.is_past(quadratic, KavaCostTypes.linearithmic)
		and KavaCostTypes.class_holding(sorted_in_loop) == Err(PastQuadratic)
}
