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

	## A top-level read of a function (its call, or its name handed on)
	## refused when it comes before a top-level `const` that the function
	## reads, directly or through the functions it calls: JavaScript throws
	## there (general policy). Names are matched by spelling, a function's
	## own bindings (its parameters and locals) taken out of what it reads,
	## and the calls followed through `functions`, the declared functions'
	## bodies the reader recorded.
	early_calls_held : KavaState.State -> Try({}, Lexer.Fault)
	early_calls_held = |reader| {
		outer_stretches_list = KavaRules.outer_stretches(reader.bodies)
		var $top_names = Dict.empty()
		for declared in reader.functions {
			match KavaRules.holder_of(outer_stretches_list, declared.first) {
				Ok(stretch) if stretch.first == declared.first => {
					$top_names = $top_names.insert(declared.first, declared.name)
				}
				_ => {}
			}
		}
		top_names = $top_names
		function_names = Set.from_list(top_names.values())
		constant_tokens = Set.from_list(reader.constants)
		# One pass over the uses: each top-level function's reads and own
		# bindings (its parameters, bound between its name and its body,
		# among them), the top-level `const`s, and the top-level reads of a
		# function's name.
		var $reads = Dict.empty()
		var $bound = Dict.empty()
		var $constants = Dict.empty()
		var $called = []
		var $naming = ""
		for met in reader.uses {
			match KavaRules.holder_of(outer_stretches_list, met.index) {
				Ok(stretch) => {
					# A body reached: the parameters before it are done.
					$naming = ""
					match top_names.get(stretch.first) {
						Ok(name) => {
							if met.role == Bound {
								$bound = KavaRules.inserted_at($bound, { name, binding: met.name })
							} else if met.role == Read or met.role == Shorthand {
								# The list is taken out of the Dict before it grows, so it
								# has one owner and grows in place: grown while the Dict
								# still held it, it was copied at every read, quadratic in
								# a function's reads (QUADRATIC.md, entry 11).
								held = $reads.get(name) ?? []
								$reads = $reads.insert(name, [])
								$reads = $reads.insert(name, held.append(met.name))
							}
						}
						Err(KeyNotFound) => {}
					}
				}
				Err(Outside) => {
					# A function's own name: the next body is that function's.
					# A parameter may share a function's name (`draw` in
					# `emit_draw(cam, draw, ...)` beside a function `draw`), and is
					# its own function's binding, not the start of another's.
					after_it = KavaRules.starting_by(outer_stretches_list, met.index)
					next_body = outer_stretches_list.get(after_it)
					is_head = match next_body {
						Ok(body) => top_names.get(body.first) == Ok(met.name)
						Err(OutOfBounds) => False
					}
					if met.role == Bound and is_head {
						$naming = met.name
					} else if met.role == Bound and $naming != "" {
						$bound = KavaRules.inserted_at($bound, { name: $naming, binding: met.name })
					}
					if met.role == Bound and constant_tokens.contains(met.index) {
						$constants = $constants.insert(met.name, met)
						$naming = ""
					}
					if met.role == Read and function_names.contains(met.name) {
						$called = $called.append(met)
					}
				}
			}
		}
		constants = $constants
		# Each function's graph: the `const`s it reads and the functions it
		# calls, its own bindings taken out.
		var $graph = Dict.empty()
		for name in function_names.to_list() {
			own = $bound.get(name) ?? Set.empty()
			var $reached = Set.empty()
			var $callees = Set.empty()
			for read in $reads.get(name) ?? [] {
				if !own.contains(read) {
					if constants.contains(read) {
						$reached = $reached.insert(read)
					}
					if function_names.contains(read) and read != name {
						$callees = $callees.insert(read)
					}
				}
			}
			$graph = $graph.insert(name, { reached: $reached, callees: $callees })
		}
		graph = $graph
		var $memo = Dict.empty()
		for met in $called {
			following = {
				name: met.name,
				memo: $memo,
				visiting: Set.empty(),
			}
			$memo = KavaRules.constants_reached(graph, following)
			reached = $memo.get(met.name) ?? Set.empty()
			var $first = Err(NoneLater)
			for constant_name in reached.to_list() {
				match constants.get(constant_name) {
					Ok(constant) if constant.index > met.index => {
						$first = match $first {
							Ok(earlier) if earlier.index < constant.index => Ok(earlier)
							_ => Ok(constant)
						}
					}
					_ => {}
				}
			}
			match $first {
				Ok(constant) => {
					named = "`${met.name}`"
					place = "line ${constant.line.to_str()}"
					why = Str.join_with(
						[
							"${named} reads `${constant.name}`, ",
							"which is declared at ${place}; ",
							"JavaScript throws if it's read before then: ",
							"move the declaration above this call",
						],
						"",
					)
					return Err(KavaRules.fault_at(met, why))
				}
				Err(NoneLater) => {}
			}
		}
		Ok({})
	}

	## `bound` with `binding` in the Set at `name`. The Set is taken out of
	## the Dict before it grows, so it has one owner and grows in place: grown
	## while the Dict still held it, it was copied at every binding, quadratic
	## in a function's bindings (QUADRATIC.md, entry 11).
	inserted_at : Dict(Str, Set(Str)), { name : Str, binding : Str } -> Dict(Str, Set(Str))
	inserted_at = |bound, { name, binding }| {
		held = bound.get(name) ?? Set.empty()
		let_go = bound.insert(name, Set.empty())
		let_go.insert(name, held.insert(binding))
	}

	## The `const`s a function reads, directly or through the functions it
	## calls, each function's found once (`memo`); a function already being
	## followed (`visiting`, a recursion) adds nothing more.
	constants_reached : Dict(Str, { reached : Set(Str), callees : Set(Str) }),
	{
		name : Str,
		memo : Dict(Str, Set(Str)),
		visiting : Set(Str),
	} -> Dict(Str, Set(Str))
	constants_reached = |graph, { name, memo, visiting }| {
		if memo.contains(name) or visiting.contains(name) {
			return memo
		}
		node = graph.get(name) ?? { reached: Set.empty(), callees: Set.empty() }
		inside = visiting.insert(name)
		var $memo = memo
		var $reached = node.reached
		for callee in node.callees.to_list() {
			following = {
				name: callee,
				memo: $memo,
				visiting: inside,
			}
			$memo = KavaRules.constants_reached(graph, following)
			$reached = $reached.union($memo.get(callee) ?? Set.empty())
		}
		$memo.insert(name, $reached)
	}

	## The stretches no other holds, in the order they start.
	outer_stretches : List(KavaState.Stretch) -> List(KavaState.Stretch)
	outer_stretches = |stretches| {
		sorted = stretches.sort_with(
			|one, other|
				if one.first < other.first {
					Before
				} else if one.first > other.first {
					After
				} else {
					Same
				},
		)
		var $outer_stretches_list = []
		var $reach = 0
		for stretch in sorted {
			if stretch.first >= $reach {
				$outer_stretches_list = $outer_stretches_list.append(stretch)
				$reach = stretch.past
			}
		}
		$outer_stretches_list
	}

	## How many of the stretches, in the order they start, start at the
	## token `index` or before it, found by halving.
	starting_by : List(KavaState.Stretch), U64 -> U64
	starting_by = |outer_stretches_list, index| {
		var $low = 0
		var $high = outer_stretches_list.len()
		while $low < $high {
			middle = ($low + $high) // 2
			starts = match outer_stretches_list.get(middle) {
				Ok(stretch) => stretch.first
				Err(OutOfBounds) => 0
			}
			if starts <= index {
				$low = middle + 1
			} else {
				$high = middle
			}
		}
		$low
	}

	## The outer stretch that holds the token `index`.
	holder_of : List(KavaState.Stretch), U64 -> Try(KavaState.Stretch, [Outside])
	holder_of = |outer_stretches_list, index| {
		low = KavaRules.starting_by(outer_stretches_list, index)
		match outer_stretches_list.get(low.minus_saturated(1)) {
			Ok(stretch) if low > 0 and index >= stretch.first and index < stretch.past => {
				Ok(stretch)
			}
			_ => Err(Outside)
		}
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
