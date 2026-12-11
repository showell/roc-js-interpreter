## This module reads KavaScript's type aliases, `type Point = { x: number, y:
## number };`, a statement of the top level, and resolves every name of one
## in a type to its definition. An alias is exactly its definition: it makes
## no new type, so `Point` and `{ x: number, y: number }` are one type
## wherever either is written (kava/README.md, "Type aliases").
##
## **ALIASES ARE HOISTED.** The tokens are scanned for every alias before
## the reader reads a statement (`scanned_in`), so a type may name an alias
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
import KavaReaderSyntax
import KavaState
import KavaTokens
import KavaTypes

KavaTypingAliases :: [].{
	Alias : { name : Str, shape : KavaTypes.Shape }

	## An alias as written, its type not yet resolved, by its name's token.
	Written : {
		name : Str,
		shape : KavaTypes.Shape,
		index : U64,
	}

	## The program's aliases, each resolved to a type that names no alias,
	## and the token each declaration starts at (its `type`).
	Scanned : { aliases : List(KavaTypingAliases.Alias), starts : List(U64) }

	builtins : List(Str)
	builtins = ["number", "i32", "i64", "string", "boolean", "bigint"]

	kind_at : List(KavaTokens.Spanned), U64 -> Lexer.TokenKind
	kind_at = |tokens, index| match tokens.get(index) {
		Ok(found) => found.kind
		Err(OutOfBounds) => End
	}

	## The alias's name when the token at `index` starts an alias: `type Name
	## =`, the three on one line.
	alias_name_at : List(KavaTokens.Spanned), U64 -> [Named(Str), Unnamed]
	alias_name_at = |tokens, index| {
		on_line = |at| match tokens.get(at) {
			Ok(found) => found.before == SameLine
			Err(OutOfBounds) => False
		}
		is_equals = KavaTypingAliases.kind_at(tokens, index + 2) == Punct("=")
		is_assigned = on_line(index + 2) and is_equals
		is_typed = KavaTypingAliases.kind_at(tokens, index) == Name("type")
		match KavaTypingAliases.kind_at(tokens, index + 1) {
			Name(word) if is_typed and is_assigned and on_line(index + 1) =>
				if KavaReaderSyntax.is_infix_word(word) {
					Unnamed
				} else {
					Named(word)
				}
			_ => Unnamed
		}
	}

	## Whether the token at `index` starts an alias.
	is_alias_start : List(KavaTokens.Spanned), U64 -> Bool
	is_alias_start = |tokens, index| KavaTypingAliases.alias_name_at(tokens, index) != Unnamed

	## Every alias of the program, scanned at the top level (outside every
	## bracket), each resolved; or the first refusal.
	scanned_in : List(KavaTokens.Spanned) -> Try(KavaTypingAliases.Scanned, Lexer.Fault)
	scanned_in = |tokens| {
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
			match KavaTypingAliases.alias_name_at(tokens, $at) {
				Named(name) if $depth == 0 => {
					read = KavaTypes.shape_at(tokens, $at + 3)?
					refused = |index, why| Err(KavaTypes.fault_at(tokens, { index, why }))
					if KavaTypingAliases.kind_at(tokens, read.next) != Punct(";") {
						return refused(
							read.next,
							Str.concat(
								"expected `;` to end the alias `${name}`: ",
								"write `type ${name} = <type>;`",
							),
						)
					}
					if KavaTypingAliases.builtins.contains(name) {
						return refused(
							$at + 1,
							Str.concat(
								"type: `${name}` is a builtin type, ",
								"so an alias can't be named it: name the alias otherwise",
							),
						)
					}
					if $written.any(|alias| alias.name == name) {
						return refused(
							$at + 1,
							Str.concat(
								"type: a second alias `${name}`: an alias is declared once: ",
								"rename this one, or delete it",
							),
						)
					}
					$written = $written.append({
						name,
						shape: read.shape,
						index: $at + 1,
					})
					$starts = $starts.append($at)
					$at = read.next + 1
				}
				_ => {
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
		}
		var $aliases = []
		for alias in $written {
			refused = |why| Err(KavaTypes.fault_at(tokens, { index: alias.index, why }))
			if $classes.contains(alias.name) {
				return refused("type: `${alias.name}` names both a class and an alias: rename one")
			}
			expanding = {
				written_aliases: $written,
				classes: $classes,
				owner: alias.name,
				open_names: [alias.name],
			}
			match KavaTypingAliases.expansion(alias.shape, expanding) {
				Ok(found) => {
					$aliases = $aliases.append({ name: alias.name, shape: found })
				}
				Err(why) => {
					return refused(why)
				}
			}
		}
		Ok({ aliases: $aliases, starts: $starts })
	}

	## What an alias's expansion reads: the program's aliases as written, its
	## classes, the alias being expanded (`owner`, the outermost) and the
	## aliases open on the way in, `owner` first.
	Expanding : {
		written_aliases : List(KavaTypingAliases.Written),
		classes : List(Str),
		owner : Str,
		open_names : List(Str),
	}

	## An alias's type with every alias it names written out; or why it
	## can't be.
	expansion : KavaTypes.Shape, KavaTypingAliases.Expanding -> Try(KavaTypes.Shape, Str)
	expansion = |shape, expanding| match shape {
		Instance(name) => {
			{ written_aliases, classes, owner, open_names } = expanding
			if open_names.contains(name) {
				through = open_names.drop_first(1)
				how = if through.is_empty() {
					""
				} else {
					named = through.map(|step| "`${step}`")
					", through ${Str.join_with(named, " and ")}"
				}
				Err(
					Str.join_with(
						[
							"type: the alias `${owner}` names itself${how}:",
							"an alias is exactly its definition, so it can't hold itself:",
							"write the inner type out, or declare a class for it",
						],
						" ",
					),
				)
			} else {
				match written_aliases.find_first(|alias| alias.name == name) {
					Ok(alias) => KavaTypingAliases.expansion(
						alias.shape,
						{ ..expanding, open_names: open_names.append(name) },
					)
					Err(NotFound) =>
						if classes.contains(name) {
							Ok(shape)
						} else {
							Err(
								Str.join_with(
									[
										"type: the alias `${owner}` names `${name}`,",
										"which is no type of this program:",
										"declare `type ${name} = <type>;` or `class ${name}`,",
										"or name a type it declares",
									],
									" ",
								),
							)
						}
				}
			}
		}
		Items(inner) => {
			item = KavaTypingAliases.expansion(inner, expanding)?
			Ok(Items(item))
		}
		Record(fields) => {
			expanded = KavaTypingAliases.expanded_fields(fields, expanding)?
			Ok(Record(expanded))
		}
		Keyed(key, value) => {
			found = KavaTypingAliases.expansion(value, expanding)?
			Ok(Keyed(key, found))
		}
		_ => Ok(shape)
	}

	## A record type's fields, each one's type expanded (`expansion`), in
	## order; or why one can't be.
	expanded_fields : List((Str, KavaTypes.Shape)),
	KavaTypingAliases.Expanding -> Try(
		List((Str, KavaTypes.Shape)),
		Str,
	)
	expanded_fields = |fields, expanding| {
		var $fields = []
		for (field_name, field) in fields {
			found = KavaTypingAliases.expansion(field, expanding)?
			$fields = $fields.append((field_name, found))
		}
		Ok($fields)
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
				Record(fields) => {
					resolve = |(field_name, field)| (
						field_name,
						KavaTypingAliases.resolved_in(field, aliases),
					)
					Record(fields.map(resolve))
				}
				Keyed(key, value) => Keyed(key, KavaTypingAliases.resolved_in(value, aliases))
				_ => shape
			}
		}

	## `type Name = <type>;`, an alias, which KavaTypingAliases scanned and
	## resolved before any statement was read: deleted whole in both modes.
	## It stands at the top level alone.
	type_alias : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	type_alias = |reader| {
		name = KavaState.one_line(reader, { first: reader.at + 1, past: reader.at + 2 })
		if reader.code != Ordinary or !reader.alias_starts.contains(reader.at) {
			return Err(
				KavaState.fault_here(
					reader,
					"type: an alias stands at the top level: move `type ${name}` out of its block",
				),
			)
		}
		read = KavaTypes.shape_at(reader.tokens, reader.at + 3)?
		past = read.next + 1
		cut = KavaState.deleted_in_both(reader, { first: reader.at, past })
		Ok({ ..cut, at: past })
	}
}
