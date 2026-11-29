## This module holds KavaScript's static rules, judged once the program is
## read, from the names it met (`KavaState.Use`), each broken one a fault at
## its line and column:
##
## - **Non-interference:** ordinary code never names a ghost (a `ghost let`'s
##   or `ghost const`'s name, or a class's ghost field), and declares no name
##   a ghost has; and a ghost writes only ghosts. Deleting every ghost then
##   can't change what the program does. A ghost's name is one name in the
##   whole file, so the rule needs no scopes. A ghost's calls are trusted:
##   a ghost that calls a method that writes ordinary state isn't seen.
## - **Only what is enforced:** an addition whose enforcement isn't built
##   (a type KavaTyping doesn't prove, `requires`, `ensures`, `invariant`, a loop's `cost`, a `cost`
##   claim with no `size` generator to measure it) refuses the program, in
##   every mode (`enforced_only`, kava/README.md's "The principles").
## - `own` hands over a `let` or a parameter: a `const` can't be poisoned
##   (an owned `const` is written as a `let` in a checked build, and so may
##   be). The rules of what is spent where are KavaOwnership's, on every
##   path.
##
## It also writes the checked build's reads of a handed-over name, each
## through `$kava_live`, which throws when the name holds the poison, and
## the poison at each hand-over KavaOwnership found that the reader didn't
## write (`let t = s` of an owned `s`).
import js.Lexer
import Edits
import KavaChecks
import KavaState

KavaRules :: [].{
	fault_at : KavaState.Use, Str -> Lexer.Fault
	fault_at = |met, why| {
		why: why,
		line: met.line,
		column: met.column,
	}

	## The first addition the program uses whose enforcement isn't built, by
	## its place, refused: each the reader marked (`drafted`), and each
	## function's `cost` claim with no `size` generator, which nothing would
	## measure.
	enforced_only : KavaState.State -> Try({}, Lexer.Fault)
	enforced_only = |reader| {
		unmeasured = reader.cost_claims
			.keep_if(|costed| costed.name == "" or !reader.sizes.contains(costed.name))
			.map(
				|costed| {
					on_line = |token| token.line == costed.claim.line and token.kind == Name("cost")
					index = reader.tokens.find_first_index(on_line) ?? 0
					named = if costed.name == "" {
						"a function with no name"
					} else {
						"`${costed.name}`"
					}
					{ what: "a `cost` claim on ${named}, which has no `size` generator,", index }
				},
			)
		first = reader.drafted.concat(unmeasured).sort_with(
			|one, other|
				if one.index < other.index {
					Before
				} else if one.index > other.index {
					After
				} else {
					Same
				},
		).get(0)
		match first {
			Ok({ what, index }) => {
				token = KavaState.token_at(reader, index)
				Err({
					why: "${what} isn't enforced yet, so a program can't use it",
					line: token.line,
					column: token.column,
				})
			}
			Err(OutOfBounds) => Ok({})
		}
	}

	ghosts_kept_apart : KavaState.State -> Try({}, Lexer.Fault)
	ghosts_kept_apart = |reader| {
		names = reader.ghost_names
		fields = reader.ghost_fields
		for met in reader.uses {
			is_ghost = names.contains(met.name)
			is_ghost_field = fields.contains(met.name)
			named = "`${met.name}`"
			ordinary = "ordinary code may not"
			broken = match (met.code, met.role) {
				(
					Ordinary,
					Bound,
				) if is_ghost => Err("${named} is a ghost's name, and ${ordinary} declare it")
				(
					Ordinary,
					Field,
				) if is_ghost_field => Err("${ordinary} read the ghost field ${named}")
				(
					Ordinary,
					FieldWritten,
				) if is_ghost_field => Err("${ordinary} write the ghost field ${named}")
				(Ordinary, Bound) => Ok({})
				(Ordinary, Field) => Ok({})
				(Ordinary, FieldWritten) => Ok({})
				(
					Ordinary,
					_,
				) if is_ghost => Err("ordinary code may not read or write the ghost `${met.name}`")
				(
					Ghostly,
					Assigned,
				) if !is_ghost => Err("a ghost may not write `${met.name}`, which is no ghost")
				(
					Ghostly,
					Updated,
				) if !is_ghost => Err("a ghost may not write `${met.name}`, which is no ghost")
				(Ghostly, FieldWritten) if !is_ghost_field => {
					Err("a ghost may not write the field ${named}, which is no ghost field")
				}
				_ => Ok({})
			}
			match broken {
				Ok({}) => {}
				Err(why) => {
					return Err(KavaRules.fault_at(met, why))
				}
			}
		}
		Ok({})
	}

	## Each `own x` of a `const` refused. The `x` is the nearest name bound
	## before it, not any `const` of its name in the program: another
	## function's `const edges` is no reason to refuse `own edges` here (the
	## raster port, canvas/campfire/raster.kava, met that).
	handovers_held : KavaState.State -> Try({}, Lexer.Fault)
	handovers_held = |reader| {
		var $binding = Dict.empty()
		for met in reader.uses {
			if met.role == Bound {
				$binding = $binding.insert(met.name, met.index)
			}
			if met.role == Handed {
				is_constant = match $binding.get(met.name) {
					Ok(index) => reader.constants.contains(index)
					Err(KeyNotFound) => False
				}
				if is_constant {
					named = "`${met.name}`"
					hands_over = "`own` hands over a variable it can then poison"
					fix = "declare it `own let ${met.name}`, or pass it without `own`"
					return Err(
						KavaRules.fault_at(met, "${hands_over}, and ${named} is a `const`: ${fix}"),
					)
				}
			}
		}
		Ok({})
	}

	## A checked build's reads of each handed-over name, each through
	## `$kava_live`, and its hand-over at each token of `moved`.
	live_reads : KavaState.State, List(U64) -> List(Edits.Edit)
	live_reads = |reader, moved| {
		moved_names = moved.map(
			|index| KavaState.one_line(reader, { first: index, past: index + 1 }),
		)
		handed_names = reader.uses.keep_if(|met| met.role == Handed).map(|met| met.name)
		handed = handed_names.concat(moved_names)
		var $edits = moved.map(
			|index| {
				here = KavaState.token_at(reader, index)
				name = KavaState.one_line(reader, { first: index, past: index + 1 })
				{
					start: here.start,
					end: here.end,
					text: KavaChecks.handed_over({
						file: reader.file,
						name: name,
						line: here.line,
					}),
				}
			},
		)
		for met in reader.uses {
			if handed.contains(met.name) and met.code != Clausal and !moved.contains(met.index) {
				here = KavaState.token_at(reader, met.index)
				match met.role {
					Read => {
						$edits = $edits.append({
							start: here.start,
							end: here.end,
							text: "$kava_live(${met.name})",
						})
					}
					Shorthand => {
						$edits = $edits.append({
							start: here.start,
							end: here.end,
							text: "${met.name}: $kava_live(${met.name})",
						})
					}
					_ => {}
				}
			}
		}
		$edits
	}
}
