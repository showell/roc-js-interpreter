## This module holds the faults at a size a claim doesn't name, for the
## static cost check (KavaCostCheck.roc): a loop or a walk over an array the
## claimed function doesn't declare (`unnamed_size`), a call whose size
## reaches one (`callee_unnamed`), and the fix each names; and whether a
## loop's walk may grow while it runs (`unchanged_in_body`).

import KavaBindings
import KavaCostSize
import KavaState
import KavaCostTypes
import KavaCostSyntax
import KavaCostFloors
import KavaCostReachedArrays
import KavaCostPoints
import KavaCostFamily
import KavaCostEscape
import KavaCostGrowth
import KavaCostParameterWalks

KavaCostUnnamedSizes :: [].{

	## The fault at a loop or a walk over a size the claim doesn't name: a
	## claim's n is its own size, and `for (const y of ys)` under
	## `linear(xs.length)` runs `ys.length` times, which nothing bounds by it.
	## The walked expression (a `for ... of`'s, a loop's bound in `i < e`, a
	## walking builtin's receiver) is read by `size_roots`, and each root's
	## lineage by `reached_arrays`; one kava can't read is refused, never
	## passed. A loop of no such shape (`while`) isn't judged here.
	unnamed_size : KavaCostTypes.Judging,
	{
		point : KavaCostTypes.Point,
		costed : KavaState.Costed,
		owner : KavaCostTypes.Owner,
	} -> Try(Str, [Named])
	unnamed_size = |judging, found| {
		reader = judging.reader
		point = found.point
		size = match found.costed.claim.over {
			Over({ size: claimed, .. }) => claimed
			Constant => return Err(Named)
		}
		sized = size.text
		if KavaCostTypes.is_free(point.degree) {
			return Err(Named)
		}
		line = KavaState.token_at(reader, point.index).line.to_str()
		# A walk of a claimed difference itself: it needs no root named, and
		# its family is still held to growth and escape below.
		var $spanned = False
		(walks, said) = match point.kind {
			Trips => match KavaCostParameterWalks.loop_walks(
				judging,
				{ keyword: point.index, owner: found.owner },
			) {
				Ok(walked) => {
					# A loop from `b` up to `a` walks `a - b`, which a term of the claim names.
					$spanned = match (walked.walks, walked.floors) {
						([ceiling], [floor]) => is_claimed_difference(
							judging,
							{
								size,
								owner: found.owner,
								larger: ceiling.range,
								smaller: floor,
							},
						)
						_ => False
					}
					(walked.walks, "the loop at line ${line}")
				}
				Err(Unsized) => return Err(Named)
				Err(Unjudged) => {
					judged = "counts in a form kava can't judge"
					traced = "so kava can't trace its trips to a size the claim `${sized}` names"
					fix = "write `for (let i = 0; i < e; i++)` or `for (const x of e)`"
					return Ok("the loop at line ${line} ${judged}, ${traced}: ${fix}")
				}
				Err(Unstepped(by)) => {
					judged = "steps by `${by}`, which kava can't prove is at least 1"
					traced = "so kava can't bound its trips by the claim `${sized}`"
					required = "add `${by} >= 1` to the function's `requires`"
					fix = "${required}, `${by}` a parameter it never writes"
					return Ok("the loop at line ${line} ${judged}, ${traced}: ${fix}")
				}
				Err(Rewritten(counter)) => {
					judged = "writes its counter `${counter}` in its body"
					traced = "so kava can't bound its trips by the claim `${sized}`"
					fix = "write the counter in the loop's update alone"
					return Ok("the loop at line ${line} ${judged}, ${traced}: ${fix}")
				}
				Err(Unfloored({ floor, is_parameter, way })) => {
					(counts, wanted_count) = match way {
						From => ("counts from", "count from")
						DownTo => ("counts down to", "count down to")
					}
					judged = "${counts} `${floor}`, which kava can't prove is at least 0"
					traced = "so it can run more times than its bound"
					required = "add `0 <= ${floor}` to the function's `requires`"
					fix = if is_parameter {
						"${required}, `${floor}` a parameter it never writes"
					} else {
						# What `is_at_least_zero` takes, in its words.
						forms = Str.join_with(
							[
								"a number at least 0",
								"an array's or a string's length",
								"a parameter its `requires` bounds below",
								"the counter of a loop counting up from one of these",
								"a `+` of these",
								"a `%` whose left side is one",
								"or a local given one of these once and never written again",
							],
							", ",
						)
						"${wanted_count} what kava proves is at least 0: ${forms}"
					}
					return Ok("the loop at line ${line} ${judged}, ${traced}: ${fix}")
				}
			}
			Walked(method) => {
				(named, _) = KavaCostSyntax.receiver_text(
					reader,
					{ index: point.index, method: method },
				)
				receiver = if KavaCostPoints.is_constant_size(reader, point.index) {
					[]
				} else {
					[{ range: KavaCostSyntax.receiver_range(reader, point.index), is_array: True }]
				}
				arguments = if KavaCostPoints.walks_arguments(method) {
					KavaCostPoints.arguments_at(reader, point.index + 1)
				} else {
					[]
				}
				# `xs.slice(b, a)` copies `a - b` items, which a term of the claim names.
				$spanned = match KavaCostPoints.arguments_at(reader, point.index + 1) {
					[smaller, larger] if method == "slice" => is_claimed_difference(
						judging,
						{
							size,
							owner: found.owner,
							larger: larger.range,
							smaller: smaller.range,
						},
					)
					_ => False
				}
				(receiver.concat(arguments), "${named} at line ${line}")
			}
			Built(name) => (
				KavaCostPoints.arguments_at(reader, point.index + 1),
				"`new ${name}(...)` at line ${line}",
			)
			Spread => {
				# What a `...` walks: a rest's source (`ys` in `const [a,
				# ...rest] = ys`), or the spread's own operand.
				spread = "the spread `...` at line ${line}"
				operand = match KavaCostSyntax.rest_source(reader, point.index) {
					Ok({ span, each: True }) => {
						# A rest in a loop's head copies each item: as long as
						# an item, which no claim names when the array reaches
						# outside the function.
						text = KavaState.one_line(reader, span)
						copies = "the rest `...` at line ${line} copies each item of `${text}`"
						unnamed = "and no claim names an item's size"
						traced = "so kava can't trace it to a size the claim `${sized}` names"
						fix = "walk the items' own elements by index"
						refused = Ok("${copies}, ${unnamed}, ${traced}: ${fix}")
						roots = match KavaCostSyntax.size_roots(reader, span) {
							Ok(traced_roots) => traced_roots
							Err(Unresolved) => return refused
						}
						for root in roots {
							here = KavaState.token_at(reader, root.at)
							place = KavaBindings.place_at(
								judging.bindings,
								{ at: { line: here.line, column: here.column }, name: root.name },
							)
							match KavaCostReachedArrays.reached_arrays(
								judging.bindings,
								{
									place,
									name: root.name,
									owner: found.owner,
									element: True,
								},
							) {
								Ok([]) => {}
								_ => return refused
							}
						}
						return Err(Named)
					}
					Ok({ span, each: False }) => span
					Err(NotRest) => KavaCostSyntax.value_from(reader, point.index + 1)
				}
				([{ range: operand, is_array: True }], spread)
			}
			Calls(callee) => {
				return callee_unnamed(
					judging,
					{
						point: point,
						callee: callee,
						size: size,
						costed: found.costed,
						owner: found.owner,
					},
				)
			}
			_ => return Err(Named)
		}
		named_walks = if $spanned {
			[]
		} else {
			walks
		}
		for walk in named_walks {
			range = walk.range
			is_array = walk.is_array
			text = KavaState.one_line(reader, KavaCostSyntax.inside_parens(reader, range))
			walked = if is_array and KavaCostSize.is_word(text) {
				"`${text}.length`"
			} else if is_array {
				"the length of `${text}`"
			} else {
				"`${text}`"
			}
			looked = loose_size(
				judging,
				{
					range: range,
					lengthed: is_array,
					size,
					costed: found.costed,
					owner: found.owner,
				},
			)
			match looked {
				Err(Bounded) => {}
				Err(Unresolved(why)) => {
					traced = "kava can't trace it to a size the claim `${sized}` names"
					fix = "walk a parameter or a local by name"
					return Ok("${said} walks ${walked}${why}, so ${traced}: ${fix}")
				}
				Err(Overgrown(fault)) => {
					return Ok(
						KavaCostReachedArrays.overgrown_text({
							walks: "${said} walks ${walked}",
							fault,
							sized,
						}),
					)
				}
				Ok(loose) => {
					held = loose.held
					claimed = KavaCostTypes.claimed_degree(found.costed.claim) ?? point.degree
					word = KavaCostTypes.degree_word(claimed)
					term = size_term(held.name, loose.lengthed)
					through = if held.name == loose.root {
						""
					} else {
						holds = ", and `${loose.root}` holds `${held.name}`"
						bracket = { before: " (line ", after: ")" }
						"${holds}${source_line(held.line, bracket)}"
					}
					is_root = KavaCostSize.summed_roots(size).contains(held.name)
					unnamed = if is_root {
						"which the claim's size `${sized}` names, but not as a parameter"
					} else {
						"which the claim's size `${sized}` doesn't name"
					}
					unbounded = "${said} walks ${walked}${through}, ${unnamed}"
					claim_fix = "claim `cost ${word}(${sized} + ${term})`"
					parameters = KavaCostSyntax.parameters_of(reader, found.costed.name)
					fix = if held.is_inner_parameter {
						inner_parameter_fix(held.name)
					} else if is_root {
						unparameterized_fix(held.name)
					} else {
						"${claim_fix}${required_fix(term, { size, parameters })}"
					}
					return Ok("${unbounded}, so nothing bounds it by n: ${fix}")
				}
			}
		}
		# A loop whose walk traces to the claim may still grow it as it runs;
		# a binary search's gap is two integers, which no growth widens.
		is_for = KavaState.token_at(reader, point.index).kind == Name("for")
		if point.kind == Trips and is_for {
			growth = unchanged_in_body(
				judging,
				{
					keyword: point.index,
					walked: walks,
					owner: found.owner,
				},
			)
			traced = "so kava can't bound its trips by the claim `${sized}`"
			match growth {
				Ok({}) => {}
				Err(Grows(why)) => {
					fix = "grow a fresh array instead, and walk it after the loop"
					# `why` names the name the body uses, which may be another
					# of the walked array's family (`const [[a]] = grid`): the
					# fault names what the loop walks first, then that name.
					var $roots = []
					for walk in walks {
						match KavaCostSyntax.size_roots(reader, walk.range) {
							Ok(roots) => {
								$roots = $roots.concat(roots.map(|root| root.name))
							}
							Err(Unresolved) => {}
						}
					}
					is_walked_named = $roots.any(|root| why.starts_with("`${root}`"))
					walked_text = walks.map(|walk| "`${KavaState.one_line(reader, walk.range)}`")
					walked = Str.join_with(walked_text, " and ")
					return if is_walked_named or walked == "" {
						Ok("the loop at line ${line} walks ${why}, ${traced}: ${fix}")
					} else {
						tied = "tied to ${why}"
						Ok("the loop at line ${line} walks ${walked}, ${tied}, ${traced}: ${fix}")
					}
				}
				Err(Rebound(why)) => {
					fix = "set the bound before the loop and leave it"
					return Ok("the loop at line ${line} walks ${why}, ${traced}: ${fix}")
				}
			}
		}
		Err(Named)
	}
}

## Nothing, or why a loop's walk may grow while it runs, judged as one
## allow-list (`array_use`) over every array and holder of the walk's
## family and of the guarded parameters', inside the loop's body and in
## every declared function it reaches by a call; a number its bound is
## held in may not be written.
unchanged_in_body : KavaCostTypes.Judging,
{
	keyword : U64,
	walked : List({ range : KavaCostTypes.Span, is_array : Bool }),
	owner : KavaCostTypes.Owner,
} -> Try({}, [Grows(Str), Rebound(Str)])
unchanged_in_body = |judging, { keyword, walked, owner }| {
	reader = judging.reader
	var $seeds = Set.empty()
	var $numbers = Set.empty()
	for walk in walked {
		match KavaCostSyntax.size_roots(reader, walk.range) {
			Ok(roots) => {
				for root in roots {
					key = KavaCostSyntax.key_at(judging, root.at)
					if walk.is_array or root.lengthed {
						$seeds = $seeds.insert(key)
					} else {
						$numbers = $numbers.insert(key)
					}
					lineage = KavaCostFamily.bound_lineage(judging, key)
					$seeds = $seeds.union(lineage.family)
					$numbers = $numbers.union(lineage.numbers)
				}
			}
			Err(Unresolved) => {}
		}
	}
	family = KavaCostFamily.family_of(judging, $seeds.remove(""))
	head_past = KavaState.past_closing(reader, keyword + 1)
	found = KavaCostSyntax.first_at(
		judging.index.bodies,
		{ key: |body| body.first, target: head_past.minus_saturated(1) },
	)
	# A loop with no body of its own in the index reads nothing past its
	# head: an empty span.
	span = match judging.index.bodies.get(found) {
		Ok(body) => { first: body.first, past: body.past }
		Err(_) => { first: head_past, past: head_past }
	}
	var $parameters = []
	var $index = 0
	while $index < owner.parameters.len() {
		$parameters = $parameters.append(
			KavaBindings.key_of({ scope: owner.serial, index: $index }),
		)
		$index = $index + 1
	}
	parameters = $parameters
	walks_parameter = parameters.any(|key| family.arrays.contains(key))
	# Each other parameter the loop uses as an array, itself or through
	# a local of its family.
	others = if walks_parameter and owner.serial != 0 {
		used = used_as_arrays(judging, span)
		var $others = Set.empty()
		for key in parameters {
			own = KavaCostFamily.family_of(judging, Set.empty().insert(key))
			members = own.arrays.union(own.holders).to_list()
			is_used = members.any(|member| used.contains(member))
			if !family.arrays.contains(key) and is_used {
				$others = $others.insert(key)
			}
		}
		$others
	} else {
		Set.empty()
	}
	guarded_family = KavaCostFamily.family_of(judging, others)
	growth = {
		arrays: family.arrays,
		holders: family.holders.union(guarded_family.holders),
		numbers: $numbers.remove(""),
		guarded: guarded_family.arrays.union(guarded_family.holders),
	}
	KavaCostGrowth.growth_in(judging, { growth, span, visited: Set.empty() })?
	# The walked family may escape nowhere in the function, before, in or
	# after the loop, nor in anything it reaches.
	members = family.arrays.union(family.holders)
	escaped = KavaCostEscape.escape_in(
		judging,
		{
			members,
			walked: members,
			span: owner.span,
			visited: Set.empty(),
		},
	)
	match escaped {
		Ok({}) => Ok({})
		Err(Escapes(why)) => Err(Grows(why))
	}
}

## The names a span uses as an array: read through `.`, `?.` or `[`, or
## handed to a declared function.
used_as_arrays : KavaCostTypes.Judging, KavaCostTypes.Span -> Set(Str)
used_as_arrays = |judging, span| {
	reader = judging.reader
	kind = |at| KavaState.token_at(reader, at).kind
	var $used = Set.empty()
	var $at = span.first
	while $at < span.past {
		after = kind($at + 1)
		is_reached = after == Punct(".") or after == Punct("?.") or after == Punct("[")
		is_handed = match KavaCostSyntax.call_of_argument(judging, $at) {
			Declared(_, _) => True
			Opaque => True
			_ => False
		}
		match kind($at) {
			Name(_) if is_reached or is_handed => {
				$used = $used.insert(KavaCostSyntax.key_at(judging, $at))
			}
			_ => {}
		}
		$at = $at + 1
	}
	$used
}

## The first size an expression reaches that the claim doesn't bound,
## with the root it came through; none when every one is bounded; or,
## when the expression or a local on its way can't be traced, why.
loose_size : KavaCostTypes.Judging,
{
	range : KavaCostTypes.Span,
	lengthed : Bool,
	size : KavaCostSize.ClaimSize,
	costed : KavaState.Costed,
	owner : KavaCostTypes.Owner,
} -> Try(
	{
		root : Str,
		held : KavaCostTypes.SizeSource,
		lengthed : Bool,
	},
	[Bounded, Unresolved(Str), Overgrown(KavaCostReachedArrays.GrowthFault)],
)
loose_size = |judging, found| {
	reader = judging.reader
	claimed_words = KavaCostSize.summed_roots(found.size)
	roots = match KavaCostSyntax.size_roots(reader, found.range) {
		Ok(traced) => traced
		Err(Unresolved) => return Err(Unresolved(""))
	}
	for root in roots {
		here = KavaState.token_at(reader, root.at)
		place = KavaBindings.place_at(
			judging.bindings,
			{ at: { line: here.line, column: here.column }, name: root.name },
		)
		reached = match KavaCostReachedArrays.reached_arrays(
			judging.bindings,
			{
				place,
				name: root.name,
				owner: found.owner,
				element: False,
			},
		) {
			Ok(arrays) => arrays
			Err(Untracked(why)) => return Err(Unresolved(", and ${why}"))
			Err(Itemed(why)) => return Err(Unresolved(", and ${why}"))
			Err(Overgrown(why)) => return Err(Overgrown(why))
		}
		for held in reached {
			lengthed = found.lengthed or root.lengthed or held.lengthed
			is_loose = is_unbounded(
				reader,
				{
					held: held,
					lengthed: lengthed,
					claimed_words,
					owner: found.owner,
				},
			)
			if is_loose {
				return Ok({
					root: root.name,
					held: held,
					lengthed: lengthed,
				})
			}
		}
	}
	Err(Bounded)
}

## The fault at a call of a claimed function whose size, at this call,
## reaches an array the caller's claim doesn't name: the callee's claim
## is over its own parameters, so `total(ys)`, where `total` claims
## `linear(vs.length)`, runs `ys.length`, which the caller's n doesn't
## bound. Each parameter the callee's size names is read through its
## argument, as a walked expression is (`loose_size`); an argument kava
## can't trace is refused.
callee_unnamed : KavaCostTypes.Judging,
{
	point : KavaCostTypes.Point,
	callee : Str,
	size : KavaCostSize.ClaimSize,
	costed : KavaState.Costed,
	owner : KavaCostTypes.Owner,
} -> Try(Str, [Named])
callee_unnamed = |judging, found| {
	reader = judging.reader
	callee_sized = match KavaCostTypes.summary_of(judging, found.callee) {
		Ok(Claimed(claim)) => match claim.over {
			Over({ size, .. }) => size
			Constant => return Err(Named)
		}
		Ok(Inferred(_, _)) => return unclaimed_unnamed(judging, found)
		_ => return Err(Named)
	}
	if KavaCostTypes.is_free(found.point.degree) {
		return Err(Named)
	}
	if KavaState.token_at(reader, found.point.index + 1).kind != Punct("(") {
		line = KavaState.token_at(reader, found.point.index).line.to_str()
		handed = "`${found.callee}` at line ${line} is handed on as a value"
		unread = "so kava can't read the arguments its claim's size is given"
		return Ok("${handed}, ${unread}: call it by name")
	}
	pairing = KavaCostParameterWalks.passed_arguments(
		reader,
		{ index: found.point.index, callee: found.callee },
	)
	closed = pairing.past
	callee_words = KavaCostSize.roots(callee_sized)
	for { parameter, argument } in pairing.passed {
		is_sized = parameter != "" and callee_words.contains(parameter)
		if is_sized {
			is_length = KavaCostSize.is_length(callee_sized, parameter)
			looked = loose_size(
				judging,
				{
					range: argument,
					lengthed: is_length,
					size: found.size,
					costed: found.costed,
					owner: found.owner,
				},
			)
			match looked {
				Ok(loose) => {
					return Ok(
						callee_text(
							judging,
							{
								found: found,
								parameter: parameter,
								source: { name: loose.root, lengthed: loose.lengthed },
								held: loose.held,
								callee_sized: callee_sized,
							},
						),
					)
				}
				Err(Unresolved(why)) => {
					call = KavaState.one_line(reader, { first: found.point.index, past: closed })
					line = KavaState.token_at(reader, found.point.index).line.to_str()
					passed = KavaState.one_line(reader, argument)
					claimed = found.size.text
					traced = "kava can't trace it to a size the claim `${claimed}` names"
					passes = "`${call}` at line ${line} passes `${passed}`"
					head = "${passes} for `${parameter}`${why}"
					return Ok("${head}, so ${traced}: pass a parameter or a local by name")
				}
				Err(Overgrown(fault)) => {
					call = KavaState.one_line(reader, { first: found.point.index, past: closed })
					line = KavaState.token_at(reader, found.point.index).line.to_str()
					passed = KavaState.one_line(reader, argument)
					passes = "`${call}` at line ${line} passes `${passed}`"
					walks = "${passes} for `${parameter}`"
					return Ok(
						KavaCostReachedArrays.overgrown_text({
							walks,
							fault,
							sized: found.size.text,
						}),
					)
				}
				Err(Bounded) => {}
			}
		}
	}
	Err(Named)
}

## The fault at a call of an unclaimed function that walks, through the
## arguments it is given, a size the caller's claim doesn't name, or
## one kava can't trace (`h(ys)` under `linear(xs.length)`, where `h`
## walks its parameter): its walks are read once, in its parameters'
## terms (ParameterWalks), and each is the argument's size here.
unclaimed_unnamed : KavaCostTypes.Judging,
{
	point : KavaCostTypes.Point,
	callee : Str,
	size : KavaCostSize.ClaimSize,
	costed : KavaState.Costed,
	owner : KavaCostTypes.Owner,
} -> Try(Str, [Named])
unclaimed_unnamed = |judging, found| {
	reader = judging.reader
	line = KavaState.token_at(reader, found.point.index).line.to_str()
	reached = "`${found.callee}` at line ${line}, which has no cost claim"
	walks = match KavaCostParameterWalks.call_walks(
		judging,
		{ point: found.point, callee: found.callee },
	) {
		Ok(passed) => passed
		Err(Unbounded(why)) => {
			return Ok("${reached}, can't be bounded by the claim `${found.size.text}`: ${why}")
		}
	}
	for walk in walks {
		passed = KavaState.one_line(reader, walk.range)
		looked = loose_size(
			judging,
			{
				range: walk.range,
				lengthed: walk.is_array,
				size: found.size,
				costed: found.costed,
				owner: found.owner,
			},
		)
		head = "${reached}, walks `${passed}`"
		match looked {
			Err(Bounded) => {}
			Err(Unresolved(why)) => {
				traced = "kava can't trace it to a size the claim `${found.size.text}` names"
				return Ok("${head}${why}, so ${traced}: pass a parameter or a local by name")
			}
			Err(Overgrown(fault)) => {
				return Ok(
					KavaCostReachedArrays.overgrown_text({
						walks: head,
						fault,
						sized: found.size.text,
					}),
				)
			}
			Ok(loose) => {
				held = loose.held
				term = size_term(held.name, loose.lengthed)
				named = "which the claim's size `${found.size.text}` doesn't name"
				unnamed = "its size `${term}`, ${named}"
				claimed = KavaCostTypes.claimed_degree(found.costed.claim) ?? found.point.degree
				word = KavaCostTypes.degree_word(claimed)
				parameters = KavaCostSyntax.parameters_of(reader, found.costed.name)
				fix = if held.is_inner_parameter {
					inner_parameter_fix(held.name)
				} else if KavaCostSize.summed_roots(found.size).contains(held.name) {
					unparameterized_fix(held.name)
				} else {
					claim_fix = "claim `cost ${word}(${found.size.text} + ${term})`"
					required = required_fix(term, { size: found.size, parameters })
					"${claim_fix}${required}"
				}
				return Ok("${head}, ${unnamed}, so nothing bounds it by n: ${fix}")
			}
		}
	}
	Err(Named)
}

## The fault `callee_unnamed` finds: the call, the size it walks at this
## call, the local that reaches it if any, and the sum to claim.
callee_text : KavaCostTypes.Judging,
{
	found : {
		point : KavaCostTypes.Point,
		callee : Str,
		size : KavaCostSize.ClaimSize,
		costed : KavaState.Costed,
		owner : KavaCostTypes.Owner,
	},
	parameter : Str,
	source : { name : Str, lengthed : Bool },
	held : KavaCostTypes.SizeSource,
	callee_sized : KavaCostSize.ClaimSize,
} -> Str
callee_text = |judging, { found, parameter, source, held, callee_sized }| {
	reader = judging.reader
	is_length = KavaCostSize.is_length(callee_sized, parameter)
	lengthed = held.lengthed or source.lengthed or is_length
	term = size_term(held.name, lengthed)
	closed = KavaState.past_closing(reader, found.point.index + 1)
	call = KavaState.one_line(reader, { first: found.point.index, past: closed })
	line = KavaState.token_at(reader, found.point.index).line.to_str()
	held_line = source_line(held.line, { before: ", line ", after: "" })
	through = if held.name == source.name {
		""
	} else {
		" (`${source.name}` holds `${held.name}`${held_line})"
	}
	theirs = size_term(parameter, is_length)
	claimed = KavaCostTypes.claimed_degree(found.costed.claim) ?? found.point.degree
	word = KavaCostTypes.degree_word(claimed)
	called = "`${call}` at line ${line} walks `${term}`"
	walks = "${called}, its claim's `${theirs}` at this call${through}"
	unnamed = "which the claim's size `${found.size.text}` doesn't name"
	claim_fix = "claim `cost ${word}(${found.size.text} + ${term})`"
	parameters = KavaCostSyntax.parameters_of(reader, found.costed.name)
	required = required_fix(term, { size: found.size, parameters })
	fix = if held.is_inner_parameter {
		inner_parameter_fix(held.name)
	} else if KavaCostSize.summed_roots(found.size).contains(held.name) {
		unparameterized_fix(held.name)
	} else {
		"${claim_fix}${required}"
	}
	"${walks}, ${unnamed}, so nothing bounds it by n: ${fix}"
}

## The words for a size a nested function's parameter holds (a
## callback's item, `grid.forEach((row) => ...)`'s `row`): a claim names
## only the claimed function's parameters, so no term of one can bound
## it, and none is suggested.
inner_parameter_fix : Str -> Str
inner_parameter_fix = |name| {
	nested = "`${name}` is a parameter of a function nested in this one"
	"${nested}, which no claim term can name: a claim names its own function's parameters alone"
}

## The fix for a walk of a variable that shares a name of the claim's
## size but is no parameter of the function (one a nested function or a
## block declares): the claim's name bounds the parameter alone, so the
## fix is to pass the walked value in.
unparameterized_fix : Str -> Str
unparameterized_fix = |name| {
	bound = "the claim's `${name}` bounds only a parameter of the function"
	array = "`${name}: T[]` for an array of T"
	typed = "by what it holds, ${array}, `${name}: string` or `${name}: i64`"
	"${bound}: pass `${name}` as a typed parameter, typed ${typed}, and claim it there"
}

## The second fix for a size a `requires` could bound
## (`is_required_below`): a parameter's word, under a claim of one word
## or one length; else none.
required_fix : Str, { size : KavaCostSize.ClaimSize, parameters : List(Str) } -> Str
required_fix = |term, { size, parameters }| {
	if parameters.contains(term) and KavaCostSize.is_one_atom(size) {
		", or bound it in the function's `requires`, `${term} <= ${size.text}`"
	} else {
		""
	}
}

## Whether a size the lineage reaches is unbounded by the claim: its
## array is no parameter of the claimed function named by a root of the
## claim's size, and no proved `requires` bounds it (`is_required_below`).
is_unbounded : KavaState.State,
{
	held : KavaCostTypes.SizeSource,
	lengthed : Bool,
	claimed_words : List(Str),
	owner : KavaCostTypes.Owner,
} -> Bool
is_unbounded = |reader, found| {
	held = found.held
	is_named = held.is_parameter and found.claimed_words.contains(held.name)
	is_bounded = held.is_parameter and !held.is_written and !found.lengthed
	is_required = is_bounded and is_required_below(
		reader,
		{
			name: held.name,
			claimed_words: found.claimed_words,
			owner: found.owner,
		},
	)
	!is_named and !is_required
}

## Whether the claimed function's own `requires` bounds a parameter the
## body never writes by a root of its claim's size: a conjunct `k <= b`,
## `k < b`, `b >= k` or `b > k`, `b` a root of the claim (`n`) or its
## length (`xs.length`), in a clause with no `||`. KavaContracts proves
## each `requires` at every call, and both the claim's size and the
## clause are read at the function's entry, so the bound holds wherever
## `k` keeps its entry value. The clause is the function's own, found by
## its tree place, never a nested function's of the same name. A length
## isn't bounded this way: a body may grow its array.
is_required_below : KavaState.State,
{
	name : Str,
	claimed_words : List(Str),
	owner : KavaCostTypes.Owner,
} -> Bool
is_required_below = |reader, found| {
	name = found.name
	is_claimed = |text| {
		root = match text.split_first(".length") {
			Ok({ before, after: "" }) => before
			_ => text
		}
		KavaCostSize.is_word(root) and found.claimed_words.contains(root)
	}
	is_below = |conjunct| {
		at_most = match conjunct.split_first("<=") {
			Ok({ before, after }) => before == name and is_claimed(after)
			Err(_) => False
		}
		at_least = match conjunct.split_first(">=") {
			Ok({ before, after }) => after == name and is_claimed(before)
			Err(_) => False
		}
		under = match conjunct.split_first("<") {
			Ok({ before, after }) => before == name and is_claimed(after)
			Err(_) => False
		}
		over = match conjunct.split_first(">") {
			Ok({ before, after }) => after == name and is_claimed(before)
			Err(_) => False
		}
		at_most or at_least or under or over
	}
	KavaCostFloors.own_conjuncts(reader, found.owner).any(is_below)
}

## A size as a claim writes it: an array's length, or a bound's name.
size_term : Str, Bool -> Str
size_term = |name, lengthed|
	if lengthed {
		"${name}.length"
	} else {
		name
	}

## A reached array's line as a fault says it, between `before` and
## `after`; nothing for the name itself, which needs no line.
source_line : KavaCostTypes.SourceLine, { before : Str, after : Str } -> Str
source_line = |reached, { before, after }| match reached {
	Itself => ""
	DeclaredAt(line) => "${before}${line.to_str()}${after}"
}

## Whether two spans are a term `a - b` of a claim's size: each the
## claimed function's own parameter (or its `.length`) by its binding,
## never a local that shares the name.
is_claimed_difference : KavaCostTypes.Judging,
{
	size : KavaCostSize.ClaimSize,
	owner : KavaCostTypes.Owner,
	larger : KavaCostTypes.Span,
	smaller : KavaCostTypes.Span,
} -> Bool
is_claimed_difference = |judging, { size, owner, larger, smaller }| {
	size.terms.any(
		|term| match term {
			Difference(difference) => {
				larger_term = KavaCostSize.atom_text(difference.larger)
				is_larger = is_own_term(judging, { owner, range: larger, term: larger_term })
				is_larger and is_own_term(
					judging,
					{ owner, range: smaller, term: difference.smaller },
				)
			}
			Plain(_) => False
		},
	)
}

## Whether a span is written as a claim's term, `n` or `xs.length`, and
## its name is the claimed function's own parameter by its binding.
is_own_term : KavaCostTypes.Judging,
{
	owner : KavaCostTypes.Owner,
	range : KavaCostTypes.Span,
	term : Str,
} -> Bool
is_own_term = |judging, { owner, range, term }| {
	reader = judging.reader
	inner = KavaCostSyntax.inside_parens(reader, range)
	text = KavaCostSize.without_spaces(KavaState.one_line(reader, inner))
	if inner.past <= inner.first or text != term or owner.serial == 0 {
		return False
	}
	here = KavaState.token_at(reader, inner.first)
	placed = { line: here.line, column: here.column }
	match (here.kind, KavaBindings.place_at(judging.bindings, { at: placed, name: "" })) {
		(Name(word), Bound(variable)) => {
			is_own = variable.scope == owner.serial
			match owner.parameters.get(variable.index) {
				Ok(parameter) => is_own and parameter == word
				Err(OutOfBounds) => False
			}
		}
		_ => False
	}
}
