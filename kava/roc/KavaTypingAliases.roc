## This module reads KavaScript's type aliases, `type Point = { x: number, y:
## number };`, a statement of the top level, and resolves every name of one
## in a type to its definition. An alias is exactly its definition: it makes
## no new type, so `Point` and `{ x: number, y: number }` are one type
## wherever either is written (kava/README.md, "Type aliases").
##
## **ALIASES ARE HOISTED.** The tokens are scanned for every alias before
## the reader reads a statement (`declared_in`), so a type may name an alias
## declared anywhere in the file, before or after it. Each alias is resolved
## once there, and the reader resolves each type it reads (`resolved_in`), so
## every later pass sees the definition alone and no pass knows aliases.
##
## `type Name =` on one line is never JavaScript (two names side by side),
## so no program of the subset changes meaning. The scan refuses, each with
## its fix: an alias declared twice, one named as a builtin type or as a
## class, one that names a type the program has neither as an alias nor as a
## class, one that names itself (directly or through others), and one with
## no `;` after its type. The reader refuses one that isn't at the top level.
import js.Lexer
import KavaTokens
import KavaTypes

KavaTypingAliases :: [].{
	Alias : { name : Str, shape : KavaTypes.Shape }

	## The program's aliases, each resolved to a type that names no alias,
	## and the token each declaration starts at (its `type`).
	Declared : { aliases : List(KavaTypingAliases.Alias), starts : List(U64) }

	builtins : List(Str)
	builtins = ["number", "i32", "i64", "string", "boolean", "bigint"]

	kind_at : List(KavaTokens.Spanned), U64 -> Lexer.TokenKind
	kind_at = |tokens, index| match tokens.get(index) {
		Ok(found) => found.kind
		Err(OutOfBounds) => End
	}

	## Whether the token at `index` starts an alias: `type Name =`, the three
	## on one line.
	is_alias_start : List(KavaTokens.Spanned), U64 -> Bool
	is_alias_start = |tokens, index| {
		on_line = |at| match tokens.get(at) {
			Ok(found) => found.before == SameLine
			Err(OutOfBounds) => False
		}
		is_named = match KavaTypingAliases.kind_at(tokens, index + 1) {
			Name(word) => !["in", "of", "instanceof"].contains(word)
			_ => False
		}
		KavaTypingAliases.kind_at(tokens, index) == Name("type") and is_named and on_line(
			index + 1,
		) and on_line(index + 2) and KavaTypingAliases.kind_at(tokens, index + 2) == Punct("=")
	}

	## The fault at a token.
	fault_at : List(KavaTokens.Spanned), { index : U64, why : Str } -> Lexer.Fault
	fault_at = |tokens, place| KavaTypes.fault_at(tokens, place)

	## Every alias of the program, scanned at the top level (outside every
	## bracket), each resolved; or the first refusal.
	declared_in : List(KavaTokens.Spanned) -> Try(KavaTypingAliases.Declared, Lexer.Fault)
	declared_in = |tokens| {
		var $depth = 0
		var $at = 0
		var $written = []
		var $starts = []
		var $classes = []
		while $at < tokens.len() {
			kind = KavaTypingAliases.kind_at(tokens, $at)
			match (kind, KavaTypingAliases.kind_at(tokens, $at + 1)) {
				(Name("class"), Name(class_name)) => {
					$classes = $classes.append(class_name)
				}
				_ => {}
			}
			if $depth == 0 and KavaTypingAliases.is_alias_start(tokens, $at) {
				name = match KavaTypingAliases.kind_at(tokens, $at + 1) {
					Name(word) => word
					_ => ""
				}
				read = KavaTypes.shape_at(tokens, $at + 3)?
				if KavaTypingAliases.kind_at(tokens, read.next) != Punct(";") {
					return Err(
						KavaTypingAliases.fault_at(
							tokens,
							{
								index: read.next,
								why: "expected `;` to end the alias `${name}`: write `type ${name} = <type>;`",
							},
						),
					)
				}
				if KavaTypingAliases.builtins.contains(name) {
					return Err(
						KavaTypingAliases.fault_at(
							tokens,
							{
								index: $at + 1,
								why: "type: `${name}` is a builtin type, so an alias can't be named it: name the alias otherwise",
							},
						),
					)
				}
				if $written.any(|alias| alias.name == name) {
					return Err(
						KavaTypingAliases.fault_at(
							tokens,
							{
								index: $at + 1,
								why: "type: a second alias `${name}`: an alias is declared once: rename this one, or delete it",
							},
						),
					)
				}
				$written = $written.append({ name, shape: read.shape, index: $at + 1 })
				$starts = $starts.append($at)
				$at = read.next + 1
			} else {
				$depth = match kind {
					Punct("(") => $depth + 1
					Punct("[") => $depth + 1
					Punct("{") => $depth + 1
					TemplateHead(_) => $depth + 1
					Punct(")") => $depth.minus_saturated(1)
					Punct("]") => $depth.minus_saturated(1)
					Punct("}") => $depth.minus_saturated(1)
					TemplateTail(_) => $depth.minus_saturated(1)
					_ => $depth
				}
				$at = $at + 1
			}
		}
		var $aliases = []
		for alias in $written {
			if $classes.contains(alias.name) {
				return Err(
					KavaTypingAliases.fault_at(
						tokens,
						{
							index: alias.index,
							why: "type: `${alias.name}` names both a class and an alias: rename one",
						},
					),
				)
			}
			shape = KavaTypingAliases.expanded(
				alias.shape,
				{ written: $written, classes: $classes, path: [alias.name] },
			)
			match shape {
				Ok(found) => {
					$aliases = $aliases.append({ name: alias.name, shape: found })
				}
				Err(why) => {
					return Err(KavaTypingAliases.fault_at(tokens, { index: alias.index, why }))
				}
			}
		}
		Ok({ aliases: $aliases, starts: $starts })
	}

	## An alias's type with every alias it names written out, `path` the
	## aliases being expanded, outermost first; or why it can't be.
	expanded : KavaTypes.Shape,
	{
		written : List({ name : Str, shape : KavaTypes.Shape, index : U64 }),
		classes : List(Str),
		path : List(Str),
	} -> Try(KavaTypes.Shape, Str)
	expanded = |shape, { written, classes, path }| match shape {
		Instance(name) => {
			owner = path.first() ?? ""
			if path.contains(name) {
				through = path.drop_first(1)
				how = if through.is_empty() {
					""
				} else {
					named = through.map(|step| "`${step}`")
					", through ${Str.join_with(named, " and ")}"
				}
				Err(
					Str.concat(
						"type: the alias `${owner}` names itself${how}: an alias is exactly its definition, so it can't hold itself: ",
						"write the inner type out, or declare a class for it",
					),
				)
			} else {
				match written.find_first(|alias| alias.name == name) {
					Ok(alias) => KavaTypingAliases.expanded(
						alias.shape,
						{ written, classes, path: path.append(name) },
					)
					Err(NotFound) =>
						if classes.contains(name) {
							Ok(shape)
						} else {
							Err(
								Str.concat(
									"type: the alias `${owner}` names `${name}`, which is no type of this program: ",
									"declare `type ${name} = <type>;` or `class ${name}`, or name a type it declares",
								),
							)
						}
				}
			}
		}
		Items(inner) => {
			item = KavaTypingAliases.expanded(inner, { written, classes, path })?
			Ok(Items(item))
		}
		Record(fields) => {
			var $fields = []
			for (field_name, field) in fields {
				found = KavaTypingAliases.expanded(field, { written, classes, path })?
				$fields = $fields.append((field_name, found))
			}
			Ok(Record($fields))
		}
		_ => Ok(shape)
	}

	## A type read with each alias it names written out (each alias already
	## resolved, so one pass does it); a name that isn't an alias is left for
	## the type rules to find a class by.
	resolved_in : KavaTypes.Shape, List(KavaTypingAliases.Alias) -> KavaTypes.Shape
	resolved_in = |shape, aliases|
		if aliases.is_empty() {
			shape
		} else {
			match shape {
				Instance(name) =>
					match aliases.find_first(|alias| alias.name == name) {
						Ok(alias) => alias.shape
						Err(NotFound) => shape
					}
				Items(inner) => Items(KavaTypingAliases.resolved_in(inner, aliases))
				Record(fields) => Record(
					fields.map(|(field_name, field)| (field_name, KavaTypingAliases.resolved_in(field, aliases))),
				)
				_ => shape
			}
		}
}
