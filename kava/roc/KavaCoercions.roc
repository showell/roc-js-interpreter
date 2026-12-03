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
		if site == Compared {
			return KavaCoercions.compared(operands)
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
		(Key, Literal) => True
		(Key, Shaped(Text)) => True
		(Key, Shaped(Whole32)) => True
		(Key, Shaped(Whole64)) => True
		(Joined, Shaped(item)) => KavaCoercions.is_scalar(item)
		(Sorted, Shaped(item)) => KavaCoercions.is_scalar(item)
		_ => False
	}

	## A comparison takes two numbers or two strings.
	compared : List(KavaCoercions.Operand) -> Try({}, Str)
	compared = |operands| {
		kinds = operands.map(|operand| KavaCoercions.ordered_kind(operand.value))
		match kinds {
			[Numeric, Numeric] => Ok({})
			[Textual, Textual] => Ok({})
			_ => {
				said = operands.map(|operand| "`${(operand.text)()}`")
				Err(
					Str.concat(
						"${Str.join_with(said, " and ")} are compared, but a comparison takes two numbers or two strings: ",
						"compare a number with a number, or text with text, converting one side where it comes from",
					),
				)
			}
		}
	}

	ordered_kind : KavaCoercions.Value -> [Numeric, Textual, Other]
	ordered_kind = |value| match value {
		Literal => Numeric
		Shaped(Number) => Numeric
		Shaped(Whole32) => Numeric
		Shaped(Whole64) => Numeric
		Shaped(Text) => Textual
		_ => Other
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
			Key => "${said} is a computed key, which converts it to a string"
			Joined => "${said} is joined, which converts each item to text"
			Sorted => "${said} is sorted with no comparator, which compares each item's text"
		}
		"${place}, ${KavaCoercions.fix(site, value)}"
	}

	## What to write instead, by the value's type.
	fix : KavaCoercions.Site, KavaCoercions.Value -> Str
	fix = |site, value| match (site, value) {
		(Joined, Shaped(Items(_))) => "but its items are arrays: join each row in a loop, then join the rows' texts"
		(Joined, _) => "but its items aren't numbers, booleans or strings: build the text in a loop"
		(Sorted, Shaped(_)) => "but its items aren't numbers, booleans or strings: pass a comparator, `(a, b) => ...`"
		(Sorted, _) => "but its items have no known type: type the array where it comes from"
		(Key, Shaped(found)) => "but it is ${KavaTypes.spelling(found)}: key by a string or an integer"
		(_, Shaped(Items(_))) => "but it is an array: write `.join(\",\")` of it, or the one item you mean"
		(_, Shaped(Big)) => "but it is a bigint, whose text grows with its digits: write `.toString()` of it"
		(_, Shaped(found)) => "but it is ${KavaTypes.spelling(found)}, not a number, a boolean or a string: write the field or the text you mean"
		_ => "but it has no proved type: annotate where it comes from with its type"
	}
}
