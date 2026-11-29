## This module reads KavaScript's optional types and writes the check a
## checked build makes of one. A type is written where TypeScript writes its
## annotations, after a `:`, and JavaScript has none there, so a type never
## changes what a program means:
##
##   type    := [own | lent] primary ("[" "]")*
##   primary := number | i32 | i64 | string | boolean | bigint
##            | Name                     (a class: an instance of it)
##            | "{" [field ("," field)* [","]] "}"   (a record of that shape)
##            | "(" type ")"
##   field   := Name ":" type
##
## `i32` and `i64` are numbers that are whole and in their range. A record
## holds exactly its fields, each of its type. `own` and `lent` on a type
## are carried, never checked, so `): own number[]` reads as the sketch
## writes it.
import js.Lexer
import KavaTokens

KavaTypes :: [].{
	Shape := [
		Number,
		Whole32,
		Whole64,
		Text,
		Boolean,
		Big,
		Items(KavaTypes.Shape),
		Record(List((Str, KavaTypes.Shape))),
		Instance(Str),
	].{

		## Two types are one when they are spelled alike, a record's fields
		## in any order.
		is_eq : KavaTypes.Shape, KavaTypes.Shape -> Bool
		is_eq = |one, other| KavaTypes.spelling(one) == KavaTypes.spelling(other)
	}

	## A type's spelling, a record's fields in the order of their names, so
	## that two records of the same fields are spelled alike.
	spelling : KavaTypes.Shape -> Str
	spelling = |shape| match shape {
		Number => "number"
		Whole32 => "i32"
		Whole64 => "i64"
		Text => "string"
		Boolean => "boolean"
		Big => "bigint"
		Items(inner) => "${KavaTypes.spelling(inner)}[]"
		Record(fields) => {
			spelled = fields.map(
				|
					(field_name, field),
				| "${field_name}: ${KavaTypes.spelling(field)}",
			)
			"{ ${Str.join_with(KavaTypes.sorted_texts(spelled), ", ")} }"
		}
		Instance(class_name) => class_name
	}

	## The texts in the order of their bytes.
	sorted_texts : List(Str) -> List(Str)
	sorted_texts = |texts| {
		is_before = |one, other| {
			left = one.to_utf8()
			right = other.to_utf8()
			var $at = 0
			var $order = Same
			while $order == Same and ($at < left.len() or $at < right.len()) {
				$order = match (left.get($at), right.get($at)) {
					(Ok(left_byte), Ok(right_byte)) =>
						if left_byte < right_byte {
							Before
						} else if left_byte > right_byte {
							After
						} else {
							Same
						}
					(Err(_), Ok(_)) => Before
					(Ok(_), Err(_)) => After
					_ => Same
				}
				$at = $at + 1
			}
			$order
		}
		texts.sort_with(is_before)
	}

	## A type read from the tokens, and the index of the token after it.
	Reading : { shape : KavaTypes.Shape, next : U64 }

	kind_at : List(KavaTokens.Spanned), U64 -> Lexer.TokenKind
	kind_at = |tokens, index| match tokens.get(index) {
		Ok(found) => found.kind
		Err(OutOfBounds) => End
	}

	## A fault at a token, saying why.
	fault_at : List(KavaTokens.Spanned), { index : U64, why : Str } -> Lexer.Fault
	fault_at = |tokens, place| {
		why = place.why
		KavaTypes.fault_at_token(tokens.get(place.index), why)
	}

	fault_at_token : Try(KavaTokens.Spanned, [OutOfBounds]), Str -> Lexer.Fault
	fault_at_token = |found_token, why| match found_token {
		Ok(found) => {
			why: why,
			line: found.line,
			column: found.column,
		}
		Err(OutOfBounds) => {
			why: why,
			line: 0,
			column: 0,
		}
	}

	## The type that starts at `index`.
	shape_at : List(KavaTokens.Spanned), U64 -> Try(KavaTypes.Reading, Lexer.Fault)
	shape_at = |tokens, index| {
		after_word = match KavaTypes.kind_at(tokens, index) {
			Name("own") => index + 1
			Name("lent") => index + 1
			_ => index
		}
		primary = KavaTypes.primary_at(tokens, after_word)?
		var $shape = primary.shape
		var $next = primary.next
		while KavaTypes.kind_at(tokens, $next) == Punct("[") and KavaTypes.kind_at(
			tokens,
			$next + 1,
		) == Punct("]") {
			$shape = Items($shape)
			$next = $next + 2
		}
		Ok({ shape: $shape, next: $next })
	}

	primary_at : List(KavaTokens.Spanned), U64 -> Try(KavaTypes.Reading, Lexer.Fault)
	primary_at = |tokens, index| match KavaTypes.kind_at(tokens, index) {
		Name(word) => Ok({ shape: KavaTypes.named_shape(word), next: index + 1 })
		Punct("(") => {
			inner = KavaTypes.shape_at(tokens, index + 1)?
			if KavaTypes.kind_at(tokens, inner.next) == Punct(")") {
				Ok({ shape: inner.shape, next: inner.next + 1 })
			} else {
				Err(
					KavaTypes.fault_at(
						tokens,
						{ index: inner.next, why: "expected `)` to close a type" },
					),
				)
			}
		}
		Punct("{") => KavaTypes.record_at(tokens, index + 1)
		_ => Err(KavaTypes.fault_at(tokens, { index: index, why: "expected a type" }))
	}

	named_shape : Str -> KavaTypes.Shape
	named_shape = |word| match word {
		"number" => Number
		"i32" => Whole32
		"i64" => Whole64
		"string" => Text
		"boolean" => Boolean
		"bigint" => Big
		_ => Instance(word)
	}

	# A record's fields, from the token after its `{`.
	record_at : List(KavaTokens.Spanned), U64 -> Try(KavaTypes.Reading, Lexer.Fault)
	record_at = |tokens, index| {
		var $fields = []
		var $at = index
		while KavaTypes.kind_at(tokens, $at) != Punct("}") {
			field_name = match KavaTypes.kind_at(tokens, $at) {
				Name(word) => Ok(word)
				_ => Err(
					KavaTypes.fault_at(
						tokens,
						{ index: $at, why: "expected a field's name in a record type" },
					),
				)
			}?
			if KavaTypes.kind_at(tokens, $at + 1) != Punct(":") {
				return Err(
					KavaTypes.fault_at(
						tokens,
						{
							index: $at + 1,
							why: "expected `:` after a field's name in a record type",
						},
					),
				)
			}
			field = KavaTypes.shape_at(tokens, $at + 2)?
			$fields = $fields.append((field_name, field.shape))
			$at = if KavaTypes.kind_at(tokens, field.next) == Punct(",") {
				field.next + 1
			} else if KavaTypes.kind_at(tokens, field.next) == Punct("}") {
				field.next
			} else {
				return Err(
					KavaTypes.fault_at(
						tokens,
						{ index: field.next, why: "expected `,` or `}` in a record type" },
					),
				)
			}
		}
		Ok({ shape: Record($fields), next: $at + 1 })
	}

	## Whether the type is one the typing pass (KavaTyping) proves: a number,
	## a string, a boolean, a bigint, or an array or a record of such types.
	## A class's stays refused until its rules are built.
	is_proved : KavaTypes.Shape -> Bool
	is_proved = |shape| match shape {
		Items(inner) => KavaTypes.is_proved(inner)
		Record(fields) => fields.all(|(_, field)| KavaTypes.is_proved(field))
		Instance(_) => False
		_ => True
	}

	## The JavaScript that is true when `subject` holds a value of the type,
	## `depth` naming an array's items apart from those of an array around
	## it. The `$kava_is_*` functions are the checked build's own
	## (KavaChecks.helpers).
	check_of : KavaTypes.Shape, Str -> Str
	check_of = |shape, subject| KavaTypes.check_at_depth(shape, { subject: subject, depth: 1 })

	## The check of a value `depth` arrays deep, its items named apart from
	## those of the arrays around it.
	check_at_depth : KavaTypes.Shape, { subject : Str, depth : U64 } -> Str
	check_at_depth = |shape, place| {
		subject = place.subject
		depth = place.depth
		match shape {

			Number => "typeof ${subject} === \"number\""
			Whole32 => "$kava_is_i32(${subject})"
			Whole64 => "$kava_is_i64(${subject})"
			Text => "typeof ${subject} === \"string\""
			Boolean => "typeof ${subject} === \"boolean\""
			Big => "typeof ${subject} === \"bigint\""
			Items(inner) => {
				item = "$kava_item_${depth.to_str()}"
				each = KavaTypes.check_at_depth(inner, { subject: item, depth: depth + 1 })
				"(Array.isArray(${subject}) && ${subject}.every((${item}) => ${each}))"
			}
			Record(fields) => {
				names = fields.map(|(field_name, _)| "\"${field_name}\"")
				checks = fields.map(
					|(field_name, field)| KavaTypes.check_at_depth(
						field,
						{ subject: "${subject}.${field_name}", depth: depth },
					),
				)
				whole = ["$kava_is_record(${subject}, [${Str.join_with(names, ", ")}])"]
				"(${Str.join_with(List.concat(whole, checks), " && ")})"
			}
			Instance(class_name) => "${subject} instanceof ${class_name}"
		}
	}

	## An i32's check is the checked build's own test of its range.
	expect KavaTypes.check_of(Whole32, "x") == "$kava_is_i32(x)"

	## An array's check tests every item.
	expect KavaTypes.check_of(
		Items(Number),
		"xs",
	) == "(Array.isArray(xs) && xs.every(($kava_item_1) => typeof $kava_item_1 === \"number\"))"

	## A record's check tests its keys exactly, then each field.
	expect KavaTypes.check_of(
		Record([("a", Text)]),
		"r",
	) == "($kava_is_record(r, [\"a\"]) && typeof r.a === \"string\")"
}
