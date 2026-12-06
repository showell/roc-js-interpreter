## This module reads types as a program writes them (KavaTypes has their
## grammar): an annotation, deleted in both modes and kept for the typing
## pass; a function's result type, and the refusal of a typed function that
## says none; and the signature and typed body the typing pass reads.
import js.Lexer
import KavaChecks
import KavaReaderSyntax
import KavaState
import KavaTypes
import KavaTypingAliases

KavaReaderAnnotations :: [].{

	## A declaration's names, each typed one with its type (for a check).
	Declared : {
		name : Str,
		shape : KavaTypes.Shape,
		text : Str,
		line : U64,
	}

	## A type after the `:` here, deleted in both modes: its shape and its
	## text as written. A type the typing pass proves (`proved`: a scalar on
	## a named parameter, a result, or a named `let` or `const`) is a fact
	## for it; any other is refused until its rules are built (`drafted`).
	annotation : KavaState.State,
	Bool -> Try(
		KavaReaderSyntax.Parsed({ shape : KavaTypes.Shape, text : Str }),
		Lexer.Fault,
	)
	annotation = |reader, proved| {
		written = KavaTypes.shape_at(reader.tokens, reader.at + 1)?
		read = { ..written, shape: KavaTypingAliases.resolved_in(written.shape, reader.aliases) }
		text = KavaState.one_line(reader, { first: reader.at + 1, past: read.next })
		# Read before the deletion hands the reader on (QUADRATIC.md, entry 5).
		at = reader.at
		ordinary = reader.code == Ordinary
		cut = KavaState.deleted_in_both(reader, { first: at, past: read.next })
		drafted = if proved and ordinary {
			cut.drafted
		} else {
			cut.drafted.append({ what: "a type (`: ${text}`)", index: at })
		}
		Ok({ reader: { ..cut, at: read.next, drafted }, parsed: { shape: read.shape, text: text } })
	}

	## The reader having met a function's parameters and result, their types
	## recorded for the typing pass when any has one.
	with_signature : KavaState.State,
	{
		site : U64,
		parameters : List(KavaChecks.Parameter),
		result : KavaReaderAnnotations.ResultType,
	} -> KavaState.State
	with_signature = |reader, met| {
		is_typed = |parameter| match parameter.shape {
			Typed(_, _) => True
			Untyped => False
		}
		has_result = match met.result {
			Typed(_, _, _) => True
			Void => True
			Untyped => False
		}
		if !has_result and !met.parameters.any(is_typed) {
			reader
		} else {
			signature = {
				site: met.site,
				parameters: met.parameters.map(
					|parameter| {
						name: match parameter.name {
							Named(word) => word
							Patterned => ""
						},
						shape: parameter.shape,
						rest: parameter.rest,
					},
				),
				result: match met.result {
					Typed(shape, text, _) => Typed(shape, text)
					Void => Void
					Untyped => Untyped
				},
			}
			var $typed = reader.typed_parameters
			for parameter in met.parameters {
				match (parameter.name, parameter.shape) {
					(Named(_), Typed(shape, _)) => {
						$typed = $typed.append({ index: parameter.index, shape })
					}
					_ => {}
				}
			}
			{
				..reader,
				signatures: reader.signatures.append(signature),
				typed_parameters: $typed,
			}
		}
	}

	## A function's result's type, after its parameters, when it has one.
	result_type : KavaState.State -> Try(
		KavaReaderSyntax.Parsed(KavaReaderAnnotations.ResultType),
		Lexer.Fault,
	)
	result_type = |reader|
		if KavaState.is_punct(reader, ":") and KavaState.next_token(reader).kind == Name("void") {
			past = reader.at + 2
			cut = KavaState.deleted_in_both(reader, { first: reader.at, past: past })
			Ok({ reader: { ..cut, at: past }, parsed: Void })
		} else if KavaState.is_punct(reader, ":") {
			line = KavaState.token(reader).line
			typed = KavaReaderAnnotations.annotation(reader, True)?
			Ok({ reader: typed.reader, parsed: Typed(typed.parsed.shape, typed.parsed.text, line) })
		} else {
			Ok({ reader: reader, parsed: Untyped })
		}

	## A typed function says what it gives: one with a typed parameter and
	## no result type is refused, since its result could be anything (a
	## constructor gives its instance). General policy; the campfire port
	## (canvas/campfire/campfire.kava) has ten functions that return nothing.
	result_said : KavaState.State,
	{
		site : U64,
		name : Str,
		parameters : List(KavaChecks.Parameter),
		result : KavaReaderAnnotations.ResultType,
		is_constructor : Bool,
	} -> Try({}, Lexer.Fault)
	result_said = |reader, met| {
		is_typed = |parameter| match parameter.shape {
			Typed(_, _) => True
			Untyped => False
		}
		is_unsaid = match met.result {
			Untyped => True
			_ => False
		}
		if is_unsaid and !met.is_constructor and met.parameters.any(is_typed) {
			name = match KavaState.token_at(reader, met.site).kind {
				_ if met.name != "" => "`${met.name}`"
				Name(word) if word != "function" => "`${word}`"
				_ => "the function"
			}
			Err(
				KavaState.fault_here(
					{ ..reader, at: met.site },
					Str.concat(
						"type: ${name} has typed parameters and no result type: if it returns ",
						"nothing, say so with `: void`; else give its result's type",
					),
				),
			)
		} else {
			Ok({})
		}
	}

	ResultType : [
		Typed(KavaTypes.Shape, Str, U64),
		Void,
		Untyped,
	]

	## A function's body by its tokens, and whether the function is typed: it
	## writes a result type, as every function with a typed parameter does.
	typed_body : { first : U64, past : U64 }, KavaChecks.Contract -> KavaState.TypedBody
	typed_body = |stretch, contract| {
		typed = match contract.result {
			Untyped => False
			_ => True
		}
		{ first: stretch.first, past: stretch.past, typed }
	}
}
