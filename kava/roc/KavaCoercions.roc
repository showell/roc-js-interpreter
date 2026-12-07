## The implicit conversions typed code may make: JavaScript's coercions,
## held to an allow-list. At each site where JavaScript turns a value into
## text or a number by itself (a string `+`, a template's slot, a
## comparison, a computed key, `join` and `sort` without a comparator), the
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
		# `xs.sort()` with no comparator: the receiver's item
		Sorted,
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

	## Its parameters in order, then what any further arguments are.
	BuiltinSignature : {
		fixed : List(KavaCoercions.ArgumentRule),
		more : [Repeats(KavaCoercions.ArgumentRule), NoMore],
	}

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
		# JavaScript sorts by text, so only strings sort right with no comparator.
		(Sorted, Shaped(Text)) => True
		_ => False
	}

	# ---- the built-ins' signatures ---------------------------------------------

	## Each built-in typed code may call, with its parameters. **The
	## allow-list:** a built-in not named here is refused in typed code.
	signature : KavaCoercions.BuiltinCall -> Try(KavaCoercions.BuiltinSignature, [Unlisted])
	signature = |builtin| match builtin {
		OfArray("push") => Ok(KavaCoercions.repeating(Passed))
		OfArray("unshift") => Ok(KavaCoercions.repeating(Passed))
		OfArray("pop") => Ok(KavaCoercions.taking([]))
		OfArray("shift") => Ok(KavaCoercions.taking([]))
		OfArray("reverse") => Ok(KavaCoercions.taking([]))
		OfArray("slice") => Ok(KavaCoercions.taking([Index, Index]))
		OfArray("splice") => Ok({ fixed: [Index, Index], more: Repeats(Passed) })
		OfArray("fill") => Ok(KavaCoercions.taking([Passed, Index, Index]))
		OfArray("indexOf") => Ok(KavaCoercions.taking([Passed, Index]))
		OfArray("lastIndexOf") => Ok(KavaCoercions.taking([Passed, Index]))
		OfArray("includes") => Ok(KavaCoercions.taking([Passed, Index]))
		OfArray("join") => Ok(KavaCoercions.taking([Text]))
		OfArray("sort") => Ok(KavaCoercions.taking([Passed]))
		OfArray("concat") => Ok(KavaCoercions.repeating(Passed))
		OfArray("map") => Ok(KavaCoercions.taking([Passed]))
		OfArray("forEach") => Ok(KavaCoercions.taking([Passed]))
		OfArray("filter") => Ok(KavaCoercions.taking([Passed]))
		OfArray("flatMap") => Ok(KavaCoercions.taking([Passed]))
		OfArray("some") => Ok(KavaCoercions.taking([Passed]))
		OfArray("every") => Ok(KavaCoercions.taking([Passed]))
		OfArray("find") => Ok(KavaCoercions.taking([Passed]))
		OfArray("findIndex") => Ok(KavaCoercions.taking([Passed]))
		OfArray("reduce") => Ok(KavaCoercions.taking([Passed, Passed]))
		OfArray("take") => Ok(KavaCoercions.taking([Index]))
		OfText("slice") => Ok(KavaCoercions.taking([Index, Index]))
		OfText("substring") => Ok(KavaCoercions.taking([Index, Index]))
		OfText("charAt") => Ok(KavaCoercions.taking([Index]))
		OfText("charCodeAt") => Ok(KavaCoercions.taking([Index]))
		OfText("codePointAt") => Ok(KavaCoercions.taking([Index]))
		OfText("at") => Ok(KavaCoercions.taking([Index]))
		OfText("repeat") => Ok(KavaCoercions.taking([Index]))
		OfText("padStart") => Ok(KavaCoercions.taking([Index, Text]))
		OfText("padEnd") => Ok(KavaCoercions.taking([Index, Text]))
		OfText("indexOf") => Ok(KavaCoercions.taking([Text, Index]))
		OfText("lastIndexOf") => Ok(KavaCoercions.taking([Text, Index]))
		OfText("includes") => Ok(KavaCoercions.taking([Text, Index]))
		OfText("startsWith") => Ok(KavaCoercions.taking([Text, Index]))
		OfText("endsWith") => Ok(KavaCoercions.taking([Text, Index]))
		OfText("split") => Ok(KavaCoercions.taking([Text]))
		# Two strings only: a pattern or a replacer function is refused.
		OfText("replaceAll") => Ok(KavaCoercions.taking([Text, Text]))
		OfText("concat") => Ok(KavaCoercions.repeating(Text))
		OfText("trim") => Ok(KavaCoercions.taking([]))
		OfText("trimStart") => Ok(KavaCoercions.taking([]))
		OfText("trimEnd") => Ok(KavaCoercions.taking([]))
		OfText("toUpperCase") => Ok(KavaCoercions.taking([]))
		OfText("toLowerCase") => Ok(KavaCoercions.taking([]))
		OfText("toString") => Ok(KavaCoercions.taking([]))
		OfGlobal("String") => Ok(KavaCoercions.taking([Convertible]))
		OfGlobal("Number") => Ok(KavaCoercions.taking([Convertible]))
		OfGlobal("parseInt") => Ok(KavaCoercions.taking([Text, Index]))
		OfGlobal("parseFloat") => Ok(KavaCoercions.taking([Text]))
		OfGlobal("isNaN") => Ok(KavaCoercions.taking([Number]))
		OfGlobal("isFinite") => Ok(KavaCoercions.taking([Number]))
		OfMath(_) => Ok(KavaCoercions.repeating(Number))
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

	taking : List(KavaCoercions.ArgumentRule) -> KavaCoercions.BuiltinSignature
	taking = |fixed| { fixed, more: NoMore }

	repeating : KavaCoercions.ArgumentRule -> KavaCoercions.BuiltinSignature
	repeating = |each| { fixed: [], more: Repeats(each) }

	## Each argument's parameter, for a call of `count` arguments, or why
	## typed code may not make the call.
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
			Ok({ fixed, more }) => {
				var $each = []
				var $index = 0
				while $index < count {
					parameter = match (fixed.get($index), more) {
						(Ok(found), _) => Ok(found)
						(Err(OutOfBounds), Repeats(each)) => Ok(each)
						(Err(OutOfBounds), NoMore) => Err(TooMany)
					}
					match parameter {
						Ok(found) => {
							$each = $each.append(found)
						}
						Err(TooMany) => {
							most = fixed.len().to_str()
							given = count.to_str()
							said = "`${named}` takes at most ${most} arguments"
							return Err("${said}, and is given ${given}: pass those it takes")
						}
					}
					$index = $index + 1
				}
				Ok($each)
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
			Sorted => "${said} is sorted with no comparator, which compares each item's text"
		}
		"${place}, ${KavaCoercions.fix(site, evidence)}"
	}

	rows_joined : Str
	rows_joined = "but its items are arrays: join each row in a loop, then join the rows' texts"

	numbers_sorted : Str
	numbers_sorted = Str.concat(
		"but JavaScript sorts numbers by their text (`[10, 9, 1]` sorts to `[1, 10, 9]`): ",
		"pass a comparator, `(a, b) => a - b`",
	)

	others_sorted : Str
	others_sorted = Str.concat(
		"but its items aren't strings, and JavaScript sorts by text: ",
		"pass a comparator, `(a, b) => ...`",
	)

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
		(Sorted, Shaped(found)) if KavaCoercions.is_number(found) => KavaCoercions.numbers_sorted
		(Sorted, Shaped(_)) => KavaCoercions.others_sorted
		(Sorted, _) => "but its items have no known type: type the array where it comes from"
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
