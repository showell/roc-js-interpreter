## The implicit conversions typed code may make: JavaScript's coercions,
## held to an allow-list. At each site where JavaScript turns a value into
## text or a number by itself (a string `+`, a template's slot, a
## comparison, a computed key, `join`), the
## site names the types it takes, and every other value is refused, a
## value of no proved type among them. A scalar's text is short and fixed
## in kind; an array's, a record's or an instance's is a walk of the whole
## value, and its text is rarely what the program meant.
##
## One entry point, `check_operands`, which the type rules (KavaTyping.roc)
## call the same way at every site from the walk they already make. The rules below are each a plain
## match: what a site takes, then the words of a refusal, each a porting
## instruction.
import KavaTypes
import js.Ast

KavaCoercions :: [].{

	## A site where JavaScript converts a value by itself.
	Conversion : [
		# a `+` with a string on either side: each side
		Concatenated,
		# `+` with no string side, `-`, `*`, `/`, `%`, `**`: the two sides
		Arithmetic,
		# a unary `+` or `-`: its operand
		Signed,
		# a built-in's argument, held to its parameter (`signature`)
		Argument(KavaCoercions.ArgumentRule),
		# a template's `${...}`
		Slot,
		# `<`, `<=`, `>`, `>=`: the two sides
		Compared,
		# `o[k]`: the key
		Key,
		# `xs.join(...)`: the receiver's item
		Joined,
	]

	## A built-in's parameter: what an argument there may be. `Passed` is
	## an item, a value stored or a callback, which the type rules hold
	## where the built-in uses it, not as a conversion.
	ArgumentRule : [Index, Text, Number, Scalar, Convertible, Passed]

	## A built-in typed code calls: a method of an array or a string, a
	## global function, or `Math`'s.
	BuiltinCall : [
		OfArray(Str),
		OfText(Str),
		OfGlobal(Str),
		OfMath(Str),
	]

	## Its parameters in order: a call passes exactly these, one argument
	## each (kava/LANGUAGE.md, "Exactly N parameters").
	BuiltinSignature : List(KavaCoercions.ArgumentRule)

	## The evidence of what a value is: the type the rules proved of it, a
	## whole number written bare, or nothing.
	Evidence : [Shaped(KavaTypes.Shape), Literal, AFunction, Unproved]

	## An operand: its value, and its text, made only for a refusal's words.
	Operand : { evidence : KavaCoercions.Evidence, text : () -> Str }

	## Nothing, or why the site refuses one of its operands.
	check_operands : KavaCoercions.Conversion, List(KavaCoercions.Operand) -> Try({}, Str)
	check_operands = |site, operands| {
		if site == Compared or site == Arithmetic {
			return KavaCoercions.check_pair(site, operands)
		}
		for operand in operands {
			if !KavaCoercions.takes(site, operand.evidence) {
				return Err(KavaCoercions.refusal(site, operand))
			}
		}
		Ok({})
	}

	# ---- what each site takes ------------------------------------------------

	## Whether a site takes a value. **The allow-list:** anything unnamed is
	## refused.
	takes : KavaCoercions.Conversion, KavaCoercions.Evidence -> Bool
	takes = |site, value| match (site, value) {
		(Concatenated, Literal) => True
		(Concatenated, Shaped(shape)) => KavaCoercions.is_scalar(shape)
		(Slot, Literal) => True
		(Slot, Shaped(shape)) => KavaCoercions.is_scalar(shape)
		(Signed, Literal) => True
		(Signed, Shaped(shape)) => KavaCoercions.is_number(shape)
		(Argument(Passed), _) => True
		(Argument(Index), Literal) => True
		(Argument(Index), Shaped(Whole32)) => True
		(Argument(Index), Shaped(Whole64)) => True
		(Argument(Text), Shaped(Text)) => True
		(Argument(Number), Literal) => True
		(Argument(Number), Shaped(shape)) => KavaCoercions.is_number(shape)
		(Argument(Scalar), Literal) => True
		(Argument(Scalar), Shaped(shape)) => KavaCoercions.is_scalar(shape)
		(Argument(Convertible), Literal) => True
		(Argument(Convertible), Shaped(Big)) => True
		(Argument(Convertible), Shaped(shape)) => KavaCoercions.is_scalar(shape)
		(Key, Literal) => True
		(Key, Shaped(Text)) => True
		(Key, Shaped(Whole32)) => True
		(Key, Shaped(Whole64)) => True
		(Joined, Shaped(item)) => KavaCoercions.is_scalar(item)
		_ => False
	}

	# ---- the built-ins' signatures ---------------------------------------------

	## Each built-in typed code may call, with its parameters. **The
	## allow-list:** a built-in not named here is refused in typed code.
	signature : KavaCoercions.BuiltinCall -> Try(KavaCoercions.BuiltinSignature, [Unlisted])
	signature = |builtin| match builtin {
		# One plain argument, never a spread: append many with a loop.
		OfArray("push") => Ok([Passed])
		OfArray("unshift") => Ok([Passed])
		OfArray("pop") => Ok([])
		OfArray("shift") => Ok([])
		OfArray("reverse") => Ok([])
		# Both ends, always: a copy is `[...xs]`.
		OfArray("slice") => Ok([Index, Index])
		OfArray("splice") => Ok([Index, Index])
		OfArray("fill") => Ok([Passed])
		# No position: a search from one is `indexOfFrom(s, t, start)`.
		OfArray("indexOf") => Ok([Passed])
		OfArray("lastIndexOf") => Ok([Passed])
		OfArray("includes") => Ok([Passed])
		OfArray("join") => Ok([Text])
		OfArray("sort") => Ok([Passed])
		OfArray("concat") => Ok([Passed])
		OfArray("map") => Ok([Passed])
		OfArray("forEach") => Ok([Passed])
		OfArray("filter") => Ok([Passed])
		OfArray("flatMap") => Ok([Passed])
		OfArray("some") => Ok([Passed])
		OfArray("every") => Ok([Passed])
		OfArray("find") => Ok([Passed])
		OfArray("findIndex") => Ok([Passed])
		OfArray("reduce") => Ok([Passed, Passed])
		OfArray("take") => Ok([Index])
		OfText("slice") => Ok([Index, Index])
		OfText("substring") => Ok([Index, Index])
		OfText("charAt") => Ok([Index])
		OfText("charCodeAt") => Ok([Index])
		OfText("codePointAt") => Ok([Index])
		OfText("at") => Ok([Index])
		OfText("repeat") => Ok([Index])
		OfText("padStart") => Ok([Index, Text])
		OfText("padEnd") => Ok([Index, Text])
		OfText("indexOf") => Ok([Text])
		OfText("lastIndexOf") => Ok([Text])
		OfText("includes") => Ok([Text])
		OfText("startsWith") => Ok([Text])
		OfText("endsWith") => Ok([Text])
		OfText("split") => Ok([Text])
		# Two strings only: a pattern or a replacer function is refused.
		OfText("replaceAll") => Ok([Text, Text])
		OfText("concat") => Ok([Text])
		OfText("trim") => Ok([])
		OfText("trimStart") => Ok([])
		OfText("trimEnd") => Ok([])
		OfText("toUpperCase") => Ok([])
		OfText("toLowerCase") => Ok([])
		OfText("toString") => Ok([])
		OfGlobal("String") => Ok([Convertible])
		OfGlobal("Number") => Ok([Convertible])
		OfGlobal("parseInt") => Ok([Text, Index])
		OfGlobal("parseFloat") => Ok([Text])
		OfGlobal("isNaN") => Ok([Number])
		OfGlobal("isFinite") => Ok([Number])
		# kava's own search from a position (KavaTypingEdits.search_edits).
		OfGlobal("indexOfFrom") => Ok([Text, Text, Index])
		OfMath("random") => Ok([])
		OfMath("max") => Ok([Number, Number])
		OfMath("min") => Ok([Number, Number])
		OfMath("imul") => Ok([Number, Number])
		OfMath("atan2") => Ok([Number, Number])
		OfMath("hypot") => Ok([Number, Number])
		OfMath("pow") => Ok([Number, Number])
		OfMath(_) => Ok([Number])
		_ => Err(Unlisted)
	}

	## Why typed code may not call a string's `localeCompare`: it orders by
	## the locale's collation, node's ICU, which no compiled backend has.
	locale_compare_why : Str
	locale_compare_why = Str.join_with(
		[
			"`localeCompare` orders by the locale's collation, ",
			"which the compiled backends don't have: ",
			"compare the strings' code units, `a < b ? -1 : a > b ? 1 : 0`",
		],
		"",
	)

	## The timers, which typed code may not call: they are async.
	timers : List(KavaCoercions.BuiltinCall)
	timers = [
		OfGlobal("setTimeout"),
		OfGlobal("setInterval"),
		OfGlobal("clearTimeout"),
		OfGlobal("clearInterval"),
	]

	## Each argument's parameter, for a call of `count` arguments, or why
	## typed code may not make the call. A built-in the table doesn't name
	## is refused here; a named one's count is held by `arity_fault`.
	parameters : KavaCoercions.BuiltinCall, U64 -> Try(List(KavaCoercions.ArgumentRule), Str)
	parameters = |builtin, count| {
		named = KavaCoercions.builtin_text(builtin)
		match KavaCoercions.signature(builtin) {
			# Timers run only in the playground; the compiled backends refuse
			# them (the maintainer, 2026-12-07).
			Err(Unlisted) if KavaCoercions.timers.contains(builtin) => {
				in_order = "run the work in order (a loop) instead"
				Err("`${named}`: timers run only in the playground, not in typed Kava: ${in_order}")
			}
			# The locale's collation is node's ICU, which no compiled backend has.
			Err(Unlisted) if builtin == OfText("localeCompare") => {
				Err(KavaCoercions.locale_compare_why)
			}
			Err(Unlisted) => {
				instead = "write what it does with the built-ins it knows, or out of typed code"
				Err("kava doesn't know `${named}`'s types yet: ${instead}")
			}
			Ok(fixed) => Ok(fixed.take_first(count))
		}
	}

	## Why a call of a built-in the table names doesn't pass exactly its
	## parameters, or nothing: each built-in has one arity, in every program
	## (kava/LANGUAGE.md, "Exactly N parameters"). A spread passes a count
	## no one can read at the call, so it is refused too.
	arity_fault : KavaCoercions.BuiltinCall, KavaCoercions.CallGiven -> Try({}, Str)
	arity_fault = |builtin, given|
		match KavaCoercions.signature(builtin) {
			Err(Unlisted) => Ok({})
			Ok(fixed) => {
				named = KavaCoercions.builtin_text(builtin)
				KavaCoercions.count_fault(
					{
						named,
						wanted: fixed.len(),
						instead: KavaCoercions.arity_fix(builtin, given.receiver),
					},
					given,
				)
			}
		}

	## `arity_fault` for a method of a receiver of no proved type, in a
	## program the type rules judge, by its name: the array's arity, or the
	## string's, or the one both share. A name whose array's and string's
	## arities differ is not held, since the receiver decides which is meant.
	method_arity_fault : Str, KavaCoercions.CallGiven -> Try({}, Str)
	method_arity_fault = |method, given|
		match (KavaCoercions.signature(OfArray(method)), KavaCoercions.signature(OfText(method))) {
			(Ok(_), Err(Unlisted)) => KavaCoercions.arity_fault(OfArray(method), given)
			(Err(Unlisted), Ok(_)) => KavaCoercions.arity_fault(OfText(method), given)
			(Ok(of_array), Ok(of_text)) if of_array.len() == of_text.len() => {
				named = "an array's or a string's ${method}"
				instead = KavaCoercions.shared_fix(method, given.receiver)
				KavaCoercions.count_fault({ named, wanted: of_array.len(), instead }, given)
			}
			_ => Ok({})
		}

	## Why a call given `count` arguments (or a spread) doesn't pass the
	## `wanted` count of the built-in `named`, or nothing. The refusal's kind
	## is said here, `arity:`, for the type rules' check and
	## KavaRules.arity_held's alike.
	count_fault : {
		named : Str,
		wanted : U64,
		instead : Str,
	},
	KavaCoercions.CallGiven -> Try({}, Str)
	count_fault = |{ named, wanted, instead }, { count, spread, receiver: _ }| {
		noun = if (wanted == 1) "argument" else "arguments"
		wanted_said = if (wanted == 0) "no arguments" else "exactly ${wanted.to_str()} ${noun}"
		said = "arity: `${named}` takes ${wanted_said}"
		if spread {
			Err("${said}, and a spread passes any number: ${instead}")
		} else if count != wanted {
			Err("${said}, and is given ${count.to_str()}: ${instead}")
		} else {
			Ok({})
		}
	}

	## A call as given: its arguments' count, whether one is a spread, and
	## how its receiver is spelled, for the fix to name it.
	CallGiven : {
		count : U64,
		spread : Bool,
		receiver : KavaCoercions.Spelling,
	}

	## A receiver as the program spells it, when that is short: a name
	## (`words`), a name's property (`line.text`), or a short string literal
	## with nothing to escape (`"abc"`). Anything else, a long literal, a
	## call's answer, an array written out, is `Unspelled`, and a fix names
	## it with a neutral word (`spelled_or`).
	Spelling : [Spelled(Str), Unspelled]

	receiver_spelled : Ast.Expression -> KavaCoercions.Spelling
	receiver_spelled = |object| match object {
		Name(name, _, _) => Spelled(name)
		Member(
			Name(name, _, _),
			key,
			_,
		) => Spelled("${name}.${key}")
		Text(text) => {
			bytes = text.to_utf8()
			is_plain = bytes.all(|byte| byte >= 32 and byte < 127 and byte != '"' and byte != '\\')
			if (is_plain and bytes.len() <= 12) Spelled("\"${text}\"") else Unspelled
		}
		_ => Unspelled
	}

	## A receiver's spelling, or the neutral word for its kind.
	spelled_or : KavaCoercions.Spelling, Str -> Str
	spelled_or = |receiver, neutral| match receiver {
		Spelled(spelled) => spelled
		Unspelled => neutral
	}

	## What to write instead of a call of another count, naming its receiver
	## as the call spells it (`spelled_or`; `xs` for an array, `s` for a
	## string where it can't).
	arity_fix : KavaCoercions.BuiltinCall, KavaCoercions.Spelling -> Str
	arity_fix = |builtin, receiver| {
		neutral = match builtin {
			OfArray(_) => "xs"
			OfText(_) => "s"
			_ => "v"
		}
		name = KavaCoercions.spelled_or(receiver, neutral)
		match builtin {
			OfArray("reduce") => "pass the function and the initial value, `reduce(f, initial)`"
			OfText("padStart") => "pass the width and the fill, `padStart(n, \" \")`"
			OfText("padEnd") => "pass the width and the fill, `padEnd(n, \" \")`"
			OfText("substring") => "pass both ends, `substring(start, ${name}.length)`"
			OfText("startsWith") => Str.concat(
				"test at a position with ",
				"`indexOfFrom(${name}, t, start) === start`",
			)
			OfText("endsWith") => "test before a position with `${name}.slice(0, end).endsWith(t)`"
			OfText("lastIndexOf") => Str.concat(
				"search back with ",
				"`${name}.slice(0, from + t.length).lastIndexOf(t)`",
			)
			OfArray("lastIndexOf") => "search back from a position with a loop"
			OfText("concat") => "concatenate one string a call, or with `+`, `a + b + c`"
			OfText("toString") => Str.join_with(
				[
					"a string is its own text, so drop the argument; ",
					"a number's text in a radix, `n.toString(16)`, is read in typed code, ",
					"where `n`'s type says it is a number",
				],
				"",
			)
			OfArray("push") => "push one value a call, a loop for many"
			OfArray("unshift") => "unshift one value a call, a loop for many"
			OfArray("sort") => "kava's sort wants a comparator, written at the call"
			OfArray("concat") => "concatenate one array a call, `${name}.concat(ys)`"
			OfArray("fill") => Str.concat(
				"fill the whole array with one value, `fill(v)`, ",
				"or a part with a loop",
			)
			OfArray("splice") => "pass the start and the count to remove; insert into a new array"
			OfMath("max") => "compare two at a time, `Math.max(a, Math.max(b, c))`"
			OfMath("min") => "compare two at a time, `Math.min(a, Math.min(b, c))`"
			OfGlobal("parseInt") => "pass the text and its radix, `parseInt(s, 10)`"
			OfArray("slice") => Str.concat(
				"pass both ends, `slice(start, ${name}.length)`, ",
				"or copy with `[...${name}]`",
			)
			OfText("slice") => "pass both ends, `slice(start, ${name}.length)`"
			OfText("split") => Str.concat(
				"split on the separator alone, and keep the first parts, ",
				"`${name}.split(sep).slice(0, n)`",
			)
			OfArray("join") => "pass the separator, `join(\",\")`"
			OfArray("indexOf") => "search from a position with a loop"
			OfText("indexOf") => "search from a position with `indexOfFrom(${name}, t, start)`"
			OfArray("includes") => "search from a position with a loop"
			OfText("includes") => Str.concat(
				"search from a position with ",
				"`indexOfFrom(${name}, t, start) >= 0`",
			)
			_ => match KavaCoercions.signature(builtin) {
				Ok([]) => "call it with none"
				_ => "pass exactly those"
			}
		}
	}

	## What to write instead of a call of another count, for a method of a
	## receiver of no proved kind, held by a name an array and a string
	## share: a fix right for both.
	shared_fix : Str, KavaCoercions.Spelling -> Str
	shared_fix = |method, receiver| {
		name = KavaCoercions.spelled_or(receiver, "v")
		match method {
			"slice" => Str.concat(
				"pass both ends, `slice(start, ${name}.length)`, ",
				"or copy an array with `[...${name}]`",
			)
			"indexOf" => Str.concat(
				"search a string from a position with `indexOfFrom(${name}, t, start)`, ",
				"an array with a loop",
			)
			"includes" => Str.concat(
				"search a string from a position with `indexOfFrom(${name}, t, start) >= 0`, ",
				"an array with a loop",
			)
			"concat" => "concatenate one array a call, `${name}.concat(ys)`, and strings with `+`"
			_ => {
				of_array = KavaCoercions.arity_fix(OfArray(method), receiver)
				of_text = KavaCoercions.arity_fix(OfText(method), receiver)
				if of_array == of_text {
					of_array
				} else {
					"for an array, ${of_array}; for a string, ${of_text}"
				}
			}
		}
	}

	parameter_text : KavaCoercions.ArgumentRule -> Str
	parameter_text = |parameter| match parameter {
		Index => "a built-in's index or count, an i32 or an i64"
		Text => "a built-in's text, a string"
		Number => "a built-in's number, which it converts to one"
		Scalar => "a built-in's value, which it converts to text"
		Convertible => "converted"
		Passed => "passed on"
	}

	builtin_text : KavaCoercions.BuiltinCall -> Str
	builtin_text = |builtin| match builtin {
		OfArray(method) => "an array's ${method}"
		OfText(method) => "a string's ${method}"
		OfGlobal(name) => name
		OfMath(method) => "Math.${method}"
	}

	## The sites of two sides, each pair they take: a comparison two numbers
	## or two strings; arithmetic two numbers or two bigints.
	check_pair : KavaCoercions.Conversion, List(KavaCoercions.Operand) -> Try({}, Str)
	check_pair = |site, operands| {
		kinds = operands.map(|operand| KavaCoercions.kind_of(operand.evidence))
		is_taken = match (site, kinds) {
			(Compared, [Numeric, Numeric]) => True
			(Compared, [Textual, Textual]) => True
			(Arithmetic, [Numeric, Numeric]) => True
			(Arithmetic, [Large, Large]) => True
			_ => False
		}
		if is_taken {
			Ok({})
		} else {
			said = Str.join_with(operands.map(|operand| "`${(operand.text)()}`"), " and ")
			# A side of no proved type is why, not the two kinds: name it.
			unproved = operands.keep_if(|operand| operand.evidence == Unproved)
			verb = match site {
				Compared => "are compared"
				_ => "are arithmetic's operands"
			}
			if !unproved.is_empty() {
				named = Str.join_with(unproved.map(|operand| "`${(operand.text)()}`"), " and ")
				owns = if (unproved.len() == 1) "has" else "have"
				each = if (unproved.len() == 1) "it" else "each"
				annotated = "annotate where ${each} comes from with its type"
				return Err("${said} ${verb}, but ${named} ${owns} no proved type: ${annotated}")
			}
			Err(
				match site {
					Compared => Str.join_with(
						[
							"${said} are compared, but a comparison takes ",
							"two numbers or two strings: ",
							"compare a number with a number, or text with text, ",
							"converting one side where it comes from",
						],
						"",
					)
					_ => Str.join_with(
						[
							"${said} are arithmetic's operands, but arithmetic takes ",
							"two numbers or two bigints: convert a side where it comes from ",
							"(`toNumber(...)`, `Number(s)` of a string), ",
							"or annotate it with its type",
						],
						"",
					)
				},
			)
		}
	}

	kind_of : KavaCoercions.Evidence -> [Numeric, Textual, Large, Other]
	kind_of = |value| match value {
		Literal => Numeric
		Shaped(Number) => Numeric
		Shaped(Whole32) => Numeric
		Shaped(Whole64) => Numeric
		Shaped(Text) => Textual
		Shaped(Big) => Large
		_ => Other
	}

	is_number : KavaTypes.Shape -> Bool
	is_number = |shape| match shape {
		Number => True
		Whole32 => True
		Whole64 => True
		_ => False
	}

	## The scalars whose text is short: numbers, booleans and strings.
	## `bigint` is not one: its text grows with its digits.
	is_scalar : KavaTypes.Shape -> Bool
	is_scalar = |shape| match shape {
		Number => True
		Whole32 => True
		Whole64 => True
		Boolean => True
		Text => True
		_ => False
	}

	# ---- the words of a refusal -----------------------------------------------

	refusal : KavaCoercions.Conversion, KavaCoercions.Operand -> Str
	refusal = |site, { evidence, text }| {
		said = "`${text()}`"
		place = match site {
			Concatenated => "${said} is joined to a string by `+`, which converts it to text"
			Slot => "${said} is a template's slot, which converts it to text"
			Compared => "${said} is compared"
			Arithmetic => "${said} is arithmetic's operand"
			Signed => "${said} takes a sign, which converts it to a number"
			Argument(parameter) => "${said} is ${KavaCoercions.parameter_text(parameter)}"
			Key => "${said} is a computed key, which converts it to a string"
			Joined => "${said} is joined, which converts each item to text"
		}
		"${place}, ${KavaCoercions.fix(site, evidence)}"
	}

	rows_joined : Str
	rows_joined = "but its items are arrays: join each row in a loop, then join the rows' texts"

	bigint_text : Str
	bigint_text = "but it is a bigint, whose text grows with its digits: write `.toString()` of it"

	other_text : KavaTypes.Shape -> Str
	other_text = |found| {
		named = KavaTypes.spelling(found)
		instead = "write the field or the text you mean"
		"but it is ${named}, not a number, a boolean or a string: ${instead}"
	}

	## What to write instead, by the value's type.
	fix : KavaCoercions.Conversion, KavaCoercions.Evidence -> Str
	fix = |site, value| match (site, value) {
		(Joined, Shaped(Items(_))) => KavaCoercions.rows_joined
		(Joined, _) => "but its items aren't numbers, booleans or strings: build the text in a loop"
		(Signed, Shaped(Text)) => "but it is a string: write `Number(s)` of it"
		(Argument(Number), Shaped(Text)) => "but it is a string: write `Number(s)` of it"
		(
			Argument(Index),
			Shaped(Number),
		) => "but it is a number, which may hold a fraction: convert it, `toI64(...)`"
		(
			Argument(Index),
			Shaped(found),
		) => "but it is ${KavaTypes.spelling(found)}: pass an i32 or an i64"
		(Argument(Text), Shaped(found)) => "but it is ${KavaTypes.spelling(found)}: pass a string"
		(
			Key,
			Shaped(found),
		) => "but it is ${KavaTypes.spelling(found)}: key by a string or an integer"
		(Signed, Shaped(Items(_))) => "but it is an array: name the item you mean, `xs[i]`"
		(
			Argument(Number),
			Shaped(Items(_)),
		) => "but it is an array: name the item you mean, `xs[i]`"
		(
			_,
			Shaped(Items(_)),
		) => "but it is an array: write `.join(\",\")` of it, or the one item you mean"
		(_, Shaped(Big)) => KavaCoercions.bigint_text
		(_, Shaped(found)) => KavaCoercions.other_text(found)
		(Argument(Text), AFunction) => "but it is a function: pass a string"
		(_, AFunction) => "but it is a function: pass the value you mean"
		_ => "but it has no proved type: annotate where it comes from with its type"
	}
}
