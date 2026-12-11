## This module holds the walk of the ownership rules (KavaOwnership.roc)
## over the program's tree: each statement, pattern, function and
## expression in turn, with the state of every variable it can reach. Its
## functions call each other, so they stay in one module.
import js.Ast
import js.Lexer
import KavaOwnershipTypes
import KavaOwnershipPaths
import KavaOwnershipNames
import KavaOwnershipHolds
import KavaOwnershipHandlings
import KavaOwnershipScopes

KavaOwnershipWalk :: [].{

	block : {
		code : Ast.Block,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Out, Lexer.Fault)
	block = |{ code, flow }| match code.scoping {
		Scoped(_) => {
			entered = KavaOwnershipScopes.scope_entered(flow)
			out = KavaOwnershipWalk.statements({ codes: code.statements, flow: entered.flow })?
			Ok(KavaOwnershipPaths.prune_out(out, entered.serial))
		}
		Unscoped => KavaOwnershipWalk.statements({ codes: code.statements, flow })
	}

	## The statements in order, the scope's owned names and functions met
	## first (a function declaration is hoisted, and a closure in it may take
	## an owned name declared after it).
	statements : {
		codes : List(Ast.Statement),
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Out, Lexer.Fault)
	statements = |{ codes, flow }| {
		# The walk is read before the statements are, so nothing keeps the
		# flow given alive while its gathered lists grow (QUADRATIC.md,
		# entry 11).
		outer_walk = flow.walk
		var $flow = KavaOwnershipScopes.hoisted_flow({ codes, flow })?
		var $jumps = []
		for each in codes {
			out = KavaOwnershipWalk.statement({ code: each, flow: $flow })?
			$jumps = List.concat($jumps, out.jumps)
			match KavaOwnershipPaths.next_flow(out, outer_walk) {
				Reached(next) => {
					$flow = next
				}
				Unreached => {
					return Ok({
						falls: Ends,
						jumps: $jumps,
						gathered: out.gathered,
					})
				}
			}
		}
		Ok({
			falls: Falls($flow.path),
			jumps: $jumps,
			gathered: $flow.gathered,
		})
	}

	statement : {
		code : Ast.Statement,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Out, Lexer.Fault)
	statement = |{ code, flow }| match code {
		Expression(tree) => {
			read = KavaOwnershipWalk.expression({ code: tree, handling: Lent, flow })?
			Ok(KavaOwnershipPaths.falling(read))
		}
		Declare(_, declarators) => {
			var $flow = flow
			for declarator in declarators {
				$flow = match declarator.init {
					Initialized(tree) => KavaOwnershipWalk.expression({
						code: tree,
						handling: Moved,
						flow: $flow,
					})?
					Uninitialized => $flow
				}
				$flow = KavaOwnershipWalk.pattern_declared({
					code: declarator.pattern,
					flow: $flow,
				})?
			}
			Ok(KavaOwnershipPaths.falling($flow))
		}
		FunctionDeclaration(definition, _) => {
			made = KavaOwnershipWalk.function_made({
				code: definition.unbox(),
				flow,
				lent_items: NoItems,
			})?
			Ok(KavaOwnershipPaths.falling(made))
		}
		If(test, yes, no) => {
			tested = KavaOwnershipWalk.expression({ code: test, handling: Test, flow })?
			yes_out = KavaOwnershipWalk.statement({ code: yes, flow: tested })?
			no_flow = { ..tested, gathered: yes_out.gathered }
			no_out = KavaOwnershipWalk.statement({ code: no, flow: no_flow })?
			paths = List.concat(
				KavaOwnershipPaths.falls_paths(yes_out),
				KavaOwnershipPaths.falls_paths(no_out),
			)
			Ok({
				falls: KavaOwnershipPaths.join_falls(paths),
				jumps: List.concat(yes_out.jumps, no_out.jumps),
				gathered: no_out.gathered,
			})
		}
		While(loop) => KavaOwnershipWalk.while_statement({ code: loop, flow })
		For(loop) => KavaOwnershipWalk.stepped_loop_out({ code: loop, flow })
		ForOf(loop) => KavaOwnershipWalk.item_loop_out({ code: loop, flow })
		BlockStatement(tree_block) => KavaOwnershipWalk.block({ code: tree_block, flow })
		Return(tree) => {
			given = KavaOwnershipWalk.expression({ code: tree, handling: Moved, flow })?
			Ok({ falls: Ends, jumps: [], gathered: given.gathered })
		}
		Throw(tree, _) => {
			given = KavaOwnershipWalk.expression({ code: tree, handling: Moved, flow })?
			Ok({ falls: Ends, jumps: [], gathered: given.gathered })
		}
		Try(tried) => KavaOwnershipWalk.try_statement({ code: tried, flow })
		Switch(switch) => KavaOwnershipWalk.switch_statement({ code: switch, flow })
		Break(label) => {
			jump = {
				kind: Breaks,
				label: label,
				path: flow.path,
			}
			Ok({
				falls: Ends,
				jumps: [jump],
				gathered: flow.gathered,
			})
		}
		Continue(label) => {
			jump = {
				kind: Continues,
				label: label,
				path: flow.path,
			}
			Ok({
				falls: Ends,
				jumps: [jump],
				gathered: flow.gathered,
			})
		}
		Labelled(label, body) => {
			out = KavaOwnershipWalk.statement({ code: body, flow })?
			is_mine = |jump| jump.kind == Breaks and jump.label == Named(label)
			mine = out.jumps.keep_if(is_mine).map(|jump| jump.path)
			Ok({
				falls: KavaOwnershipPaths.join_falls(
					List.concat(KavaOwnershipPaths.falls_paths(out), mine),
				),
				jumps: out.jumps.drop_if(is_mine),
				gathered: out.gathered,
			})
		}
		Empty => Ok(KavaOwnershipPaths.falling(flow))
	}

	while_statement : {
		code : Ast.WhileLoop,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Out, Lexer.Fault)
	while_statement = |{ code, flow }| {
		labels = code.labels
		pass = |head| match code.order {
			TestFirst => {
				tested = KavaOwnershipWalk.expression({
					code: code.test,
					handling: Test,
					flow: head,
				})?
				out = KavaOwnershipWalk.statement({ code: code.body, flow: tested })?
				Ok({
					leaving_paths: [tested.path],
					back_paths: KavaOwnershipPaths.falls_paths(out),
					out: out,
				})
			}
			TestAfter => {
				out = KavaOwnershipWalk.statement({ code: code.body, flow: head })?
				reached = KavaOwnershipPaths.falls_paths(out).concat(
					KavaOwnershipPaths.continue_paths(labels, out.jumps),
				)
				match KavaOwnershipPaths.join_falls(reached) {
					Falls(path) => {
						before_test = { ..head, path: path, gathered: out.gathered }
						tested = KavaOwnershipWalk.expression({
							code: code.test,
							handling: Test,
							flow: before_test,
						})?
						kept = {
							..out,
							jumps: KavaOwnershipPaths.jumps_kept(labels, out.jumps),
							gathered: tested.gathered,
						}
						Ok({
							leaving_paths: [tested.path],
							back_paths: [tested.path],
							out: kept,
						})
					}
					Ends => Ok({ leaving_paths: [], back_paths: [], out: out })
				}
			}
		}
		KavaOwnershipPaths.loop_out({ entry_flow: flow, labels, pass })
	}

	stepped_loop_out : {
		code : Ast.ForLoop,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Out, Lexer.Fault)
	stepped_loop_out = |{ code, flow }| {
		entered = KavaOwnershipScopes.scope_entered(flow)
		labels = code.labels
		started = KavaOwnershipWalk.statement({ code: code.init, flow: entered.flow })?
		begun = match KavaOwnershipPaths.next_flow(started, entered.flow.walk) {
			Reached(next) => next
			Unreached => return Ok(KavaOwnershipPaths.prune_out(started, entered.serial))
		}
		pass = |head| {
			tested = match code.test {
				Tested(tree) => KavaOwnershipWalk.expression({
					code: tree,
					handling: Test,
					flow: head,
				})?
				Always => head
			}
			body = KavaOwnershipWalk.statement({ code: code.body, flow: tested })?
			reached = KavaOwnershipPaths.falls_paths(body).concat(
				KavaOwnershipPaths.continue_paths(labels, body.jumps),
			)
			leaving = match code.test {
				Tested(_) => [tested.path]
				Always => []
			}
			kept_jumps = KavaOwnershipPaths.jumps_kept(labels, body.jumps)
			match KavaOwnershipPaths.join_falls(reached) {
				Falls(path) => {
					before_step = { ..head, path: path, gathered: body.gathered }
					stepped = match code.update {
						Updated(tree) => KavaOwnershipWalk.expression({
							code: tree,
							handling: Lent,
							flow: before_step,
						})?
						NoUpdate => before_step
					}
					kept = { ..body, jumps: kept_jumps, gathered: stepped.gathered }
					Ok({
						leaving_paths: leaving,
						back_paths: [stepped.path],
						out: kept,
					})
				}
				Ends => Ok({
					leaving_paths: leaving,
					back_paths: [],
					out: { ..body, jumps: kept_jumps },
				})
			}
		}
		out = KavaOwnershipPaths.loop_out({ entry_flow: begun, labels, pass })?
		Ok(KavaOwnershipPaths.prune_out(out, entered.serial))
	}

	item_loop_out : {
		code : Ast.ForOfLoop,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Out, Lexer.Fault)
	item_loop_out = |{ code, flow }| {
		walked = KavaOwnershipWalk.expression({ code: code.iterable, handling: Lent, flow })?
		entered = KavaOwnershipScopes.scope_entered(walked)
		# A held container's items are lent to the loop, each name bound.
		items = match KavaOwnershipHolds.held_of(code.iterable, flow) {
			Ok(held) if !KavaOwnershipHolds.are_items_values(held.shape) => Items({
				numbers: [],
				container: { name: held.root.name, variable: held.root.variable },
				shape: KavaOwnershipHolds.reached_shape(held.shape, Item),
			})
			_ => NoItems
		}
		pass = |head| {
			declared = KavaOwnershipWalk.pattern_declared({ code: code.pattern, flow: head })?
			bound = match items {
				Items(lent) => KavaOwnershipScopes.items_declared(
					{
						code: code.pattern,
						container: lent.container,
						shape: lent.shape,
					},
					declared,
				)
				NoItems => declared
			}
			body = KavaOwnershipWalk.statement({ code: code.body, flow: bound })?
			Ok({
				leaving_paths: [head.path],
				back_paths: KavaOwnershipPaths.falls_paths(body),
				out: body,
			})
		}
		out = KavaOwnershipPaths.loop_out({ entry_flow: entered.flow, labels: code.labels, pass })?
		Ok(KavaOwnershipPaths.prune_out(out, entered.serial))
	}

	try_statement : {
		code : Ast.TryStatement,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Out, Lexer.Fault)
	try_statement = |{ code, flow }| {
		tried = KavaOwnershipWalk.block({ code: code.block, flow })?
		caught = KavaOwnershipPaths.caught_path({ tried, flow })
		handled = match code.handler {
			Caught(clause) => {
				caught_flow = { ..flow, path: caught, gathered: tried.gathered }
				out = match clause.parameter {
					Bound(bound) => {
						entered = KavaOwnershipScopes.scope_entered(caught_flow)
						given = KavaOwnershipWalk.pattern_declared({
							code: bound,
							flow: entered.flow,
						})?
						inside = KavaOwnershipWalk.block({ code: clause.body, flow: given })?
						KavaOwnershipPaths.prune_out(inside, entered.serial)
					}
					Unbound => KavaOwnershipWalk.block({ code: clause.body, flow: caught_flow })?
				}
				paths = List.concat(
					KavaOwnershipPaths.falls_paths(tried),
					KavaOwnershipPaths.falls_paths(out),
				)
				{
					falls: KavaOwnershipPaths.join_falls(paths),
					jumps: List.concat(tried.jumps, out.jumps),
					gathered: out.gathered,
				}
			}
			Uncaught => tried
		}
		match code.finalizer {
			Finally(final_block) => {
				jumped = handled.jumps.map(|jump| jump.path)
				every = KavaOwnershipPaths.falls_paths(handled).concat(jumped)
				start = {
					..flow,
					path: KavaOwnershipPaths.join_all(caught, every),
					gathered: handled.gathered,
				}
				final_out = KavaOwnershipWalk.block({ code: final_block, flow: start })?
				falls = match (handled.falls, final_out.falls) {
					(Falls(_), Falls(path)) => Falls(path)
					_ => Ends
				}
				jumps = List.concat(handled.jumps, final_out.jumps)
				Ok({
					falls: falls,
					jumps: jumps,
					gathered: final_out.gathered,
				})
			}
			NoFinally => Ok(handled)
		}
	}

	switch_statement : {
		code : Ast.SwitchStatement,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Out, Lexer.Fault)
	switch_statement = |{ code, flow }| {
		compared = KavaOwnershipWalk.expression({ code: code.discriminant, handling: Lent, flow })?
		(start, serial) = match code.scoping {
			Scoped(_) => {
				entered = KavaOwnershipScopes.scope_entered(compared)
				(entered.flow, Ok(entered.serial))
			}
			Unscoped => (compared, Err(Unscoped))
		}
		var $tests = start
		for each in code.cases {
			match each.test {
				Matches(tree) => {
					$tests = KavaOwnershipWalk.expression({
						code: tree,
						handling: Lent,
						flow: $tests,
					})?
				}
				Otherwise => {}
			}
		}
		var $falling = []
		var $jumps = []
		var $gathered = $tests.gathered
		for each in code.cases {
			entry = KavaOwnershipPaths.join_all($tests.path, $falling)
			out = KavaOwnershipWalk.statements({
				codes: each.statements,
				flow: { ..$tests, path: entry, gathered: $gathered },
			})?
			$falling = KavaOwnershipPaths.falls_paths(out)
			$jumps = List.concat($jumps, out.jumps)
			$gathered = out.gathered
		}
		is_default = |each| match each.test {
			Otherwise => True
			Matches(_) => False
		}
		is_mine = |jump| jump.kind == Breaks and jump.label == Unlabelled
		leaving = List.concat($falling, $jumps.keep_if(is_mine).map(|jump| jump.path))
		all_leaving = if code.cases.any(is_default) {
			leaving
		} else {
			leaving.append($tests.path)
		}
		out = {
			falls: KavaOwnershipPaths.join_falls(all_leaving),
			jumps: $jumps.drop_if(is_mine),
			gathered: $gathered,
		}
		match serial {
			Ok(number) => Ok(KavaOwnershipPaths.prune_out(out, number))
			Err(Unscoped) => Ok(out)
		}
	}

	## A pattern's names declared: each live, with no assignment's checks.
	pattern_declared : {
		code : Ast.Pattern,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	pattern_declared = |{ code, flow }| {
		walk = flow.walk
		bound = KavaOwnershipWalk.pattern_bound({
			code,
			flow: { ..flow, walk: { ..walk, declaring: True } },
		})?
		Ok({ ..bound, walk: walk })
	}

	## A pattern's names given values: each live again, or refused when it
	## can't take one.
	pattern_bound : {
		code : Ast.Pattern,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	pattern_bound = |{ code, flow }| match code {
		Leaf(ToName(name, slot, at)) =>
			if flow.walk.declaring {
				match KavaOwnershipNames.variable_of(flow.walk, slot) {
					Ok(variable) => Ok(
						KavaOwnershipPaths.with_path(
							flow,
							KavaOwnershipPaths.renew(flow.path, variable),
						),
					)
					Err(Unplaced) => Ok(flow)
				}
			} else {
				KavaOwnershipNames.name_assigned({ name, slot, at }, flow)
			}
		Leaf(ToMember(object, _)) => KavaOwnershipWalk.expression({
			code: object,
			handling: Lent,
			flow,
		})
		Leaf(ToIndex(object, key)) => {
			read = KavaOwnershipWalk.expression({ code: object, handling: Lent, flow })?
			KavaOwnershipWalk.expression({
				code: key,
				handling: Lent,
				flow: read,
			})
		}
		ArrayPattern(items, rest) => {
			var $flow = flow
			for item in items {
				match item {
					Item(inner, default) => {
						$flow = KavaOwnershipWalk.default_walked({ code: default, flow: $flow })?
						$flow = KavaOwnershipWalk.pattern_bound({ code: inner, flow: $flow })?
					}
					Hole => {}
				}
			}
			KavaOwnershipWalk.rest_bound({ code: rest, flow: $flow })
		}
		ObjectPattern(properties, rest) => {
			var $flow = flow
			for property in properties {
				$flow = KavaOwnershipWalk.default_walked({ code: property.default, flow: $flow })?
				$flow = KavaOwnershipWalk.pattern_bound({ code: property.pattern, flow: $flow })?
			}
			KavaOwnershipWalk.rest_bound({ code: rest, flow: $flow })
		}
	}

	default_walked : {
		code : Ast.Default,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	default_walked = |{ code, flow }| match code {
		Defaulted(tree) => KavaOwnershipWalk.expression({ code: tree, handling: Moved, flow })
		NoDefault => Ok(flow)
	}

	rest_bound : {
		code : Ast.Rest,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	rest_bound = |{ code, flow }| match code {
		RestOf(inner) => KavaOwnershipWalk.pattern_bound({ code: inner, flow })
		NoRest => Ok(flow)
	}

	## A function made here: its body judged in a walk of its own, and each
	## owned variable it captures taken by it, spent here.
	function_made : {
		code : Ast.FunctionDefinition,
		flow : KavaOwnershipTypes.Flow,
		lent_items : KavaOwnershipTypes.Items,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	function_made = |{ code, flow, lent_items: visited }| {
		# What the function's end puts back is read before its body is
		# walked, and the flow given is not read after, so nothing keeps it
		# alive while the body's gathered lists grow (QUADRATIC.md, entry 11).
		outer_path = flow.path
		outer_walk = flow.walk
		is_here = |fact| KavaOwnershipTypes.is_place(
			code.at,
			{ line: fact.line, column: fact.column },
		)
		matched_fact = outer_walk.facts.parameters.find_first(is_here)
		# The scope entered is taken apart, so what it gathered has one owner.
		{ flow: entered_flow, serial } = KavaOwnershipScopes.scope_entered(flow)
		{ path: _, gathered, walk: entered_walk } = entered_flow
		outer_captured = gathered.captured
		before_matched = gathered.matched
		# The gathered record lets go of its `matched` before it grows, so
		# the list has one owner and grows in place.
		emptied = { ..gathered, captured: [], matched: [] }
		(holds, shapes, matched) = match matched_fact {
			Ok(fact) => (
				fact.holds,
				fact.shapes,
				before_matched.append({ line: fact.line, column: fact.column }),
			)
			Err(NotFound) => ([], [], before_matched)
		}
		tracking = {
			definition: code,
			holds,
			shapes,
			serial,
			lent_items: visited,
		}
		path = KavaOwnershipScopes.parameters_tracked(tracking, outer_path)
		inside = {
			path: path,
			gathered: { ..emptied, matched: matched },
			walk: { ..entered_walk, function: serial },
		}
		bound = match code.binding {
			Plain => inside
			Patterned({ items, rest }) => {
				var $flow = inside
				# A parameter's own default is refused before these rules run
				# (KavaRules.defaults_held); its pattern's defaults are walked
				# with the pattern.
				for item in items {
					$flow = KavaOwnershipWalk.pattern_declared({ code: item.pattern, flow: $flow })?
				}
				match rest {
					RestOf(inner) => KavaOwnershipWalk.pattern_declared({
						code: inner,
						flow: $flow,
					})?
					NoRest => $flow
				}
			}
		}
		out = KavaOwnershipWalk.statements({ codes: code.statements, flow: bound })?
		var $after = {
			path: outer_path,
			gathered: out.gathered,
			walk: outer_walk,
		}
		var $still = outer_captured
		for variable in out.gathered.captured {
			match KavaOwnershipPaths.tracked_of(outer_path, variable) {
				Ok(tracked) if tracked.owner == outer_walk.function => {
					match KavaOwnershipNames.spent_why(tracked.name, tracked.status) {
						Ok({}) => {}
						Err(why) => {
							return Err(
								KavaOwnershipNames.fault_at(
									code.at,
									"${why}, and the closure here would take it",
								),
							)
						}
					}
					$after = KavaOwnershipPaths.spend($after, { tracked, line: code.at.line })
				}
				_ => if !$still.contains(variable) {
					$still = $still.append(variable)
				}
			}
		}
		Ok({ ..$after, gathered: { ..$after.gathered, captured: $still } })
	}

	expressions : {
		codes : List(Ast.Expression),
		handling : KavaOwnershipTypes.Handling,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	expressions = |{ codes, handling, flow }| {
		var $flow = flow
		for tree in codes {
			$flow = KavaOwnershipWalk.expression({ code: tree, handling, flow: $flow })?
		}
		Ok($flow)
	}

	## Two operands read in turn, each in its handling.
	operands : {
		code : (Ast.Expression, Ast.Expression),
		handlings : (KavaOwnershipTypes.Handling, KavaOwnershipTypes.Handling),
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	operands = |{ code, handlings, flow }| {
		(left, right) = code
		(left_handling, right_handling) = handlings
		read = KavaOwnershipWalk.expression({ code: left, handling: left_handling, flow })?
		KavaOwnershipWalk.expression({
			code: right,
			handling: right_handling,
			flow: read,
		})
	}

	## A spread walked: refused when it would copy a held container's items
	## that aren't values.
	spread_walked : {
		code : Ast.Expression,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	spread_walked = |{ code, flow }| {
		match KavaOwnershipHolds.held_of(code, flow) {
			Ok(held) if !KavaOwnershipHolds.are_items_values(held.shape) => {
				at = KavaOwnershipHolds.reach_start(code)
				name = held.root.name
				copies = "`...${name}` copies `${name}`'s items into another value"
				shares = "${copies}, which would share them"
				fix = "hand `${name}` over whole, or take each item out (`${name}.take(...)`)"
				return Err(KavaOwnershipNames.fault_at(at, "${shares}: ${fix}"))
			}
			_ => {}
		}
		KavaOwnershipWalk.expression({ code, handling: Lent, flow })
	}

	## An expression walked, the value it gives in its handling: refused when
	## it would keep what it reaches in a held variable.
	expression : {
		code : Ast.Expression,
		handling : KavaOwnershipTypes.Handling,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	expression = |{ code, handling, flow }| {
		keeps = handling == Kept or handling == Moved or handling == Handed
		if keeps {
			match KavaOwnershipHolds.part_of(code, flow) {
				Ok(part) => {
					at = KavaOwnershipHolds.reach_start(code)
					why = KavaOwnershipHolds.part_kept(part.reached.root, part.reach)
					return Err(KavaOwnershipNames.fault_at(at, why))
				}
				Err(NotPart) => {}
			}
		}
		KavaOwnershipWalk.expression_walked({ code, handling, flow })
	}

	expression_walked : {
		code : Ast.Expression,
		handling : KavaOwnershipTypes.Handling,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	expression_walked = |{ code, handling, flow }| match code {
		Name(name, slot, at) => {
			# `o.k = own v` and `let t = own v` hand `v` over.
			is_handed = handling == Moved and KavaOwnershipNames.argument_hold(
				flow.walk,
				at,
			) == Owned
			given = if is_handed {
				Handed
			} else {
				handling
			}
			KavaOwnershipNames.name_used({ name, slot, at, handling: given }, flow)
		}
		Template(texts, parts, _) => {
			part_handling = if texts.any(|text| !text.is_empty()) {
				Lent
			} else {
				Kept
			}
			KavaOwnershipWalk.expressions({ codes: parts, handling: part_handling, flow })
		}
		ArrayLit(items, _) => KavaOwnershipWalk.elements({ codes: items, handling: Moved, flow })
		ObjectLit(parts) => {
			var $flow = flow
			for part in parts {
				match part {
					Field({ key: "take", value: Function(definition) }) => {
						reserved = "`take` is kava's: it moves an item out of a Map or an Array"
						why = "${reserved}, so a method can't be named `take`: name it otherwise"
						return Err(KavaOwnershipNames.fault_at(definition.unbox().at, why))
					}
					_ => {}
				}
				$flow = match part {
					Field(property) => KavaOwnershipWalk.expression({
						code: property.value,
						handling: Moved,
						flow: $flow,
					})?
					Spread(spread, _) => KavaOwnershipWalk.spread_walked({
						code: spread,
						flow: $flow,
					})?
				}
			}
			Ok($flow)
		}
		Unary(_, operand, _) => KavaOwnershipWalk.expression({
			code: operand,
			handling: Lent,
			flow,
		})
		Binary(Add, left, right, _) => {
			# A sum is never an object, so an item that isn't a value (an
			# array, a record) is only read by it.
			is_read = |operand| match KavaOwnershipHolds.part_of(operand, flow) {
				Ok(_) => True
				Err(_) => False
			}
			left_handling = if KavaOwnershipHandlings.is_lengthening(right) or is_read(left) {
				Lent
			} else {
				Kept
			}
			right_handling = if KavaOwnershipHandlings.is_lengthening(left) or is_read(right) {
				Lent
			} else {
				Kept
			}
			KavaOwnershipWalk.operands({
				code: (left, right),
				handlings: (left_handling, right_handling),
				flow,
			})
		}
		Binary(_, left, right, _) => KavaOwnershipWalk.operands({
			code: (left, right),
			handlings: (Lent, Lent),
			flow,
		})
		Logical(_, left, right) => {
			side = if handling == Test {
				Test
			} else {
				Kept
			}
			read = KavaOwnershipWalk.expression({ code: left, handling: side, flow })?
			taken = KavaOwnershipWalk.expression({
				code: right,
				handling: side,
				flow: read,
			})?
			Ok(KavaOwnershipPaths.either(read, taken))
		}
		Conditional(test, yes, no) => {
			tested = KavaOwnershipWalk.expression({ code: test, handling: Test, flow })?
			yes_flow = KavaOwnershipWalk.expression({ code: yes, handling, flow: tested })?
			no_start = { ..tested, gathered: yes_flow.gathered }
			no_flow = KavaOwnershipWalk.expression({ code: no, handling, flow: no_start })?
			Ok(KavaOwnershipPaths.either(yes_flow, no_flow))
		}
		Assign(target, operator, given, at) => KavaOwnershipWalk.assignment({
			code: { target, operator, given, at },
			flow,
		})
		Update(target, _, _, updated_at) =>
			match target {
				ToName(name, slot, at) => {
					read = KavaOwnershipNames.name_used({ name, slot, at, handling: Lent }, flow)?
					KavaOwnershipNames.name_assigned({ name, slot, at }, read)
				}
				ToMember(object, _) => {
					KavaOwnershipHolds.change_met(
						{ object, change: "this update", at: updated_at },
						flow,
					)?
					KavaOwnershipWalk.expression({ code: object, handling: Lent, flow })
				}
				ToIndex(object, key) => {
					KavaOwnershipHolds.change_met(
						{ object, change: "this update", at: updated_at },
						flow,
					)?
					KavaOwnershipWalk.operands({
						code: (object, key),
						handlings: (Lent, Lent),
						flow,
					})
				}
			}
		Member(object, _, _) => KavaOwnershipWalk.expression({ code: object, handling: Lent, flow })
		OptionalMember(object, _, _) => KavaOwnershipWalk.expression({
			code: object,
			handling: Lent,
			flow,
		})
		Index(object, key, _) => KavaOwnershipWalk.operands({
			code: (object, key),
			handlings: (Lent, Lent),
			flow,
		})
		OptionalIndex(object, key, _) => KavaOwnershipWalk.operands({
			code: (object, key),
			handlings: (Lent, Lent),
			flow,
		})
		Call(callee, arguments, at) => KavaOwnershipWalk.call({
			code: { callee, arguments, at },
			flow,
		})
		OptionalCall(
			Member(_, "take", at),
			_,
			_,
		) => {
			why = "a `take` is called with its arguments at once: write `m.take(k)`"
			Err(KavaOwnershipNames.fault_at(at, why))
		}
		OptionalCall(callee, arguments, at) => KavaOwnershipWalk.call({
			code: { callee, arguments, at },
			flow,
		})
		Chain(chain) => KavaOwnershipWalk.expression({ code: chain, handling, flow })
		Function(definition) => KavaOwnershipWalk.function_made({
			code: definition.unbox(),
			flow,
			lent_items: NoItems,
		})
		Destructure(pattern, given, _) => {
			read = KavaOwnershipWalk.expression({ code: given, handling: Moved, flow })?
			KavaOwnershipWalk.pattern_bound({ code: pattern, flow: read })
		}
		New(callee, arguments, _) => {
			read = KavaOwnershipWalk.expression({ code: callee, handling: Lent, flow })?
			KavaOwnershipWalk.elements({
				codes: arguments,
				handling: Kept,
				flow: read,
			})
		}
		Instance(_, methods) => KavaOwnershipWalk.expression({
			code: methods,
			handling: Moved,
			flow,
		})
		InstanceOf(given, class, _, _) => KavaOwnershipWalk.operands({
			code: (given, class),
			handlings: (Lent, Lent),
			flow,
		})
		_ => Ok(flow)
	}

	elements : {
		codes : List(Ast.Element),
		handling : KavaOwnershipTypes.Handling,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	elements = |{ codes, handling, flow }| {
		var $flow = flow
		for item in codes {
			$flow = match item {
				Single(tree) => KavaOwnershipWalk.expression({ code: tree, handling, flow: $flow })?
				Spread(tree, _) => KavaOwnershipWalk.spread_walked({ code: tree, flow: $flow })?
			}
		}
		Ok($flow)
	}

	## An owned append (`s = s + piece`, or `s += piece` with `piece` the
	## whole `given`): the name read as a lend, the piece lent, the name
	## given its new value, and the append recorded.
	owned_append : {
		name : {
			name : Str,
			slot : Ast.Slot,
			at : Ast.Where,
		},
		appended_at : Ast.Where,
		piece : Ast.Expression,
		append : KavaOwnershipTypes.Append,
	},
	KavaOwnershipTypes.Flow -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	owned_append = |made, flow| {
		{ name, appended_at, piece, append } = made
		used = {
			name: name.name,
			slot: name.slot,
			at: appended_at,
			handling: Lent,
		}
		read = KavaOwnershipNames.name_used(used, flow)?
		pieced = KavaOwnershipWalk.expression({
			code: piece,
			handling: Lent,
			flow: read,
		})?
		assigned = KavaOwnershipNames.name_assigned(name, pieced)?
		Ok(KavaOwnershipNames.with_append(assigned, append))
	}

	assignment : {
		code : {
			target : Ast.Target,
			operator : Ast.AssignmentOperator,
			given : Ast.Expression,
			at : Ast.Where,
		},
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	assignment = |{ code, flow }| {
		{ target, operator, given, at } = code
		given_handling = match operator {
			Combine(_) => Lent
			_ => Moved
		}
		match target {
			ToName(name, slot, name_at) => {
				named = { name, slot, at: name_at }
				owned = KavaOwnershipNames.owned_variable(slot, flow)
				is_owned = match owned {
					Ok(_) => True
					Err(NotOwned) => False
				}
				is_self = |appended| match owned {
					Ok(variable) => KavaOwnershipHandlings.names_variable(
						{ code: appended, variable },
						flow.walk,
					)
					Err(NotOwned) => False
				}
				match (operator, given) {
					(
						Set,
						Binary(
							Add,
							Name(appended, appended_slot, appended_at),
							piece,
							operator_at,
						),
					) if is_self(Name(appended, appended_slot, appended_at)) => {
						append = {
							name: KavaOwnershipTypes.place_of(appended_at),
							operator: KavaOwnershipTypes.place_of(operator_at),
							form: Plus,
						}
						KavaOwnershipWalk.owned_append(
							{ name: named, appended_at, piece, append },
							flow,
						)
					}
					(Combine(Add), _) if is_owned => {
						append = {
							name: KavaOwnershipTypes.place_of(name_at),
							operator: KavaOwnershipTypes.place_of(at),
							form: PlusAssign,
						}
						KavaOwnershipWalk.owned_append(
							{
								name: named,
								appended_at: name_at,
								piece: given,
								append,
							},
							flow,
						)
					}
					(Set, _) => {
						given_flow = KavaOwnershipWalk.expression({
							code: given,
							handling: Moved,
							flow,
						})?
						KavaOwnershipNames.name_assigned(named, given_flow)
					}
					(Combine(_), _) => {
						read = KavaOwnershipNames.name_used(
							{
								name,
								slot,
								at: name_at,
								handling: Lent,
							},
							flow,
						)?
						given_flow = KavaOwnershipWalk.expression({
							code: given,
							handling: Lent,
							flow: read,
						})?
						KavaOwnershipNames.name_assigned(named, given_flow)
					}
					(Logically(_), _) => {
						read = KavaOwnershipNames.name_used(
							{
								name,
								slot,
								at: name_at,
								handling: Test,
							},
							flow,
						)?
						given_flow = KavaOwnershipWalk.expression({
							code: given,
							handling: Moved,
							flow: read,
						})?
						assigned = KavaOwnershipNames.name_assigned(named, given_flow)?
						Ok(KavaOwnershipPaths.either(read, assigned))
					}
				}
			}
			ToMember(object, _) => {
				KavaOwnershipHolds.change_met({ object, change: "this assignment", at }, flow)?
				read = KavaOwnershipWalk.expression({ code: object, handling: Lent, flow })?
				KavaOwnershipWalk.expression({
					code: given,
					handling: given_handling,
					flow: read,
				})
			}
			ToIndex(object, key) => {
				KavaOwnershipHolds.change_met({ object, change: "this assignment", at }, flow)?
				keyed = KavaOwnershipWalk.operands({
					code: (object, key),
					handlings: (Lent, Lent),
					flow,
				})?
				KavaOwnershipWalk.expression({
					code: given,
					handling: given_handling,
					flow: keyed,
				})
			}
		}
	}

	## A call: its callee read, and each argument in the handling its hold
	## and the callee's parameter give it.
	call : {
		code : {
			callee : Ast.Expression,
			arguments : List(Ast.Element),
			at : Ast.Where,
		},
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	call = |{ code, flow }| {
		{ callee, arguments, at: call_at } = code
		called = match callee {
			Member(object, method, _) => {
				object_handling = if KavaOwnershipHandlings.self_giving_methods.contains(method) {
					Kept
				} else {
					Lent
				}
				KavaOwnershipWalk.expression({ code: object, handling: object_handling, flow })?
			}
			_ => KavaOwnershipWalk.expression({ code: callee, handling: Lent, flow })?
		}
		is_log = KavaOwnershipHandlings.is_console_log(callee)
		KavaOwnershipHolds.method_change_met(callee, called)?
		var $flow = KavaOwnershipHolds.take_met({ callee, call_at, flow: called })?
		visiting = KavaOwnershipHolds.visiting_of({ callee, count: arguments.len() }, flow)
		var $number = 0
		for argument in arguments {
			$flow = match (argument, visiting) {
				(Spread(tree, _), _) if is_log => KavaOwnershipWalk.expression({
					code: tree,
					handling: Lent,
					flow: $flow,
				})?
				(Spread(tree, _), _) => KavaOwnershipWalk.spread_walked({
					code: tree,
					flow: $flow,
				})?
				(Single(Function(definition)), Visits(items)) if $number == 0 => {
					KavaOwnershipWalk.function_made({
						code: definition.unbox(),
						flow: $flow,
						lent_items: Items(items),
					})?
				}
				(Single(tree), Visits(items)) if $number == 0 => {
					method = match callee {
						Member(_, named, _) => named
						_ => "the method"
					}
					container = items.container.name
					in_place = "its use of each item can be held"
					callback = "`${container}.${method}`'s callback"
					written = "${callback} must be written in place, so ${in_place}"
					at = match KavaOwnershipHolds.first_place(tree) {
						Ok(place) => place
						Err(Unplaced) => KavaOwnershipHolds.first_place(callee) ?? call_at
					}
					fix = "write `${container}.${method}((item) => ...)`"
					return Err(KavaOwnershipNames.fault_at(at, "${written}: ${fix}"))
				}
				(Single(tree), _) => {
					place = match KavaOwnershipHolds.first_place(tree) {
						Ok(at) => Ok(at)
						Err(Unplaced) => Err(Unplaced)
					}
					hold = match place {
						Ok(at) => KavaOwnershipNames.argument_hold(flow.walk, at)
						Err(Unplaced) => Shared
					}
					parameter = KavaOwnershipHandlings.parameter_of(
						{ callee, number: $number },
						flow,
					)
					# A refusal names a callee the program declares, which has a place.
					nowhere = "KavaOwnershipWalk.call: a refused call's callee is a name"
					refused = |why| {
						refused_at = match place {
							Ok(at) => at
							Err(Unplaced) => KavaOwnershipHolds.first_place(callee) ?? crash nowhere
						}
						Err(KavaOwnershipNames.fault_at(refused_at, why))
					}
					handling = match KavaOwnershipHandlings.argument_handling(
						{ tree, hold, parameter },
						is_log,
					) {
						Ok(found) => found
						Err(why) => return refused(why)
					}
					lent_variable = match (hold, tree) {
						(InOut, Name(_, slot, _)) => KavaOwnershipNames.variable_of(flow.walk, slot)
						_ => Err(Unplaced)
					}
					match lent_variable {
						Ok(variable) => {
							twice = { callee, arguments, number: $number, variable }
							if KavaOwnershipHandlings.is_lent_twice(twice, flow.walk) {
								written = match tree {
									Name(name, _, _) => name
									_ => "the argument"
								}
								again = "is lent for change in this call, and used in it again"
								return refused("`${written}` ${again}")
							}
						}
						Err(Unplaced) => {}
					}
					KavaOwnershipWalk.expression({ code: tree, handling, flow: $flow })?
				}
			}
			$number = $number + 1
		}
		Ok($flow)
	}
}
