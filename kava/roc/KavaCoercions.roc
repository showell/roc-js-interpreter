## The implicit conversions typed code may make: JavaScript's coercions,
## held to an allow-list. At each site where JavaScript turns a value into
## text or a number by itself (a string `+`, a template's slot, a
## comparison, a computed key, `join` and `sort` without a comparator), the
## site names the types it takes, and every other value is refused, a
## value of no proved type among them. A scalar's text is short and fixed
## in kind; an array's, a record's or an instance's is a walk of the whole
## value, and its text is rarely what the program meant.
##
## One entry point, `held`, which KavaTyping calls the same way at every
## site from the walk it already makes. The rules below are each a plain
## match: what a site takes, then the words of a refusal, each a porting
## instruction.
import KavaTypes

KavaCoercions :: [].{

	## A site where JavaScript converts a value by itself.
	Site : [
		# a `+` with a string on either side: each side
		Concatenated,
		# `+` with no string side, `-`, `*`, `/`, `%`, `**`: the two sides
		Arithmetic,
		# a unary `+` or `-`: its operand
		Signed,
		# `String(x)` and `Number(x)`: the argument
		Converted,
		# `Math.floor(x)` and the rest of `Math`: each argument
		MathArgument,
		# a string's method, `s.includes(t)`: each argument
		TextArgument,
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

	## What the type rules proved of a value: its type, a whole number
	## written bare, or nothing.
	Value : [Shaped(KavaTypes.Shape), Literal, Unproved]

	## An operand: its value, and its text, made only for a refusal's words.
	Operand : { value : KavaCoercions.Value, text : () -> Str }

	## Nothing, or why the site refuses one of its operands.
	held : KavaCoercions.Site, List(KavaCoercions.Operand) -> Try({}, Str)
	held = |site, operands| {
		if site == Compared or site == Arithmetic {
			return KavaCoercions.paired(site, operands)
		}
		for operand in operands {
			if !KavaCoercions.takes(site, operand.value) {
				return Err(KavaCoercions.refusal(site, operand))
			}
		}
		Ok({})
	}

	# ---- what each site takes ------------------------------------------------

	## Whether a site takes a value. **The allow-list:** anything unnamed is
	## refused.
	takes : KavaCoercions.Site, KavaCoercions.Value -> Bool
	takes = |site, value| match (site, value) {
		(Concatenated, Literal) => True
		(Concatenated, Shaped(shape)) => KavaCoercions.is_scalar(shape)
		(Slot, Literal) => True
		(Slot, Shaped(shape)) => KavaCoercions.is_scalar(shape)
		(Signed, Literal) => True
		(Signed, Shaped(shape)) => KavaCoercions.is_number(shape)
		(Converted, Literal) => True
		(Converted, Shaped(Big)) => True
		(Converted, Shaped(shape)) => KavaCoercions.is_scalar(shape)
		(MathArgument, Literal) => True
		(MathArgument, Shaped(shape)) => KavaCoercions.is_number(shape)
		(TextArgument, Literal) => True
		(TextArgument, Shaped(shape)) => KavaCoercions.is_scalar(shape)
		(Key, Literal) => True
		(Key, Shaped(Text)) => True
		(Key, Shaped(Whole32)) => True
		(Key, Shaped(Whole64)) => True
		(Joined, Shaped(item)) => KavaCoercions.is_scalar(item)
		# JavaScript sorts by text, so only strings sort right with no comparator.
		(Sorted, Shaped(Text)) => True
		_ => False
	}

	## The sites of two sides, each pair they take: a comparison two numbers
	## or two strings; arithmetic two numbers or two bigints.
	paired : KavaCoercions.Site, List(KavaCoercions.Operand) -> Try({}, Str)
	paired = |site, operands| {
		kinds = operands.map(|operand| KavaCoercions.kind_of(operand.value))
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

	kind_of : KavaCoercions.Value -> [Numeric, Textual, Large, Other]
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

	refusal : KavaCoercions.Site, KavaCoercions.Operand -> Str
	refusal = |site, { value, text }| {
		said = "`${text()}`"
		place = match site {
			Concatenated => "${said} is joined to a string by `+`, which converts it to text"
			Slot => "${said} is a template's slot, which converts it to text"
			Compared => "${said} is compared"
			Arithmetic => "${said} is arithmetic's operand"
			Signed => "${said} takes a sign, which converts it to a number"
			Converted => "${said} is converted"
			MathArgument => "${said} is given to `Math`, which converts it to a number"
			TextArgument => "${said} is given to a string's method, which converts it to text"
			Key => "${said} is a computed key, which converts it to a string"
			Joined => "${said} is joined, which converts each item to text"
			Sorted => "${said} is sorted with no comparator, which compares each item's text"
		}
		"${place}, ${KavaCoercions.fix(site, value)}"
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
	fix : KavaCoercions.Site, KavaCoercions.Value -> Str
	fix = |site, value| match (site, value) {
		(Joined, Shaped(Items(_))) => KavaCoercions.rows_joined
		(Joined, _) => "but its items aren't numbers, booleans or strings: build the text in a loop"
		(Sorted, Shaped(found)) if KavaCoercions.is_number(found) => KavaCoercions.numbers_sorted
		(Sorted, Shaped(_)) => KavaCoercions.others_sorted
		(Sorted, _) => "but its items have no known type: type the array where it comes from"
		(Signed, Shaped(Text)) => "but it is a string: write `Number(s)` of it"
		(MathArgument, Shaped(Text)) => "but it is a string: write `Number(s)` of it"
		(
			Key,
			Shaped(found),
		) => "but it is ${KavaTypes.spelling(found)}: key by a string or an integer"
		(Signed, Shaped(Items(_))) => "but it is an array: name the item you mean, `xs[i]`"
		(MathArgument, Shaped(Items(_))) => "but it is an array: name the item you mean, `xs[i]`"
		(
			_,
			Shaped(Items(_)),
		) => "but it is an array: write `.join(\",\")` of it, or the one item you mean"
		(_, Shaped(Big)) => KavaCoercions.bigint_text
		(_, Shaped(found)) => KavaCoercions.other_text(found)
		_ => "but it has no proved type: annotate where it comes from with its type"
	}
}
