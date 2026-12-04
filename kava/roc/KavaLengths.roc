## This module holds one fact, for every check that reads a `.length` (the
## cost check, its numbers, the contracts' prover): whether `e.length` is a
## real length, a whole number from 0 up, which a loop's trips may be
## bounded by and a value may be counted as. It is one only on an array or
## a string. Any other value's `length` is whatever the program put there:
## `{ length: -1 }`, a record typed `{ length: i64 }`, a Map's (none). The
## cost check runs before the type rules, so a receiver is known by what
## the reader and the bindings hold, never by the rules' proof:
##
## - its annotation: a parameter, `let` or `const` typed as an array
##   (`i64[]`) or a `string` (the reader's `typed_parameters` and
##   `typed_names`, which the type rules then hold it to);
## - an item read of an array typed as one of arrays or strings
##   (`grid[i]` of `i64[][]`);
## - a local every write of which gives it an array literal, a string
##   literal or template, `Array.from(...)` or `Array.of(...)`, or a call of
##   an array's or a string's method that returns an array or a string,
##   on a receiver known so (`xs.slice()`, `s.split(",")`, `xs.join("")`).
##
## Anything else, an untyped parameter, a name declared nowhere, a field, a
## call's result, isn't known, so its `.length` is no length.
import js.Ast
import KavaBindings
import KavaState
import KavaTypes

KavaLengths :: [].{

	## What a program's names are known to hold: the bindings, and each
	## variable an annotation types as an array or a string, by its key
	## (KavaBindings.key_of), with its type.
	Lengths : { bindings : KavaBindings.Bindings, typed : Dict(Str, KavaTypes.Shape) }

	## What a receiver is known to be: an array, with its items' type when
	## an annotation gives one; a string; or nothing kava knows.
	Receiver : [
		Array([Typed(KavaTypes.Shape), Untyped]),
		Text,
		Unknown,
	]

	## The program's annotated arrays and strings, read once: each typed
	## `let` or `const` by its name's place in the bindings, and each typed
	## parameter by its function's signature (keyed by the place its
	## function starts at, as the bindings' function scopes are) and its
	## name in that function's scope.
	of : KavaState.State, KavaBindings.Bindings -> KavaLengths.Lengths
	of = |reader, bindings| {
		placed = |index| {
			here = KavaState.token_at(reader, index)
			{ line: here.line, column: here.column }
		}
		var $typed = Dict.empty()
		for named in reader.typed_names {
			if KavaLengths.is_lengthed_shape(named.shape) {
				match bindings.at.get(placed(named.index)) ?? Free("") {
					Bound(variable) => {
						$typed = $typed.insert(KavaBindings.key_of(variable), named.shape)
					}
					Free(_) => {}
				}
			}
		}
		var $signed = Dict.empty()
		for signature in reader.signatures {
			$signed = $signed.insert(placed(signature.site), signature.parameters)
		}
		var $parameters = Dict.empty()
		for scope in bindings.functions {
			var $own = Dict.empty()
			for parameter in $signed.get(scope.at) ?? [] {
				match parameter.shape {
					Typed(shape, _) if KavaLengths.is_lengthed_shape(shape) => {
						$own = $own.insert(parameter.name, shape)
					}
					_ => {}
				}
			}
			if !$own.is_empty() {
				$parameters = $parameters.insert(scope.serial, $own)
			}
		}
		for (variable, facts) in bindings.facts.to_list() {
			if facts.origin == Parameter {
				own = $parameters.get(variable.scope) ?? Dict.empty()
				match own.get(facts.name) {
					Ok(shape) => {
						$typed = $typed.insert(KavaBindings.key_of(variable), shape)
					}
					Err(KeyNotFound) => {}
				}
			}
		}
		{ bindings, typed: $typed }
	}

	## Whether a type has a real length: an array's or a string's.
	is_lengthed_shape : KavaTypes.Shape -> Bool
	is_lengthed_shape = |shape| match KavaLengths.from_shape(shape) {
		Unknown => False
		_ => True
	}

	## Whether a value is a `.length` read of an array or a string.
	is_length : KavaLengths.Lengths, Ast.Expression -> Bool
	is_length = |known, value| KavaLengths.receiver_of(known, value).is_ok()

	## The receiver of a value that is a `.length` read of an array or a
	## string (`xs` of `xs.length`); or why not: it reads no `.length`
	## (`NotLength`), or one of a value kava doesn't know is an array or a
	## string (`Unknown`).
	receiver_of : KavaLengths.Lengths, Ast.Expression -> Try(Ast.Expression, [NotLength, Unknown])
	receiver_of = |known, value| match value {
		Member(receiver, "length", _) => {
			match KavaLengths.known_as(known, { expression: receiver, seen: Set.empty() }) {
				Unknown => Err(Unknown)
				_ => Ok(receiver)
			}
		}
		_ => Err(NotLength)
	}

	## The parameter whose length a clause's value reads, when it is one of
	## `lengthed`, the parameters its function's signature types as arrays
	## or strings (a clause is read apart from the program, so its names are
	## its function's parameters, never the bindings'); or why not, as
	## `receiver_of` says.
	parameter_of : Set(Str), Ast.Expression -> Try(Str, [NotLength, Unknown])
	parameter_of = |lengthed, value| match value {
		Member(
			Name(name, _, _),
			"length",
			_,
		) if lengthed.contains(name) => Ok(name)
		Member(_, "length", _) => Err(Unknown)
		_ => Err(NotLength)
	}

	from_shape : KavaTypes.Shape -> KavaLengths.Receiver
	from_shape = |shape| match shape {
		Items(item) => Array(Typed(item))
		Text => Text
		_ => Unknown
	}

	## What an expression is known to be. `seen` holds the variables on the way:
	## one met again is unknown, so a value that reads its own name proves
	## nothing.
	known_as : KavaLengths.Lengths,
	{
		expression : Ast.Expression,
		seen : Set(Str),
	} -> KavaLengths.Receiver
	known_as = |known, { expression, seen }| match expression {
		ArrayLit(_) => Array(Untyped)
		Text(_) => Text
		Template(_, _) => Text
		Name(name, _, at) => match KavaBindings.place_at(known.bindings, { at, name }) {
			Bound(variable) => KavaLengths.variable_receiver(known, { variable, name, seen })
			Free(_) => Unknown
		}
		Index(array, _, _) => match KavaLengths.known_as(known, { expression: array, seen }) {
			Array(Typed(item)) => KavaLengths.from_shape(item)
			_ => Unknown
		}
		Call(
			Member(
				Name("Array", _, at),
				maker,
				_,
			),
			_,
			_,
		) if maker == "from" or maker == "of" => {
			match KavaBindings.place_at(known.bindings, { at, name: "Array" }) {
				Free(_) => Array(Untyped)
				Bound(_) => Unknown
			}
		}
		Call(
			Member(inner, method, _),
			_,
			_,
		) => {
			made = KavaLengths.known_as(known, { expression: inner, seen })
			KavaLengths.method_result(made, method)
		}
		_ => Unknown
	}

	## What a variable holds: its annotation's type, or, for a local, what
	## each of its writes gives, when every one is a plain value and all
	## agree.
	variable_receiver : KavaLengths.Lengths,
	{
		variable : KavaBindings.Variable,
		name : Str,
		seen : Set(Str),
	} -> KavaLengths.Receiver
	variable_receiver = |known, { variable, name, seen }| {
		key = KavaBindings.key_of(variable)
		facts = KavaBindings.facts_of(known.bindings, variable)
		if facts.name != name or seen.contains(key) {
			return Unknown
		}
		match known.typed.get(key) {
			Ok(shape) => return KavaLengths.from_shape(shape)
			Err(KeyNotFound) => {}
		}
		if facts.origin == Parameter {
			return Unknown
		}
		inner = seen.insert(key)
		var $found = []
		for write in facts.writes {
			made = match write.assigned {
				Given(given) => KavaLengths.known_as(known, { expression: given, seen: inner })
				_ => Unknown
			}
			$found = $found.append(made)
		}
		match $found {
			[] => Unknown
			[first, ..] if $found.all(|made| KavaLengths.is_same_kind(made, first)) => first
			_ => Unknown
		}
	}

	## Whether two receivers are both arrays (whatever their items) or both
	## strings; an unknown one is neither.
	is_same_kind : KavaLengths.Receiver, KavaLengths.Receiver -> Bool
	is_same_kind = |one, other| match (one, other) {
		(Array(_), Array(_)) => True
		(Text, Text) => True
		_ => False
	}

	## What a method returns on a receiver known to be an array or a string,
	## when it returns one of those.
	method_result : KavaLengths.Receiver, Str -> KavaLengths.Receiver
	method_result = |made, method| match made {
		Array(_) if KavaLengths.array_methods.contains(method) => Array(Untyped)
		Array(_) if method == "join" => Text
		Text if KavaLengths.string_methods.contains(method) => Text
		Text if method == "split" => Array(Typed(Text))
		_ => Unknown
	}

	## An array's methods that return an array.
	array_methods : List(Str)
	array_methods = [
		"concat",
		"copyWithin",
		"fill",
		"filter",
		"flat",
		"flatMap",
		"map",
		"reverse",
		"slice",
		"sort",
		"splice",
		"toReversed",
		"toSorted",
		"toSpliced",
		"with",
	]

	## A string's methods that return a string.
	string_methods : List(Str)
	string_methods = [
		"charAt",
		"concat",
		"normalize",
		"padEnd",
		"padStart",
		"repeat",
		"replace",
		"replaceAll",
		"slice",
		"substring",
		"toLowerCase",
		"toUpperCase",
		"trim",
		"trimEnd",
		"trimStart",
	]
}
