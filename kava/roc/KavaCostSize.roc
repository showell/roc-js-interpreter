## A cost claim's size, parsed once, when the reader reads the claim
## (KavaReader's `cost_clause`): a sum of terms, each a name, a name's
## `.length`, or a difference `a - b`. The reader refuses a size that is
## none of these, so the static check (KavaCostCheck) reads a size's terms
## and never its text. The text is kept for what faults quote and what
## counted mode evaluates at the function's entry.
KavaCostSize :: [].{

	## A claim's size: its text as written, and its terms.
	ClaimSize : { text : Str, terms : List(KavaCostSize.Term) }

	## One term of the sum. A difference `a - b` is a size only when the
	## function's own `requires` proves `0 <= b` and `b <= a`, which
	## KavaCostCheck.claim_held judges.
	Term : [Plain(KavaCostSize.Atom), Difference({ larger : KavaCostSize.Atom, smaller : Str })]

	## A name, or a name's `.length`.
	Atom : { root : Str, measure : [Value, Length] }

	## A size's text read as a sum of terms, its spaces ignored, or none.
	parse : Str -> Try(KavaCostSize.ClaimSize, [NotASum])
	parse = |text| {
		var $terms = []
		for piece in Str.split_on(KavaCostSize.without_spaces(text), "+") {
			term = match Str.split_on(piece, "-") {
				[plain] => Plain(KavaCostSize.atom_of(plain)?)
				[larger, smaller] if KavaCostSize.is_word(smaller) => {
					Difference({ larger: KavaCostSize.atom_of(larger)?, smaller })
				}
				_ => return Err(NotASum)
			}
			$terms = $terms.append(term)
		}
		Ok({ text, terms: $terms })
	}

	## A term's name, `n`, or its length, `xs.length`, or none.
	atom_of : Str -> Try(KavaCostSize.Atom, [NotASum])
	atom_of = |text| match Str.split_on(text, ".") {
		[word] if KavaCostSize.is_word(word) => Ok({ root: word, measure: Value })
		[word, "length"] if KavaCostSize.is_word(word) => Ok({ root: word, measure: Length })
		_ => Err(NotASum)
	}

	## An atom as a claim writes it, with no spaces.
	atom_text : KavaCostSize.Atom -> Str
	atom_text = |atom| match atom.measure {
		Value => atom.root
		Length => "${atom.root}.length"
	}

	## The root names of a size's terms, in order: `xs` of `xs.length`,
	## both names of a difference.
	roots : KavaCostSize.ClaimSize -> List(Str)
	roots = |size| {
		var $roots = []
		for term in size.terms {
			$roots = match term {
				Plain(atom) => $roots.append(atom.root)
				Difference({ larger, smaller }) => $roots.append(larger.root).append(smaller)
			}
		}
		$roots
	}

	## The roots of the terms that aren't a difference: a difference `a -
	## b` names only a walk of `a - b` itself, never `a` or `b` alone.
	summed_roots : KavaCostSize.ClaimSize -> List(Str)
	summed_roots = |size| {
		var $roots = []
		for term in size.terms {
			match term {
				Plain(atom) => {
					$roots = $roots.append(atom.root)
				}
				Difference(_) => {}
			}
		}
		$roots
	}

	## Whether a term of the size is a root's `.length`.
	is_length : KavaCostSize.ClaimSize, Str -> Bool
	is_length = |size, root| {
		is_its_length = |atom| atom.root == root and atom.measure == Length
		size.terms.any(
			|term| match term {
				Plain(atom) => is_its_length(atom)
				Difference({ larger, .. }) => is_its_length(larger)
			},
		)
	}

	## Whether the size measures a root by its `.length` alone, never by its
	## value: an array, which a bound or a sum would read as a number made
	## from its items (`[1e9] - 0` is 1e9), never as its length.
	is_length_alone : KavaCostSize.ClaimSize, Str -> Bool
	is_length_alone = |size, root| {
		is_its_value = |atom| atom.root == root and atom.measure == Value
		is_valued = size.terms.any(
			|term| match term {
				Plain(atom) => is_its_value(atom)
				Difference({ larger, smaller }) => is_its_value(larger) or smaller == root
			},
		)
		KavaCostSize.is_length(size, root) and !is_valued
	}

	## Whether the size is one name or one length.
	is_one_atom : KavaCostSize.ClaimSize -> Bool
	is_one_atom = |size| match size.terms {
		[Plain(_)] => True
		_ => False
	}

	## What a fault says of a size that isn't a sum of terms the claim may
	## name, or a difference its function's `requires` doesn't prove.
	unread_text : Str -> Str
	unread_text = |text| {
		sum = "a sum of names and `.length`s, `xs.length + k`"
		proved = "the function's `requires` proves `0 <= b` and `b <= a`"
		difference = "a difference `a - b` only when ${proved}"
		"the claim's size `${text}` isn't ${sum}, or ${difference}: write the size as one"
	}

	## Whether a text is one name: letters, digits, `_` and `$`, not
	## starting with a digit.
	is_word : Str -> Bool
	is_word = |text| {
		bytes = text.to_utf8()
		match bytes.first() {
			Ok(first) => {
				is_digit = first >= '0' and first <= '9'
				!is_digit and bytes.all(KavaCostSize.is_word_byte)
			}
			Err(_) => False
		}
	}

	is_word_byte : U8 -> Bool
	is_word_byte = |byte| {
		is_letter = (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z')
		is_letter or (byte >= '0' and byte <= '9') or byte == '_' or byte == '$'
	}

	## A text with its spaces taken out, so `k <= n` reads as `k<=n`.
	without_spaces : Str -> Str
	without_spaces = |text| {
		kept = text.to_utf8().drop_if(|byte| byte == ' ')
		Str.from_utf8(kept) ?? crash "KavaCostSize.without_spaces: UTF-8 less its spaces is UTF-8"
	}

	## A size's roots are its names, never a field: `length` of `xs.length`
	## is none.
	expect KavaCostSize.parse("xs.length + ys.length").map_ok(KavaCostSize.roots) == Ok([
		"xs",
		"ys",
	])

	## A sum of bounds is each of its names; a parameter called `length` is a
	## name; a call is no sum; and `x` isn't a length because `xx.length` is.
	expect {
		sum = KavaCostSize.parse("n + m").map_ok(KavaCostSize.roots) == Ok(["n", "m"])
		named = KavaCostSize.parse("length").map_ok(KavaCostSize.roots) == Ok(["length"])
		called = KavaCostSize.parse("Math.min(xs.length, ys.length)") == Err(NotASum)
		near = KavaCostSize.parse("x + xx.length").map_ok(|size| KavaCostSize.is_length(size, "x"))
		sum and named and called and near == Ok(False)
	}

	## A `requires` is read with its spaces out, so `k <= n` and `k<=n` match
	## the same bound.
	expect KavaCostSize.without_spaces("0 <= k && k <= n") == "0<=k&&k<=n"
}
