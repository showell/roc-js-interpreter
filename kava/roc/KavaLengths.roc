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

	## What a program's names are known to hold: the bindings, each
	## variable an annotation types as an array or a string, by its key
	## (KavaBindings.key_of), with its type, and what each variable holds
	## (`kinds`). `of` fills `kinds` for every variable of the bindings, each
	## once, so a later question reads it and never walks a write again.
	Lengths : {
		bindings : KavaBindings.Bindings,
		typed : Dict(Str, KavaTypes.Shape),
		kinds : Dict(KavaBindings.Variable, KavaLengths.Receiver),
	}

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
	## name in that function's scope. Then what every variable holds, each
	## worked out once (`variable_kind`).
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
		var $lengths = { bindings, typed: $typed, kinds: Dict.empty() }
		for (variable, _) in bindings.facts.to_list() {
			asked = { variable, visiting: Set.empty() }
			$lengths = KavaLengths.variable_kind($lengths, asked).lengths
		}
		$lengths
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
			asked = { expression: receiver, visiting: Set.empty() }
			match KavaLengths.known_as(known, asked).receiver {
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

	## What an expression is known to be, read with what `known` holds of
	## each variable, and the table as it stands after (`variable_kind` adds
	## to it the variables it works out on the way). `visiting` holds the
	## variables whose writes are being read, the way here: a value that
	## reads one of them reads its own name, and proves nothing.
	known_as : KavaLengths.Lengths,
	{
		expression : Ast.Expression,
		visiting : Set(KavaBindings.Variable),
	} -> KavaLengths.ReceiverRead
	known_as = |known, { expression, visiting }| {
		found = |receiver| { receiver, lengths: known }
		match expression {
			ArrayLit(_, _) => found(Array(Untyped))
			Text(_) => found(Text)
			Template(_, _, _) => found(Text)
			Name(name, _, at) => match KavaBindings.place_at(known.bindings, { at, name }) {
				Bound(variable) if KavaBindings.facts_of(known.bindings, variable).name == name => {
					KavaLengths.variable_kind(known, { variable, visiting })
				}
				_ => found(Unknown)
			}
			Index(array, _, _) => {
				read = KavaLengths.known_as(known, { expression: array, visiting })
				item = match read.receiver {
					Array(Typed(shape)) => KavaLengths.from_shape(shape)
					_ => Unknown
				}
				{ receiver: item, lengths: read.lengths }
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
					Free(_) => found(Array(Untyped))
					Bound(_) => found(Unknown)
				}
			}
			Call(
				Member(inner, method, _),
				_,
				_,
			) => {
				made = KavaLengths.known_as(known, { expression: inner, visiting })
				result = KavaLengths.method_result(made.receiver, method)
				{ receiver: result, lengths: made.lengths }
			}
			_ => found(Unknown)
		}
	}

	## A receiver, and the table it was read with as it stands after.
	ReceiverRead : { receiver : KavaLengths.Receiver, lengths : KavaLengths.Lengths }

	## What a variable holds, worked out once and kept in `kinds`: its
	## annotation's type; nothing kava knows for an untyped parameter; for a
	## local, what each of its writes gives, when every one is a plain value
	## and all agree. A variable met again while its own writes are read is
	## on a cycle of reads, and every variable on it is unknown.
	variable_kind : KavaLengths.Lengths,
	{
		variable : KavaBindings.Variable,
		visiting : Set(KavaBindings.Variable),
	} -> KavaLengths.ReceiverRead
	variable_kind = |known, { variable, visiting }| {
		match known.kinds.get(variable) {
			Ok(kind) => return { receiver: kind, lengths: known }
			Err(KeyNotFound) => {}
		}
		if visiting.contains(variable) {
			return { receiver: Unknown, lengths: known }
		}
		facts = KavaBindings.facts_of(known.bindings, variable)
		var $lengths = known
		var $found = []
		match known.typed.get(KavaBindings.key_of(variable)) {
			Ok(shape) => {
				$found = [KavaLengths.from_shape(shape)]
			}
			Err(KeyNotFound) if facts.origin == Parameter => {}
			Err(KeyNotFound) => {
				inner = visiting.insert(variable)
				for write in facts.writes {
					match write.assigned {
						Given(given) => {
							asked = { expression: given, visiting: inner }
							read = KavaLengths.known_as($lengths, asked)
							$lengths = read.lengths
							$found = $found.append(read.receiver)
						}
						_ => {
							$found = $found.append(Unknown)
						}
					}
				}
			}
		}
		kind = KavaLengths.agreed_kind($found)
		learned = $lengths
		{ receiver: kind, lengths: { ..learned, kinds: learned.kinds.insert(variable, kind) } }
	}

	## The kind every value agrees on: all arrays (the first's items kept)
	## or all strings; none, or any other mix, is unknown.
	agreed_kind : List(KavaLengths.Receiver) -> KavaLengths.Receiver
	agreed_kind = |receivers| match receivers {
		[] => Unknown
		[first, ..] if receivers.all(|made| KavaLengths.is_same_kind(made, first)) => first
		_ => Unknown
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
