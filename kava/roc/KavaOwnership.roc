## This module holds KavaScript's ownership rules, judged on the program's
## tree: the subset's own parse of the program with every addition blanked
## out (`found_in`), each byte where it was, so a name's line and column are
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
## **A USE OF AN OWNED VARIABLE IS ONE OF THREE THINGS** (`Handling`):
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
## with the state of every variable it can reach (`Flow`), the states joined
## where two ways meet (an `if`'s, a loop's head, a `switch`, a `catch`), so
## a use after a hand-over on some way there is refused (`MaybeSpent`). A
## plain variable handed over with `own a` is held to the same rule in its
## own function; a closure's use of one is the checked build's poison's to
## catch.
##
## An `inout` parameter is read and changed in place, never given a new
## value (code would not carry it back), handed over, shared or captured;
## an `inout a` argument is a variable the call uses nowhere else. A call
## of a function declared in the program is held to its parameters' holds:
## an `own` parameter takes `own a` or a new value, an `inout` one
## `inout a`, a `lent` one lends a bare name.
##
## **OWNERSHIP IS DEEP.** A held variable (owned, lent or lent for change)
## holds its items: what `xs[i]`, `o.k` (but `length` and `size`) and the
## methods that give an item back (`part_methods`: `m.get(k)`, `xs.find(f)`)
## reach is lent by it (`part_of`), read or changed in place and never kept,
## handed over or spread into a copy; it leaves only by `take`, kava's method
## on a Map and an Array (`m.take(k)`, which changes its receiver and so is
## refused on a lent one). A loop's item over a held container, and a
## callback's over its items (`visited_parameters`, the callback written in
## place), is held as an item it lends (`Part`), kept or captured nowhere.
## An item whose declared type is a value (a number, a string, a boolean, a
## bigint) is shared freely, since nothing changes it in place. `own` after
## `=` (`o.k = own v`) hands the name over as a call's `own v` does.
##
## It answers where each owned variable was handed over by a hand-over the
## reader didn't write (`moves`, the checked build's poison goes there) and
## each owned append (`appends`), which costs O(1) amortized and which
## js-x86 is to make in place, and each `take` (`takes`), which the modes
## write as kava's method (KavaChecks.take_method).
import js.Ast
import js.Lexer
import js.Parser
import Edits
import KavaState
import KavaTypes

KavaOwnership :: [].{

	Hold : [Shared, Owned, Lent, InOut]

	## A held variable's declared type, when it has one: what says whether its
	## items are values (numbers, strings, booleans, bigints), which are never
	## changed in place and so are shared freely.
	Typing : [Typed(KavaTypes.Shape), Untyped]

	## A place in the program's text.
	Place : { line : U64, column : U64 }

	## A parameter's name and how it is held.
	Held : { name : Str, hold : KavaOwnership.Hold }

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
				shape : KavaOwnership.Typing,
			},
		),
		parameters : List(
			{
				line : U64,
				column : U64,
				holds : List(KavaOwnership.Held),
				shapes : List({ name : Str, shape : KavaOwnership.Typing }),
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
	## Each `take` is placed by the `.` or `?.` before it, which checked and
	## strip modes write as kava's method (`m[$kava_take()](k)`), and by its
	## call's place, which js-x86's bytecode carries (`take_calls`).
	Found : {
		moves : List(KavaOwnership.Place),
		appends : List(KavaOwnership.Append),
		takes : List(KavaOwnership.Place),
		take_calls : List(KavaOwnership.Place),
	}

	## How a variable is held; `Part` is an item lent by the container named,
	## a loop's item or a callback's parameter over its items.
	Mode : [
		Plain,
		Owned,
		OwnedConst,
		InOut,
		LentParameter,
		Part(KavaOwnership.Container),
	]

	## The container a `Part` is an item of: its name, for a message, and
	## its variable, which says which container it is (a nested function's
	## own container may share a lent parameter's name).
	Container : { name : Str, variable : KavaOwnership.Variable }

	Status : [Live, Spent(U64), MaybeSpent(U64)]

	## A variable, by the scope it lives in (numbered as the walk meets
	## scopes) and its place there (Resolve's).
	Variable : { scope : U64, index : U64 }

	Tracked : {
		variable : KavaOwnership.Variable,
		name : Str,
		mode : KavaOwnership.Mode,
		status : KavaOwnership.Status,
		# The function the variable belongs to, by its scope's number.
		owner : U64,
		shape : KavaOwnership.Typing,
	}

	## What a way through the program knows: each variable it tracks.
	Path : List(KavaOwnership.Tracked)

	## A function the program declares, by the variable that names it, and
	## its parameters' holds.
	Callee : {
		variable : KavaOwnership.Variable,
		name : Str,
		holds : List(KavaOwnership.Held),
	}

	## What the walk gathers whatever way it takes.
	Gathered : {
		serial : U64,
		moves : List(KavaOwnership.Place),
		appends : List(KavaOwnership.Append),
		captured : List(KavaOwnership.Variable),
		# By the variable that names each, so a call finds its callee at once.
		callees : Dict(KavaOwnership.Variable, KavaOwnership.Callee),
		matched : List(KavaOwnership.Place),
		# Each variable spent anywhere, as it was then, for a `catch`.
		spent : List(KavaOwnership.Tracked),
		takes : List(KavaOwnership.Place),
		take_calls : List(KavaOwnership.Place),
	}

	## Where the walk stands: the facts, the scopes around it by number
	## (innermost last), the function it is in, and whether a pattern being
	## bound declares its names, which takes no assignment's checks.
	Walk : {
		facts : KavaOwnership.Facts,
		scopes : List(U64),
		function : U64,
		declaring : Bool,
	}

	## The walk at a place in the program: its path, what it gathered, and
	## where it stands.
	Flow : {
		path : KavaOwnership.Path,
		gathered : KavaOwnership.Gathered,
		walk : KavaOwnership.Walk,
	}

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

	## One pass of a loop, from its head: the paths that leave the loop, those
	## that come back to its head, and how the pass ended.
	Pass : {
		leaving_paths : List(KavaOwnership.Path),
		back_paths : List(KavaOwnership.Path),
		out : KavaOwnership.Out,
	}

	## What the value a name stands for is to the code around it.
	Handling : [Kept, Lent, Moved, Handed, LentForChange, Test]

	## A callback over a held container's items: the numbers of its
	## parameters that are the items, the container's name, and the items'
	## type.
	Items : [
		Items(
			{
				numbers : List(U64),
				container : KavaOwnership.Container,
				shape : KavaOwnership.Typing,
			},
		),
		NoItems,
	]

	## An expression that reaches into a held variable (`Held`, the variable
	## and the type of what was reached) and how: an item read (`xs[i]`), a
	## field (`o.k`), or a method that gives an item back (`m.get(k)`).
	Reached : { root : KavaOwnership.Tracked, shape : KavaOwnership.Typing }

	Reach : [Item, Field(Str), Got(Str)]

	# ---- the whole program -----------------------------------------------------

	## The refusal of a program whose text without its additions the subset's
	## parser refuses.
	not_in_subset : Str
	not_in_subset = "the program without its additions is not in the JavaScript subset"

	## The subset's parse of the program's text with every addition blanked
	## out, and the `cuts` too.
	tree_of : KavaState.State, List(Edits.Edit) -> Try(Ast.Program, Lexer.Fault)
	tree_of = |reader, cuts| {
		blank = match Edits.blank_additions(
			reader.src,
			[reader.strip_edits, reader.tree_cuts, cuts].join(),
		) {
			Ok(text) => text
			# Strip mode's edits only take text out, so each blanks.
			Err(Unblankable(at)) => {
				who = "KavaOwnership.tree_of"
				crash "${who}: strip mode's edit at byte ${at.to_str()} writes text"
			}
		}
		match Parser.program_of(blank, Core) {
			Ok(parsed) => Ok(parsed)
			Err(fault) => Err({ ..fault, why: "${KavaOwnership.not_in_subset}: ${fault.why}" })
		}
	}

	## The program a reader read, as the compiler reads it: the subset's
	## parse of its text with every addition blanked out (each byte where it
	## was, so the reader's tokens place the facts), and its ownership rules
	## judged.
	found_in : KavaState.State -> Try(
		{ tree : Ast.Program, found : KavaOwnership.Found },
		Lexer.Fault,
	)
	found_in = |reader| {
		# An `expect` is read as ordinary code of the top level: its keyword
		# alone is blanked out.
		words = reader.expects.map(
			|expected| {
				word = KavaState.token_at(reader, expected.keyword)
				Edits.deletion(
					reader.src,
					{
						start: word.start,
						end: word.end,
						side: SpacesAfter,
					},
				)
			},
		)
		tree = KavaOwnership.tree_of(reader, words)?
		KavaOwnership.expects_read_only(reader)?
		placed = |index| {
			here = KavaState.token_at(reader, index)
			{ line: here.line, column: here.column }
		}
		facts = {
			owned: reader.owned_declared.map(
				|declared| {
					here = placed(declared.index)
					is_this = |typed| typed.index == declared.index
					shape = match reader.typed_names.find_first(is_this) {
						Ok(typed) => Typed(typed.shape)
						Err(NotFound) => Untyped
					}
					{
						line: here.line,
						column: here.column,
						fixed: declared.fixed,
						shape: shape,
					}
				},
			),
			parameters: reader.parameter_holds.map(
				|held| {
					here = placed(held.site)
					typed = match reader.signatures.find_first(|signed| signed.site == held.site) {
						Ok(signed) => signed.parameters
						Err(NotFound) => []
					}
					shapes = typed.map(
						|parameter| {
							typing = match parameter.shape {
								Typed(declared, _) => Typed(declared)
								Untyped => Untyped
							}
							{ name: parameter.name, shape: typing }
						},
					)
					{
						line: here.line,
						column: here.column,
						holds: held.holds,
						shapes: shapes,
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
		found = KavaOwnership.findings(tree, facts)?
		Ok({ tree: tree, found: found })
	}

	## The program's ownership rules judged: what they found, or the first
	## fault.
	findings : Ast.Program, KavaOwnership.Facts -> Try(KavaOwnership.Found, Lexer.Fault)
	findings = |tree, facts| {
		start = {
			path: [],
			gathered: {
				serial: 0,
				moves: [],
				appends: [],
				captured: [],
				callees: Dict.empty(),
				matched: [],
				spent: [],
				takes: [],
				take_calls: [],
			},
			walk: {
				facts: facts,
				scopes: [],
				function: 0,
				declaring: False,
			},
		}
		out = KavaOwnership.block({ code: tree, flow: start })?
		for parameters in facts.parameters {
			place = { line: parameters.line, column: parameters.column }
			if !out.gathered.matched.contains(place) {
				line = parameters.line.to_str()
				unmatched = "the parameters' holds at line ${line} match no function"
				why = "${unmatched}, a fault of kava's own"
				return Err({
					why: why,
					line: parameters.line,
					column: parameters.column,
				})
			}
		}
		Ok({
			moves: out.gathered.moves,
			appends: out.gathered.appends,
			takes: out.gathered.takes,
			take_calls: out.gathered.take_calls,
		})
	}

	# ---- paths -----------------------------------------------------------------

	status_join : KavaOwnership.Status, KavaOwnership.Status -> KavaOwnership.Status
	status_join = |one, other| match (one, other) {
		(Live, Live) => Live
		(Spent(line), Spent(_)) => Spent(line)
		(MaybeSpent(line), _) => MaybeSpent(line)
		(_, MaybeSpent(line)) => MaybeSpent(line)
		(Spent(line), Live) => MaybeSpent(line)
		(Live, Spent(line)) => MaybeSpent(line)
	}

	## Two ways met: each variable spent on both is spent, and one spent on
	## one of them only is maybe spent.
	join : KavaOwnership.Path, KavaOwnership.Path -> KavaOwnership.Path
	join = |one, other| {
		var $variables = []
		for mine in one {
			status = match other.find_first(|theirs| theirs.variable == mine.variable) {
				Ok(theirs) => KavaOwnership.status_join(mine.status, theirs.status)
				Err(NotFound) => KavaOwnership.status_join(mine.status, Live)
			}
			$variables = $variables.append({ ..mine, status: status })
		}
		for theirs in other {
			if !one.any(|mine| mine.variable == theirs.variable) {
				status = KavaOwnership.status_join(Live, theirs.status)
				$variables = $variables.append({ ..theirs, status: status })
			}
		}
		$variables
	}

	join_all : KavaOwnership.Path, List(KavaOwnership.Path) -> KavaOwnership.Path
	join_all = |first, others| {
		var $path = first
		for other in others {
			$path = KavaOwnership.join($path, other)
		}
		$path
	}

	## The paths joined, or `Ends` when there are none.
	join_falls : List(KavaOwnership.Path) -> [Falls(KavaOwnership.Path), Ends]
	join_falls = |paths| match paths.first() {
		Ok(first) => Falls(KavaOwnership.join_all(first, paths.drop_first(1)))
		Err(ListWasEmpty) => Ends
	}

	is_same : KavaOwnership.Path, KavaOwnership.Path -> Bool
	is_same = |one, other| {
		is_in_other = |mine| other.any(
			|theirs| theirs.variable == mine.variable and theirs.status == mine.status,
		)
		one.len() == other.len() and one.all(is_in_other)
	}

	## The path without the variables of the scope numbered `serial`, which
	## it has left.
	prune : KavaOwnership.Path, U64 -> KavaOwnership.Path
	prune = |path, serial| path.drop_if(|tracked| tracked.variable.scope == serial)

	prune_out : KavaOwnership.Out, U64 -> KavaOwnership.Out
	prune_out = |out, serial| {
		falls: match out.falls {
			Falls(path) => Falls(KavaOwnership.prune(path, serial))
			Ends => Ends
		},
		jumps: out.jumps.map(|jump| { ..jump, path: KavaOwnership.prune(jump.path, serial) }),
		gathered: out.gathered,
	}

	falling : KavaOwnership.Flow -> KavaOwnership.Out
	falling = |flow| {
		falls: Falls(flow.path),
		jumps: [],
		gathered: flow.gathered,
	}

	## The flow a statement after `out` starts from, when one falls there,
	## standing where `walk` stands.
	next_flow : KavaOwnership.Out, KavaOwnership.Walk -> [Reached(KavaOwnership.Flow), Unreached]
	next_flow = |out, walk| match out.falls {
		Falls(path) => Reached({
			path: path,
			gathered: out.gathered,
			walk: walk,
		})
		Ends => Unreached
	}

	tracked_of : KavaOwnership.Path,
	KavaOwnership.Variable -> Try(
		KavaOwnership.Tracked,
		[NotFound],
	)
	tracked_of = |path, variable| path.find_first(|tracked| tracked.variable == variable)

	with_tracked : KavaOwnership.Path, KavaOwnership.Tracked -> KavaOwnership.Path
	with_tracked = |
		path,
		tracked,
	| path.drop_if(|other| other.variable == tracked.variable).append(tracked)

	## The flow with the variable spent at `line`, on its path and among
	## those spent anywhere.
	spend : KavaOwnership.Flow,
	{
		tracked : KavaOwnership.Tracked,
		line : U64,
	} -> KavaOwnership.Flow
	spend = |flow, { tracked, line }| {
		spent = { ..tracked, status: Spent(line) }
		gathered = flow.gathered
		{
			..flow,
			path: KavaOwnership.with_tracked(flow.path, spent),
			gathered: { ..gathered, spent: gathered.spent.append(spent) },
		}
	}

	## The path with the variable live again: given a new value.
	renew : KavaOwnership.Path, KavaOwnership.Variable -> KavaOwnership.Path
	renew = |path, variable| match KavaOwnership.tracked_of(path, variable) {
		Ok(tracked) => KavaOwnership.with_tracked(path, { ..tracked, status: Live })
		Err(NotFound) => path
	}

	with_path : KavaOwnership.Flow, KavaOwnership.Path -> KavaOwnership.Flow
	with_path = |flow, path| { ..flow, path: path }

	# ---- names -----------------------------------------------------------------

	variable_of : KavaOwnership.Walk, Ast.Slot -> Try(KavaOwnership.Variable, [Unplaced])
	variable_of = |walk, slot| match slot {
		Local({ hops, index }) => {
			count = walk.scopes.len()
			if hops < count {
				why = "KavaOwnership.variable_of: a local's scope is among the walk's"
				serial = walk.scopes.get(count - 1 - hops) ?? crash why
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

	is_place : Ast.Where, KavaOwnership.Place -> Bool
	is_place = |at, place| at.line == place.line and at.column == place.column

	place_of : Ast.Where -> KavaOwnership.Place
	place_of = |at| { line: at.line, column: at.column }

	## The hold an argument at `at` was written with.
	argument_hold : KavaOwnership.Walk, Ast.Where -> KavaOwnership.Hold
	argument_hold = |walk, at| {
		is_here = |fact| KavaOwnership.is_place(at, { line: fact.line, column: fact.column })
		match walk.facts.arguments.find_first(is_here) {
			Ok(fact) => fact.hold
			Err(NotFound) => Shared
		}
	}

	spent_why : Str, KavaOwnership.Status -> Try({}, Str)
	spent_why = |name, status| match status {
		Live => Ok({})
		Spent(line) => Err("`${name}` is spent: it was handed over at line ${line.to_str()}")
		MaybeSpent(line) => {
			handed = "it was handed over at line ${line.to_str()}"
			Err("`${name}` may be spent here: ${handed} on a way that reaches here")
		}
	}

	## A name read in its handling: the flow after, or why the rules refuse
	## it.
	name_used : {
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		handling : KavaOwnership.Handling,
	},
	KavaOwnership.Flow -> Try(KavaOwnership.Flow, Lexer.Fault)
	name_used = |used, flow| {
		{ name, slot, at, handling } = used
		walk = flow.walk
		named = "`${name}`"
		refused = |why| Err(KavaOwnership.fault_at(at, why))
		variable = match KavaOwnership.variable_of(walk, slot) {
			Ok(found) => found
			Err(Unplaced) => return Ok(flow)
		}
		match KavaOwnership.tracked_of(flow.path, variable) {
			Err(NotFound) =>
				if handling == Handed {
					tracked = {
						variable: variable,
						name: name,
						mode: Plain,
						status: Live,
						owner: walk.function,
						shape: Untyped,
					}
					Ok(KavaOwnership.spend(flow, { tracked, line: at.line }))
				} else {
					Ok(flow)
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
				hand_or_lend = "hand it over (`own ${name}`) or lend it (`lent ${name}`)"
				shares = "${named} is owned, and this use would share it: ${hand_or_lend}"
				lent_change = "${named} is lent for change (`inout`)"
				no_loan = "a closure can't take a loan"
				belongs = "${named} belongs to the closure that took it, which may run again"
				closure_hands = "${belongs}: it can't be handed over there"
				match (tracked.mode, handling) {
					(Plain, Handed) if !is_outer => Ok(
						KavaOwnership.spend(flow, { tracked, line: at.line }),
					)
					(Plain, _) => Ok(flow)
					(InOut, _) if is_outer => refused("${lent_change}, and ${no_loan}")
					(LentParameter, _) if is_outer => refused("${named} is lent, and ${no_loan}")
					(InOut, Moved) => refused("${lent_change}: it can't be handed over")
					(InOut, Handed) => refused("${lent_change}: it can't be handed over")
					(InOut, Kept) => refused("${lent_change}, and this use would share it")
					(InOut, _) => Ok(flow)
					(LentParameter, Moved) => refused("${named} is lent: it can't be handed over")
					(LentParameter, Handed) => refused("${named} is lent: it can't be handed over")
					(
						LentParameter,
						LentForChange,
					) => refused("${named} is lent: it can't be lent for change")
					(LentParameter, Kept) => refused("${named} is lent, and this use would keep it")
					(LentParameter, _) => Ok(flow)
					(Part(container), _) if is_outer => {
						refused("${named} is an item lent by `${container.name}`, and ${no_loan}")
					}
					(
						Part(container),
						Kept,
					) => refused(KavaOwnership.item_kept(name, container.name))
					(
						Part(container),
						Moved,
					) => refused(KavaOwnership.item_kept(name, container.name))
					(
						Part(container),
						Handed,
					) => refused(KavaOwnership.item_kept(name, container.name))
					(Part(_), _) => Ok(flow)
					(_, Kept) => refused(shares)
					(_, Moved) if is_outer => refused(closure_hands)
					(_, Handed) if is_outer => refused(closure_hands)
					(_, _) if is_outer => {
						gathered = flow.gathered
						captured = if gathered.captured.contains(variable) {
							gathered.captured
						} else {
							gathered.captured.append(variable)
						}
						Ok({ ..flow, gathered: { ..gathered, captured: captured } })
					}
					(_, Moved) => {
						spent = KavaOwnership.spend(flow, { tracked, line: at.line })
						gathered = spent.gathered
						moves = gathered.moves.append(KavaOwnership.place_of(at))
						Ok({ ..spent, gathered: { ..gathered, moves: moves } })
					}
					(_, Handed) => Ok(KavaOwnership.spend(flow, { tracked, line: at.line }))
					(_, _) => Ok(flow)
				}
			}
		}
	}

	## A name given a new value: refused for an owned `const` and an `inout`
	## parameter, and otherwise live again.
	name_assigned : {
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
	},
	KavaOwnership.Flow -> Try(KavaOwnership.Flow, Lexer.Fault)
	name_assigned = |assigned, flow| {
		variable = match KavaOwnership.variable_of(flow.walk, assigned.slot) {
			Ok(found) => found
			Err(Unplaced) => return Ok(flow)
		}
		named = "`${assigned.name}`"
		match KavaOwnership.tracked_of(flow.path, variable) {
			Ok(tracked) =>
				match tracked.mode {
					OwnedConst => {
						why = "${named} is an owned `const`: it can't be given a new value"
						Err(KavaOwnership.fault_at(assigned.at, why))
					}
					InOut => {
						lost = "a new value wouldn't reach the caller, so change it in place"
						why = "${named} is lent for change (`inout`): ${lost}"
						Err(KavaOwnership.fault_at(assigned.at, why))
					}
					_ => Ok(KavaOwnership.with_path(flow, KavaOwnership.renew(flow.path, variable)))
				}
			Err(NotFound) => Ok(flow)
		}
	}

	## The flow with the variable of a name tracked from here with `mode`,
	## live.
	declared_in : {
		name : Str,
		slot : Ast.Slot,
		mode : KavaOwnership.Mode,
		shape : KavaOwnership.Typing,
	},
	KavaOwnership.Flow -> KavaOwnership.Flow
	declared_in = |declaring, flow| match KavaOwnership.variable_of(flow.walk, declaring.slot) {
		Ok(variable) => {
			tracked = {
				variable: variable,
				name: declaring.name,
				mode: declaring.mode,
				status: Live,
				owner: flow.walk.function,
				shape: declaring.shape,
			}
			KavaOwnership.with_path(flow, KavaOwnership.with_tracked(flow.path, tracked))
		}
		Err(Unplaced) => flow
	}

	# ---- statements ------------------------------------------------------------

	## The flow inside a new scope, and the scope's number.
	scope_entered : KavaOwnership.Flow -> { flow : KavaOwnership.Flow, serial : U64 }
	scope_entered = |flow| {
		# The flow is taken apart before its parts change, so each has one
		# owner and changes in place (QUADRATIC.md, entry 12).
		{ path, gathered, walk } = flow
		serial = gathered.serial + 1
		inside = {
			path,
			gathered: { ..gathered, serial: serial },
			walk: { ..walk, scopes: walk.scopes.append(serial) },
		}
		{ flow: inside, serial: serial }
	}

	block : { code : Ast.Block, flow : KavaOwnership.Flow } -> Try(KavaOwnership.Out, Lexer.Fault)
	block = |{ code, flow }| match code.scoping {
		Scoped(_) => {
			entered = KavaOwnership.scope_entered(flow)
			out = KavaOwnership.statements({ codes: code.statements, flow: entered.flow })?
			Ok(KavaOwnership.prune_out(out, entered.serial))
		}
		Unscoped => KavaOwnership.statements({ codes: code.statements, flow })
	}

	## The statements in order, the scope's owned names and functions met
	## first (a function declaration is hoisted, and a closure in it may take
	## an owned name declared after it).
	statements : {
		codes : List(Ast.Statement),
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Out, Lexer.Fault)
	statements = |{ codes, flow }| {
		# The walk is read before the statements are, so nothing keeps the
		# flow given alive while its gathered lists grow (QUADRATIC.md,
		# entry 11).
		outer_walk = flow.walk
		var $flow = KavaOwnership.with_hoisted({ codes, flow })?
		var $jumps = []
		for each in codes {
			out = KavaOwnership.statement({ code: each, flow: $flow })?
			$jumps = List.concat($jumps, out.jumps)
			match KavaOwnership.next_flow(out, outer_walk) {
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

	## The flow with a scope's owned declarations tracked and its declared
	## functions' holds known, before its first statement.
	with_hoisted : {
		codes : List(Ast.Statement),
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	with_hoisted = |{ codes, flow }| {
		var $flow = flow
		for each in codes {
			match each {
				Declare(_, declarators) => {
					for declarator in declarators {
						match declarator.pattern {
							Leaf(ToName(name, slot, at)) => {
								$flow = KavaOwnership.owned_declared(
									{
										name,
										slot,
										at,
										count: declarators.len(),
										init: declarator.init,
									},
									$flow,
								)?
								match declarator.init {
									Initialized(Function(definition)) => {
										known = { name, slot, definition: definition.unbox() }
										$flow = KavaOwnership.callee_known(known, $flow)
									}
									_ => {}
								}
							}
							_ => {}
						}
					}
				}
				FunctionDeclaration(definition, slot) => {
					known = { name: definition.unbox().name, slot, definition: definition.unbox() }
					$flow = KavaOwnership.callee_known(known, $flow)
				}
				_ => {}
			}
		}
		Ok($flow)
	}

	## The flow with a declared name tracked as owned when `own let` or
	## `own const` declared it, of `count` declarators: its type the declared
	## one, or a string's or a number's when a literal starts it.
	owned_declared : {
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		count : U64,
		init : Ast.Init,
	},
	KavaOwnership.Flow -> Try(KavaOwnership.Flow, Lexer.Fault)
	owned_declared = |declaring, flow| {
		{ name, slot, at, count, init } = declaring
		is_here = |fact| KavaOwnership.is_place(at, { line: fact.line, column: fact.column })
		match flow.walk.facts.owned.find_first(is_here) {
			Ok(fact) => {
				if count > 1 {
					return Err(
						KavaOwnership.fault_at(at, "`own let` and `own const` declare one name"),
					)
				}
				mode = if fact.fixed {
					OwnedConst
				} else {
					Owned
				}
				shape = match (fact.shape, init) {
					(Typed(declared), _) => Typed(declared)
					(Untyped, Initialized(Text(_))) => Typed(Text)
					(Untyped, Initialized(Template(_, _))) => Typed(Text)
					(Untyped, Initialized(Number(_))) => Typed(Number)
					(Untyped, _) => Untyped
				}
				Ok(KavaOwnership.declared_in({ name, slot, mode, shape }, flow))
			}
			Err(NotFound) => Ok(flow)
		}
	}

	## The flow knowing a function's parameters' holds, by the variable that
	## names it: the reader's, or plain for each.
	callee_known : {
		name : Str,
		slot : Ast.Slot,
		definition : Ast.FunctionDefinition,
	},
	KavaOwnership.Flow -> KavaOwnership.Flow
	callee_known = |known, flow| {
		at = known.definition.at
		is_here = |fact| KavaOwnership.is_place(at, { line: fact.line, column: fact.column })
		holds = match flow.walk.facts.parameters.find_first(is_here) {
			Ok(fact) => fact.holds
			Err(NotFound) => known.definition.parameters.map(|name| { name: name, hold: Shared })
		}
		match KavaOwnership.variable_of(flow.walk, known.slot) {
			Ok(variable) => {
				callee = {
					variable: variable,
					name: known.name,
					holds: holds,
				}
				# The flow is taken apart and the Dict taken out of what it
				# gathered before the Dict grows, so it has one owner and grows
				# in place: read while the flow still held it, it was copied at
				# every function a scope declares (QUADRATIC.md, entry 12).
				{ path, gathered, walk } = flow
				callees = gathered.callees
				emptied = { ..gathered, callees: Dict.empty() }
				{
					path,
					gathered: { ..emptied, callees: callees.insert(variable, callee) },
					walk,
				}
			}
			Err(Unplaced) => flow
		}
	}

	statement : {
		code : Ast.Statement,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Out, Lexer.Fault)
	statement = |{ code, flow }| match code {
		Expression(tree) => {
			read = KavaOwnership.expression({ code: tree, handling: Lent, flow })?
			Ok(KavaOwnership.falling(read))
		}
		Declare(_, declarators) => {
			var $flow = flow
			for declarator in declarators {
				$flow = match declarator.init {
					Initialized(tree) => KavaOwnership.expression({
						code: tree,
						handling: Moved,
						flow: $flow,
					})?
					Uninitialized => $flow
				}
				$flow = KavaOwnership.pattern_declared({ code: declarator.pattern, flow: $flow })?
			}
			Ok(KavaOwnership.falling($flow))
		}
		FunctionDeclaration(definition, _) => {
			made = KavaOwnership.function_made({
				code: definition.unbox(),
				flow,
				lent_items: NoItems,
			})?
			Ok(KavaOwnership.falling(made))
		}
		If(test, yes, no) => {
			tested = KavaOwnership.expression({ code: test, handling: Test, flow })?
			yes_out = KavaOwnership.statement({ code: yes, flow: tested })?
			no_flow = { ..tested, gathered: yes_out.gathered }
			no_out = KavaOwnership.statement({ code: no, flow: no_flow })?
			paths = List.concat(
				KavaOwnership.falls_paths(yes_out),
				KavaOwnership.falls_paths(no_out),
			)
			Ok({
				falls: KavaOwnership.join_falls(paths),
				jumps: List.concat(yes_out.jumps, no_out.jumps),
				gathered: no_out.gathered,
			})
		}
		While(loop) => KavaOwnership.while_statement({ code: loop, flow })
		For(loop) => KavaOwnership.for_statement({ code: loop, flow })
		ForOf(loop) => KavaOwnership.for_of_statement({ code: loop, flow })
		BlockStatement(tree_block) => KavaOwnership.block({ code: tree_block, flow })
		Return(tree) => {
			given = KavaOwnership.expression({ code: tree, handling: Moved, flow })?
			Ok({ falls: Ends, jumps: [], gathered: given.gathered })
		}
		Throw(tree, _) => {
			given = KavaOwnership.expression({ code: tree, handling: Moved, flow })?
			Ok({ falls: Ends, jumps: [], gathered: given.gathered })
		}
		Try(tried) => KavaOwnership.try_statement({ code: tried, flow })
		Switch(switch) => KavaOwnership.switch_statement({ code: switch, flow })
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
			out = KavaOwnership.statement({ code: body, flow })?
			is_mine = |jump| jump.kind == Breaks and jump.label == Named(label)
			mine = out.jumps.keep_if(is_mine).map(|jump| jump.path)
			Ok({
				falls: KavaOwnership.join_falls(List.concat(KavaOwnership.falls_paths(out), mine)),
				jumps: out.jumps.drop_if(is_mine),
				gathered: out.gathered,
			})
		}
		Empty => Ok(KavaOwnership.falling(flow))
	}

	## Whether a jump is a loop's own: unlabelled, or to one of its labels.
	is_loop_jump : List(U64), KavaOwnership.Jump -> Bool
	is_loop_jump = |labels, jump| match jump.label {
		Unlabelled => True
		Named(label) => labels.contains(label)
	}

	## The paths of a loop's own continues among `jumps`.
	continue_paths : List(U64), List(KavaOwnership.Jump) -> List(KavaOwnership.Path)
	continue_paths = |labels, jumps| {
		is_mine = |jump| jump.kind == Continues and KavaOwnership.is_loop_jump(labels, jump)
		jumps.keep_if(is_mine).map(|jump| jump.path)
	}

	## The jumps but a loop's own continues.
	jumps_kept : List(U64), List(KavaOwnership.Jump) -> List(KavaOwnership.Jump)
	jumps_kept = |labels, jumps| {
		is_mine = |jump| jump.kind == Continues and KavaOwnership.is_loop_jump(labels, jump)
		jumps.drop_if(is_mine)
	}

	## A loop, its head's path settled: `pass` walks one pass from the head to
	## the head again, from `entry`.
	loop_out : {
		entry_flow : KavaOwnership.Flow,
		labels : List(U64),
		pass : KavaOwnership.Flow -> Try(KavaOwnership.Pass, Lexer.Fault),
	} -> Try(KavaOwnership.Out, Lexer.Fault)
	loop_out = |{ entry_flow, labels, pass }| {
		entry = entry_flow
		var $head = entry.path
		var $gathered = entry.gathered
		var $rounds = 0
		# Each pass walks the same body, so it meets the same moves and takes:
		# a pass after the first starts from the lists as they were at entry,
		# or each would be gathered once a pass and its edits overlap. (An
		# append is kept once by `with_append`.)
		moves_before = entry.gathered.moves.len()
		takes_before = entry.gathered.takes.len()
		take_calls_before = entry.gathered.take_calls.len()
		while $rounds < 16 {
			from = $gathered
			restarted = {
				..from,
				moves: from.moves.take_first(moves_before),
				takes: from.takes.take_first(takes_before),
				take_calls: from.take_calls.take_first(take_calls_before),
			}
			walked = pass({ ..entry, path: $head, gathered: restarted })?
			$gathered = walked.out.gathered
			continues = KavaOwnership.continue_paths(labels, walked.out.jumps)
			next = KavaOwnership.join_all(entry.path, List.concat(walked.back_paths, continues))
			if KavaOwnership.is_same(next, $head) {
				is_break = |jump| jump.kind == Breaks and KavaOwnership.is_loop_jump(labels, jump)
				breaks = walked.out.jumps.keep_if(is_break).map(|jump| jump.path)
				outer = walked.out.jumps.drop_if(|jump| KavaOwnership.is_loop_jump(labels, jump))
				leaving = List.concat(walked.leaving_paths, breaks)
				return Ok({
					falls: KavaOwnership.join_falls(leaving),
					jumps: outer,
					gathered: $gathered,
				})
			}
			$head = next
			$rounds = $rounds + 1
		}
		rises = "KavaOwnership.loop_out: a head settles, as a state only rises"
		crash rises
	}

	falls_paths : KavaOwnership.Out -> List(KavaOwnership.Path)
	falls_paths = |out| match out.falls {
		Falls(path) => [path]
		Ends => []
	}

	while_statement : {
		code : Ast.WhileLoop,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Out, Lexer.Fault)
	while_statement = |{ code, flow }| {
		labels = code.labels
		pass = |head| match code.order {
			TestFirst => {
				tested = KavaOwnership.expression({
					code: code.test,
					handling: Test,
					flow: head,
				})?
				out = KavaOwnership.statement({ code: code.body, flow: tested })?
				Ok({
					leaving_paths: [tested.path],
					back_paths: KavaOwnership.falls_paths(out),
					out: out,
				})
			}
			TestAfter => {
				out = KavaOwnership.statement({ code: code.body, flow: head })?
				reached = KavaOwnership.falls_paths(out).concat(
					KavaOwnership.continue_paths(labels, out.jumps),
				)
				match KavaOwnership.join_falls(reached) {
					Falls(path) => {
						before_test = { ..head, path: path, gathered: out.gathered }
						tested = KavaOwnership.expression({
							code: code.test,
							handling: Test,
							flow: before_test,
						})?
						kept = {
							..out,
							jumps: KavaOwnership.jumps_kept(labels, out.jumps),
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
		KavaOwnership.loop_out({ entry_flow: flow, labels, pass })
	}

	for_statement : {
		code : Ast.ForLoop,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Out, Lexer.Fault)
	for_statement = |{ code, flow }| {
		entered = KavaOwnership.scope_entered(flow)
		labels = code.labels
		started = KavaOwnership.statement({ code: code.init, flow: entered.flow })?
		begun = match KavaOwnership.next_flow(started, entered.flow.walk) {
			Reached(next) => next
			Unreached => return Ok(KavaOwnership.prune_out(started, entered.serial))
		}
		pass = |head| {
			tested = match code.test {
				Tested(tree) => KavaOwnership.expression({
					code: tree,
					handling: Test,
					flow: head,
				})?
				Always => head
			}
			body = KavaOwnership.statement({ code: code.body, flow: tested })?
			reached = KavaOwnership.falls_paths(body).concat(
				KavaOwnership.continue_paths(labels, body.jumps),
			)
			leaving = match code.test {
				Tested(_) => [tested.path]
				Always => []
			}
			kept_jumps = KavaOwnership.jumps_kept(labels, body.jumps)
			match KavaOwnership.join_falls(reached) {
				Falls(path) => {
					before_step = { ..head, path: path, gathered: body.gathered }
					stepped = match code.update {
						Updated(tree) => KavaOwnership.expression({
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
		out = KavaOwnership.loop_out({ entry_flow: begun, labels, pass })?
		Ok(KavaOwnership.prune_out(out, entered.serial))
	}

	for_of_statement : {
		code : Ast.ForOfLoop,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Out, Lexer.Fault)
	for_of_statement = |{ code, flow }| {
		walked = KavaOwnership.expression({ code: code.iterable, handling: Lent, flow })?
		entered = KavaOwnership.scope_entered(walked)
		# A held container's items are lent to the loop, each name bound.
		items = match KavaOwnership.held_of(code.iterable, flow) {
			Ok(held) if !KavaOwnership.are_items_values(held.shape) => Items({
				numbers: [],
				container: { name: held.root.name, variable: held.root.variable },
				shape: KavaOwnership.reached_shape(held.shape, Item),
			})
			_ => NoItems
		}
		pass = |head| {
			declared = KavaOwnership.pattern_declared({ code: code.pattern, flow: head })?
			bound = match items {
				Items(lent) => KavaOwnership.items_declared(
					{
						code: code.pattern,
						container: lent.container,
						shape: lent.shape,
					},
					declared,
				)
				NoItems => declared
			}
			body = KavaOwnership.statement({ code: code.body, flow: bound })?
			Ok({
				leaving_paths: [head.path],
				back_paths: KavaOwnership.falls_paths(body),
				out: body,
			})
		}
		out = KavaOwnership.loop_out({ entry_flow: entered.flow, labels: code.labels, pass })?
		Ok(KavaOwnership.prune_out(out, entered.serial))
	}

	## Where a `catch` starts: any way out of its block, and anything spent in
	## the block maybe spent, since a throw may come from anywhere in it.
	caught_path : { tried : KavaOwnership.Out, flow : KavaOwnership.Flow } -> KavaOwnership.Path
	caught_path = |{ tried, flow }| {
		ways_out = KavaOwnership.falls_paths(tried).concat(tried.jumps.map(|jump| jump.path))
		var $path = KavaOwnership.join_all(flow.path, ways_out)
		for spent in tried.gathered.spent.drop_first(flow.gathered.spent.len()) {
			line = match spent.status {
				Spent(at) => at
				MaybeSpent(at) => at
				Live => crash "KavaOwnership.caught_path: a variable spent is spent"
			}
			if flow.walk.scopes.contains(spent.variable.scope) {
				$path = KavaOwnership.with_tracked($path, { ..spent, status: MaybeSpent(line) })
			}
		}
		$path
	}

	try_statement : {
		code : Ast.TryStatement,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Out, Lexer.Fault)
	try_statement = |{ code, flow }| {
		tried = KavaOwnership.block({ code: code.block, flow })?
		caught = KavaOwnership.caught_path({ tried, flow })
		handled = match code.handler {
			Caught(clause) => {
				caught_flow = { ..flow, path: caught, gathered: tried.gathered }
				out = match clause.parameter {
					Bound(bound) => {
						entered = KavaOwnership.scope_entered(caught_flow)
						given = KavaOwnership.pattern_declared({ code: bound, flow: entered.flow })?
						inside = KavaOwnership.block({ code: clause.body, flow: given })?
						KavaOwnership.prune_out(inside, entered.serial)
					}
					Unbound => KavaOwnership.block({ code: clause.body, flow: caught_flow })?
				}
				paths = List.concat(
					KavaOwnership.falls_paths(tried),
					KavaOwnership.falls_paths(out),
				)
				{
					falls: KavaOwnership.join_falls(paths),
					jumps: List.concat(tried.jumps, out.jumps),
					gathered: out.gathered,
				}
			}
			Uncaught => tried
		}
		match code.finalizer {
			Finally(final_block) => {
				jumped = handled.jumps.map(|jump| jump.path)
				every = KavaOwnership.falls_paths(handled).concat(jumped)
				start = {
					..flow,
					path: KavaOwnership.join_all(caught, every),
					gathered: handled.gathered,
				}
				final_out = KavaOwnership.block({ code: final_block, flow: start })?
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
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Out, Lexer.Fault)
	switch_statement = |{ code, flow }| {
		compared = KavaOwnership.expression({ code: code.discriminant, handling: Lent, flow })?
		(start, serial) = match code.scoping {
			Scoped(_) => {
				entered = KavaOwnership.scope_entered(compared)
				(entered.flow, Ok(entered.serial))
			}
			Unscoped => (compared, Err(Unscoped))
		}
		var $tests = start
		for each in code.cases {
			match each.test {
				Matches(tree) => {
					$tests = KavaOwnership.expression({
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
			entry = KavaOwnership.join_all($tests.path, $falling)
			out = KavaOwnership.statements({
				codes: each.statements,
				flow: { ..$tests, path: entry, gathered: $gathered },
			})?
			$falling = KavaOwnership.falls_paths(out)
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
			falls: KavaOwnership.join_falls(all_leaving),
			jumps: $jumps.drop_if(is_mine),
			gathered: $gathered,
		}
		match serial {
			Ok(number) => Ok(KavaOwnership.prune_out(out, number))
			Err(Unscoped) => Ok(out)
		}
	}

	## A pattern's names declared: each live, with no assignment's checks.
	pattern_declared : {
		code : Ast.Pattern,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	pattern_declared = |{ code, flow }| {
		walk = flow.walk
		bound = KavaOwnership.pattern_bound({
			code,
			flow: { ..flow, walk: { ..walk, declaring: True } },
		})?
		Ok({ ..bound, walk: walk })
	}

	## A pattern's names given values: each live again, or refused when it
	## can't take one.
	pattern_bound : {
		code : Ast.Pattern,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	pattern_bound = |{ code, flow }| match code {
		Leaf(ToName(name, slot, at)) =>
			if flow.walk.declaring {
				match KavaOwnership.variable_of(flow.walk, slot) {
					Ok(variable) => Ok(
						KavaOwnership.with_path(flow, KavaOwnership.renew(flow.path, variable)),
					)
					Err(Unplaced) => Ok(flow)
				}
			} else {
				KavaOwnership.name_assigned({ name, slot, at }, flow)
			}
		Leaf(ToMember(object, _)) => KavaOwnership.expression({
			code: object,
			handling: Lent,
			flow,
		})
		Leaf(ToIndex(object, key)) => {
			read = KavaOwnership.expression({ code: object, handling: Lent, flow })?
			KavaOwnership.expression({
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
						$flow = KavaOwnership.default_walked({ code: default, flow: $flow })?
						$flow = KavaOwnership.pattern_bound({ code: inner, flow: $flow })?
					}
					Hole => {}
				}
			}
			KavaOwnership.rest_bound({ code: rest, flow: $flow })
		}
		ObjectPattern(properties, rest) => {
			var $flow = flow
			for property in properties {
				$flow = KavaOwnership.default_walked({ code: property.default, flow: $flow })?
				$flow = KavaOwnership.pattern_bound({ code: property.pattern, flow: $flow })?
			}
			KavaOwnership.rest_bound({ code: rest, flow: $flow })
		}
	}

	## A pattern's names declared as items lent by `container`, each of the
	## type it takes apart of `shape`, but those that are values.
	items_declared : {
		code : Ast.Pattern,
		container : KavaOwnership.Container,
		shape : KavaOwnership.Typing,
	},
	KavaOwnership.Flow -> KavaOwnership.Flow
	items_declared = |{ code, container, shape }, flow| match code {
		Leaf(ToName(name, slot, _)) =>
			if KavaOwnership.is_value(shape) {
				flow
			} else {
				KavaOwnership.declared_in(
					{
						name,
						slot,
						mode: Part(container),
						shape,
					},
					flow,
				)
			}
		Leaf(_) => flow
		ArrayPattern(items, rest) => {
			inner_shape = KavaOwnership.reached_shape(shape, Item)
			var $flow = flow
			for item in items {
				match item {
					Item(inner, _) => {
						taken = { code: inner, container, shape: inner_shape }
						$flow = KavaOwnership.items_declared(taken, $flow)
					}
					Hole => {}
				}
			}
			match rest {
				RestOf(inner) => KavaOwnership.items_declared(
					{ code: inner, container, shape: Untyped },
					$flow,
				)
				NoRest => $flow
			}
		}
		ObjectPattern(properties, rest) => {
			var $flow = flow
			for property in properties {
				field = KavaOwnership.reached_shape(shape, Field(property.key))
				taken = { code: property.pattern, container, shape: field }
				$flow = KavaOwnership.items_declared(taken, $flow)
			}
			match rest {
				RestOf(inner) => KavaOwnership.items_declared(
					{ code: inner, container, shape: Untyped },
					$flow,
				)
				NoRest => $flow
			}
		}
	}

	default_walked : {
		code : Ast.Default,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	default_walked = |{ code, flow }| match code {
		Defaulted(tree) => KavaOwnership.expression({ code: tree, handling: Moved, flow })
		NoDefault => Ok(flow)
	}

	rest_bound : {
		code : Ast.Rest,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	rest_bound = |{ code, flow }| match code {
		RestOf(inner) => KavaOwnership.pattern_bound({ code: inner, flow })
		NoRest => Ok(flow)
	}

	# ---- functions -------------------------------------------------------------

	## The path with each held parameter of a function tracked, its scope
	## numbered `serial`.
	parameters_tracked : {
		definition : Ast.FunctionDefinition,
		holds : List(KavaOwnership.Held),
		shapes : List({ name : Str, shape : KavaOwnership.Typing }),
		serial : U64,
		lent_items : KavaOwnership.Items,
	},
	KavaOwnership.Path -> KavaOwnership.Path
	parameters_tracked = |function, path| {
		var $path = path
		var $number = 0
		holds = if function.holds.is_empty() {
			function.definition.parameters.map(|name| { name: name, hold: Shared })
		} else {
			function.holds
		}
		for held in holds {
			declared = match function.shapes.find_first(|typed| typed.name == held.name) {
				Ok(typed) => typed.shape
				Err(NotFound) => Untyped
			}
			(mode, shape) = match (held.hold, function.lent_items) {
				(Shared, Items(visited)) if visited.numbers.contains($number) => (
					Part(visited.container),
					visited.shape,
				)
				(Shared, _) => (Plain, declared)
				(Owned, _) => (Owned, declared)
				(Lent, _) => (LentParameter, declared)
				(InOut, _) => (InOut, declared)
			}
			match (mode, KavaOwnership.parameter_index(function.definition, $number)) {
				(Plain, _) => {}
				(_, Ok(index)) => {
					tracked = {
						variable: { scope: function.serial, index: index },
						name: held.name,
						mode: mode,
						status: Live,
						owner: function.serial,
						shape: shape,
					}
					$path = KavaOwnership.with_tracked($path, tracked)
				}
				(_, Err(NoName)) => {}
			}
			$number = $number + 1
		}
		$path
	}

	## A function made here: its body judged in a walk of its own, and each
	## owned variable it captures taken by it, spent here.
	function_made : {
		code : Ast.FunctionDefinition,
		flow : KavaOwnership.Flow,
		lent_items : KavaOwnership.Items,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	function_made = |{ code, flow, lent_items: visited }| {
		# What the function's end puts back is read before its body is
		# walked, and the flow given is not read after, so nothing keeps it
		# alive while the body's gathered lists grow (QUADRATIC.md, entry 11).
		outer_path = flow.path
		outer_walk = flow.walk
		is_here = |fact| KavaOwnership.is_place(code.at, { line: fact.line, column: fact.column })
		matched_fact = outer_walk.facts.parameters.find_first(is_here)
		# The scope entered is taken apart, so what it gathered has one owner.
		{ flow: entered_flow, serial } = KavaOwnership.scope_entered(flow)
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
		path = KavaOwnership.parameters_tracked(tracking, outer_path)
		inside = {
			path: path,
			gathered: { ..emptied, matched: matched },
			walk: { ..entered_walk, function: serial },
		}
		bound = match code.binding {
			Plain => inside
			Patterned({ items, rest }) => {
				var $flow = inside
				for item in items {
					$flow = KavaOwnership.default_walked({ code: item.default, flow: $flow })?
					$flow = KavaOwnership.pattern_declared({ code: item.pattern, flow: $flow })?
				}
				match rest {
					RestOf(inner) => KavaOwnership.pattern_declared({ code: inner, flow: $flow })?
					NoRest => $flow
				}
			}
		}
		out = KavaOwnership.statements({ codes: code.statements, flow: bound })?
		var $after = {
			path: outer_path,
			gathered: out.gathered,
			walk: outer_walk,
		}
		var $still = outer_captured
		for variable in out.gathered.captured {
			match KavaOwnership.tracked_of(outer_path, variable) {
				Ok(tracked) if tracked.owner == outer_walk.function => {
					match KavaOwnership.spent_why(tracked.name, tracked.status) {
						Ok({}) => {}
						Err(why) => {
							return Err(
								KavaOwnership.fault_at(
									code.at,
									"${why}, and the closure here would take it",
								),
							)
						}
					}
					$after = KavaOwnership.spend($after, { tracked, line: code.at.line })
				}
				_ => if !$still.contains(variable) {
					$still = $still.append(variable)
				}
			}
		}
		Ok({ ..$after, gathered: { ..$after.gathered, captured: $still } })
	}

	## The place in a function's scope of its parameter numbered `number`,
	## when that parameter is a name.
	parameter_index : Ast.FunctionDefinition, U64 -> Try(U64, [NoName])
	parameter_index = |definition, number| match definition.binding {
		Plain =>
			if number < definition.parameters.len() {
				Ok(number)
			} else {
				Err(NoName)
			}
		Patterned({ items, rest }) => {
			leaf = match items.get(number) {
				Ok(item) => item.pattern
				Err(OutOfBounds) =>
					match rest {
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
	self_giving_methods : List(Str)
	self_giving_methods = [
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

	## Where the text of an expression that reaches into a held variable
	## starts, optional links and chains included (`xs?.[0]`): the held
	## variable's name, which every such expression starts with.
	reach_start : Ast.Expression -> Ast.Where
	reach_start = |tree| match tree {
		Name(_, _, at) => at
		Member(object, _, _) => KavaOwnership.reach_start(object)
		Index(object, _, _) => KavaOwnership.reach_start(object)
		Call(callee, _, _) => KavaOwnership.reach_start(callee)
		OptionalMember(object, _, _) => KavaOwnership.reach_start(object)
		OptionalIndex(object, _, _) => KavaOwnership.reach_start(object)
		OptionalCall(callee, _, _) => KavaOwnership.reach_start(callee)
		Chain(chain) => KavaOwnership.reach_start(chain)
		_ => crash "KavaOwnership.reach_start: a held variable is reached through its name"
	}

	expressions : {
		codes : List(Ast.Expression),
		handling : KavaOwnership.Handling,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	expressions = |{ codes, handling, flow }| {
		var $flow = flow
		for tree in codes {
			$flow = KavaOwnership.expression({ code: tree, handling, flow: $flow })?
		}
		Ok($flow)
	}

	## Two ways an expression may take, joined.
	either : KavaOwnership.Flow, KavaOwnership.Flow -> KavaOwnership.Flow
	either = |one, other| { ..other, path: KavaOwnership.join(one.path, other.path) }

	## Two operands read in turn, each in its handling.
	operands : {
		code : (Ast.Expression, Ast.Expression),
		handlings : (KavaOwnership.Handling, KavaOwnership.Handling),
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	operands = |{ code, handlings, flow }| {
		(left, right) = code
		(left_handling, right_handling) = handlings
		read = KavaOwnership.expression({ code: left, handling: left_handling, flow })?
		KavaOwnership.expression({
			code: right,
			handling: right_handling,
			flow: read,
		})
	}

	# ---- containers ------------------------------------------------------------

	## Methods that give back an item of their receiver, or a value holding
	## its items: called on a held container, what they give is lent by it.
	part_methods : List(Str)
	part_methods = [
		"get",
		"find",
		"findLast",
		"filter",
		"values",
		"entries",
		"flat",
		"toSorted",
		"toReversed",
		"toSpliced",
		"with",
	]

	## Methods that call their first argument with the receiver's items, and
	## the numbers of its parameters that are items (`reduce`'s accumulator
	## is the first item when no start is given).
	visited_parameters : Str, U64 -> Try(List(U64), [NotVisiting])
	visited_parameters = |method, count| match method {
		"forEach" => Ok([0])
		"map" => Ok([0])
		"filter" => Ok([0])
		"some" => Ok([0])
		"every" => Ok([0])
		"find" => Ok([0])
		"findIndex" => Ok([0])
		"findLast" => Ok([0])
		"findLastIndex" => Ok([0])
		"flatMap" => Ok([0])
		"sort" => Ok([0, 1])
		"toSorted" => Ok([0, 1])
		"reduce" if count > 1 => Ok([1])
		"reduce" => Ok([0, 1])
		"reduceRight" if count > 1 => Ok([1])
		"reduceRight" => Ok([0, 1])
		_ => Err(NotVisiting)
	}

	## Whether a type's values are never changed in place: a number, a
	## string, a boolean or a bigint.
	is_value : KavaOwnership.Typing -> Bool
	is_value = |typing| match typing {
		Typed(Number) => True
		Typed(Whole32) => True
		Typed(Whole64) => True
		Typed(Text) => True
		Typed(Boolean) => True
		Typed(Big) => True
		_ => False
	}

	## The type of what is reached in a value of type `typing`.
	reached_shape : KavaOwnership.Typing, KavaOwnership.Reach -> KavaOwnership.Typing
	reached_shape = |typing, reach| match (typing, reach) {
		(Typed(Items(item)), Item) => Typed(item)
		(Typed(Text), Item) => Typed(Text)
		(Typed(Record(fields)), Field(key)) =>
			match fields.find_first(|(field_name, _)| field_name == key) {
				Ok((_, field)) => Typed(field)
				Err(NotFound) => Untyped
			}
		_ => Untyped
	}

	## Whether a held value's items are all values, so a copy of it shares
	## nothing that can change.
	are_items_values : KavaOwnership.Typing -> Bool
	are_items_values = |typing| match typing {
		Typed(Items(item)) => KavaOwnership.is_value(Typed(item))
		Typed(Record(fields)) => fields.all(|(_, field)| KavaOwnership.is_value(Typed(field)))
		Typed(_) => True
		Untyped => False
	}

	## The held variable an expression names, or reaches into.
	held_of : Ast.Expression, KavaOwnership.Flow -> Try(KavaOwnership.Reached, [NotHeld])
	held_of = |tree, flow| match tree {
		Name(_, slot, _) =>
			match KavaOwnership.variable_of(flow.walk, slot) {
				Ok(variable) =>
					match KavaOwnership.tracked_of(flow.path, variable) {
						Ok(tracked) if tracked.mode != Plain => Ok({
							root: tracked,
							shape: tracked.shape,
						})
						_ => Err(NotHeld)
					}
				Err(Unplaced) => Err(NotHeld)
			}
		_ =>
			match KavaOwnership.part_of(tree, flow) {
				Ok(part) => Ok(part.reached)
				Err(NotPart) => Err(NotHeld)
			}
	}

	## What an expression reaches into a held variable for, when that is no
	## value: the variable, and how.
	part_of : Ast.Expression,
	KavaOwnership.Flow -> Try(
		{ reached : KavaOwnership.Reached, reach : KavaOwnership.Reach },
		[NotPart],
	)
	part_of = |tree, flow| {
		(object, reach) = match tree {
			Index(inner, _, _) => (inner, Item)
			OptionalIndex(inner, _, _) => (inner, Item)
			Member(inner, key, _) if key != "length" and key != "size" => (inner, Field(key))
			OptionalMember(inner, key, _) if key != "length" and key != "size" => (
				inner,
				Field(key),
			)
			Call(
				Member(inner, method, _),
				_,
				_,
			) if KavaOwnership.part_methods.contains(method) => {
				(inner, Got(method))
			}
			_ => return Err(NotPart)
		}
		held = match KavaOwnership.held_of(object, flow) {
			Ok(found) => found
			Err(NotHeld) => return Err(NotPart)
		}
		shape = KavaOwnership.reached_shape(held.shape, reach)
		if KavaOwnership.is_value(shape) {
			Err(NotPart)
		} else {
			Ok({ reached: { root: held.root, shape: shape }, reach: reach })
		}
	}

	## Why a use that would keep what it reached in a held variable is
	## refused, with the fix.
	part_kept : KavaOwnership.Tracked, KavaOwnership.Reach -> Str
	part_kept = |root, reach| {
		name = root.name
		is_lent = root.mode == LentParameter
		(what, take) = match reach {
			Item => ("`${name}[...]`", "take it out (`${name}.take(i)`)")
			Field(key) => ("`${name}.${key}`", "hand `${name}` over whole")
			Got("get") => ("`${name}.get(...)`", "take it out (`${name}.take(k)`)")
			Got(method) => ("`${name}.${method}(...)`", "take each item out (`${name}.take(...)`)")
		}
		kept = "and this use would keep it"
		if is_lent {
			"${what} is lent by `${name}`, which is lent, ${kept}: use it in place"
		} else {
			"${what} is lent by `${name}`, ${kept}: use it in place, or ${take}"
		}
	}

	## Why a use that would keep a loop's or a callback's item is refused,
	## with the fix.
	item_kept : Str, Str -> Str
	item_kept = |name, container| {
		kept = "`${name}` is an item lent by `${container}`, and this use would keep it"
		"${kept}: use it in place, or take it out of `${container}` (`${container}.take(...)`)"
	}

	## A spread walked: refused when it would copy a held container's items
	## that aren't values.
	spread_walked : {
		code : Ast.Expression,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	spread_walked = |{ code, flow }| {
		match KavaOwnership.held_of(code, flow) {
			Ok(held) if !KavaOwnership.are_items_values(held.shape) => {
				at = KavaOwnership.reach_start(code)
				name = held.root.name
				copies = "`...${name}` copies `${name}`'s items into another value"
				shares = "${copies}, which would share them"
				fix = "hand `${name}` over whole, or take each item out (`${name}.take(...)`)"
				return Err(KavaOwnership.fault_at(at, "${shares}: ${fix}"))
			}
			_ => {}
		}
		KavaOwnership.expression({ code, handling: Lent, flow })
	}

	## An expression walked, the value it gives in its handling: refused when
	## it would keep what it reaches in a held variable.
	expression : {
		code : Ast.Expression,
		handling : KavaOwnership.Handling,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	expression = |{ code, handling, flow }| {
		keeps = handling == Kept or handling == Moved or handling == Handed
		if keeps {
			match KavaOwnership.part_of(code, flow) {
				Ok(part) => {
					at = KavaOwnership.reach_start(code)
					why = KavaOwnership.part_kept(part.reached.root, part.reach)
					return Err(KavaOwnership.fault_at(at, why))
				}
				Err(NotPart) => {}
			}
		}
		KavaOwnership.expression_walked({ code, handling, flow })
	}

	expression_walked : {
		code : Ast.Expression,
		handling : KavaOwnership.Handling,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	expression_walked = |{ code, handling, flow }| match code {
		Name(name, slot, at) => {
			# `o.k = own v` and `let t = own v` hand `v` over.
			is_handed = handling == Moved and KavaOwnership.argument_hold(flow.walk, at) == Owned
			given = if is_handed {
				Handed
			} else {
				handling
			}
			KavaOwnership.name_used({ name, slot, at, handling: given }, flow)
		}
		Template(texts, parts) => {
			part_handling = if texts.any(|text| !text.is_empty()) {
				Lent
			} else {
				Kept
			}
			KavaOwnership.expressions({ codes: parts, handling: part_handling, flow })
		}
		ArrayLit(items, _) => KavaOwnership.elements({ codes: items, handling: Moved, flow })
		ObjectLit(parts) => {
			var $flow = flow
			for part in parts {
				match part {
					Field({ key: "take", value: Function(definition) }) => {
						reserved = "`take` is kava's: it moves an item out of a Map or an Array"
						why = "${reserved}, so a method can't be named `take`: name it otherwise"
						return Err(KavaOwnership.fault_at(definition.unbox().at, why))
					}
					_ => {}
				}
				$flow = match part {
					Field(property) => KavaOwnership.expression({
						code: property.value,
						handling: Moved,
						flow: $flow,
					})?
					Spread(spread, _) => KavaOwnership.spread_walked({ code: spread, flow: $flow })?
				}
			}
			Ok($flow)
		}
		Unary(_, operand, _) => KavaOwnership.expression({ code: operand, handling: Lent, flow })
		Binary(Add, left, right, _) => {
			# A sum is never an object, so an item that isn't a value (an
			# array, a record) is only read by it.
			is_read = |operand| KavaOwnership.part_of(operand, flow).is_ok()
			left_handling = if KavaOwnership.is_lengthening(right) or is_read(left) {
				Lent
			} else {
				Kept
			}
			right_handling = if KavaOwnership.is_lengthening(left) or is_read(right) {
				Lent
			} else {
				Kept
			}
			KavaOwnership.operands({
				code: (left, right),
				handlings: (left_handling, right_handling),
				flow,
			})
		}
		Binary(_, left, right, _) => KavaOwnership.operands({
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
			read = KavaOwnership.expression({ code: left, handling: side, flow })?
			taken = KavaOwnership.expression({
				code: right,
				handling: side,
				flow: read,
			})?
			Ok(KavaOwnership.either(read, taken))
		}
		Conditional(test, yes, no) => {
			tested = KavaOwnership.expression({ code: test, handling: Test, flow })?
			yes_flow = KavaOwnership.expression({ code: yes, handling, flow: tested })?
			no_start = { ..tested, gathered: yes_flow.gathered }
			no_flow = KavaOwnership.expression({ code: no, handling, flow: no_start })?
			Ok(KavaOwnership.either(yes_flow, no_flow))
		}
		Assign(target, operator, given, at) => KavaOwnership.assignment({
			code: { target, operator, given, at },
			flow,
		})
		Update(target, _, _, updated_at) =>
			match target {
				ToName(name, slot, at) => {
					read = KavaOwnership.name_used({ name, slot, at, handling: Lent }, flow)?
					KavaOwnership.name_assigned({ name, slot, at }, read)
				}
				ToMember(object, _) => {
					KavaOwnership.change_met(
						{ object, change: "this update", at: updated_at },
						flow,
					)?
					KavaOwnership.expression({ code: object, handling: Lent, flow })
				}
				ToIndex(object, key) => {
					KavaOwnership.change_met(
						{ object, change: "this update", at: updated_at },
						flow,
					)?
					KavaOwnership.operands({
						code: (object, key),
						handlings: (Lent, Lent),
						flow,
					})
				}
			}
		Member(object, _, _) => KavaOwnership.expression({ code: object, handling: Lent, flow })
		OptionalMember(object, _, _) => KavaOwnership.expression({
			code: object,
			handling: Lent,
			flow,
		})
		Index(object, key, _) => KavaOwnership.operands({
			code: (object, key),
			handlings: (Lent, Lent),
			flow,
		})
		OptionalIndex(object, key, _) => KavaOwnership.operands({
			code: (object, key),
			handlings: (Lent, Lent),
			flow,
		})
		Call(callee, arguments, at) => KavaOwnership.call({ code: { callee, arguments, at }, flow })
		OptionalCall(
			Member(_, "take", at),
			_,
			_,
		) => {
			why = "a `take` is called with its arguments at once: write `m.take(k)`"
			Err(KavaOwnership.fault_at(at, why))
		}
		OptionalCall(callee, arguments, at) => KavaOwnership.call({
			code: { callee, arguments, at },
			flow,
		})
		Chain(chain) => KavaOwnership.expression({ code: chain, handling, flow })
		Function(definition) => KavaOwnership.function_made({
			code: definition.unbox(),
			flow,
			lent_items: NoItems,
		})
		Destructure(pattern, given, _) => {
			read = KavaOwnership.expression({ code: given, handling: Moved, flow })?
			KavaOwnership.pattern_bound({ code: pattern, flow: read })
		}
		New(callee, arguments, _) => {
			read = KavaOwnership.expression({ code: callee, handling: Lent, flow })?
			KavaOwnership.elements({
				codes: arguments,
				handling: Kept,
				flow: read,
			})
		}
		Instance(_, methods) => KavaOwnership.expression({ code: methods, handling: Moved, flow })
		InstanceOf(given, class, _, _) => KavaOwnership.operands({
			code: (given, class),
			handlings: (Lent, Lent),
			flow,
		})
		_ => Ok(flow)
	}

	elements : {
		codes : List(Ast.Element),
		handling : KavaOwnership.Handling,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	elements = |{ codes, handling, flow }| {
		var $flow = flow
		for item in codes {
			$flow = match item {
				Single(tree) => KavaOwnership.expression({ code: tree, handling, flow: $flow })?
				Spread(tree, _) => KavaOwnership.spread_walked({ code: tree, flow: $flow })?
			}
		}
		Ok($flow)
	}

	## Whether an expression names the variable anywhere outside a function
	## written in it.
	names_variable : {
		code : Ast.Expression,
		variable : KavaOwnership.Variable,
	},
	KavaOwnership.Walk -> Bool
	names_variable = |{ code, variable }, walk| {
		inside = |inner| KavaOwnership.names_variable({ code: inner, variable }, walk)
		element_names = |items| items.any(
			|item| match item {
				Single(inner) => inside(inner)
				Spread(inner, _) => inside(inner)
			},
		)
		match code {
			Name(_, slot, _) => KavaOwnership.variable_of(walk, slot) == Ok(variable)
			Template(_, parts) => parts.any(inside)
			ArrayLit(items, _) => element_names(items)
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

	## The owned variable an assignment's name stands for, when it is one of
	## the walk's own function.
	owned_variable : Ast.Slot, KavaOwnership.Flow -> Try(KavaOwnership.Variable, [NotOwned])
	owned_variable = |slot, flow| match KavaOwnership.variable_of(flow.walk, slot) {
		Ok(variable) =>
			match KavaOwnership.tracked_of(flow.path, variable) {
				Ok(tracked) => {
					is_owned = tracked.mode == Owned or tracked.mode == OwnedConst
					if is_owned and tracked.owner == flow.walk.function {
						Ok(variable)
					} else {
						Err(NotOwned)
					}
				}
				Err(NotFound) => Err(NotOwned)
			}
		Err(Unplaced) => Err(NotOwned)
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
		append : KavaOwnership.Append,
	},
	KavaOwnership.Flow -> Try(KavaOwnership.Flow, Lexer.Fault)
	owned_append = |made, flow| {
		{ name, appended_at, piece, append } = made
		used = {
			name: name.name,
			slot: name.slot,
			at: appended_at,
			handling: Lent,
		}
		read = KavaOwnership.name_used(used, flow)?
		pieced = KavaOwnership.expression({
			code: piece,
			handling: Lent,
			flow: read,
		})?
		assigned = KavaOwnership.name_assigned(name, pieced)?
		Ok(KavaOwnership.with_append(assigned, append))
	}

	assignment : {
		code : {
			target : Ast.Target,
			operator : Ast.AssignmentOperator,
			given : Ast.Expression,
			at : Ast.Where,
		},
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	assignment = |{ code, flow }| {
		{ target, operator, given, at } = code
		given_handling = match operator {
			Combine(_) => Lent
			_ => Moved
		}
		match target {
			ToName(name, slot, name_at) => {
				named = { name, slot, at: name_at }
				owned = KavaOwnership.owned_variable(slot, flow)
				is_owned = match owned {
					Ok(_) => True
					Err(NotOwned) => False
				}
				is_self = |appended| match owned {
					Ok(variable) => KavaOwnership.names_variable(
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
							name: KavaOwnership.place_of(appended_at),
							operator: KavaOwnership.place_of(operator_at),
							form: Plus,
						}
						KavaOwnership.owned_append(
							{ name: named, appended_at, piece, append },
							flow,
						)
					}
					(Combine(Add), _) if is_owned => {
						append = {
							name: KavaOwnership.place_of(name_at),
							operator: KavaOwnership.place_of(at),
							form: PlusAssign,
						}
						KavaOwnership.owned_append(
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
						given_flow = KavaOwnership.expression({
							code: given,
							handling: Moved,
							flow,
						})?
						KavaOwnership.name_assigned(named, given_flow)
					}
					(Combine(_), _) => {
						read = KavaOwnership.name_used(
							{
								name,
								slot,
								at: name_at,
								handling: Lent,
							},
							flow,
						)?
						given_flow = KavaOwnership.expression({
							code: given,
							handling: Lent,
							flow: read,
						})?
						KavaOwnership.name_assigned(named, given_flow)
					}
					(Logically(_), _) => {
						read = KavaOwnership.name_used(
							{
								name,
								slot,
								at: name_at,
								handling: Test,
							},
							flow,
						)?
						given_flow = KavaOwnership.expression({
							code: given,
							handling: Moved,
							flow: read,
						})?
						assigned = KavaOwnership.name_assigned(named, given_flow)?
						Ok(KavaOwnership.either(read, assigned))
					}
				}
			}
			ToMember(object, _) => {
				KavaOwnership.change_met({ object, change: "this assignment", at }, flow)?
				read = KavaOwnership.expression({ code: object, handling: Lent, flow })?
				KavaOwnership.expression({
					code: given,
					handling: given_handling,
					flow: read,
				})
			}
			ToIndex(object, key) => {
				KavaOwnership.change_met({ object, change: "this assignment", at }, flow)?
				keyed = KavaOwnership.operands({
					code: (object, key),
					handlings: (Lent, Lent),
					flow,
				})?
				KavaOwnership.expression({
					code: given,
					handling: given_handling,
					flow: keyed,
				})
			}
		}
	}

	with_append : KavaOwnership.Flow, KavaOwnership.Append -> KavaOwnership.Flow
	with_append = |flow, made| {
		gathered = flow.gathered
		if gathered.appends.contains(made) {
			flow
		} else {
			{ ..flow, gathered: { ..gathered, appends: gathered.appends.append(made) } }
		}
	}

	## The callee's parameter numbered `number`, when the program declares
	## the callee.
	parameter_of : { callee : Ast.Expression, number : U64 },
	KavaOwnership.Flow -> Try(
		{
			callee : Str,
			name : Str,
			hold : KavaOwnership.Hold,
		},
		[Unknown],
	)
	parameter_of = |{ callee, number }, flow| match callee {
		Name(_, slot, _) =>
			match KavaOwnership.variable_of(flow.walk, slot) {
				Ok(variable) =>
					match flow.gathered.callees.get(variable) {
						Ok(found) =>
							match found.holds.get(number) {
								Ok(held) => Ok({
									callee: found.name,
									name: held.name,
									hold: held.hold,
								})
								Err(OutOfBounds) => Err(Unknown)
							}
						Err(KeyNotFound) => Err(Unknown)
					}
				Err(Unplaced) => Err(Unknown)
			}
		_ => Err(Unknown)
	}

	## How a call's argument is handled, given its hold and the callee's
	## parameter: or why the rules refuse it.
	argument_handling : {
		tree : Ast.Expression,
		hold : KavaOwnership.Hold,
		parameter : Try(
			{
				callee : Str,
				name : Str,
				hold : KavaOwnership.Hold,
			},
			[Unknown],
		),
	},
	Bool -> Try(KavaOwnership.Handling, Str)
	argument_handling = |{ tree, hold, parameter }, is_log| {
		written = match tree {
			Name(name, _, _) => name
			_ => "the argument"
		}
		match (hold, parameter) {
			(InOut, Ok(held)) if held.hold != InOut => {
				Err("`${held.callee}`'s parameter `${held.name}` is not `inout`")
			}
			(_, Ok(held)) if held.hold == InOut and hold != InOut => {
				lends = "`${held.callee}` lends its parameter `${held.name}` for change"
				Err("${lends}: write `inout ${written}`")
			}
			(Shared, Ok(held)) if held.hold == Owned and KavaOwnership.is_name(tree) => {
				takes = "`${held.callee}` takes its parameter `${held.name}`"
				Err("${takes}: hand `${written}` over (`own ${written}`)")
			}
			(Lent, Ok(held)) if held.hold == Owned => {
				takes = "`${held.callee}` takes its parameter `${held.name}`, so a loan won't do"
				Err("${takes}: hand `${written}` over (`own ${written}`)")
			}
			(Owned, _) => Ok(Handed)
			(Lent, _) => Ok(Lent)
			(InOut, _) => Ok(LentForChange)
			(Shared, Ok(held)) if held.hold == Lent => Ok(Lent)
			(Shared, _) if is_log => Ok(Lent)
			(Shared, _) => Ok(Kept)
		}
	}

	## Whether a call names the variable of its `inout` argument numbered
	## `number` anywhere else.
	is_lent_twice : {
		callee : Ast.Expression,
		arguments : List(Ast.Element),
		number : U64,
		variable : KavaOwnership.Variable,
	},
	KavaOwnership.Walk -> Bool
	is_lent_twice = |{ callee, arguments, number, variable }, walk| {
		names = |inner| KavaOwnership.names_variable({ code: inner, variable }, walk)
		others = arguments.drop_at(number)
		is_named_again = others.any(
			|other| match other {
				Single(inner) => names(inner)
				Spread(inner, _) => names(inner)
			},
		)
		is_named_again or names(callee)
	}

	## A call: its callee read, and each argument in the handling its hold
	## and the callee's parameter give it.
	call : {
		code : {
			callee : Ast.Expression,
			arguments : List(Ast.Element),
			at : Ast.Where,
		},
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	call = |{ code, flow }| {
		{ callee, arguments, at: call_at } = code
		called = match callee {
			Member(object, method, _) => {
				object_handling = if KavaOwnership.self_giving_methods.contains(method) {
					Kept
				} else {
					Lent
				}
				KavaOwnership.expression({ code: object, handling: object_handling, flow })?
			}
			_ => KavaOwnership.expression({ code: callee, handling: Lent, flow })?
		}
		is_log = KavaOwnership.is_console_log(callee)
		KavaOwnership.method_change_met(callee, called)?
		var $flow = KavaOwnership.take_met({ callee, call_at, flow: called })?
		visiting = KavaOwnership.visiting_of({ callee, count: arguments.len() }, flow)
		var $number = 0
		for argument in arguments {
			$flow = match (argument, visiting) {
				(Spread(tree, _), _) if is_log => KavaOwnership.expression({
					code: tree,
					handling: Lent,
					flow: $flow,
				})?
				(Spread(tree, _), _) => KavaOwnership.spread_walked({ code: tree, flow: $flow })?
				(Single(Function(definition)), Visits(items)) if $number == 0 => {
					KavaOwnership.function_made({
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
					at = match KavaOwnership.first_place(tree) {
						Ok(place) => place
						Err(Unplaced) => KavaOwnership.first_place(callee) ?? call_at
					}
					fix = "write `${container}.${method}((item) => ...)`"
					return Err(KavaOwnership.fault_at(at, "${written}: ${fix}"))
				}
				(Single(tree), _) => {
					place = match KavaOwnership.first_place(tree) {
						Ok(at) => Ok(at)
						Err(Unplaced) => Err(Unplaced)
					}
					hold = match place {
						Ok(at) => KavaOwnership.argument_hold(flow.walk, at)
						Err(Unplaced) => Shared
					}
					parameter = KavaOwnership.parameter_of({ callee, number: $number }, flow)
					# A refusal names a callee the program declares, which has a place.
					nowhere = "KavaOwnership.call: a refused call's callee is a name"
					refused = |why| {
						refused_at = match place {
							Ok(at) => at
							Err(Unplaced) => KavaOwnership.first_place(callee) ?? crash nowhere
						}
						Err(KavaOwnership.fault_at(refused_at, why))
					}
					handling = match KavaOwnership.argument_handling(
						{ tree, hold, parameter },
						is_log,
					) {
						Ok(found) => found
						Err(why) => return refused(why)
					}
					lent_variable = match (hold, tree) {
						(InOut, Name(_, slot, _)) => KavaOwnership.variable_of(flow.walk, slot)
						_ => Err(Unplaced)
					}
					match lent_variable {
						Ok(variable) => {
							twice = { callee, arguments, number: $number, variable }
							if KavaOwnership.is_lent_twice(twice, flow.walk) {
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
					KavaOwnership.expression({ code: tree, handling, flow: $flow })?
				}
			}
			$number = $number + 1
		}
		Ok($flow)
	}

	## Methods that change their receiver in place, kava's `take` among them:
	## called on a `lent` parameter, or on anything it holds, they are
	## refused (`change_met`), and so is any call of one in an `expect`
	## (`expects_read_only`).
	changing_methods : List(Str)
	changing_methods = [
		"push",
		"pop",
		"shift",
		"unshift",
		"splice",
		"sort",
		"reverse",
		"fill",
		"copyWithin",
		"set",
		"delete",
		"clear",
		"add",
		"take",
	]

	## Each `expect` only reads, so what it states never changes the program
	## around it: no assignment (`=`, `+=` and the rest), no `++` or `--`, no
	## `own` or `inout`, and no call of a method that changes its receiver
	## (`changing_methods`, kava's `take` among them). A check of the
	## expect's tokens alone: a write anywhere inside it is refused.
	expects_read_only : KavaState.State -> Try({}, Lexer.Fault)
	expects_read_only = |reader| {
		# Assignment's operators, and the steps.
		writing_operators = [
			"=",
			"+=",
			"-=",
			"*=",
			"/=",
			"%=",
			"**=",
			"<<=",
			">>=",
			">>>=",
			"&=",
			"|=",
			"^=",
			"&&=",
			"||=",
			"??=",
			"++",
			"--",
		]
		for expected in reader.expects {
			var $at = expected.keyword + 1
			while $at < expected.past {
				is_called = KavaState.token_at(reader, $at + 2).kind == Punct("(")
				is_changing = |method| is_called and KavaOwnership.changing_methods.contains(method)
				written = match KavaState.token_at(reader, $at).kind {
					Punct(operator) if writing_operators.contains(operator) => Ok("`${operator}`")
					Name(word) if word == "own" or word == "inout" => Ok("`${word}`")
					Punct(".") | Punct("?.") => match KavaState.token_at(reader, $at + 1).kind {
						Name(method) if is_changing(method) => {
							Ok("`.${method}(...)`, which changes what it is called on")
						}
						_ => Err(Reads)
					}
					_ => Err(Reads)
				}
				match written {
					Ok(what) => {
						why = "an `expect` only reads, so it can't hold ${what}"
						return Err(KavaState.fault_here({ ..reader, at: $at }, why))
					}
					Err(Reads) => {}
				}
				$at = $at + 1
			}
		}
		Ok({})
	}

	## A change in place of what `object` names (`change` says which change):
	## refused when it reaches a `lent` parameter, which is lent to be read
	## alone, with the fix, the parameter lent for change.
	change_met : {
		object : Ast.Expression,
		change : Str,
		at : Ast.Where,
	},
	KavaOwnership.Flow -> Try({}, Lexer.Fault)
	change_met = |{ object, change, at }, flow| {
		place = KavaOwnership.first_place(object) ?? at
		fix = |name| "lend it for change instead (`inout ${name}`)"
		root = match KavaOwnership.held_of(object, flow) {
			Ok(held) => held.root
			Err(NotHeld) => return Ok({})
		}
		name = root.name
		match root.mode {
			LentParameter => {
				lent = "`${name}` is lent, and ${change} would change it"
				Err(KavaOwnership.fault_at(place, "${lent}: ${fix(name)}"))
			}
			Part(container) => {
				# A loop's or a callback's item over a lent parameter's items, the
				# container found by its variable: a nested function's own
				# container may share a lent parameter's name.
				is_container = |tracked| tracked.variable == container.variable
				is_lent_container = flow.path.any(
					|tracked| is_container(tracked) and tracked.mode == LentParameter,
				)
				if is_lent_container {
					held_by = container.name
					item = "`${name}` is an item lent by `${held_by}`, which is lent"
					lend = "lend `${held_by}` for change instead (`inout ${held_by}`)"
					why = "${item}, and ${change} would change it: ${lend}"
					Err(KavaOwnership.fault_at(place, why))
				} else {
					Ok({})
				}
			}
			_ => Ok({})
		}
	}

	## A call of a method that changes its receiver (`changing_methods`),
	## held to `change_met`.
	method_change_met : Ast.Expression, KavaOwnership.Flow -> Try({}, Lexer.Fault)
	method_change_met = |callee, flow| match callee {
		Member(object, method, at) if KavaOwnership.changing_methods.contains(method) => {
			KavaOwnership.change_met({ object, change: "`${method}`", at }, flow)
		}
		OptionalMember(object, method, at) if KavaOwnership.changing_methods.contains(method) => {
			KavaOwnership.change_met({ object, change: "`${method}`", at }, flow)
		}
		_ => Ok({})
	}

	## A call of `take`, kava's method that moves an item out of a Map or an
	## Array: placed for the modes to write (a lent receiver, which it would
	## change, is refused before, by `method_change_met`).
	take_met : {
		callee : Ast.Expression,
		call_at : Ast.Where,
		flow : KavaOwnership.Flow,
	} -> Try(KavaOwnership.Flow, Lexer.Fault)
	take_met = |{ callee, call_at, flow }| {
		at = match callee {
			Member(_, "take", dot) => dot
			OptionalMember(_, "take", dot) => dot
			_ => return Ok(flow)
		}
		gathered = flow.gathered
		takes = gathered.takes.append(KavaOwnership.place_of(at))
		take_calls = gathered.take_calls.append(KavaOwnership.place_of(call_at))
		Ok({ ..flow, gathered: { ..gathered, takes, take_calls } })
	}

	## Whether a call visits a held container's items with its first
	## argument, a callback, and which of the callback's parameters are
	## items.
	visiting_of : { callee : Ast.Expression, count : U64 },
	KavaOwnership.Flow -> [
		Visits(
			{
				numbers : List(U64),
				container : KavaOwnership.Container,
				shape : KavaOwnership.Typing,
			},
		),
		NoVisit,
	]
	visiting_of = |{ callee, count }, flow| match callee {
		Member(object, method, _) =>
			match (
				KavaOwnership.held_of(object, flow),
				KavaOwnership.visited_parameters(method, count),
			) {
				(Ok(held), Ok(numbers)) if !KavaOwnership.are_items_values(held.shape) => Visits({
					numbers: numbers,
					container: { name: held.root.name, variable: held.root.variable },
					shape: KavaOwnership.reached_shape(held.shape, Item),
				})
				_ => NoVisit
			}
		_ => NoVisit
	}

	is_name : Ast.Expression -> Bool
	is_name = |tree| match tree {
		Name(_, _, _) => True
		_ => False
	}
}
