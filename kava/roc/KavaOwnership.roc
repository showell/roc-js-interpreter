## This module holds KavaScript's ownership rules, judged on the program's
## tree: the subset's own parse of the program with every addition blanked
## out (`Kava.roc`), each byte where it was, so a name's line and column are
## the ones the reader saw. The reader's facts (`Facts`) say where the
## annotations stood; the rules follow every value they touch.
##
## **THE MODEL IS MUTABLE VALUE SEMANTICS, WITH NO LIFETIMES.** A variable
## is held one of four ways (`Mode`): plainly, as today's JavaScript holds
## it; owned (`own let s`, `own const s`, an `own` parameter), a value with
## one owner; lent for change (an `inout` parameter), an exclusive loan the
## callee changes in place; or lent (a `lent` parameter), a read-only loan.
## A loan never escapes, so no lifetime is needed.
##
## **A USE OF AN OWNED VARIABLE IS ONE OF THREE THINGS** (`Role`):
##
## - a lend, which reads the value in place and keeps nothing of it: a
##   property or an item read (`s.length`, `s[i]`), a method called on it
##   that can't give the value itself back (`s.indexOf(x)`, not `s.slice()`),
##   an operator whose answer is a new value (`s === t`, `!s`, `"a" + s`), a
##   test, console.log's argument, a `lent` argument, and its own append,
##   `s = s + e` or `s += e`;
## - a hand-over, after which the variable is **spent**: `let t = s`,
##   `t = s`, `return s`, `[s]`, `{ k: s }`, `o.k = s`, a call's `own s`,
##   and a closure that captures it (the closure takes it);
## - anything else, which would share the value, and is refused.
##
## A spent variable is used again only after a plain assignment gives it a
## new value. **The rule holds on every path:** each statement is walked
## with the state of every variable it can reach, the states joined where
## two ways meet (an `if`'s, a loop's head, a `catch`), so a use after a
## hand-over on some way there is refused (`MaybeSpent`). A plain variable
## handed over with `own a` is held to the same rule in its own function;
## a closure's use of one is the checked build's poison's to catch.
##
## An `inout` parameter is read and changed in place, never given a new
## value (node would not carry it back), handed over, shared or captured;
## an `inout a` argument is a variable the call uses nowhere else. A call
## of a function declared in the program is held to its parameters' holds:
## an `own` parameter takes `own a` or a new value, an `inout` one
## `inout a`, a `lent` one lends a bare name.
##
## It answers where each owned variable was handed over by a hand-over the
## reader didn't write (`moves`, the checked build's poison goes there) and
## each owned append (`appends`), which costs O(1) amortized and which
## js-x86 makes in place.
import js.Ast
import js.Lexer
import js.Parser
import Edits
import KavaState

KavaOwnership :: [].{

	Hold : [Shared, Owned, Lent, InOut]

	## A place in the program's text.
	Place : { line : U64, column : U64 }

	## What the reader found of the annotations, by their places: each name
	## `own let` or `own const` declares, each function's parameters' holds
	## (by the place its function starts at, as the subset's parser places
	## it), and each argument written `own`, `lent` or `inout`.
	Facts : {
		owned : List(
			{
				line : U64,
				column : U64,
				fixed : Bool,
			},
		),
		parameters : List(
			{
				line : U64,
				column : U64,
				holds : List({ name : Str, hold : KavaOwnership.Hold }),
			},
		),
		arguments : List(
			{
				line : U64,
				column : U64,
				hold : KavaOwnership.Hold,
			},
		),
	}

	## An owned append: the place of the name appended to, where its `+`
	## stands as the compiled code places it, and its form.
	Append : {
		name : KavaOwnership.Place,
		operator : KavaOwnership.Place,
		form : [Plus, PlusAssign],
	}

	## What the rules found in a program they let be.
	Found : { moves : List(KavaOwnership.Place), appends : List(KavaOwnership.Append) }

	Mode : [Plain, Owned, OwnedConst, InOut, LentParameter]

	Status : [Live, Spent(U64), MaybeSpent(U64)]

	## A variable, by the scope it lives in (numbered as the walk meets
	## scopes) and its place there (Resolve's).
	VarId : { scope : U64, index : U64 }

	Tracked : {
		id : KavaOwnership.VarId,
		name : Str,
		mode : KavaOwnership.Mode,
		status : KavaOwnership.Status,
		# The function the variable belongs to, by its scope's number.
		owner : U64,
	}

	## What a way through the program knows: each variable it tracks, and
	## each that was ever spent on it (the line of its hand-over), which a
	## `catch` may meet.
	Path : {
		vars : List(KavaOwnership.Tracked),
		ever : List({ id : KavaOwnership.VarId, line : U64 }),
	}

	## What the walk gathers whatever way it takes.
	Gathered : {
		serial : U64,
		moves : List(KavaOwnership.Place),
		appends : List(KavaOwnership.Append),
		captured : List(KavaOwnership.VarId),
		callees : List(
			{
				id : KavaOwnership.VarId,
				name : Str,
				holds : List({ name : Str, hold : KavaOwnership.Hold }),
			},
		),
		matched : List(KavaOwnership.Place),
		# Each variable spent anywhere, as it was then, for a `catch`.
		spent : List(KavaOwnership.Tracked),
	}

	State : { path : KavaOwnership.Path, gathered : KavaOwnership.Gathered }

	Jump : {
		kind : [Breaks, Continues],
		label : Ast.Label,
		path : KavaOwnership.Path,
	}

	## Where a statement leaves: the path that falls out of it, if any, its
	## jumps, and what was gathered.
	Out : {
		falls : [Falls(KavaOwnership.Path), Ends],
		jumps : List(KavaOwnership.Jump),
		gathered : KavaOwnership.Gathered,
	}

	Walk : {
		facts : KavaOwnership.Facts,
		scopes : List(U64),
		function : U64,
		# Whether a pattern being bound declares its names, which takes no
		# assignment's checks.
		declaring : Bool,
	}

	## What the value a name stands for is to the code around it.
	Role : [Kept, Lent, Moved, Handed, LentForChange, Test]

	# ---- the whole program -----------------------------------------------------

	## The refusal of a program whose text without its additions the subset's
	## parser refuses.
	not_in_subset : Str
	not_in_subset = "the program without its additions is not in the JavaScript subset"

	## The program a reader read, as the compiler reads it: the subset's
	## parse of its text with every addition blanked out (each byte where it
	## was, so the reader's tokens place the facts), and its ownership rules
	## judged.
	found_in : KavaState.State -> Try(
		{ tree : Ast.Program, found : KavaOwnership.Found },
		Lexer.Fault,
	)
	found_in = |reader| {
		blank = match Edits.blanked(reader.src, reader.strip_edits) {
			Ok(text) => text
			Err(Unblankable(at)) => return Err({
				why: "strip mode's edit at byte ${at.to_str()} writes text, a fault of kava's own",
				line: 0,
				column: 0,
			})
		}
		tree = match Parser.program_of(blank, Core) {
			Ok(parsed) => parsed
			Err(fault) => return Err({
				..fault,
				why: "${KavaOwnership.not_in_subset}: ${fault.why}",
			})
		}
		placed = |index| {
			here = KavaState.token_at(reader, index)
			{ line: here.line, column: here.column }
		}
		facts = {
			owned: reader.owned_declared.map(
				|declared| {
					here = placed(declared.index)
					{
						line: here.line,
						column: here.column,
						fixed: declared.fixed,
					}
				},
			),
			parameters: reader.parameter_holds.map(
				|held| {
					here = placed(held.site)
					{
						line: here.line,
						column: here.column,
						holds: held.holds,
					}
				},
			),
			arguments: reader.argument_holds.map(
				|held| {
					here = placed(held.index)
					{
						line: here.line,
						column: here.column,
						hold: held.hold,
					}
				},
			),
		}
		found = KavaOwnership.judged(tree, facts)?
		Ok({ tree: tree, found: found })
	}

	## The program's ownership rules judged: what they found, or the first
	## fault.
	judged : Ast.Program, KavaOwnership.Facts -> Try(KavaOwnership.Found, Lexer.Fault)
	judged = |tree, facts| {
		walk = {
			facts: facts,
			scopes: [],
			function: 0,
			declaring: False,
		}
		start = {
			path: { vars: [], ever: [] },
			gathered: {
				serial: 0,
				moves: [],
				appends: [],
				captured: [],
				callees: [],
				matched: [],
				spent: [],
			},
		}
		out = KavaOwnership.block(walk, tree, start)?
		for parameters in facts.parameters {
			place = { line: parameters.line, column: parameters.column }
			if !out.gathered.matched.contains(place) {
				return Err({
					why: "the parameters' holds at line ${parameters.line.to_str()} match no function, a fault of kava's own",
					line: parameters.line,
					column: parameters.column,
				})
			}
		}
		Ok({ moves: out.gathered.moves, appends: out.gathered.appends })
	}

	# ---- paths -----------------------------------------------------------------

	status_joined : KavaOwnership.Status, KavaOwnership.Status -> KavaOwnership.Status
	status_joined = |a, b| match (a, b) {
		(Live, Live) => Live
		(Spent(line), Spent(_)) => Spent(line)
		(MaybeSpent(line), _) => MaybeSpent(line)
		(_, MaybeSpent(line)) => MaybeSpent(line)
		(Spent(line), Live) => MaybeSpent(line)
		(Live, Spent(line)) => MaybeSpent(line)
	}

	## Two ways met: each variable spent on one of them is spent on both, or
	## maybe spent when one way left it live.
	joined : KavaOwnership.Path, KavaOwnership.Path -> KavaOwnership.Path
	joined = |a, b| {
		var $vars = []
		for mine in a.vars {
			theirs = b.vars.find_first(|other| other.id == mine.id)
			status = match theirs {
				Ok(other) => KavaOwnership.status_joined(mine.status, other.status)
				Err(NotFound) => KavaOwnership.status_joined(mine.status, Live)
			}
			$vars = $vars.append({ ..mine, status: status })
		}
		for theirs in b.vars {
			if !a.vars.any(|mine| mine.id == theirs.id) {
				$vars = $vars.append({
					..theirs,
					status: KavaOwnership.status_joined(Live, theirs.status),
				})
			}
		}
		var $ever = a.ever
		for spent in b.ever {
			if !$ever.any(|known| known.id == spent.id) {
				$ever = $ever.append(spent)
			}
		}
		{ vars: $vars, ever: $ever }
	}

	joined_all : KavaOwnership.Path, List(KavaOwnership.Path) -> KavaOwnership.Path
	joined_all = |first, rest| {
		var $path = first
		for other in rest {
			$path = KavaOwnership.joined($path, other)
		}
		$path
	}

	is_same : KavaOwnership.Path, KavaOwnership.Path -> Bool
	is_same = |a, b| {
		same_vars = a.vars.len() == b.vars.len() and a.vars.all(
			|mine| b.vars.any(|other| other.id == mine.id and other.status == mine.status),
		)
		same_vars and a.ever.len() == b.ever.len()
	}

	## The path without the variables of the scope numbered `serial`, which
	## it has left.
	pruned : KavaOwnership.Path, U64 -> KavaOwnership.Path
	pruned = |path, serial| {
		vars: path.vars.drop_if(|tracked| tracked.id.scope == serial),
		ever: path.ever.drop_if(|spent| spent.id.scope == serial),
	}

	out_pruned : KavaOwnership.Out, U64 -> KavaOwnership.Out
	out_pruned = |out, serial| {
		falls: match out.falls {
			Falls(path) => Falls(KavaOwnership.pruned(path, serial))
			Ends => Ends
		},
		jumps: out.jumps.map(|jump| { ..jump, path: KavaOwnership.pruned(jump.path, serial) }),
		gathered: out.gathered,
	}

	falling : KavaOwnership.State -> KavaOwnership.Out
	falling = |state| {
		falls: Falls(state.path),
		jumps: [],
		gathered: state.gathered,
	}

	## The state a statement after `out` starts from, when one falls there.
	after : KavaOwnership.Out -> [Reached(KavaOwnership.State), Unreached]
	after = |out| match out.falls {
		Falls(path) => Reached({ path: path, gathered: out.gathered })
		Ends => Unreached
	}

	tracked_of : KavaOwnership.Path, KavaOwnership.VarId -> Try(KavaOwnership.Tracked, [NotFound])
	tracked_of = |path, id| path.vars.find_first(|tracked| tracked.id == id)

	with_tracked : KavaOwnership.Path, KavaOwnership.Tracked -> KavaOwnership.Path
	with_tracked = |path, tracked| {
		..path,
		vars: path.vars.drop_if(|other| other.id == tracked.id).append(tracked),
	}

	## The path with the variable spent at `line`.
	spent_at : KavaOwnership.Path, KavaOwnership.Tracked, U64 -> KavaOwnership.Path
	spent_at = |path, tracked, line| {
		marked = KavaOwnership.with_tracked(path, { ..tracked, status: Spent(line) })
		if marked.ever.any(|known| known.id == tracked.id) {
			marked
		} else {
			{ ..marked, ever: marked.ever.append({ id: tracked.id, line: line }) }
		}
	}

	## The state with the variable spent at `line`, on its path and among
	## those spent anywhere.
	spent_state : KavaOwnership.State, KavaOwnership.Tracked, U64 -> KavaOwnership.State
	spent_state = |state, tracked, line| {
		gathered = state.gathered
		{
			path: KavaOwnership.spent_at(state.path, tracked, line),
			gathered: {
				..gathered,
				spent: gathered.spent.append({ ..tracked, status: Spent(line) }),
			},
		}
	}

	## The path with the variable live again: given a new value.
	renewed : KavaOwnership.Path, KavaOwnership.VarId -> KavaOwnership.Path
	renewed = |path, id| match KavaOwnership.tracked_of(path, id) {
		Ok(tracked) => KavaOwnership.with_tracked(path, { ..tracked, status: Live })
		Err(NotFound) => path
	}

	with_path : KavaOwnership.State, KavaOwnership.Path -> KavaOwnership.State
	with_path = |state, path| { ..state, path: path }

	# ---- names -----------------------------------------------------------------

	id_of : KavaOwnership.Walk, Ast.Slot -> Try(KavaOwnership.VarId, [Unplaced])
	id_of = |walk, slot| match slot {
		Local({ hops, index }) => {
			count = walk.scopes.len()
			if hops < count {
				serial = walk.scopes.get(count - 1 - hops) ?? 0
				Ok({ scope: serial, index: index })
			} else {
				Err(Unplaced)
			}
		}
		_ => Err(Unplaced)
	}

	fault_at : Ast.Where, Str -> Lexer.Fault
	fault_at = |at, why| {
		why: why,
		line: at.line,
		column: at.column,
	}

	is_place : Ast.Where, U64, U64 -> Bool
	is_place = |at, line, column| at.line == line and at.column == column

	place_of : Ast.Where -> KavaOwnership.Place
	place_of = |at| { line: at.line, column: at.column }

	## The hold an argument at `at` was written with.
	argument_hold : KavaOwnership.Walk, Ast.Where -> KavaOwnership.Hold
	argument_hold = |walk, at| match walk.facts.arguments.find_first(
		|fact| KavaOwnership.is_place(at, fact.line, fact.column),
	) {
		Ok(fact) => fact.hold
		Err(NotFound) => Shared
	}

	spent_why : Str, KavaOwnership.Status -> Try({}, Str)
	spent_why = |name, status| match status {
		Live => Ok({})
		Spent(line) => Err("`${name}` is spent: it was handed over at line ${line.to_str()}")
		MaybeSpent(line) => Err(
			"`${name}` may be spent here: it was handed over at line ${line.to_str()} on a way that reaches here",
		)
	}

	## A name read, in its role: the state after, or why the rules refuse it.
	name_used : KavaOwnership.Walk,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		role : KavaOwnership.Role,
	},
	KavaOwnership.State -> Try(KavaOwnership.State, Lexer.Fault)
	name_used = |walk, used, state| {
		{ name, slot, at, role } = used
		named = "`${name}`"
		refused = |why| Err(KavaOwnership.fault_at(at, why))
		id = match KavaOwnership.id_of(walk, slot) {
			Ok(found) => found
			Err(Unplaced) => return Ok(state)
		}
		match KavaOwnership.tracked_of(state.path, id) {
			Err(NotFound) =>
				if role == Handed {
					tracked = {
						id: id,
						name: name,
						mode: Plain,
						status: Live,
						owner: walk.function,
					}
					Ok(KavaOwnership.spent_state(state, tracked, at.line))
				} else {
					Ok(state)
				}
			Ok(tracked) => {
				is_outer = tracked.owner != walk.function
				if !is_outer {
					match KavaOwnership.spent_why(name, tracked.status) {
						Ok({}) => {}
						Err(why) => {
							return refused(why)
						}
					}
				}
				shares = "${named} is owned, and this use would share it: hand it over (`own ${name}`) or lend it (`lent ${name}`)"
				lent_change = "${named} is lent for change (`inout`)"
				match (tracked.mode, role) {
					(Plain, Handed) if !is_outer => Ok(
						KavaOwnership.spent_state(state, tracked, at.line),
					)
					(Plain, _) => Ok(state)
					(
						InOut,
						_,
					) if is_outer => refused("${lent_change}, and a closure can't take a loan")
					(
						LentParameter,
						_,
					) if is_outer => refused("${named} is lent, and a closure can't take a loan")
					(InOut, Moved) => refused("${lent_change}: it can't be handed over")
					(InOut, Handed) => refused("${lent_change}: it can't be handed over")
					(InOut, Kept) => refused("${lent_change}, and this use would share it")
					(InOut, _) => Ok(state)
					(LentParameter, Moved) => refused("${named} is lent: it can't be handed over")
					(LentParameter, Handed) => refused("${named} is lent: it can't be handed over")
					(
						LentParameter,
						LentForChange,
					) => refused("${named} is lent: it can't be lent for change")
					(LentParameter, Kept) => refused("${named} is lent, and this use would keep it")
					(LentParameter, _) => Ok(state)
					(_, Kept) => refused(shares)
					(_, Moved) if is_outer => refused(
						"${named} belongs to the closure that took it, which may run again: it can't be handed over there",
					)
					(_, Handed) if is_outer => refused(
						"${named} belongs to the closure that took it, which may run again: it can't be handed over there",
					)
					(_, _) if is_outer => {
						gathered = state.gathered
						captured = if gathered.captured.contains(id) {
							gathered.captured
						} else {
							gathered.captured.append(id)
						}
						Ok({ ..state, gathered: { ..gathered, captured: captured } })
					}
					(_, Moved) => {
						spent = KavaOwnership.spent_state(state, tracked, at.line)
						gathered = spent.gathered
						Ok({
							..spent,
							gathered: {
								..gathered,
								moves: gathered.moves.append(KavaOwnership.place_of(at)),
							},
						})
					}
					(_, Handed) => Ok(KavaOwnership.spent_state(state, tracked, at.line))
					(_, _) => Ok(state)
				}
			}
		}
	}

	## A name given a new value: refused for an owned `const` and an `inout`
	## parameter, and otherwise live again.
	name_assigned : KavaOwnership.Walk,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
	},
	KavaOwnership.State -> Try(KavaOwnership.State, Lexer.Fault)
	name_assigned = |walk, assigned, state| {
		id = match KavaOwnership.id_of(walk, assigned.slot) {
			Ok(found) => found
			Err(Unplaced) => return Ok(state)
		}
		named = "`${assigned.name}`"
		match KavaOwnership.tracked_of(state.path, id) {
			Ok(tracked) => match tracked.mode {
				OwnedConst => Err(
					KavaOwnership.fault_at(
						assigned.at,
						"${named} is an owned `const`: it can't be given a new value",
					),
				)
				InOut => Err(
					KavaOwnership.fault_at(
						assigned.at,
						"${named} is lent for change (`inout`): a new value wouldn't reach the caller, so change it in place",
					),
				)
				_ => Ok(KavaOwnership.with_path(state, KavaOwnership.renewed(state.path, id)))
			}
			Err(NotFound) => Ok(state)
		}
	}

	## The variable of a name, tracked from here with `mode`, live.
	declared_in : KavaOwnership.Walk,
	{
		name : Str,
		slot : Ast.Slot,
		mode : KavaOwnership.Mode,
	},
	KavaOwnership.Path -> KavaOwnership.Path
	declared_in = |walk, declaring, path| match KavaOwnership.id_of(walk, declaring.slot) {
		Ok(id) => KavaOwnership.with_tracked(
			path,
			{
				id: id,
				name: declaring.name,
				mode: declaring.mode,
				status: Live,
				owner: walk.function,
			},
		)
		Err(Unplaced) => path
	}

	# ---- statements ------------------------------------------------------------

	## A new scope's number, and the walk inside it.
	scope_entered : KavaOwnership.Walk,
	KavaOwnership.State -> {
		walk : KavaOwnership.Walk,
		state : KavaOwnership.State,
		serial : U64,
	}
	scope_entered = |walk, state| {
		serial = state.gathered.serial + 1
		gathered = { ..state.gathered, serial: serial }
		{
			walk: { ..walk, scopes: walk.scopes.append(serial) },
			state: { ..state, gathered: gathered },
			serial: serial,
		}
	}

	block : KavaOwnership.Walk,
	Ast.Block,
	KavaOwnership.State -> Try(
		KavaOwnership.Out,
		Lexer.Fault,
	)
	block = |walk, tree_block, state| match tree_block.scoping {
		Scoped(_) => {
			entered = KavaOwnership.scope_entered(walk, state)
			out = KavaOwnership.statements(entered.walk, tree_block.statements, entered.state)?
			Ok(KavaOwnership.out_pruned(out, entered.serial))
		}
		Unscoped => KavaOwnership.statements(walk, tree_block.statements, state)
	}

	## The statements in order, the scope's owned names and functions met
	## first (a function declaration is hoisted, and a closure in it may take
	## an owned name declared after it).
	statements : KavaOwnership.Walk,
	List(Ast.Statement),
	KavaOwnership.State -> Try(
		KavaOwnership.Out,
		Lexer.Fault,
	)
	statements = |walk, listed, state| {
		var $state = KavaOwnership.with_hoisted(walk, listed, state)?
		var $jumps = []
		for each in listed {
			out = KavaOwnership.statement(walk, each, $state)?
			$jumps = List.concat($jumps, out.jumps)
			match KavaOwnership.after(out) {
				Reached(next) => {
					$state = next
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
			falls: Falls($state.path),
			jumps: $jumps,
			gathered: $state.gathered,
		})
	}

	## The state with a scope's owned declarations tracked and its declared
	## functions' holds known, before its first statement.
	with_hoisted : KavaOwnership.Walk,
	List(Ast.Statement),
	KavaOwnership.State -> Try(
		KavaOwnership.State,
		Lexer.Fault,
	)
	with_hoisted = |walk, listed, state| {
		var $state = state
		for each in listed {
			match each {
				Declare(_, declarators) => {
					for declarator in declarators {
						match declarator.pattern {
							Leaf(ToName(name, slot, at)) => {
								match walk.facts.owned.find_first(
									|fact| KavaOwnership.is_place(at, fact.line, fact.column),
								) {
									Ok(fact) => {
										if declarators.len() > 1 {
											return Err(
												KavaOwnership.fault_at(
													at,
													"`own let` and `own const` declare one name",
												),
											)
										}
										mode = if fact.fixed {
											OwnedConst
										} else {
											Owned
										}
										$state = KavaOwnership.with_path(
											$state,
											KavaOwnership.declared_in(
												walk,
												{ name, slot, mode },
												$state.path,
											),
										)
									}
									Err(NotFound) => {}
								}
								match declarator.init {
									Initialized(Function(definition)) => {
										$state = KavaOwnership.callee_known(
											walk,
											{ name, slot, definition: definition.unbox() },
											$state,
										)
									}
									_ => {}
								}
							}
							_ => {}
						}
					}
				}
				FunctionDeclaration(definition, slot) => {
					$state = KavaOwnership.callee_known(
						walk,
						{ name: definition.unbox().name, slot, definition: definition.unbox() },
						$state,
					)
				}
				_ => {}
			}
		}
		Ok($state)
	}

	## The state knowing a function's parameters' holds, by the variable
	## that names it, when the reader found any.
	callee_known : KavaOwnership.Walk,
	{
		name : Str,
		slot : Ast.Slot,
		definition : Ast.FunctionDefinition,
	},
	KavaOwnership.State -> KavaOwnership.State
	callee_known = |walk, known, state| {
		at = known.definition.at
		holds = match walk.facts.parameters.find_first(
			|fact| KavaOwnership.is_place(at, fact.line, fact.column),
		) {
			Ok(fact) => fact.holds
			Err(NotFound) => known.definition.parameters.map(|name| { name: name, hold: Shared })
		}
		match KavaOwnership.id_of(walk, known.slot) {
			Ok(id) => {
				gathered = state.gathered
				callees = gathered.callees.drop_if(|callee| callee.id == id).append({
					id: id,
					name: known.name,
					holds: holds,
				})
				{ ..state, gathered: { ..gathered, callees: callees } }
			}
			Err(Unplaced) => state
		}
	}

	statement : KavaOwnership.Walk,
	Ast.Statement,
	KavaOwnership.State -> Try(
		KavaOwnership.Out,
		Lexer.Fault,
	)
	statement = |walk, source, state| match source {
		Expression(tree) => Ok(KavaOwnership.falling(KavaOwnership.value(walk, tree, Lent, state)?))
		Declare(_, declarators) => {
			var $state = state
			for declarator in declarators {
				$state = match declarator.init {
					Initialized(tree) => KavaOwnership.value(walk, tree, Moved, $state)?
					Uninitialized => $state
				}
				$state = KavaOwnership.pattern_bound(
					{ ..walk, declaring: True },
					declarator.pattern,
					$state,
				)?
			}
			Ok(KavaOwnership.falling($state))
		}
		FunctionDeclaration(definition, _) => Ok(
			KavaOwnership.falling(KavaOwnership.function_made(walk, definition.unbox(), state)?),
		)
		If(test, yes, no) => {
			tested = KavaOwnership.value(walk, test, Test, state)?
			yes_out = KavaOwnership.statement(walk, yes, tested)?
			no_out = KavaOwnership.statement(
				walk,
				no,
				{ path: tested.path, gathered: yes_out.gathered },
			)?
			falls = match (yes_out.falls, no_out.falls) {
				(Falls(a), Falls(b)) => Falls(KavaOwnership.joined(a, b))
				(Falls(a), Ends) => Falls(a)
				(Ends, Falls(b)) => Falls(b)
				(Ends, Ends) => Ends
			}
			Ok({
				falls: falls,
				jumps: List.concat(yes_out.jumps, no_out.jumps),
				gathered: no_out.gathered,
			})
		}
		While(loop) => KavaOwnership.while_loop(walk, loop, state)
		For(loop) => KavaOwnership.for_loop(walk, loop, state)
		ForOf(loop) => KavaOwnership.for_of_loop(walk, loop, state)
		BlockStatement(tree_block) => KavaOwnership.block(walk, tree_block, state)
		Return(tree) => {
			given = KavaOwnership.value(walk, tree, Moved, state)?
			Ok({ falls: Ends, jumps: [], gathered: given.gathered })
		}
		Throw(tree, _) => {
			given = KavaOwnership.value(walk, tree, Moved, state)?
			Ok({ falls: Ends, jumps: [], gathered: given.gathered })
		}
		Try(tried) => KavaOwnership.try_statement(walk, tried, state)
		Switch(switch) => KavaOwnership.switch_statement(walk, switch, state)
		Break(label) => Ok({
			falls: Ends,
			jumps: [
				{
					kind: Breaks,
					label: label,
					path: state.path,
				},
			],
			gathered: state.gathered,
		})
		Continue(label) => Ok({
			falls: Ends,
			jumps: [
				{
					kind: Continues,
					label: label,
					path: state.path,
				},
			],
			gathered: state.gathered,
		})
		Labelled(label, body) => {
			out = KavaOwnership.statement(walk, body, state)?
			is_mine = |jump| jump.kind == Breaks and jump.label == Named(label)
			mine = out.jumps.keep_if(is_mine).map(|jump| jump.path)
			falls = match out.falls {
				Falls(path) => Falls(KavaOwnership.joined_all(path, mine))
				Ends => match mine.first() {
					Ok(first) => Falls(KavaOwnership.joined_all(first, mine.drop_first(1)))
					Err(ListWasEmpty) => Ends
				}
			}
			Ok({
				falls: falls,
				jumps: out.jumps.drop_if(is_mine),
				gathered: out.gathered,
			})
		}
		Empty => Ok(KavaOwnership.falling(state))
	}

	## Whether a jump is a loop's own: unlabelled, or to one of its labels.
	is_loop_jump : List(U64), KavaOwnership.Jump -> Bool
	is_loop_jump = |labels, jump| match jump.label {
		Unlabelled => True
		Named(label) => labels.contains(label)
	}

	## A loop, its head's path settled: `pass` walks one pass from the head
	## to the head again, answering the paths that leave the loop and those
	## that come back.
	settled : KavaOwnership.State,
	List(U64),
	(
		KavaOwnership.State -> Try(
			{
				leaving : List(KavaOwnership.Path),
				back : List(KavaOwnership.Path),
				out : KavaOwnership.Out,
			},
			Lexer.Fault,
		)) -> Try(KavaOwnership.Out, Lexer.Fault)
	settled = |entry, labels, pass| {
		var $head = entry.path
		var $gathered = entry.gathered
		var $rounds = 0
		while $rounds < 16 {
			walked = pass({ path: $head, gathered: $gathered })?
			$gathered = walked.out.gathered
			continues = walked.out.jumps.keep_if(|jump| jump.kind == Continues and KavaOwnership.is_loop_jump(labels, jump)).map(|jump| jump.path)
			next = KavaOwnership.joined_all(entry.path, List.concat(walked.back, continues))
			if KavaOwnership.is_same(next, $head) {
				breaks = walked.out.jumps.keep_if(|jump| jump.kind == Breaks and KavaOwnership.is_loop_jump(labels, jump)).map(|jump| jump.path)
				leaving = List.concat(walked.leaving, breaks)
				outer = walked.out.jumps.drop_if(|jump| KavaOwnership.is_loop_jump(labels, jump))
				falls = match leaving.first() {
					Ok(first) => Falls(KavaOwnership.joined_all(first, leaving.drop_first(1)))
					Err(ListWasEmpty) => Ends
				}
				return Ok({
					falls: falls,
					jumps: outer,
					gathered: $gathered,
				})
			}
			$head = next
			$rounds = $rounds + 1
		}
		crash "KavaOwnership.settled: a loop's head settles, since a variable's state only rises"
	}

	falls_paths : KavaOwnership.Out -> List(KavaOwnership.Path)
	falls_paths = |out| match out.falls {
		Falls(path) => [path]
		Ends => []
	}

	while_loop : KavaOwnership.Walk,
	Ast.WhileLoop,
	KavaOwnership.State -> Try(
		KavaOwnership.Out,
		Lexer.Fault,
	)
	while_loop = |walk, loop, state| KavaOwnership.settled(
		state,
		loop.labels,
		|head| match loop.order {
			TestFirst => {
				tested = KavaOwnership.value(walk, loop.test, Test, head)?
				out = KavaOwnership.statement(walk, loop.body, tested)?
				Ok({
					leaving: [tested.path],
					back: KavaOwnership.falls_paths(out),
					out: out,
				})
			}
			TestAfter => {
				out = KavaOwnership.statement(walk, loop.body, head)?
				continues = out.jumps.keep_if(|jump| jump.kind == Continues and KavaOwnership.is_loop_jump(loop.labels, jump)).map(|jump| jump.path)
				reached = KavaOwnership.falls_paths(out).concat(continues)
				match reached.first() {
					Ok(first) => {
						tested = KavaOwnership.value(
							walk,
							loop.test,
							Test,
							{
								path: KavaOwnership.joined_all(first, reached.drop_first(1)),
								gathered: out.gathered,
							},
						)?
						kept = {
							..out,
							jumps: out.jumps.drop_if(|jump| jump.kind == Continues and KavaOwnership.is_loop_jump(loop.labels, jump)),
							gathered: tested.gathered,
						}
						Ok({
							leaving: [tested.path],
							back: [tested.path],
							out: kept,
						})
					}
					Err(ListWasEmpty) => Ok({ leaving: [], back: [], out: out })
				}
			}
		},
	)

	for_loop : KavaOwnership.Walk,
	Ast.ForLoop,
	KavaOwnership.State -> Try(
		KavaOwnership.Out,
		Lexer.Fault,
	)
	for_loop = |walk, loop, state| {
		entered = KavaOwnership.scope_entered(walk, state)
		inner = entered.walk
		started = KavaOwnership.statement(inner, loop.init, entered.state)?
		begun = match KavaOwnership.after(started) {
			Reached(next) => next
			Unreached => return Ok(KavaOwnership.out_pruned(started, entered.serial))
		}
		out = KavaOwnership.settled(
			begun,
			loop.labels,
			|head| {
				tested = match loop.test {
					Tested(tree) => KavaOwnership.value(inner, tree, Test, head)?
					Always => head
				}
				body = KavaOwnership.statement(inner, loop.body, tested)?
				continues = body.jumps.keep_if(|jump| jump.kind == Continues and KavaOwnership.is_loop_jump(loop.labels, jump)).map(|jump| jump.path)
				reached = KavaOwnership.falls_paths(body).concat(continues)
				leaving = match loop.test {
					Tested(_) => [tested.path]
					Always => []
				}
				kept_jumps = body.jumps.drop_if(|jump| jump.kind == Continues and KavaOwnership.is_loop_jump(loop.labels, jump))
				match reached.first() {
					Ok(first) => {
						stepped = match loop.update {
							Updated(tree) => KavaOwnership.value(
								inner,
								tree,
								Lent,
								{
									path: KavaOwnership.joined_all(first, reached.drop_first(1)),
									gathered: body.gathered,
								},
							)?
							NoUpdate => {
								path: KavaOwnership.joined_all(first, reached.drop_first(1)),
								gathered: body.gathered,
							}
						}
						Ok({
							leaving: leaving,
							back: [stepped.path],
							out: { ..body, jumps: kept_jumps, gathered: stepped.gathered },
						})
					}
					Err(ListWasEmpty) => Ok({
						leaving: leaving,
						back: [],
						out: { ..body, jumps: kept_jumps },
					})
				}
			},
		)?
		Ok(KavaOwnership.out_pruned(out, entered.serial))
	}

	for_of_loop : KavaOwnership.Walk,
	Ast.ForOfLoop,
	KavaOwnership.State -> Try(
		KavaOwnership.Out,
		Lexer.Fault,
	)
	for_of_loop = |walk, loop, state| {
		walked = KavaOwnership.value(walk, loop.iterable, Lent, state)?
		entered = KavaOwnership.scope_entered(walk, walked)
		inner = entered.walk
		out = KavaOwnership.settled(
			entered.state,
			loop.labels,
			|head| {
				bound = KavaOwnership.pattern_bound(
					{ ..inner, declaring: True },
					loop.pattern,
					head,
				)?
				body = KavaOwnership.statement(inner, loop.body, bound)?
				Ok({
					leaving: [head.path],
					back: KavaOwnership.falls_paths(body),
					out: body,
				})
			},
		)?
		Ok(KavaOwnership.out_pruned(out, entered.serial))
	}

	try_statement : KavaOwnership.Walk,
	Ast.TryStatement,
	KavaOwnership.State -> Try(
		KavaOwnership.Out,
		Lexer.Fault,
	)
	try_statement = |walk, tried, state| {
		tried_out = KavaOwnership.block(walk, tried.block, state)?
		ways_out = KavaOwnership.falls_paths(tried_out).concat(tried_out.jumps.map(|jump| jump.path))
		# A throw may come from anywhere in the block: whatever was spent in
		# it may be spent where the `catch` starts.
		thrown_path = KavaOwnership.joined_all(state.path, ways_out)
		var $caught_path = thrown_path
		for spent in tried_out.gathered.spent.drop_first(state.gathered.spent.len()) {
			line = match spent.status {
				Spent(at) => at
				MaybeSpent(at) => at
				Live => 0
			}
			if walk.scopes.contains(spent.id.scope) {
				$caught_path = KavaOwnership.with_tracked(
					$caught_path,
					{ ..spent, status: MaybeSpent(line) },
				)
			}
		}
		handled = match tried.handler {
			Caught(clause) => {
				caught_state = { path: $caught_path, gathered: tried_out.gathered }
				out = match clause.parameter {
					Bound(bound) => {
						entered = KavaOwnership.scope_entered(walk, caught_state)
						given = KavaOwnership.pattern_bound(
							{ ..entered.walk, declaring: True },
							bound,
							entered.state,
						)?
						KavaOwnership.out_pruned(
							KavaOwnership.block(entered.walk, clause.body, given)?,
							entered.serial,
						)
					}
					Unbound => KavaOwnership.block(walk, clause.body, caught_state)?
				}
				{
					falls: match (tried_out.falls, out.falls) {
						(Falls(a), Falls(b)) => Falls(KavaOwnership.joined(a, b))
						(Falls(a), Ends) => Falls(a)
						(Ends, Falls(b)) => Falls(b)
						(Ends, Ends) => Ends
					},
					jumps: List.concat(tried_out.jumps, out.jumps),
					gathered: out.gathered,
				}
			}
			Uncaught => tried_out
		}
		match tried.finalizer {
			Finally(final_block) => {
				every = KavaOwnership.falls_paths(handled).concat(handled.jumps.map(|jump| jump.path))
				start = KavaOwnership.joined_all($caught_path, every)
				final_out = KavaOwnership.block(
					walk,
					final_block,
					{ path: start, gathered: handled.gathered },
				)?
				falls = match (handled.falls, final_out.falls) {
					(Falls(_), Falls(path)) => Falls(path)
					_ => Ends
				}
				Ok({
					falls: falls,
					jumps: List.concat(handled.jumps, final_out.jumps),
					gathered: final_out.gathered,
				})
			}
			NoFinally => Ok(handled)
		}
	}

	switch_statement : KavaOwnership.Walk,
	Ast.SwitchStatement,
	KavaOwnership.State -> Try(
		KavaOwnership.Out,
		Lexer.Fault,
	)
	switch_statement = |walk, switch, state| {
		compared = KavaOwnership.value(walk, switch.discriminant, Lent, state)?
		(inner, start, serial) = match switch.scoping {
			Scoped(_) => {
				entered = KavaOwnership.scope_entered(walk, compared)
				(entered.walk, entered.state, Ok(entered.serial))
			}
			Unscoped => (walk, compared, Err(Unscoped))
		}
		var $tests = start
		for each in switch.cases {
			match each.test {
				Matches(tree) => {
					$tests = KavaOwnership.value(inner, tree, Lent, $tests)?
				}
				Otherwise => {}
			}
		}
		var $falling = Ends
		var $jumps = []
		var $gathered = $tests.gathered
		for each in switch.cases {
			entry = match $falling {
				Falls(path) => KavaOwnership.joined($tests.path, path)
				Ends => $tests.path
			}
			hoisted = KavaOwnership.with_hoisted(
				inner,
				each.statements,
				{ path: entry, gathered: $gathered },
			)?
			out = KavaOwnership.statements(inner, each.statements, hoisted)?
			$falling = out.falls
			$jumps = List.concat($jumps, out.jumps)
			$gathered = out.gathered
		}
		has_default = switch.cases.any(
			|each| match each.test {
				Otherwise => True
				Matches(_) => False
			},
		)
		is_mine = |jump| jump.kind == Breaks and jump.label == Unlabelled
		leaving = List.concat(
			KavaOwnership.falls_paths({ falls: $falling, jumps: [], gathered: $gathered }),
			$jumps.keep_if(is_mine).map(|jump| jump.path),
		)
		all_leaving = if has_default {
			leaving
		} else {
			leaving.append($tests.path)
		}
		falls = match all_leaving.first() {
			Ok(first) => Falls(KavaOwnership.joined_all(first, all_leaving.drop_first(1)))
			Err(ListWasEmpty) => Ends
		}
		out = {
			falls: falls,
			jumps: $jumps.drop_if(is_mine),
			gathered: $gathered,
		}
		match serial {
			Ok(number) => Ok(KavaOwnership.out_pruned(out, number))
			Err(Unscoped) => Ok(out)
		}
	}

	## A pattern's names given values: each live again, or refused when it
	## can't take one.
	pattern_bound : KavaOwnership.Walk,
	Ast.Pattern,
	KavaOwnership.State -> Try(
		KavaOwnership.State,
		Lexer.Fault,
	)
	pattern_bound = |walk, given, state| match given {
		Leaf(ToName(name, slot, at)) => if walk.declaring {
			match KavaOwnership.id_of(walk, slot) {
				Ok(id) => Ok(KavaOwnership.with_path(state, KavaOwnership.renewed(state.path, id)))
				Err(Unplaced) => Ok(state)
			}
		} else {
			KavaOwnership.name_assigned(walk, { name, slot, at }, state)
		}
		Leaf(ToMember(object, _)) => KavaOwnership.value(walk, object, Lent, state)
		Leaf(ToIndex(object, key)) => {
			read = KavaOwnership.value(walk, object, Lent, state)?
			KavaOwnership.value(walk, key, Lent, read)
		}
		ArrayPattern(items, rest) => {
			var $state = state
			for item in items {
				match item {
					Item(inner, default) => {
						$state = KavaOwnership.default_walked(walk, default, $state)?
						$state = KavaOwnership.pattern_bound(walk, inner, $state)?
					}
					Hole => {}
				}
			}
			KavaOwnership.rest_bound(walk, rest, $state)
		}
		ObjectPattern(properties, rest) => {
			var $state = state
			for property in properties {
				$state = KavaOwnership.default_walked(walk, property.default, $state)?
				$state = KavaOwnership.pattern_bound(walk, property.pattern, $state)?
			}
			KavaOwnership.rest_bound(walk, rest, $state)
		}
	}

	default_walked : KavaOwnership.Walk,
	Ast.Default,
	KavaOwnership.State -> Try(
		KavaOwnership.State,
		Lexer.Fault,
	)
	default_walked = |walk, default, state| match default {
		Defaulted(tree) => KavaOwnership.value(walk, tree, Moved, state)
		NoDefault => Ok(state)
	}

	rest_bound : KavaOwnership.Walk,
	Ast.Rest,
	KavaOwnership.State -> Try(
		KavaOwnership.State,
		Lexer.Fault,
	)
	rest_bound = |walk, rest, state| match rest {
		RestOf(inner) => KavaOwnership.pattern_bound(walk, inner, state)
		NoRest => Ok(state)
	}

	# ---- functions -------------------------------------------------------------

	## A function made here: its body judged in a walk of its own, and each
	## owned variable it captures taken by it, spent here.
	function_made : KavaOwnership.Walk,
	Ast.FunctionDefinition,
	KavaOwnership.State -> Try(
		KavaOwnership.State,
		Lexer.Fault,
	)
	function_made = |walk, definition, state| {
		entered = KavaOwnership.scope_entered(walk, state)
		inner = { ..entered.walk, function: entered.serial }
		holds = walk.facts.parameters.find_first(
			|fact| KavaOwnership.is_place(definition.at, fact.line, fact.column),
		)
		var $gathered = entered.state.gathered
		var $path = state.path
		match holds {
			Ok(fact) => {
				$gathered = {
					..$gathered,
					matched: $gathered.matched.append({ line: fact.line, column: fact.column }),
				}
				var $index = 0
				for held in fact.holds {
					mode = match held.hold {
						Shared => Plain
						Owned => Owned
						Lent => LentParameter
						InOut => InOut
					}
					place = KavaOwnership.parameter_index(definition, $index)
					match (mode, place) {
						(Plain, _) => {}
						(_, Ok(index)) => {
							$path = KavaOwnership.with_tracked(
								$path,
								{
									id: { scope: entered.serial, index: index },
									name: held.name,
									mode: mode,
									status: Live,
									owner: entered.serial,
								},
							)
						}
						(_, Err(NoName)) => {}
					}
					$index = $index + 1
				}
			}
			Err(NotFound) => {}
		}
		outer_captured = $gathered.captured
		inside = { path: $path, gathered: { ..$gathered, captured: [] } }
		bound = match definition.binding {
			Plain => inside
			Patterned({ items, rest }) => {
				var $state = inside
				for item in items {
					$state = KavaOwnership.default_walked(inner, item.default, $state)?
					$state = KavaOwnership.pattern_bound(
						{ ..inner, declaring: True },
						item.pattern,
						$state,
					)?
				}
				KavaOwnership.rest_bound({ ..inner, declaring: True }, rest, $state)?
			}
		}
		out = KavaOwnership.statements(inner, definition.statements, bound)?
		captured = out.gathered.captured
		var $after = state.path
		var $still = outer_captured
		for id in captured {
			match KavaOwnership.tracked_of(state.path, id) {
				Ok(tracked) if tracked.owner == walk.function => {
					match KavaOwnership.spent_why(tracked.name, tracked.status) {
						Ok({}) => {}
						Err(why) => {
							return Err(
								KavaOwnership.fault_at(
									definition.at,
									"${why}, and the closure here would take it",
								),
							)
						}
					}
					$after = KavaOwnership.spent_at($after, tracked, definition.at.line)
				}
				_ => {
					if !$still.contains(id) {
						$still = $still.append(id)
					}
				}
			}
		}
		Ok({ path: $after, gathered: { ..out.gathered, captured: $still } })
	}

	## The place in a function's scope of its parameter numbered `number`,
	## when that parameter is a name.
	parameter_index : Ast.FunctionDefinition, U64 -> Try(U64, [NoName])
	parameter_index = |definition, number| match definition.binding {
		Plain => if number < definition.parameters.len() {
			Ok(number)
		} else {
			Err(NoName)
		}
		Patterned({ items, rest }) => {
			leaf = match items.get(number) {
				Ok(item) => item.pattern
				Err(OutOfBounds) => match rest {
					RestOf(inner) if number == items.len() => inner
					_ => return Err(NoName)
				}
			}
			match leaf {
				Leaf(
					ToName(
						_,
						Local({ hops: 0, index }),
						_,
					),
				) => Ok(index)
				_ => Err(NoName)
			}
		}
	}

	# ---- expressions -----------------------------------------------------------

	## Methods that may give back their receiver itself (a string's `slice`
	## of the whole, `trim` of nothing to trim): called on an owned value,
	## they would share it.
	gives_back : List(Str)
	gives_back = [
		"slice",
		"substring",
		"trim",
		"trimStart",
		"trimEnd",
		"concat",
		"padStart",
		"padEnd",
		"replace",
		"replaceAll",
		"repeat",
		"toString",
		"valueOf",
		"toUpperCase",
		"toLowerCase",
		"split",
		"at",
	]

	## Whether an operand of `+` makes the sum a new value whatever the other
	## is: a string of at least one character, or a number.
	is_lengthening : Ast.Expression -> Bool
	is_lengthening = |tree| match tree {
		Text(text) => !text.is_empty()
		Number(_) => True
		_ => False
	}

	is_console_log : Ast.Expression -> Bool
	is_console_log = |callee| match callee {
		Member(
			Name("console", Global(_), _),
			"log",
			_,
		) => True
		_ => False
	}

	## Where an expression's text starts, for the ones an argument's hold can
	## be read at.
	first_place : Ast.Expression -> Try(Ast.Where, [Unplaced])
	first_place = |tree| match tree {
		Name(_, _, at) => Ok(at)
		Member(object, _, _) => KavaOwnership.first_place(object)
		Index(object, _, _) => KavaOwnership.first_place(object)
		Call(callee, _, _) => KavaOwnership.first_place(callee)
		New(_, _, at) => Ok(at)
		_ => Err(Unplaced)
	}

	values : KavaOwnership.Walk, List(Ast.Expression), KavaOwnership.Role, KavaOwnership.State -> Try(KavaOwnership.State, Lexer.Fault)
	values = |walk, trees, role, state| {
		var $state = state
		for tree in trees {
			$state = KavaOwnership.value(walk, tree, role, $state)?
		}
		Ok($state)
	}

	## Two ways an expression may take, joined.
	either : KavaOwnership.State, KavaOwnership.State -> KavaOwnership.State
	either = |one, other| {
		path: KavaOwnership.joined(one.path, other.path),
		gathered: other.gathered,
	}

	value : KavaOwnership.Walk,
	Ast.Expression,
	KavaOwnership.Role,
	KavaOwnership.State -> Try(
		KavaOwnership.State,
		Lexer.Fault,
	)
	value = |walk, tree, role, state| match tree {
		Name(name, slot, at) => KavaOwnership.name_used(
			walk,
			{ name, slot, at, role },
			state,
		)
		Template(texts, parts) => {
			part_role = if texts.any(|text| !text.is_empty()) {
				Lent
			} else {
				Kept
			}
			KavaOwnership.values(walk, parts, part_role, state)
		}
		ArrayLit(items) => KavaOwnership.elements(walk, items, Moved, state)
		ObjectLit(parts) => {
			var $state = state
			for part in parts {
				$state = match part {
					Field(property) => KavaOwnership.value(walk, property.value, Moved, $state)?
					Spread(spread, _) => KavaOwnership.value(walk, spread, Lent, $state)?
				}
			}
			Ok($state)
		}
		Unary(_, operand, _) => KavaOwnership.value(walk, operand, Lent, state)
		Binary(Add, left, right, _) => {
			left_role = if KavaOwnership.is_lengthening(right) {
				Lent
			} else {
				Kept
			}
			right_role = if KavaOwnership.is_lengthening(left) {
				Lent
			} else {
				Kept
			}
			read = KavaOwnership.value(walk, left, left_role, state)?
			KavaOwnership.value(walk, right, right_role, read)
		}
		Binary(_, left, right, _) => {
			read = KavaOwnership.value(walk, left, Lent, state)?
			KavaOwnership.value(walk, right, Lent, read)
		}
		Logical(_, left, right) => {
			side_role = if role == Test {
				Test
			} else {
				Kept
			}
			read = KavaOwnership.value(walk, left, side_role, state)?
			taken = KavaOwnership.value(walk, right, side_role, read)?
			Ok(KavaOwnership.either(read, taken))
		}
		Conditional(test, yes, no) => {
			tested = KavaOwnership.value(walk, test, Test, state)?
			yes_state = KavaOwnership.value(walk, yes, role, tested)?
			no_state = KavaOwnership.value(
				walk,
				no,
				role,
				{ path: tested.path, gathered: yes_state.gathered },
			)?
			Ok(KavaOwnership.either(yes_state, no_state))
		}
		Assign(target, operator, given, at) => KavaOwnership.assignment(
			walk,
			{ target, operator, given, at },
			state,
		)
		Update(target, _, _, _) => match target {
			ToName(name, slot, at) => {
				read = KavaOwnership.name_used(
					walk,
					{ name, slot, at, role: Lent },
					state,
				)?
				KavaOwnership.name_assigned(walk, { name, slot, at }, read)
			}
			ToMember(object, _) => KavaOwnership.value(walk, object, Lent, state)
			ToIndex(object, key) => {
				read = KavaOwnership.value(walk, object, Lent, state)?
				KavaOwnership.value(walk, key, Lent, read)
			}
		}
		Member(object, _, _) => KavaOwnership.value(walk, object, Lent, state)
		OptionalMember(object, _, _) => KavaOwnership.value(walk, object, Lent, state)
		Index(object, key, _) => {
			read = KavaOwnership.value(walk, object, Lent, state)?
			KavaOwnership.value(walk, key, Lent, read)
		}
		OptionalIndex(object, key, _) => {
			read = KavaOwnership.value(walk, object, Lent, state)?
			KavaOwnership.value(walk, key, Lent, read)
		}
		Call(callee, arguments, _) => KavaOwnership.call(walk, { callee, arguments }, state)
		OptionalCall(callee, arguments, _) => KavaOwnership.call(walk, { callee, arguments }, state)
		Chain(chain) => KavaOwnership.value(walk, chain, role, state)
		Function(definition) => KavaOwnership.function_made(walk, definition.unbox(), state)
		Destructure(pattern, given, _) => {
			read = KavaOwnership.value(walk, given, Moved, state)?
			KavaOwnership.pattern_bound(walk, pattern, read)
		}
		New(callee, arguments, _) => {
			read = KavaOwnership.value(walk, callee, Lent, state)?
			KavaOwnership.elements(walk, arguments, Kept, read)
		}
		Instance(_, methods) => KavaOwnership.value(walk, methods, Moved, state)
		InstanceOf(given, class, _, _) => {
			read = KavaOwnership.value(walk, given, Lent, state)?
			KavaOwnership.value(walk, class, Lent, read)
		}
		_ => Ok(state)
	}

	elements : KavaOwnership.Walk, List(Ast.Element), KavaOwnership.Role, KavaOwnership.State -> Try(KavaOwnership.State, Lexer.Fault)
	elements = |walk, items, role, state| {
		var $state = state
		for item in items {
			$state = match item {
				Single(tree) => KavaOwnership.value(walk, tree, role, $state)?
				Spread(tree, _) => KavaOwnership.value(walk, tree, Lent, $state)?
			}
		}
		Ok($state)
	}

	## Whether a name stands for the variable `id`.
	is_variable : KavaOwnership.Walk, Ast.Expression, KavaOwnership.VarId -> Bool
	is_variable = |walk, tree, id| match tree {
		Name(_, slot, _) => KavaOwnership.id_of(walk, slot) == Ok(id)
		_ => False
	}

	## Whether an expression names the variable `id` anywhere outside a
	## function written in it.
	names_variable : KavaOwnership.Walk, Ast.Expression, KavaOwnership.VarId -> Bool
	names_variable = |walk, tree, id| {
		inside = |inner| KavaOwnership.names_variable(walk, inner, id)
		element_names = |items| items.any(
			|item| match item {
				Single(inner) => inside(inner)
				Spread(inner, _) => inside(inner)
			},
		)
		match tree {
			Name(_, slot, _) => KavaOwnership.id_of(walk, slot) == Ok(id)
			Template(_, parts) => parts.any(inside)
			ArrayLit(items) => element_names(items)
			Unary(_, operand, _) => inside(operand)
			Binary(_, left, right, _) => inside(left) or inside(right)
			Logical(_, left, right) => inside(left) or inside(right)
			Conditional(test, yes, no) => inside(test) or inside(yes) or inside(no)
			Member(object, _, _) => inside(object)
			Index(object, key, _) => inside(object) or inside(key)
			Call(callee, arguments, _) => inside(callee) or element_names(arguments)
			Chain(chain) => inside(chain)
			_ => False
		}
	}

	assignment : KavaOwnership.Walk,
	{
		target : Ast.Target,
		operator : Ast.AssignmentOperator,
		given : Ast.Expression,
		at : Ast.Where,
	},
	KavaOwnership.State -> Try(KavaOwnership.State, Lexer.Fault)
	assignment = |walk, assigned, state| {
		{ target, operator, given, at } = assigned
		match target {
			ToName(name, slot, name_at) => {
				owned_id = match KavaOwnership.id_of(walk, slot) {
					Ok(id) => match KavaOwnership.tracked_of(state.path, id) {
						Ok(tracked) if tracked.owner == walk.function and (tracked.mode == Owned or tracked.mode == OwnedConst) => Ok(id)
						_ => Err(NotOwned)
					}
					Err(Unplaced) => Err(NotOwned)
				}
				match (operator, given, owned_id) {
					(
						Set,
						Binary(
							Add,
							Name(appended, appended_slot, appended_at),
							piece,
							operator_at,
						),
						Ok(id),
					) if KavaOwnership.is_variable(
						walk,
						Name(appended, appended_slot, appended_at),
						id,
					) => {
						# The owned append, `s = s + piece`.
						read = KavaOwnership.name_used(
							walk,
							{
								name: appended,
								slot: appended_slot,
								at: appended_at,
								role: Lent,
							},
							state,
						)?
						pieced = KavaOwnership.value(walk, piece, Lent, read)?
						assigned_state = KavaOwnership.name_assigned(
							walk,
							{ name, slot, at: name_at },
							pieced,
						)?
						made = {
							name: KavaOwnership.place_of(appended_at),
							operator: KavaOwnership.place_of(operator_at),
							form: Plus,
						}
						Ok(KavaOwnership.with_append(assigned_state, made))
					}
					(Combine(Add), _, Ok(_)) => {
						# The owned append, `s += piece`.
						read = KavaOwnership.name_used(
							walk,
							{
								name,
								slot,
								at: name_at,
								role: Lent,
							},
							state,
						)?
						pieced = KavaOwnership.value(walk, given, Lent, read)?
						assigned_state = KavaOwnership.name_assigned(
							walk,
							{ name, slot, at: name_at },
							pieced,
						)?
						made = {
							name: KavaOwnership.place_of(name_at),
							operator: KavaOwnership.place_of(at),
							form: PlusAssign,
						}
						Ok(KavaOwnership.with_append(assigned_state, made))
					}
					(Set, _, _) => {
						given_state = KavaOwnership.value(walk, given, Moved, state)?
						KavaOwnership.name_assigned(
							walk,
							{ name, slot, at: name_at },
							given_state,
						)
					}
					(Combine(_), _, _) => {
						read = KavaOwnership.name_used(
							walk,
							{
								name,
								slot,
								at: name_at,
								role: Lent,
							},
							state,
						)?
						given_state = KavaOwnership.value(walk, given, Lent, read)?
						KavaOwnership.name_assigned(
							walk,
							{ name, slot, at: name_at },
							given_state,
						)
					}
					(Logically(_), _, _) => {
						read = KavaOwnership.name_used(
							walk,
							{
								name,
								slot,
								at: name_at,
								role: Test,
							},
							state,
						)?
						given_state = KavaOwnership.value(walk, given, Moved, read)?
						assigned_state = KavaOwnership.name_assigned(
							walk,
							{ name, slot, at: name_at },
							given_state,
						)?
						Ok(KavaOwnership.either(read, assigned_state))
					}
				}
			}
			ToMember(object, _) => {
				read = KavaOwnership.value(walk, object, Lent, state)?
				given_role = match operator {
					Combine(_) => Lent
					_ => Moved
				}
				KavaOwnership.value(walk, given, given_role, read)
			}
			ToIndex(object, key) => {
				read = KavaOwnership.value(walk, object, Lent, state)?
				keyed = KavaOwnership.value(walk, key, Lent, read)?
				given_role = match operator {
					Combine(_) => Lent
					_ => Moved
				}
				KavaOwnership.value(walk, given, given_role, keyed)
			}
		}
	}

	with_append : KavaOwnership.State, KavaOwnership.Append -> KavaOwnership.State
	with_append = |state, made| {
		gathered = state.gathered
		if gathered.appends.contains(made) {
			state
		} else {
			{ ..state, gathered: { ..gathered, appends: gathered.appends.append(made) } }
		}
	}

	## A call: its callee read, and each argument in the role its hold and
	## the callee's parameter give it.
	call : KavaOwnership.Walk,
	{
		callee : Ast.Expression,
		arguments : List(Ast.Element),
	},
	KavaOwnership.State -> Try(KavaOwnership.State, Lexer.Fault)
	call = |walk, called, state| {
		{ callee, arguments } = called
		callee_state = match callee {
			Member(object, method, _) => {
				object_role = if KavaOwnership.gives_back.contains(method) {
					Kept
				} else {
					Lent
				}
				KavaOwnership.value(walk, object, object_role, state)?
			}
			_ => KavaOwnership.value(walk, callee, Lent, state)?
		}
		known = match callee {
			Name(_, slot, _) => match KavaOwnership.id_of(walk, slot) {
				Ok(id) => match state.gathered.callees.find_first(|known_callee| known_callee.id == id) {
					Ok(found) => Ok(found)
					Err(NotFound) => Err(Unknown)
				}
				Err(Unplaced) => Err(Unknown)
			}
			_ => Err(Unknown)
		}
		is_log = KavaOwnership.is_console_log(callee)
		var $state = callee_state
		var $number = 0
		for argument in arguments {
			match argument {
				Spread(tree, _) => {
					$state = KavaOwnership.value(walk, tree, Lent, $state)?
				}
				Single(tree) => {
					hold = match KavaOwnership.first_place(tree) {
						Ok(at) => KavaOwnership.argument_hold(walk, at)
						Err(Unplaced) => Shared
					}
					parameter = match known {
						Ok(found) => match found.holds.get($number) {
							Ok(held) => Ok({
								callee: found.name,
								name: held.name,
								hold: held.hold,
							})
							Err(OutOfBounds) => Err(Unknown)
						}
						Err(Unknown) => Err(Unknown)
					}
					written = match tree {
						Name(name, _, _) => name
						_ => "the argument"
					}
					place = match KavaOwnership.first_place(tree) {
						Ok(at) => at
						Err(Unplaced) => { line: 0, column: 0 }
					}
					refused = |why| Err(KavaOwnership.fault_at(place, why))
					role = match (hold, parameter) {
						(InOut, Ok(param)) if param.hold != InOut => return refused("`${param.callee}`'s parameter `${param.name}` is not `inout`")
						(_, Ok(param)) if param.hold == InOut and hold != InOut => return refused("`${param.callee}` lends its parameter `${param.name}` for change: write `inout ${written}`")
						(Shared, Ok(param)) if param.hold == Owned and KavaOwnership.is_name(tree) => return refused("`${param.callee}` takes its parameter `${param.name}`: hand `${written}` over (`own ${written}`)")
						(Owned, _) => Handed
						(Lent, _) => Lent
						(InOut, _) => LentForChange
						(Shared, Ok(param)) if param.hold == Lent => Lent
						(Shared, _) if is_log => Lent
						(Shared, _) => Kept
					}
					if hold == InOut {
						match tree {
							Name(_, slot, _) => match KavaOwnership.id_of(walk, slot) {
								Ok(id) => {
									others = arguments.drop_at($number)
									is_named_again = others.any(
										|other| match other {
											Single(inner) => KavaOwnership.names_variable(
												walk,
												inner,
												id,
											)
											Spread(inner, _) => KavaOwnership.names_variable(
												walk,
												inner,
												id,
											)
										},
									)
									if is_named_again or KavaOwnership.names_variable(
										walk,
										callee,
										id,
									) {
										return refused("`${written}` is lent for change in this call, and used in it again")
									}
								}
								Err(Unplaced) => {}
							}
							_ => {}
						}
					}
					$state = KavaOwnership.value(walk, tree, role, $state)?
				}
			}
			$number = $number + 1
		}
		Ok($state)
	}

	is_name : Ast.Expression -> Bool
	is_name = |tree| match tree {
		Name(_, _, _) => True
		_ => False
	}
}
