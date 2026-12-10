## This module holds what the static cost check (KavaCostCheck) knows of a
## program's names, read from the subset's own tree once Resolve has placed
## every name (Ast.Slot): which variable each name written stands for, by
## its place, and every value each variable is given. A name is never
## matched by its spelling: a nested function's or a block's `ys` is
## another variable than the parameter `ys`, whatever it is called.
##
## The scopes are counted as Resolve counts them, one for one: the
## program's, a `Scoped` block's, a C-form `for`'s, a `for ... of` pass's,
## a `catch`'s, a `switch`'s and a call's, each numbered as the walk meets
## it, with the scope it sits in.
import js.Ast
import js.Parser
import KavaCoercions

KavaBindings :: [].{

	## A variable, by the scope it lives in (numbered as the walk meets
	## scopes) and its place there (Resolve's).
	Variable : { scope : U64, index : U64 }

	## What a name written stands for: a variable the program declares, or
	## a name it doesn't (a builtin, `Infinity`, or one declared nowhere).
	NamePlace : [Bound(KavaBindings.Variable), Free(Str)]

	## One value a variable is given, and the line it is given at: a plain
	## value (`=`, a declaration's, `&&=`, `||=` and `??=`), whose size
	## the check traces, or a write it can't trace (`+=`, `++`, a
	## destructuring), with the places of the names its value reads and
	## why it can't be traced, or a `for ... of`'s item, with the places of
	## the names its loop's array reads.
	## `repeated` is how often it runs for each value of the variable.
	## `loops` names the loops round it that the variable lives across,
	## outermost first; `reset` says it gives a fresh literal as the first
	## statement of the innermost of them, so it runs at the start of each
	## of its passes.
	VariableWrite : {
		assigned : KavaBindings.Assigned,
		line : U64,
		repeated : KavaBindings.Repeated,
		loops : List(U64),
		reset : Bool,
	}

	## How a write gives its value: plainly; by a write kava can't trace,
	## with the places its value reads and why; as a counter in a loop
	## (`n++`, `n += 1`), the same with the size the loop counts it to; or
	## as an item of the array a `for ... of` walks (`ItemOf`), whose
	## length no claim names: a row of a grid is as long as it is, not as
	## long as the grid.
	Assigned : [
		Given(Ast.Expression),
		Mixed(List(Ast.Where), Str),
		Counted(List(Ast.Where), Str, KavaBindings.Count),
		ItemOf(List(Ast.Where)),
	]

	## What a counter written in a loop counts to: a counting `for`'s bound
	## (`By`), the length of the array a `for ... of` walks (`LengthOf`), or
	## a size kava can't read (nested loops, a `while`, a function's body),
	## with why.
	Count : [
		By(Ast.Expression),
		LengthOf(Ast.Expression),
		Unsized(Str),
	]

	## A loop round a write, with the scope a variable lives across its
	## passes in (a `for`'s own, else the scope it is written in), or the
	## start of a function's body (its scope), past which no loop is round it.
	## Each loop has an `id` of its own.
	Around : [
		Loop(
			{
				count : KavaBindings.Count,
				scope : U64,
				id : U64,
			},
		),
		Body(U64),
	]

	## How often a store runs for each value of the variable it stores into:
	## once, in one loop, in nested loops (whose trips multiply), or inside a
	## function the variable is outside of (as often as it is called).
	Repeated : [Once, InLoop, InNestedLoops, InFunction]

	## A variable's name, whether it is a function's parameter, its writes,
	## the values stored into it (`stores`), and the places its value is
	## held by another (`holds`).
	VariableFacts : {
		name : Str,
		origin : [Parameter, Local],
		writes : List(KavaBindings.VariableWrite),
		stores : List(KavaBindings.Store),
		holds : List(KavaBindings.Holding),
	}

	## A place a variable's value is held where another name may reach it:
	## an item of an array or an object written out (`[b]`, `{ b }`), an
	## argument of a method called on another value (`h.push(b)`, by its
	## method), a value an index or member write stores (`h[0] = b`), or an
	## argument of a function the program declares (`fill(b)`, by its name).
	## A name read inside a callback or a nested function its variable is
	## outside of, anywhere but as a method's receiver or an item read's
	## array (`Captured`), is held there too: the function may hand it on.
	Holding : { line : U64, how : KavaBindings.HoldingHow }

	HoldingHow : [
		InLiteral,
		StoredBy(Str),
		WrittenInto,
		Passed(Str),
		Captured,
	]

	## A store's form: `push` with one plain argument (`OnePush`), any other
	## method call on it (`Method`), an index write with its index
	## (`IndexAt`), or a method call or an index write on one of its items
	## (`h[0].push(y)`, `m.get(0).push(y)`, `h[0][1] = y`: `Item`).
	## `OnePush` and `IndexAt` carry the value stored.
	StoreForm : [
		OnePush(Ast.Expression),
		Method,
		IndexAt({ key : Ast.Expression, stored : Ast.Expression }),
		Item,
	]

	## A value stored into a variable's array, Map or Set without writing
	## the variable: an argument of a method called on it (`h.push(row)`,
	## `m.set(0, row)`, by `method`) or the value an index write gives
	## (`h[0] = row`, `method` empty), with the places of the names it reads,
	## and how often it runs for each value of the variable (`repeated`).
	## The cost check reads which methods store (KavaCostReachedArrays.reached_arrays).
	Store : {
		places : List(Ast.Where),
		method : Str,
		line : U64,
		repeated : KavaBindings.Repeated,
		form : KavaBindings.StoreForm,
		loops : List(U64),
	}

	## A function, by its tree's place (the `function` keyword's, or the
	## arrow's), its name, its scope and its parameters' names in order.
	FunctionScope : {
		at : Ast.Where,
		name : Str,
		serial : U64,
		parameters : List(Str),
	}

	## A use of the global `Math` (its builtin's, never a program's own
	## `Math`), at its place: a member read `Math.<name>` (`Read(name)`), or
	## any other use, an alias, a computed member, a pattern's source, an
	## argument (`Other`). KavaRules.math_held judges them.
	MathUse : { at : Ast.Where, use : [Read(Str), Other] }

	Bindings : {
		at : Dict(Ast.Where, KavaBindings.NamePlace),
		facts : Dict(KavaBindings.Variable, KavaBindings.VariableFacts),
		functions : List(KavaBindings.FunctionScope),
		# The variables a `function name(...)` declaration binds, its name's,
		# each with the name.
		declarations : Dict(KavaBindings.Variable, Str),
		# Each scope's enclosing scope, by number; the program's is 0.
		parents : Dict(U64, U64),
		# Each parameter that is no plain name and each rest, in the order
		# the walk meets them (KavaCostCheck.shapes_held judges them).
		shapes : List(KavaBindings.ParameterForm),
		# Each default value kava refuses, in the order the walk meets them
		# (KavaRules.defaults_held refuses the first).
		defaults : List(KavaBindings.Defaulted),
		# Each counting `for` whose test is `i < b.length` (or `b.length >
		# i`): the places of its `i` and its `b` there.
		strict_bounds : List({ counter : Ast.Where, bound : Ast.Where }),
		# Each counting `for`'s test, by the place of the one counter its init
		# declares (`let i = s`): a down-loop's floor is read from it.
		counted_tests : Dict(Ast.Where, Ast.Expression),
		# Each use of the global `Math`, in the order the walk meets them.
		math_uses : List(KavaBindings.MathUse),
		# Each call of a builtin by its name, in the order the walk meets them
		# (KavaRules.arity_held judges their counts).
		builtin_calls : List(KavaBindings.BuiltinCallSite),
		# Each key an object literal gives a function, a class's methods
		# among them: a method of that name may be the program's own.
		written_methods : Set(Str),
		# Each write to a builtin's prototype, or to a property of a value whose
		# kind may be known, by its name (KavaRules.builtins_kept judges them).
		member_writes : List(KavaBindings.MemberWrite),
		# The place of each use of the global `indexOfFrom`, kava's own
		# search, a call's callee among them (KavaRules.searches_held).
		search_names : List(Ast.Where),
	}

	## A call kava may judge by its callee's name: a method of any receiver
	## but a global's (`xs.slice(1)`, `xs?.slice(1)`), with its receiver, a
	## member of `Math`, or a global function (`parseInt(s)`), with its place
	## (its `(`'s), its callee's (the name's, or the member's `.`), and its
	## arguments' count.
	BuiltinCallSite : {
		at : Ast.Where,
		callee_at : Ast.Where,
		callee : [
			MethodNamed(
				{
					method : Str,
					receiver : KavaBindings.MethodReceiver,
					spelled : KavaCoercions.Spelling,
				},
			),
			MathNamed(Str),
			GlobalNamed(Str),
		],
		count : U64,
		spread : Bool,
	}

	## A method call's receiver, as far as its kind can be known: an array
	## or a string written out, a variable of the program (its kind is its
	## writes', read once the walk has met them all), or anything else.
	MethodReceiver : [ArrayWritten, TextWritten, OfVariable(KavaBindings.Variable), Unread]

	## The kind of value a receiver is known to be, or `Unknown`.
	ReceiverKind : [OfArrays, OfTexts, Unknown]

	## A write to a property, at its assignment's place: any property of a
	## global's prototype (`Array.prototype.slice = f`, `String.prototype =
	## p`), by the global's name, or a named property of a receiver whose
	## kind may be known (`xs.slice = f`).
	MemberWrite : {
		at : Ast.Where,
		written : [
			OfPrototype(Str),
			PropertyOf({ key : Str, receiver : KavaBindings.MethodReceiver }),
		],
	}

	## A parameter that is no plain name, or a rest `...r` in a pattern: the
	## scope it is written in (a parameter's, its function's), its place,
	## the function's name for a parameter, and what it is. A rest says where
	## it stands: at the top of an array pattern or an object pattern, or
	## inside another pattern; and in what: `const [...] = name`
	## (`ConstOfName`), `for (const [...] of name)` (`ForConstOfName`), or
	## anything else.
	ParameterForm : {
		scope : U64,
		at : Ast.Where,
		# Whether `at` is the shape's own first name's place, or, with no name
		# of its own (`[[] = f()]`, `[...[]]`), its function's.
		placed : KavaBindings.Placed,
		function : Str,
		kind : [
			PatternParameter,
			RestParameter,
			Rest(
				{
					depth : [TopOfArray, TopOfObject, Nested],
					site : [ConstOfName, ForConstOfName, Elsewhere],
				},
			),
		],
	}

	Placed : [AtName, AtFunction]

	## A default value kava refuses: any parameter's (`function f(a = 1)`),
	## by its function's name and the parameter's first name, if it has one;
	## or a pattern's that is no literal (`is_literal_default`). Its place is
	## its first name's, else its pattern's (`Gather.pattern_at`).
	Defaulted : {
		at : Ast.Where,
		kind : [
			ParameterDefault(
				{
					function : [Named(Str), ConstructorOf(Str), Unnamed],
					parameter : Try(Str, [NoName]),
				},
			),
			PatternDefault,
		],
	}

	Gather : {
		bindings : KavaBindings.Bindings,
		scopes : List(U64),
		serial : U64,
		surroundings : List(KavaBindings.Around),
		# How many loops the walk has met, each loop's id.
		looped : U64,
		# The places of the names a loop body's first statement writes
		# (KavaBindings.loop_numbered).
		openings : Set(Ast.Where),
		# Each scope's depth, by its number: how many scopes it sits in. Every
		# scope the walk asks about (a variable's, a loop's, a function's) is
		# one of `scopes`, the walk's own chain, where one is inside another
		# exactly when it is as deep or deeper (KavaBindings.is_within).
		depths : List(U64),
		# The place of the pattern the walk is in: its declarator's, its
		# assignment's, its loop's, its `catch`'s or its function's, where a
		# refused default with no name of its own is placed.
		pattern_at : Ast.Where,
	}

	## The walk before it meets a program's first statement.
	fresh_walk : KavaBindings.Gather
	fresh_walk = {
		bindings: {
			at: Dict.empty(),
			facts: Dict.empty(),
			functions: [],
			declarations: Dict.empty(),
			parents: Dict.empty(),
			shapes: [],
			defaults: [],
			strict_bounds: [],
			counted_tests: Dict.empty(),
			math_uses: [],
			builtin_calls: [],
			written_methods: Set.empty(),
			member_writes: [],
			search_names: [],
		},
		scopes: [0],
		serial: 0,
		surroundings: [],
		looped: 0,
		openings: Set.empty(),
		depths: [0],
		pattern_at: { line: 1, column: 1 },
	}

	## The walk with a call judged by its callee's name recorded, when it is
	## one (`BuiltinCallSite`); a member of another global (`console.log`,
	## `JSON.stringify`) is the global's own, and recorded by no name.
	with_builtin_call : KavaBindings.Gather,
	{
		callee : Ast.Expression,
		arguments : List(Ast.Element),
		at : Ast.Where,
	} -> KavaBindings.Gather
	with_builtin_call = |walk, { callee, arguments, at }| {
		named = match callee {
			Member(
				Name("Math", Global(_), _),
				method,
				member_at,
			) => Ok((MathNamed(method), member_at))
			Member(
				Name(_, Global(_), _),
				_,
				_,
			) => Err(Unnamed)
			Member(
				Name(_, Undeclared, _),
				_,
				_,
			) => Err(Unnamed)
			Member(object, method, member_at) | OptionalMember(object, method, member_at) => {
				receiver = KavaBindings.receiver_of(walk, object)
				spelled = KavaCoercions.receiver_spelled(object)
				Ok((MethodNamed({ method, receiver, spelled }), member_at))
			}
			Name(name, Global(_), name_at) => Ok((GlobalNamed(name), name_at))
			Name(name, Undeclared, name_at) => Ok((GlobalNamed(name), name_at))
			_ => Err(Unnamed)
		}
		match named {
			Ok((found, callee_at)) => {
				spread = arguments.any(
					|argument| match argument {
						Spread(_, _) => True
						Single(_) => False
					},
				)
				site = {
					at,
					callee_at,
					callee: found,
					count: arguments.len(),
					spread,
				}
				bindings = walk.bindings
				{
					..walk,
					bindings: { ..bindings, builtin_calls: bindings.builtin_calls.append(site) },
				}
			}
			Err(Unnamed) => walk
		}
	}

	## A method call's receiver, by what is written: an array literal, a
	## string literal or template, a name the walk can place, or anything
	## else, whose kind is never read.
	receiver_of : KavaBindings.Gather, Ast.Expression -> KavaBindings.MethodReceiver
	receiver_of = |walk, object| match object {
		ArrayLit(_, _) => ArrayWritten
		Text(_) => TextWritten
		Template(_, _, _) => TextWritten
		Name(_, slot, _) => match KavaBindings.variable_of(walk, slot) {
			Ok(variable) => OfVariable(variable)
			Err(Unplaced) => Unread
		}
		_ => Unread
	}

	## The kind a receiver is known to be: an array or a string written out
	## is one; a variable is one when it is a local (no parameter, no
	## declared function), written at least once, and its every write gives
	## an array or a string written out, or another such variable, all of
	## one kind. Any other write (`+=`, a destructuring, a loop's item, a
	## call's result) leaves it `Unknown`, since only what is exact is read.
	receiver_kind : KavaBindings.Bindings, KavaBindings.MethodReceiver -> KavaBindings.ReceiverKind
	receiver_kind = |bindings, receiver| match receiver {
		ArrayWritten => OfArrays
		TextWritten => OfTexts
		OfVariable(variable) => KavaBindings.variable_kind(bindings, { variable, seen: [] })
		Unread => Unknown
	}

	## The kind of `variable`'s every write (`receiver_kind`); `seen` holds
	## the variables whose writes are being read, so a cycle (`a = b`, `b =
	## a`) is `Unknown`.
	variable_kind : KavaBindings.Bindings,
	{
		variable : KavaBindings.Variable,
		seen : List(KavaBindings.Variable),
	} -> KavaBindings.ReceiverKind
	variable_kind = |bindings, { variable, seen }| {
		facts = KavaBindings.facts_of(bindings, variable)
		is_local = facts.origin == Local and !bindings.declarations.contains(variable)
		if !is_local or facts.writes.is_empty() or seen.contains(variable) {
			return Unknown
		}
		var $kind = Unknown
		for write in facts.writes {
			given = match write.assigned {
				Given(ArrayLit(_, _)) => OfArrays
				Given(Text(_)) => OfTexts
				Given(Template(_, _, _)) => OfTexts
				Given(Name(name, _, at)) => match KavaBindings.place_at(bindings, { at, name }) {
					Bound(other) => KavaBindings.variable_kind(
						bindings,
						{ variable: other, seen: seen.append(variable) },
					)
					Free(_) => Unknown
				}
				_ => Unknown
			}
			if given == Unknown or ($kind != Unknown and $kind != given) {
				return Unknown
			}
			$kind = given
		}
		$kind
	}

	## The bindings of a program's tree, Resolve's slots read once.
	of : Ast.Program -> KavaBindings.Bindings
	of = |tree| KavaBindings.block(KavaBindings.fresh_walk, tree).bindings

	## Whether a variable is a declared function's own: the binding a
	## `function name(...)` declaration makes, never written again. A
	## parameter, a local, a pattern's or a loop's name is none, whatever it
	## is called.
	is_declared_function : KavaBindings.Bindings, KavaBindings.Variable -> Bool
	is_declared_function = |bindings, variable| {
		is_declared = bindings.declarations.contains(variable)
		is_declared and KavaBindings.facts_of(bindings, variable).writes.is_empty()
	}

	## The place a name written at `where` stands for; a name the tree
	## doesn't hold there is free.
	place_at : KavaBindings.Bindings, { at : Ast.Where, name : Str } -> KavaBindings.NamePlace
	place_at = |bindings, { at, name }| bindings.at.get(at) ?? Free(name)

	## A variable's facts; one never written is a local with none.
	facts_of : KavaBindings.Bindings, KavaBindings.Variable -> KavaBindings.VariableFacts
	facts_of = |bindings, variable| bindings.facts.get(variable) ?? {
		name: "",
		origin: Local,
		writes: [],
		stores: [],
		holds: [],
	}

	## Whether scope `inner` is `outer` or inside it.
	is_inside : KavaBindings.Bindings, { inner : U64, outer : U64 } -> Bool
	is_inside = |bindings, { inner, outer }| {
		var $at = inner
		var $steps = 0
		while $at != outer and $at != 0 and $steps < bindings.parents.len() + 1 {
			why = "KavaBindings.is_inside: every scope but the program's has a parent"
			$at = bindings.parents.get($at) ?? crash why
			$steps = $steps + 1
		}
		$at == outer
	}

	# ---- the walk --------------------------------------------------------------

	enter_scope : KavaBindings.Gather -> (KavaBindings.Gather, U64)
	enter_scope = |walk| {
		serial = walk.serial + 1
		why = "KavaBindings.enter_scope: the walk starts in the program's scope"
		outer = walk.scopes.last() ?? crash why
		# The parents and the scopes are taken out of the walk before they
		# grow, so each has one owner and grows in place.
		parents = walk.bindings.parents
		scopes = walk.scopes
		depths = walk.depths
		emptied = {
			..walk,
			bindings: { ..walk.bindings, parents: Dict.empty() },
			scopes: [],
			depths: [],
		}
		(
			{
				..emptied,
				bindings: { ..emptied.bindings, parents: parents.insert(serial, outer) },
				scopes: scopes.append(serial),
				serial,
				depths: depths.append(scopes.len()),
			},
			serial,
		)
	}

	left : KavaBindings.Gather, List(U64) -> KavaBindings.Gather
	left = |walk, scopes| { ..walk, scopes }

	variable_of : KavaBindings.Gather, Ast.Slot -> Try(KavaBindings.Variable, [Unplaced])
	variable_of = |walk, slot| match slot {
		Local({ hops, index }) => {
			count = walk.scopes.len()
			if hops < count {
				why = "KavaBindings.variable_of: a scope among the walk's"
				serial = walk.scopes.get(count - 1 - hops) ?? crash why
				Ok({ scope: serial, index: index })
			} else {
				Err(Unplaced)
			}
		}
		_ => Err(Unplaced)
	}

	## The walk with a name written at `where` placed.
	place_name : KavaBindings.Gather,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
	} -> KavaBindings.Gather
	place_name = |walk, { name, slot, at }| {
		place = match KavaBindings.variable_of(walk, slot) {
			Ok(variable) => Bound(variable)
			Err(Unplaced) => Free(name)
		}
		# The places are taken out of the walk before they grow, so the Dict
		# has one owner and grows in place.
		places = walk.bindings.at
		emptied = { ..walk, bindings: { ..walk.bindings, at: Dict.empty() } }
		{ ..emptied, bindings: { ..emptied.bindings, at: places.insert(at, place) } }
	}

	## The walk with a write of the variable a name at `where` stands for.
	record_write : KavaBindings.Gather,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		write : [
			Given(Ast.Expression),
			Mixed(List(Ast.Where), Str),
			ItemOf(List(Ast.Where)),
			Bare,
		],
	} -> KavaBindings.Gather
	record_write = |walk, { name, slot, at, write: given }| {
		# A write that steps a counter in a loop is counted to its loop's size.
		write = match given {
			Mixed(places, why) if Str.starts_with(why, "is written by `") => {
				match KavaBindings.variable_of(walk, slot) {
					Ok(variable) => match KavaBindings.count_of(walk, variable) {
						Ok(count) if KavaBindings.is_stepping(why) and places.is_empty() => {
							Counted(places, why, count)
						}
						Ok(_) => {
							stepped = "steps by more than a number each trip of a loop"
							Counted(places, why, Unsized(stepped))
						}
						Err(Unlooped) => Mixed(places, why)
					}
					Err(Unplaced) => Mixed(places, why)
				}
			}
			Given(value) => Given(value)
			Mixed(places, why) => Mixed(places, why)
			ItemOf(places) => ItemOf(places)
			Bare => Bare
		}
		match KavaBindings.variable_of(walk, slot) {
			Ok(variable) => {
				# What the write needs of the walk is read before the walk is
				# handed on, so the walk's tables have one owner and grow in place.
				line = at.line
				repeated = KavaBindings.repeated_for(walk, variable)
				loops = KavaBindings.loops_for(walk, variable)
				is_opening = walk.openings.contains(at)
				written = |writes| match write {
					Given(value) => {
						reset = is_opening and KavaBindings.is_fresh_literal(value)
						writes.append({
							assigned: Given(value),
							line,
							repeated,
							loops,
							reset,
						})
					}
					Mixed(places, why) => writes.append({
						assigned: Mixed(places, why),
						line,
						repeated,
						loops,
						reset: False,
					})
					Counted(places, why, count) => writes.append({
						assigned: Counted(places, why, count),
						line,
						repeated,
						loops,
						reset: False,
					})
					ItemOf(places) => writes.append({
						assigned: ItemOf(places),
						line,
						repeated,
						loops,
						reset: False,
					})
					Bare => writes
				}
				changed = KavaBindings.fact_changed(
					walk,
					{
						variable,
						name,
						change: |before| { ..before, writes: written(before.writes) },
					},
				)
				KavaBindings.place_name(changed, { name, slot, at })
			}
			Err(Unplaced) => KavaBindings.place_name(walk, { name, slot, at })
		}
	}

	## The walk with a store into the variable a name at `at` stands for
	## (KavaBindings.Store); a name the walk can't place stores nothing.
	record_store : KavaBindings.Gather,
	{
		slot : Ast.Slot,
		store : {
			places : List(Ast.Where),
			method : Str,
			line : U64,
			form : KavaBindings.StoreForm,
		},
	} -> KavaBindings.Gather
	record_store = |walk, { slot, store }| match KavaBindings.variable_of(walk, slot) {
		Ok(variable) => {
			placed = {
				places: store.places,
				method: store.method,
				line: store.line,
				repeated: KavaBindings.repeated_for(walk, variable),
				form: store.form,
				loops: KavaBindings.loops_for(walk, variable),
			}
			KavaBindings.fact_changed(
				walk,
				{
					variable,
					name: "",
					change: |before| { ..before, stores: before.stores.append(placed) },
				},
			)
		}
		Err(Unplaced) => walk
	}

	## The walk with one variable's facts changed, a variable never met
	## before starting as a local of `name` with none. The facts are taken
	## out of the walk, and the variable's out of the facts, before they
	## change, so each has one owner and grows in place: changed while the
	## walk or the Dict still held them, the Dict was copied at every write,
	## store and hold, and a variable's list at every one of its own.
	fact_changed : KavaBindings.Gather,
	{
		variable : KavaBindings.Variable,
		name : Str,
		change : KavaBindings.VariableFacts -> KavaBindings.VariableFacts,
	} -> KavaBindings.Gather
	fact_changed = |walk, { variable, name, change }| {
		facts = walk.bindings.facts
		emptied = { ..walk, bindings: { ..walk.bindings, facts: Dict.empty() } }
		none = {
			name,
			origin: Local,
			writes: [],
			stores: [],
			holds: [],
		}
		before = facts.get(variable) ?? none
		let_go = facts.insert(variable, none)
		{
			..emptied,
			bindings: { ..emptied.bindings, facts: let_go.insert(variable, change(before)) },
		}
	}

	## How often a store here runs for each value of `variable`: the loops
	## round it that the variable lives across (each one whose scope is the
	## variable's or inside it), up to the start of the function the store is
	## in; a store in a function the variable is outside of runs as often as
	## that function is called.
	repeated_for : KavaBindings.Gather, KavaBindings.Variable -> KavaBindings.Repeated
	repeated_for = |walk, variable| {
		var $loops = 0
		var $crossed = False
		var $done = False
		var $at = walk.surroundings.len()
		while $at > 0 and !$done {
			$at = $at - 1
			why = "KavaBindings.repeated_for: an index below the length"
			around = walk.surroundings.get($at) ?? crash why
			match around {
				Loop({ scope, .. }) => {
					if KavaBindings.is_within(walk, { inner: scope, outer: variable.scope }) {
						$loops = $loops + 1
					} else {
						$done = True
					}
				}
				Body(serial) => {
					$crossed = !KavaBindings.is_within(
						walk,
						{ inner: variable.scope, outer: serial },
					)
					$done = True
				}
			}
		}
		if $crossed {
			InFunction
		} else if $loops >= 2 {
			InNestedLoops
		} else if $loops == 1 {
			InLoop
		} else {
			Once
		}
	}

	## The loops round a store or a write here that `variable` lives across
	## (as KavaBindings.repeated_for counts them), outermost first.
	loops_for : KavaBindings.Gather, KavaBindings.Variable -> List(U64)
	loops_for = |walk, variable| {
		# The first of them is found from the innermost out; then each is read
		# from there in.
		var $first = walk.surroundings.len()
		var $done = False
		while $first > 0 and !$done {
			why = "KavaBindings.loops_for: an index below the length"
			match walk.surroundings.get($first - 1) ?? crash why {
				Loop({ scope, .. }) => {
					if KavaBindings.is_within(walk, { inner: scope, outer: variable.scope }) {
						$first = $first - 1
					} else {
						$done = True
					}
				}
				Body(_) => {
					$done = True
				}
			}
		}
		walk.surroundings.drop_first($first).map(
			|around| match around {
				Loop({ id, .. }) => id
				Body(_) => crash "KavaBindings.loops_for: no Body inside the loops found"
			},
		)
	}

	## Whether scope `inner` is `outer` or inside it, both on the walk's
	## chain of scopes (KavaBindings.Gather's `depths`): asked of a depth
	## each, never by climbing the parents.
	is_within : KavaBindings.Gather, { inner : U64, outer : U64 } -> Bool
	is_within = |walk, { inner, outer }| {
		why = "KavaBindings.is_within: every scope the walk met has a depth"
		inner_depth = walk.depths.get(inner) ?? crash why
		outer_depth = walk.depths.get(outer) ?? crash why
		inner_depth >= outer_depth
	}

	## Whether a value is an array or an object written out: a fresh value
	## whose size is its own items'.
	is_fresh_literal : Ast.Expression -> Bool
	is_fresh_literal = |value| match value {
		ArrayLit(_, _) => True
		ObjectLit(_) => True
		_ => False
	}

	## The walk with a new loop's id taken, and the name a loop body's first
	## statement writes noted (`b = []` as the body's first statement runs at
	## the start of each pass, whatever the body does after).
	loop_numbered : KavaBindings.Gather, Ast.Statement -> (KavaBindings.Gather, U64)
	loop_numbered = |walk, body| {
		id = walk.looped + 1
		first = match body {
			BlockStatement(tree_block) => tree_block.statements.first() ?? Empty
			other => other
		}
		openings = match first {
			Expression(
				Assign(
					ToName(_, _, at),
					Set,
					_,
					_,
				),
			) => walk.openings.insert(at)
			_ => walk.openings
		}
		({ ..walk, looped: id, openings }, id)
	}

	## The walk with a variable's value held by another value at `line`
	## (KavaBindings.Holding): each name the value may be, through `?:`, `&&`,
	## `||`, `??` and `=`.
	record_holds : KavaBindings.Gather,
	{
		value : Ast.Expression,
		line : U64,
		how : KavaBindings.HoldingHow,
	} -> KavaBindings.Gather
	record_holds = |walk, { value, line, how }| {
		var $walk = walk
		for slot in KavaBindings.alias_slots(value) {
			$walk = match KavaBindings.variable_of($walk, slot) {
				Ok(variable) => KavaBindings.fact_changed(
					$walk,
					{
						variable,
						name: "",
						change: |before| { ..before, holds: before.holds.append({ line, how }) },
					},
				)
				Err(Unplaced) => $walk
			}
		}
		$walk
	}

	## The slots of the names a value may be itself (no copy): a name, either
	## side of `?:`, `&&`, `||` and `??`, and an assignment's value.
	alias_slots : Ast.Expression -> List(Ast.Slot)
	alias_slots = |value| match value {
		Name(_, slot, _) => [slot]
		Conditional(
			_,
			yes,
			no,
		) => KavaBindings.alias_slots(yes).concat(KavaBindings.alias_slots(no))
		Logical(_, left_side, right_side) => KavaBindings.alias_slots(left_side).concat(
			KavaBindings.alias_slots(right_side),
		)
		Assign(_, Set, assigned, _) => KavaBindings.alias_slots(assigned)
		Assign(_, Logically(_), assigned, _) => KavaBindings.alias_slots(assigned)
		Chain(chained) => KavaBindings.alias_slots(chained)
		_ => []
	}

	## The places of the names a value may be itself, as
	## KavaBindings.alias_slots reads them.
	alias_places : Ast.Expression -> List(Ast.Where)
	alias_places = |value| match value {
		Name(_, _, at) => [at]
		Conditional(
			_,
			yes,
			no,
		) => KavaBindings.alias_places(yes).concat(KavaBindings.alias_places(no))
		Logical(_, left_side, right_side) => KavaBindings.alias_places(left_side).concat(
			KavaBindings.alias_places(right_side),
		)
		Assign(_, Set, assigned, _) => KavaBindings.alias_places(assigned)
		Assign(_, Logically(_), assigned, _) => KavaBindings.alias_places(assigned)
		Chain(chained) => KavaBindings.alias_places(chained)
		_ => []
	}

	## The name an item of a value is reached through (`h` of `h[0]`,
	## `h.row`, `m.get(0)`, `h[0][1]`), or none.
	item_root : Ast.Expression -> Try({ slot : Ast.Slot, at : Ast.Where }, [Rootless])
	item_root = |tree| match tree {
		Index(
			Name(_, slot, at),
			_,
			_,
		) => Ok({ slot, at })
		Member(
			Name(_, slot, at),
			field,
			_,
		) if field != "length" => Ok({ slot, at })
		Call(
			Member(
				Name(_, slot, at),
				method,
				_,
			),
			_,
			_,
		) if KavaBindings.item_getters.contains(method) => {
			Ok({ slot, at })
		}
		Index(inner, _, _) => KavaBindings.item_root(inner)
		Member(inner, field, _) if field != "length" => KavaBindings.item_root(inner)
		Call(
			Member(inner, method, _),
			_,
			_,
		) if KavaBindings.item_getters.contains(method) => {
			KavaBindings.item_root(inner)
		}
		Chain(chained) => KavaBindings.item_root(chained)
		_ => Err(Rootless)
	}

	## The methods that give an item of their value itself, not a copy.
	item_getters : List(Str)
	item_getters = ["get", "at", "find", "findLast", "pop", "shift"]

	## The innermost scope the walk is in.
	current_scope : KavaBindings.Gather -> U64
	current_scope = |walk| {
		why = "KavaBindings.current_scope: the walk starts in the program's scope"
		walk.scopes.last() ?? crash why
	}

	## The places a call's arguments read, each but a function written out
	## there (a callback, which stores nothing by being passed).
	argument_places : List(Ast.Element) -> List(Ast.Where)
	argument_places = |arguments| {
		var $places = []
		for argument in arguments {
			inner = match argument {
				Single(one) => one
				Spread(one, _) => one
			}
			match inner {
				Function(_) => {}
				_ => {
					$places = $places.concat(KavaBindings.places_in(inner))
				}
			}
		}
		$places
	}

	## Whether a write's why is a counter's step: `++`, `--`, `+=` or `-=`.
	is_stepping : Str -> Bool
	is_stepping = |why| ["++", "--", "+=", "-="].any(
		|step| Str.starts_with(why, "is written by `${step}`"),
	)

	## What a counter written here counts to, read from the loops round the
	## write inside the function it is in: none (`Unlooped`) when no loop is
	## round it; one loop's size; else a size kava can't read, nested loops
	## multiplying their sizes, and a variable outside the function being
	## stepped as often as the function is called.
	count_of : KavaBindings.Gather, KavaBindings.Variable -> Try(KavaBindings.Count, [Unlooped])
	count_of = |walk, variable| {
		var $loops = []
		var $body = 0
		var $at = walk.surroundings.len()
		while $at > 0 and $body == 0 {
			$at = $at - 1
			match walk.surroundings.get($at) ?? Body(0) {
				Loop({ count, .. }) => {
					$loops = $loops.append(count)
				}
				Body(serial) => {
					$body = serial
				}
			}
		}
		is_inner = $body == 0 or KavaBindings.is_within(
			walk,
			{ inner: variable.scope, outer: $body },
		)
		if !is_inner {
			return Ok(Unsized("is stepped inside a function, as often as it is called"))
		}
		match $loops {
			[] => Err(Unlooped)
			[count] => Ok(count)
			_ => Ok(Unsized("is stepped inside nested loops, whose sizes multiply"))
		}
	}

	## The size a counting `for`'s test bounds its counter by: `e` of `i <
	## e`, `i <= e`, `e > i` or `e >= i`; any other test is a size kava can't
	## read.
	for_count : Ast.Test -> KavaBindings.Count
	for_count = |test| {
		unread = Unsized("is stepped in a `for` whose bound kava can't read")
		match test {
			Tested(
				Binary(
					Less,
					Name(_, _, _),
					bound,
					_,
				),
			) => By(bound)
			Tested(
				Binary(
					LessOrEqual,
					Name(_, _, _),
					bound,
					_,
				),
			) => By(bound)
			Tested(
				Binary(
					Greater,
					bound,
					Name(_, _, _),
					_,
				),
			) => By(bound)
			Tested(
				Binary(
					GreaterOrEqual,
					bound,
					Name(_, _, _),
					_,
				),
			) => By(bound)
			_ => unread
		}
	}

	## The walk with a loop round what it walks next.
	surround : KavaBindings.Gather, KavaBindings.Around -> KavaBindings.Gather
	surround = |walk, loop| { ..walk, surroundings: walk.surroundings.append(loop) }

	## The walk with its loops as they were.
	restore_surroundings : KavaBindings.Gather, List(KavaBindings.Around) -> KavaBindings.Gather
	restore_surroundings = |walk, surroundings| { ..walk, surroundings }

	## The walk over an expression, and the places of the names it reads.
	read_places : KavaBindings.Gather, Ast.Expression -> (KavaBindings.Gather, List(Ast.Where))
	read_places = |walk, tree| {
		# The places are taken out of the walk before the walk is handed on,
		# so its tables have one owner and grow in place.
		var $at = walk.bindings.at
		inner = KavaBindings.expression(
			{ ..walk, bindings: { ..walk.bindings, at: Dict.empty() } },
			tree,
		)
		for entry in inner.bindings.at.to_list() {
			$at = $at.insert(entry.0, entry.1)
		}
		places = inner.bindings.at.keys()
		({ ..inner, bindings: { ..inner.bindings, at: $at } }, places)
	}

	block : KavaBindings.Gather, Ast.Block -> KavaBindings.Gather
	block = |walk, tree_block| match tree_block.scoping {
		Scoped(_) => {
			outer = walk.scopes
			(inside, _) = KavaBindings.enter_scope(walk)
			KavaBindings.left(KavaBindings.statements(inside, tree_block.statements), outer)
		}
		Unscoped => KavaBindings.statements(walk, tree_block.statements)
	}

	statements : KavaBindings.Gather, List(Ast.Statement) -> KavaBindings.Gather
	statements = |walk, listed| {
		var $walk = walk
		for each in listed {
			$walk = KavaBindings.statement($walk, each)
		}
		$walk
	}

	function : KavaBindings.Gather, Ast.FunctionDefinition -> KavaBindings.Gather
	function = |walk, definition| {
		# What is restored after the body is read before the walk is handed
		# on, so its tables have one owner and grow in place.
		outer = walk.scopes
		surroundings = walk.surroundings
		outer_pattern_at = walk.pattern_at
		(entered, serial) = KavaBindings.enter_scope(walk)
		inside = KavaBindings.surround(entered, Body(serial))
		# The facts and the functions are taken out of the walk before they
		# grow, so each has one owner and grows in place: read while the walk
		# still held them, they were copied at every function, quadratic in
		# a program's functions.
		facts_before = inside.bindings.facts
		functions_before = inside.bindings.functions
		emptied = { ..inside, bindings: { ..inside.bindings, facts: Dict.empty(), functions: [] } }
		var $facts = facts_before
		var $index = 0
		for parameter in definition.parameters {
			$facts = $facts.insert(
				{ scope: serial, index: $index },
				{
					name: parameter,
					origin: Parameter,
					writes: [],
					stores: [],
					holds: [],
				},
			)
			$index = $index + 1
		}
		scope = {
			at: definition.at,
			name: definition.name,
			serial,
			parameters: definition.parameters,
		}
		started = {
			..emptied,
			bindings: {
				..emptied.bindings,
				facts: $facts,
				functions: functions_before.append(scope),
			},
		}
		bound = match definition.binding {
			Plain => started
			Patterned({ items, rest: rest_of }) => {
				var $walk = KavaBindings.parameter_shapes(
					started,
					{
						serial,
						definition,
						parameters: items,
						rest: rest_of,
					},
				)
				$walk = { ..$walk, pattern_at: definition.at }
				for item in items {
					$walk = KavaBindings.pattern($walk, { pattern: item.pattern, write: Bare })
					# Only recorded: the defaults rule refuses it before any rule
					# reads its value's names.
					$walk = KavaBindings.parameter_default($walk, { definition, parameter: item })
				}
				KavaBindings.rest($walk, { rest: rest_of, write: Bare })
			}
		}
		body = KavaBindings.statements(bound, definition.statements)
		restored = KavaBindings.restore_surroundings(KavaBindings.left(body, outer), surroundings)
		{ ..restored, pattern_at: outer_pattern_at }
	}

	## The walk with a parameter's default value recorded: every one is
	## refused, since a function takes exactly the parameters it declares.
	parameter_default : KavaBindings.Gather,
	{
		definition : Ast.FunctionDefinition,
		parameter : Ast.Parameter,
	} -> KavaBindings.Gather
	parameter_default = |walk, { definition, parameter: item }| match item.default {
		Defaulted(_) => {
			at = KavaBindings.first_place(item.pattern) ?? definition.at
			named = match item.pattern {
				Leaf(ToName(name, _, _)) => Ok(name)
				_ => Err(NoName)
			}
			owner = if definition.name == "" {
				Unnamed
			} else {
				Named(definition.name)
			}
			kind = ParameterDefault({ function: owner, parameter: named })
			defaults = walk.bindings.defaults.append({ at, kind })
			{ ..walk, bindings: { ..walk.bindings, defaults } }
		}
		NoDefault => walk
	}

	## The walk with the parameter defaults recorded from index `from` on
	## named for their class, when the declaration is a class's constructor,
	## `#construct C` (ClassDesugaring's doc), whose function has no name.
	constructor_named : KavaBindings.Gather,
	{
		pattern : Ast.Pattern,
		from : U64,
	} -> KavaBindings.Gather
	constructor_named = |walk, { pattern: declared, from }| match declared {
		Leaf(ToName(name, _, _)) if name.starts_with("#construct ") => {
			class_name = name.drop_prefix("#construct ")
			defaults = walk.bindings.defaults.map_with_index(
				|recorded, index| match recorded.kind {
					ParameterDefault({ function: Unnamed, parameter }) if index >= from => {
						named = { function: ConstructorOf(class_name), parameter }
						{ ..recorded, kind: ParameterDefault(named) }
					}
					_ => recorded
				},
			)
			{ ..walk, bindings: { ..walk.bindings, defaults } }
		}
		_ => walk
	}

	## The walk with each parameter that is no plain name recorded: a
	## pattern, a rest.
	parameter_shapes : KavaBindings.Gather,
	{
		serial : U64,
		definition : Ast.FunctionDefinition,
		parameters : List(Ast.Parameter),
		rest : Ast.Rest,
	} -> KavaBindings.Gather
	parameter_shapes = |walk, { serial, definition, parameters, rest: rest_of }| {
		shape = |kind, written| {
			(at, placed) = match KavaBindings.first_place(written) {
				Ok(named) => (named, AtName)
				Err(NoName) => (definition.at, AtFunction)
			}
			{
				scope: serial,
				at,
				placed,
				function: definition.name,
				kind,
			}
		}
		# The new shapes are gathered apart and joined to the walk's at the
		# end, so the walk's list, still held by the walk, is never copied.
		var $shapes = []
		for item in parameters {
			match item.pattern {
				Leaf(ToName(_, _, _)) => {}
				_ => {
					$shapes = $shapes.append(shape(PatternParameter, item.pattern))
				}
			}
		}
		match rest_of {
			RestOf(inner) => {
				$shapes = $shapes.append(shape(RestParameter, inner))
			}
			NoRest => {}
		}
		{ ..walk, bindings: { ..walk.bindings, shapes: walk.bindings.shapes.concat($shapes) } }
	}

	## The place of the first name a pattern binds or writes, if any.
	first_place : Ast.Pattern -> Try(Ast.Where, [NoName])
	first_place = |given| match given {
		Leaf(ToName(_, _, at)) => Ok(at)
		Leaf(_) => Err(NoName)
		ArrayPattern(items, rest_of) => {
			for item in items {
				match item {
					Item(inner, _) => {
						match KavaBindings.first_place(inner) {
							Ok(at) => return Ok(at)
							Err(NoName) => {}
						}
					}
					Hole => {}
				}
			}
			KavaBindings.rest_place(rest_of)
		}
		ObjectPattern(properties, rest_of) => {
			for property in properties {
				match KavaBindings.first_place(property.pattern) {
					Ok(at) => return Ok(at)
					Err(NoName) => {}
				}
			}
			KavaBindings.rest_place(rest_of)
		}
	}

	rest_place : Ast.Rest -> Try(Ast.Where, [NoName])
	rest_place = |rest_of| match rest_of {
		RestOf(inner) => KavaBindings.first_place(inner)
		NoRest => Err(NoName)
	}

	## The walk with each rest of a pattern recorded, where it stands in the
	## pattern and in what (`site`), in the scope the walk is in.
	rest_shapes : KavaBindings.Gather,
	{
		pattern : Ast.Pattern,
		site : [ConstOfName, ForConstOfName, Elsewhere],
	} -> KavaBindings.Gather
	rest_shapes = |walk, { pattern: given, site }| {
		why = "KavaBindings.rest_shapes: the walk is in a scope"
		scope = walk.scopes.last() ?? crash why
		# The new shapes are gathered apart and joined to the walk's at the
		# end, so the walk's list, still held by the walk, is never copied.
		var $shapes = []
		for found in KavaBindings.rests_in(given, Top) {
			match KavaBindings.shape_place(walk, found.at) {
				Ok((at, placed)) => {
					$shapes = $shapes.append({
						scope,
						at,
						placed,
						function: "",
						kind: Rest({ depth: found.depth, site }),
					})
				}
				# Outside every function with no name of its own: never judged.
				Err(AtTop) => {}
			}
		}
		{ ..walk, bindings: { ..walk.bindings, shapes: walk.bindings.shapes.concat($shapes) } }
	}

	## Each rest a pattern holds, at any depth: the place of the first name
	## it binds, and whether it is the top of an array pattern or an object
	## pattern or nested in another.
	rests_in : Ast.Pattern,
	[Top, Inside] -> List(
		{ at : Try(Ast.Where, [NoName]), depth : [TopOfArray, TopOfObject, Nested] },
	)
	rests_in = |given, level| {
		here = |rest_of, top_depth| match rest_of {
			RestOf(inner) => {
				depth = if level == Top {
					top_depth
				} else {
					Nested
				}
				at = KavaBindings.first_place(inner)
				List.concat([{ at, depth }], KavaBindings.rests_in(inner, Inside))
			}
			NoRest => []
		}
		match given {
			Leaf(_) => []
			ArrayPattern(items, rest_of) => {
				var $found = []
				for item in items {
					match item {
						Item(inner, _) => {
							$found = List.concat($found, KavaBindings.rests_in(inner, Inside))
						}
						Hole => {}
					}
				}
				List.concat($found, here(rest_of, TopOfArray))
			}
			ObjectPattern(properties, rest_of) => {
				var $found = []
				for property in properties {
					$found = List.concat($found, KavaBindings.rests_in(property.pattern, Inside))
				}
				List.concat($found, here(rest_of, TopOfObject))
			}
		}
	}

	## The walk with a pattern's default value recorded, unless it is a
	## literal (`is_literal_default`): kava refuses it, wherever its pattern
	## stands (KavaRules.defaults_held). A default runs each time its
	## pattern is given `undefined`, on every trip of a loop whose head holds
	## it, so only a value of fixed cost, that calls nothing, may stand
	## there. A parameter's own default is recorded apart
	## (`parameter_default`), never through here.
	default_shapes : KavaBindings.Gather,
	{
		pattern : Ast.Pattern,
		default : Ast.Default,
	} -> KavaBindings.Gather
	default_shapes = |walk, { pattern: given, default }| {
		if KavaBindings.is_literal_default(default) {
			walk
		} else {
			at = KavaBindings.first_place(given) ?? walk.pattern_at
			defaults = walk.bindings.defaults.append({ at, kind: PatternDefault })
			{ ..walk, bindings: { ..walk.bindings, defaults } }
		}
	}

	## Whether a pattern's default is one kava takes: nothing, or a literal
	## (a number, a string, a boolean, `null` or `undefined`). The one home of
	## that rule.
	is_literal_default : Ast.Default -> Bool
	is_literal_default = |default| match default {
		NoDefault => True
		Defaulted(Number(_, _)) => True
		Defaulted(Text(_)) => True
		Defaulted(Boolean(_)) => True
		Defaulted(Null) => True
		Defaulted(Undefined) => True
		Defaulted(Unary(Negate, Number(_, _), _)) => True
		Defaulted(_) => False
	}

	## A shape's place: its first name's, else its function's.
	shape_place : KavaBindings.Gather,
	Try(Ast.Where, [NoName]) -> Try(
		(Ast.Where, KavaBindings.Placed),
		[AtTop],
	)
	shape_place = |walk, named| match named {
		Ok(at) => Ok((at, AtName))
		Err(NoName) => {
			# The innermost function the walk is in (its `function` keyword's
			# place, or its arrow's), as a parameter's shape is placed.
			# Outside every function there is none.
			var $found = Err(AtTop)
			for serial in walk.scopes {
				match walk.bindings.functions.find_first(|each| each.serial == serial) {
					Ok(enclosing) => {
						$found = Ok((enclosing.at, AtFunction))
					}
					Err(_) => {}
				}
			}
			$found
		}
	}

	walk_default : KavaBindings.Gather, Ast.Default -> KavaBindings.Gather
	walk_default = |walk, given| match given {
		Defaulted(tree) => KavaBindings.expression(walk, tree)
		NoDefault => walk
	}

	rest : KavaBindings.Gather,
	{
		rest : Ast.Rest,
		write : [
			Given(Ast.Expression),
			Mixed(List(Ast.Where), Str),
			ItemOf(List(Ast.Where)),
			Bare,
		],
	} -> KavaBindings.Gather
	rest = |walk, { rest: given, write }| match given {
		RestOf(inner) => KavaBindings.pattern(walk, { pattern: inner, write })
		NoRest => walk
	}

	## The walk over a pattern, each name it binds or writes given `write`.
	pattern : KavaBindings.Gather,
	{
		pattern : Ast.Pattern,
		write : [
			Given(Ast.Expression),
			Mixed(List(Ast.Where), Str),
			ItemOf(List(Ast.Where)),
			Bare,
		],
	} -> KavaBindings.Gather
	pattern = |walk, { pattern: given, write }| match given {
		Leaf(ToName(name, slot, at)) => KavaBindings.record_write(walk, { name, slot, at, write })
		Leaf(ToMember(object, key)) => KavaBindings.expression(
			KavaBindings.member_written(
				walk,
				{ target: ToMember(object, key), at: walk.pattern_at },
			),
			object,
		)
		Leaf(ToIndex(object, key)) => KavaBindings.expression(
			KavaBindings.expression(
				KavaBindings.member_written(
					walk,
					{ target: ToIndex(object, key), at: walk.pattern_at },
				),
				object,
			),
			key,
		)
		ArrayPattern(items, rest_of) => {
			var $walk = walk
			for item in items {
				match item {
					Item(inner, default) => {
						$walk = KavaBindings.pattern($walk, { pattern: inner, write })
						$walk = KavaBindings.default_shapes($walk, { pattern: inner, default })
						$walk = KavaBindings.walk_default($walk, default)
					}
					Hole => {}
				}
			}
			KavaBindings.rest($walk, { rest: rest_of, write })
		}
		ObjectPattern(properties, rest_of) => {
			var $walk = walk
			for property in properties {
				$walk = KavaBindings.pattern($walk, { pattern: property.pattern, write })
				$walk = KavaBindings.default_shapes(
					$walk,
					{ pattern: property.pattern, default: property.default },
				)
				$walk = KavaBindings.walk_default($walk, property.default)
			}
			KavaBindings.rest($walk, { rest: rest_of, write })
		}
	}

	## A value taken apart, a write of each name a pattern holds: no size
	## is traced through it.
	take_apart : KavaBindings.Gather,
	{
		pattern : Ast.Pattern,
		taken_from : Ast.Expression,
		line : U64,
	} -> KavaBindings.Gather
	take_apart = |walk, { pattern: taken, taken_from, line }| {
		(read, places) = KavaBindings.read_places(walk, taken_from)
		why = "is destructured at line ${line.to_str()}"
		KavaBindings.pattern(read, { pattern: taken, write: Mixed(places, why) })
	}

	statement : KavaBindings.Gather, Ast.Statement -> KavaBindings.Gather
	statement = |walk, given| match given {
		Expression(tree) => KavaBindings.expression(walk, tree)
		Declare(binding, declarators) => {
			var $walk = walk
			for declarator in declarators {
				$walk = { ..$walk, pattern_at: declarator.at }
				defaults_before = $walk.bindings.defaults.len()
				site = match (binding, declarator.init) {
					(Const, Initialized(Name(_, _, _))) => ConstOfName
					_ => Elsewhere
				}
				$walk = KavaBindings.rest_shapes($walk, { pattern: declarator.pattern, site })
				$walk = match (declarator.pattern, declarator.init) {
					(Leaf(_), Initialized(value)) => KavaBindings.pattern(
						KavaBindings.expression($walk, value),
						{ pattern: declarator.pattern, write: Given(value) },
					)
					(_, Initialized(value)) => KavaBindings.take_apart(
						$walk,
						{
							pattern: declarator.pattern,
							taken_from: value,
							line: declarator.at.line,
						},
					)
					(_, Uninitialized) => KavaBindings.pattern(
						$walk,
						{ pattern: declarator.pattern, write: Bare },
					)
				}
				$walk = KavaBindings.constructor_named(
					$walk,
					{ pattern: declarator.pattern, from: defaults_before },
				)
			}
			$walk
		}
		FunctionDeclaration(definition, slot) => {
			# The declarations are taken out of the walk before they grow, so
			# the Dict has one owner and grows in place.
			found = KavaBindings.variable_of(walk, slot)
			declarations = walk.bindings.declarations
			emptied = { ..walk, bindings: { ..walk.bindings, declarations: Dict.empty() } }
			declared = match found {
				Ok(variable) => declarations.insert(variable, definition.unbox().name)
				Err(Unplaced) => declarations
			}
			named = { ..emptied, bindings: { ..emptied.bindings, declarations: declared } }
			KavaBindings.function(named, definition.unbox())
		}
		If(test, yes, no) => KavaBindings.statement(
			KavaBindings.statement(KavaBindings.expression(walk, test), yes),
			no,
		)
		While(loop) => {
			# What the loop needs of the walk is read before the walk is handed
			# on, so its tables have one owner and grow in place.
			scope = KavaBindings.current_scope(walk)
			surroundings = walk.surroundings
			(entered, id) = KavaBindings.loop_numbered(walk, loop.body)
			tested = KavaBindings.expression(entered, loop.test)
			unread = Loop({
				count: Unsized("is stepped in a `while`, whose trips kava can't read"),
				scope,
				id,
			})
			body = KavaBindings.statement(KavaBindings.surround(tested, unread), loop.body)
			KavaBindings.restore_surroundings(body, surroundings)
		}
		For(loop) => {
			outer = walk.scopes
			surroundings = walk.surroundings
			(looping, id) = KavaBindings.loop_numbered(walk, loop.body)
			(inside, serial) = KavaBindings.enter_scope(looping)
			started = KavaBindings.statement(inside, loop.init)
			tested = match loop.test {
				Tested(tree) => KavaBindings.expression(started, tree)
				Always => started
			}
			count = KavaBindings.for_count(loop.test)
			strict = match loop.test {
				Tested(
					Binary(
						Less,
						Name(_, _, counter),
						Member(
							Name(_, _, bound),
							"length",
							_,
						),
						_,
					),
				) => {
					[{ counter, bound }]
				}
				Tested(
					Binary(
						Greater,
						Member(
							Name(_, _, bound),
							"length",
							_,
						),
						Name(_, _, counter),
						_,
					),
				) => {
					[{ counter, bound }]
				}
				_ => []
			}
			counted_tests = match (loop.init, loop.test) {
				(Declare(_, [{ pattern: Leaf(ToName(_, _, counter)), .. }]), Tested(tree)) => {
					tested.bindings.counted_tests.insert(counter, tree)
				}
				_ => tested.bindings.counted_tests
			}
			tested_below = {
				..tested,
				bindings: {
					..tested.bindings,
					strict_bounds: tested.bindings.strict_bounds.concat(strict),
					counted_tests,
				},
			}
			# The loop's own counter, stepped in its update, counts to its
			# bound alone: its init starts it again each time the loop runs.
			# ASSUMPTION: the test is walked outside the loop and the update
			# inside a `Body` boundary, so a store there counts too few loops
			# round it (KavaBindings.repeated_for, loops_for). That holds only
			# because the loop forms KavaCostLoopTrips and KavaCostParameterWalks
			# read refuse every test and update that stores; a form that allows
			# one must walk them inside.
			own = KavaBindings.surround(
				KavaBindings.surround(tested_below, Body(serial)),
				Loop({ count, scope: serial, id }),
			)
			updated = match loop.update {
				Updated(tree) => KavaBindings.expression(own, tree)
				NoUpdate => own
			}
			counting = KavaBindings.surround(
				KavaBindings.restore_surroundings(updated, surroundings),
				Loop({ count, scope: serial, id }),
			)
			body = KavaBindings.statement(counting, loop.body)
			KavaBindings.restore_surroundings(KavaBindings.left(body, outer), surroundings)
		}
		ForOf(loop) => {
			outer = walk.scopes
			scope = KavaBindings.current_scope(walk)
			surroundings = walk.surroundings
			(looping, id) = KavaBindings.loop_numbered(walk, loop.body)
			iterated = KavaBindings.expression(looping, loop.iterable)
			(inside, _) = KavaBindings.enter_scope(iterated)
			# An item of an array written out in the loop's head is given its
			# items, so it is as long as they are. Any other item is an item of
			# the array walked: its length (a row of a grid) or its value (a
			# number of a list) is bounded by no size a claim names, so a walk
			# of it is refused when that array reaches outside the function.
			item = match (loop.pattern, loop.iterable) {
				(Leaf(_), ArrayLit(_, _)) => Given(loop.iterable)
				_ => ItemOf(KavaBindings.places_in(loop.iterable))
			}
			site = match (loop.binding, loop.iterable) {
				(Const, Name(_, _, _)) => ForConstOfName
				_ => Elsewhere
			}
			shaped = KavaBindings.rest_shapes(
				{ ..inside, pattern_at: loop.at },
				{ pattern: loop.pattern, site },
			)
			bound = KavaBindings.pattern(shaped, { pattern: loop.pattern, write: item })
			# Its item is bound again each pass, so a variable lives across the
			# passes only from the scope the loop is written in.
			walked = Loop({ count: LengthOf(loop.iterable), scope, id })
			body = KavaBindings.statement(KavaBindings.surround(bound, walked), loop.body)
			KavaBindings.restore_surroundings(KavaBindings.left(body, outer), surroundings)
		}
		BlockStatement(tree_block) => KavaBindings.block(walk, tree_block)
		Return(tree) => KavaBindings.expression(walk, tree)
		Throw(tree, _) => KavaBindings.expression(walk, tree)
		Switch(switch) => {
			outer = walk.scopes
			compared = KavaBindings.expression(walk, switch.discriminant)
			inside = match switch.scoping {
				Scoped(_) => KavaBindings.enter_scope(compared).0
				Unscoped => compared
			}
			var $walk = inside
			for each in switch.cases {
				$walk = match each.test {
					Matches(tree) => KavaBindings.expression($walk, tree)
					Otherwise => $walk
				}
				$walk = KavaBindings.statements($walk, each.statements)
			}
			KavaBindings.left($walk, outer)
		}
		Try({ block: tried, handler, finalizer }) => {
			after_try = KavaBindings.block(walk, tried)
			caught = match handler {
				Caught(clause) => {
					outer = after_try.scopes
					inside = match clause.parameter {
						Bound(bound) => KavaBindings.pattern(
							KavaBindings.rest_shapes(
								{ ..KavaBindings.enter_scope(after_try).0, pattern_at: clause.at },
								{ pattern: bound, site: Elsewhere },
							),
							{ pattern: bound, write: Bare },
						)
						Unbound => after_try
					}
					KavaBindings.left(KavaBindings.block(inside, clause.body), outer)
				}
				Uncaught => after_try
			}
			match finalizer {
				Finally(final_block) => KavaBindings.block(caught, final_block)
				NoFinally => caught
			}
		}
		Break(_) => walk
		Continue(_) => walk
		Labelled(_, body) => KavaBindings.statement(walk, body)
		Empty => walk
	}

	expressions : KavaBindings.Gather, List(Ast.Expression) -> KavaBindings.Gather
	expressions = |walk, trees| {
		var $walk = walk
		for tree in trees {
			$walk = KavaBindings.expression($walk, tree)
		}
		$walk
	}

	elements : KavaBindings.Gather, List(Ast.Element) -> KavaBindings.Gather
	elements = |walk, items| {
		var $walk = walk
		for item in items {
			$walk = match item {
				Single(tree) => KavaBindings.expression($walk, tree)
				Spread(tree, _) => KavaBindings.expression($walk, tree)
			}
		}
		$walk
	}

	## The walk over a target an assignment or an update writes, at `at`.
	target : KavaBindings.Gather,
	{
		target : Ast.Target,
		at : Ast.Where,
		write : [
			Given(Ast.Expression),
			Mixed(List(Ast.Where), Str),
			ItemOf(List(Ast.Where)),
			Bare,
		],
	} -> KavaBindings.Gather
	target = |walk, { target: assigned, write, at: written_at }| match assigned {
		ToName(name, slot, at) => KavaBindings.record_write(walk, { name, slot, at, write })
		ToMember(object, _) => KavaBindings.walk_receiver(
			KavaBindings.member_written(walk, { target: assigned, at: written_at }),
			object,
		)
		ToIndex(object, key) => KavaBindings.expression(
			KavaBindings.walk_receiver(
				KavaBindings.member_written(walk, { target: assigned, at: written_at }),
				object,
			),
			key,
		)
	}

	## The walk with a property write recorded (`MemberWrite`), when it is
	## one: a write to a global's prototype, or to a named property of a
	## receiver whose kind may be known. A computed key of any other value
	## is no builtin's name kava can read, and is not recorded.
	member_written : KavaBindings.Gather,
	{
		target : Ast.Target,
		at : Ast.Where,
	} -> KavaBindings.Gather
	member_written = |walk, { target: assigned, at }| {
		key = match assigned {
			ToMember(_, named) => Named(named)
			ToIndex(_, Text(named)) => Named(named)
			_ => Computed
		}
		object = match assigned {
			ToMember(written, _) => written
			ToIndex(written, _) => written
			ToName(_, _, _) => Undefined
		}
		is_global = |name_slot| match name_slot {
			Global(_) => True
			Undeclared => True
			_ => False
		}
		written = match (object, key) {
			(
				Member(
					Name(name, slot, _),
					"prototype",
					_,
				),
				_,
			) if is_global(slot) => Ok(OfPrototype(name))
			(Name(name, slot, _), Named("prototype")) if is_global(slot) => Ok(OfPrototype(name))
			(_, Named(named)) => match KavaBindings.receiver_of(walk, object) {
				Unread => Err(Unrecorded)
				receiver => Ok(PropertyOf({ key: named, receiver }))
			}
			(_, Computed) => Err(Unrecorded)
		}
		match written {
			Ok(kind) => {
				bindings = walk.bindings
				recorded = bindings.member_writes.append({ at, written: kind })
				{ ..walk, bindings: { ..bindings, member_writes: recorded } }
			}
			Err(Unrecorded) => walk
		}
	}

	expression : KavaBindings.Gather, Ast.Expression -> KavaBindings.Gather
	expression = |walk, tree| match tree {
		Number(_, _) => walk
		Text(_) => walk
		Boolean(_) => walk
		Null => walk
		Undefined => walk
		Template(_, parts, _) => KavaBindings.expressions(walk, parts)
		Name(name, slot, at) => {
			# Read before the walk is handed on, so its tables have one owner.
			is_captured = match KavaBindings.variable_of(walk, slot) {
				Ok(variable) => KavaBindings.repeated_for(walk, variable) == InFunction
				Err(Unplaced) => False
			}
			placed = KavaBindings.place_name(
				KavaBindings.globals_met(walk, { name, slot, at }),
				{ name, slot, at },
			)
			if is_captured {
				KavaBindings.record_holds(
					placed,
					{
						value: tree,
						line: at.line,
						how: Captured,
					},
				)
			} else {
				placed
			}
		}
		ArrayLit(items, _) => {
			var $walk = KavaBindings.elements(walk, items)
			for item in items {
				$walk = match item {
					Single(held) => KavaBindings.hold_in_literal($walk, held)
					Spread(_, _) => $walk
				}
			}
			$walk
		}
		ObjectLit(parts) => {
			var $walk = walk
			for part in parts {
				$walk = match part {
					Field({ key, value: Function(_) }) => {
						bindings = $walk.bindings
						{
							..$walk,
							bindings: {
								..bindings,
								written_methods: bindings.written_methods.insert(key),
							},
						}
					}
					_ => $walk
				}
				$walk = match part {
					Field(property) => KavaBindings.hold_in_literal(
						KavaBindings.expression($walk, property.value),
						property.value,
					)
					Spread(spread, _) => KavaBindings.expression($walk, spread)
				}
			}
			$walk
		}
		Unary(_, operand, _) => KavaBindings.expression(walk, operand)
		Binary(_, left_side, right_side, _) => KavaBindings.expressions(
			walk,
			[left_side, right_side],
		)
		Logical(_, left_side, right_side) => KavaBindings.expressions(walk, [left_side, right_side])
		Conditional(test, yes, no) => KavaBindings.expressions(walk, [test, yes, no])
		Assign(assigned, operator, value, at) => {
			stored = match assigned {
				ToIndex(Name(_, slot, _), key) => KavaBindings.record_store(
					walk,
					{
						slot,
						store: {
							places: KavaBindings.places_in(value),
							method: "",
							line: at.line,
							form: IndexAt({ key, stored: value }),
						},
					},
				)
				ToIndex(object, _) => KavaBindings.item_store(
					KavaBindings.record_holds(walk, { value, line: at.line, how: WrittenInto }),
					{ object, method: "", line: at.line },
				)
				ToMember(_, _) => KavaBindings.record_holds(
					walk,
					{ value, line: at.line, how: WrittenInto },
				)
				ToName(_, _, _) => walk
			}
			# An index write into a named array holds what it stores too.
			stored_held = match assigned {
				ToIndex(Name(_, _, _), _) => KavaBindings.record_holds(
					stored,
					{ value, line: at.line, how: WrittenInto },
				)
				_ => stored
			}
			match operator {
				Set => KavaBindings.target(
					KavaBindings.expression(stored_held, value),
					{
						target: assigned,
						write: Given(value),
						at,
					},
				)
				Logically(_) => KavaBindings.target(
					KavaBindings.expression(stored_held, value),
					{
						target: assigned,
						write: Given(value),
						at,
					},
				)
				Combine(combined) => {
					(read, places) = KavaBindings.read_places(stored_held, value)
					spelled = KavaBindings.operator_text(combined)
					why = "is written by `${spelled}=` at line ${at.line.to_str()}"
					KavaBindings.target(
						read,
						{
							target: assigned,
							write: Mixed(places, why),
							at,
						},
					)
				}
			}
		}
		Update(assigned, step, _, at) => {
			spelled = match step {
				Increment => "++"
				Decrement => "--"
			}
			why = "is written by `${spelled}` at line ${at.line.to_str()}"
			KavaBindings.target(
				walk,
				{
					target: assigned,
					write: Mixed([], why),
					at,
				},
			)
		}
		Member(
			Name("Math", Global(index), at),
			key,
			_,
		) => {
			read = { at, use: Read(key) }
			met = {
				..walk,
				bindings: { ..walk.bindings, math_uses: walk.bindings.math_uses.append(read) },
			}
			KavaBindings.place_name(
				met,
				{
					name: "Math",
					slot: Global(index),
					at,
				},
			)
		}
		Member(object, _, _) => KavaBindings.walk_receiver(walk, object)
		Index(object, key, _) => KavaBindings.expression(
			KavaBindings.walk_receiver(walk, object),
			key,
		)
		Call(callee, arguments, call_at) => {
			is_bound = KavaBindings.is_callee_bound(walk, callee)
			sited = KavaBindings.with_builtin_call(walk, { callee, arguments, at: call_at })
			called = KavaBindings.elements(KavaBindings.expression(sited, callee), arguments)
			match callee {
				Member(
					Name(_, slot, at),
					method,
					_,
				) => {
					form = match (method, arguments) {
						("push", [Single(argument)]) => OnePush(argument)
						_ => Method
					}
					stored = KavaBindings.record_store(
						called,
						{
							slot,
							store: {
								places: KavaBindings.argument_places(arguments),
								method,
								line: at.line,
								form,
							},
						},
					)
					# A method of a builtin (`console.log(b)`, `Math.max(...)`)
					# holds nothing; one of a variable's value may.
					if is_bound {
						KavaBindings.hold_arguments(
							stored,
							{
								arguments,
								line: at.line,
								how: StoredBy(method),
							},
						)
					} else {
						stored
					}
				}
				Member(object, method, at) => KavaBindings.hold_arguments(
					KavaBindings.item_store(called, { object, method, line: at.line }),
					{
						arguments,
						line: at.line,
						how: StoredBy(method),
					},
				)
				Name(name, _, at) if is_bound => KavaBindings.hold_arguments(
					called,
					{
						arguments,
						line: at.line,
						how: Passed(name),
					},
				)
				_ => called
			}
		}
		OptionalMember(object, _, _) => KavaBindings.walk_receiver(walk, object)
		OptionalIndex(object, key, _) => KavaBindings.expression(
			KavaBindings.walk_receiver(walk, object),
			key,
		)
		OptionalCall(callee, arguments, _) => KavaBindings.elements(
			KavaBindings.expression(walk, callee),
			arguments,
		)
		Chain(chain) => KavaBindings.expression(walk, chain)
		Function(definition) => KavaBindings.function(walk, definition.unbox())
		Destructure(assigned, value, at) => KavaBindings.take_apart(
			KavaBindings.rest_shapes(
				{ ..walk, pattern_at: at },
				{ pattern: assigned, site: Elsewhere },
			),
			{
				pattern: assigned,
				taken_from: value,
				line: at.line,
			},
		)
		New(callee, arguments, _) => {
			is_bound = KavaBindings.is_callee_bound(walk, callee)
			made = KavaBindings.elements(KavaBindings.expression(walk, callee), arguments)
			match callee {
				Name(name, _, at) if is_bound => KavaBindings.hold_arguments(
					made,
					{
						arguments,
						line: at.line,
						how: Passed(name),
					},
				)
				_ => made
			}
		}
		Instance(_, methods) => KavaBindings.expression(walk, methods)
		InstanceOf(value, class, _, _) => KavaBindings.expressions(walk, [value, class])
	}

	## Whether a callee is a variable the program declares (`f(...)`), or a
	## method of one (`h.push(...)`). The walk is read for it before it is
	## handed on, so its tables have one owner and grow in place.
	is_callee_bound : KavaBindings.Gather, Ast.Expression -> Bool
	is_callee_bound = |walk, callee| {
		named = match callee {
			Name(_, slot, _) => Ok(slot)
			Member(
				Name(_, slot, _),
				_,
				_,
			) => Ok(slot)
			_ => Err(Unnamed)
		}
		match named {
			Ok(slot) => KavaBindings.variable_of(walk, slot).is_ok()
			Err(Unnamed) => False
		}
	}

	## The walk over a method's receiver, a member's object or an index's
	## array: a name there is placed, never held (KavaBindings.Holding's
	## `Captured`), as what is done to it is a store or a read the cost check
	## counts.
	walk_receiver : KavaBindings.Gather, Ast.Expression -> KavaBindings.Gather
	walk_receiver = |walk, object| match object {
		Name(name, slot, at) => KavaBindings.place_name(
			KavaBindings.globals_met(walk, { name, slot, at }),
			{ name, slot, at },
		)
		_ => KavaBindings.expression(walk, object)
	}

	## The walk with a use of a global a rule judges noted: of `Math`, one
	## that is no member read (`MathUse`'s `Other`); of `indexOfFrom`, every
	## one (`search_names`). Any other name leaves it as it was.
	globals_met : KavaBindings.Gather,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
	} -> KavaBindings.Gather
	globals_met = |walk, { name, slot, at }|
		match (name, slot) {
			("Math", Global(_)) => {
				other = { at, use: Other }
				{
					..walk,
					bindings: { ..walk.bindings, math_uses: walk.bindings.math_uses.append(other) },
				}
			}
			("indexOfFrom", Global(_)) | ("indexOfFrom", Undeclared) => {
				{
					..walk,
					bindings: {
						..walk.bindings,
						search_names: walk.bindings.search_names.append(at),
					},
				}
			}
			_ => walk
		}

	## The walk with what an item of an array or an object written out holds
	## noted, at the item's own line.
	hold_in_literal : KavaBindings.Gather, Ast.Expression -> KavaBindings.Gather
	hold_in_literal = |walk, item| match KavaBindings.alias_places(item).first() {
		Ok(at) => KavaBindings.record_holds(
			walk,
			{
				value: item,
				line: at.line,
				how: InLiteral,
			},
		)
		Err(_) => walk
	}

	## The walk with each plain argument of a call held (a spread copies
	## its items, holding nothing).
	hold_arguments : KavaBindings.Gather,
	{
		arguments : List(Ast.Element),
		line : U64,
		how : KavaBindings.HoldingHow,
	} -> KavaBindings.Gather
	hold_arguments = |walk, { arguments, line, how }| {
		var $walk = walk
		for argument in arguments {
			$walk = match argument {
				Single(tree) => KavaBindings.record_holds($walk, { value: tree, line, how })
				Spread(_, _) => $walk
			}
		}
		$walk
	}

	## The walk with a store into an item of a named value (`h[0].push(y)`,
	## `m.get(0).push(y)`, `h[0][1] = y`) noted on that name (`Item`).
	item_store : KavaBindings.Gather,
	{
		object : Ast.Expression,
		method : Str,
		line : U64,
	} -> KavaBindings.Gather
	item_store = |walk, { object, method, line }| match KavaBindings.item_root(object) {
		Ok({ slot, .. }) => KavaBindings.record_store(
			walk,
			{ slot, store: { places: [], method, line, form: Item } },
		)
		Err(Rootless) => walk
	}

	## A compound assignment's operator as the program spells it, less its
	## `=`.
	operator_text : Ast.BinaryOperator -> Str
	operator_text = |operator| match operator {
		Add => "+"
		Subtract => "-"
		Multiply => "*"
		Divide => "/"
		Remainder => "%"
		Power => "**"
		BitAnd => "&"
		BitOr => "|"
		BitExclusiveOr => "^"
		ShiftLeft => "<<"
		ShiftRight => ">>"
		ShiftRightUnsigned => ">>>"
		_ => crash "KavaBindings.operator_text: no compound assignment combines by a comparison"
	}

	## The names a value's size comes from, when the value is one of the
	## shapes that keep it: a name (`ys`), its length (`ys.length`), a copy
	## no longer than it (`ys.slice(...)`, `ys.map(...)`, `ys.filter(...)`),
	## the value of a plain assignment (`a = zs = ys`), or a sum or
	## difference of those and numbers. Any other value is fresh.
	sources : Ast.Expression -> Try(
		List(
			{
				at : Ast.Where,
				name : Str,
				lengthed : Bool,
			},
		),
		[Fresh],
	)
	sources = |tree| match tree {
		Name(name, _, at) => Ok([{ at, name, lengthed: False }])
		Member(
			Name(name, _, at),
			"length",
			_,
		) => Ok([{ at, name, lengthed: True }])
		Call(
			Member(
				Name(name, _, at),
				method,
				_,
			),
			_,
			_,
		) if ["slice", "map", "filter"].contains(method) => {
			Ok([{ at, name, lengthed: False }])
		}
		Assign(_, Set, value, _) => KavaBindings.sources(value)
		Assign(_, Logically(_), value, _) => KavaBindings.sources(value)
		Binary(Add, left_side, right_side, _) => KavaBindings.sum_sources(left_side, right_side)
		Binary(
			Subtract,
			left_side,
			right_side,
			_,
		) => KavaBindings.sum_sources(left_side, right_side)
		_ => Err(Fresh)
	}

	sum_sources : Ast.Expression,
	Ast.Expression -> Try(
		List(
			{
				at : Ast.Where,
				name : Str,
				lengthed : Bool,
			},
		),
		[Fresh],
	)
	sum_sources = |left_side, right_side| {
		left_found = KavaBindings.sources(left_side) ?? []
		right_found = KavaBindings.sources(right_side) ?? []
		found = left_found.concat(right_found)
		if found.is_empty() {
			Err(Fresh)
		} else {
			Ok(found)
		}
	}

	## A name is its variable, never its spelling: the loop's `ys` is the
	## parameter, which the nested function's own `ys` doesn't hide, and its
	## declaration's value is written to that inner `ys` alone.
	expect {
		text = Str.join_with(
			[
				"function f(ys) {",
				"  function g() {",
				"    const ys = [];",
				"    return ys;",
				"  }",
				"  for (const y of ys) g();",
				"}",
			],
			"\n",
		)
		bindings = match Parser.program_of(text, Core) {
			Ok(tree) => KavaBindings.of(tree)
			Err(_) => crash "KavaBindings: the expect's program parses"
		}
		loop_ys = KavaBindings.place_at(bindings, { at: { line: 6, column: 19 }, name: "ys" })
		inner_ys = KavaBindings.place_at(bindings, { at: { line: 3, column: 11 }, name: "ys" })
		match (loop_ys, inner_ys) {
			(Bound(outer), Bound(inner)) => {
				parameter = KavaBindings.facts_of(bindings, outer)
				local = KavaBindings.facts_of(bindings, inner)
				outer != inner and parameter.origin == Parameter and local.writes.len() == 1
			}
			_ => False
		}
	}

	## The names a local's value sizes it by, for the cost check's trace: a
	## name (`ys`), a length (of any of these, `[...ys].length`), a copy no
	## longer than its source (`ys.slice(...)`, `ys.map(...)`,
	## `ys.filter(...)`, `[...ys]`, `Array.from(ys)`), an array written out (each
	## item's own size, a spread's length, so an element read of it carries
	## them), a concatenation
	## (`xs.concat(ys)`, `[].concat(ys)`), a plain assignment's value, a sum or
	## difference, each branch of a choice (`c ? ys : xs` is as long as either
	## is), a part of one by a number (`e / 2`, `divTrunc(e, 2)`,
	## `divFloor(e, 2)`, `e * 2`, `Math.floor(e)`), a
	## `Math.min` or `Math.max` of them (at most their sum), and numbers. Any
	## other value that reads a name (`xs[0]`, `id(ys)`, `m * m`, `2 ** m`) is
	## opaque: kava can't trace its size.
	## The names an array's length is sized by: its own sources, each read
	## for its length (`xs.length`, or the array a `for ... of` walks).
	length_sources : Ast.Expression -> Try(
		List(
			{
				at : Ast.Where,
				name : Str,
				lengthed : Bool,
			},
		),
		[Opaque],
	)
	length_sources = |array| {
		found = KavaBindings.size_sources(array)?
		Ok(found.map(|source| { ..source, lengthed: True }))
	}

	size_sources : Ast.Expression -> Try(
		List(
			{
				at : Ast.Where,
				name : Str,
				lengthed : Bool,
			},
		),
		[Opaque],
	)
	size_sources = |tree| {
		both = |
			one,
			other,
		| Ok(KavaBindings.size_sources(one)?.concat(KavaBindings.size_sources(other)?))
		is_part = |number| match number {
			Number(value, _) => value >= 1
			_ => False
		}
		match tree {
			Number(_, _) => Ok([])
			Name(name, _, at) => Ok([{ at, name, lengthed: False }])
			Member(inner, "length", _) => KavaBindings.length_sources(inner)
			Call(
				Member(
					Name(name, _, at),
					method,
					_,
				),
				_,
				_,
			) if ["slice", "map", "filter"].contains(method) => {
				Ok([{ at, name, lengthed: False }])
			}
			ArrayLit(items, _) => {
				# Its items' sizes, each one's own, so an element read
				# of it (`box[0]`) is never smaller than what it holds:
				# at least as long as it is, a spread's length added.
				var $found = []
				for item in items {
					inner = match item {
						Single(one) => one
						Spread(one, _) => one
					}
					$found = $found.concat(KavaBindings.size_sources(inner)?)
				}
				Ok($found)
			}
			Call(
				Member(
					Name("Array", _, _),
					"from",
					_,
				),
				[Single(inner)],
				_,
			) => KavaBindings.size_sources(inner)
			Call(
				Member(receiver, "concat", _),
				arguments,
				_,
			) => {
				var $found = KavaBindings.size_sources(receiver)?
				for argument in arguments {
					inner = match argument {
						Single(one) => one
						Spread(one, _) => one
					}
					$found = $found.concat(KavaBindings.size_sources(inner)?)
				}
				Ok($found)
			}
			Call(
				Member(
					Name("Math", _, _),
					method,
					_,
				),
				arguments,
				_,
			) if ["floor", "ceil", "round", "trunc", "min", "max"].contains(method) => {
				var $found = []
				for argument in arguments {
					match argument {
						Single(one) => {
							$found = $found.concat(KavaBindings.size_sources(one)?)
						}
						Spread(_, _) => return Err(Opaque)
					}
				}
				Ok($found)
			}
			Assign(_, Set, value, _) => KavaBindings.size_sources(value)
			Assign(_, Logically(_), value, _) => KavaBindings.size_sources(value)
			Binary(Add, left_side, right_side, _) => both(left_side, right_side)
			Binary(Subtract, left_side, right_side, _) => both(left_side, right_side)
			Binary(
				Divide,
				left_side,
				right_side,
				_,
			) if is_part(right_side) => KavaBindings.size_sources(left_side)
			# kava's integer divisions, read where no program's binding of the
			# name stands (Resolve leaves kava's own names undeclared).
			Call(
				Name(division, Undeclared, _),
				[Single(dividend), Single(divisor)],
				_,
			) if (division == "divTrunc" or division == "divFloor") and is_part(divisor) => {
				KavaBindings.size_sources(dividend)
			}
			Binary(
				Multiply,
				left_side,
				Number(_, _),
				_,
			) => KavaBindings.size_sources(left_side)
			Binary(
				Multiply,
				Number(_, _),
				right_side,
				_,
			) => KavaBindings.size_sources(right_side)
			Conditional(_, yes, no) => both(yes, no)
			_ if KavaBindings.places_in(tree).is_empty() => Ok([])
			_ => Err(Opaque)
		}
	}

	## kava's own `divTrunc` and `divFloor` trace their dividend: a part of a
	## size by a number. A function of the program that takes either name is
	## no division of kava's, found by its binding, never by its spelling, so
	## its answer traces nothing. (The reserved-name rule refuses every program
	## that declares one, so this holds the trace itself.)
	expect {
		value_of = |text| match Parser.program_of(text, Core) {
			Ok(tree) => match tree.statements.last() {
				Ok(Declare(_, [{ init: Initialized(value), .. }])) => value
				_ => crash "KavaBindings: the expect's program ends in a declaration"
			}
			Err(_) => crash "KavaBindings: the expect's program parses"
		}
		divided = |name| Str.concat("const n = [1];\n", "const m = ${name}(n, 2);")
		declared = |name| Str.concat("function ${name}(a, b) { return a; }\n", divided(name))
		is_traced = |name| match KavaBindings.size_sources(value_of(divided(name))) {
			Ok([{ name: "n", .. }]) => True
			_ => False
		}
		is_opaque = |name| KavaBindings.size_sources(value_of(declared(name))) == Err(Opaque)
		kavas = is_traced("divTrunc") and is_traced("divFloor")
		kavas and is_opaque("divTrunc") and is_opaque("divFloor")
	}

	## A variable's key, the same for the same variable.
	key_of : KavaBindings.Variable -> Str
	key_of = |variable| "${variable.scope.to_str()}.${variable.index.to_str()}"

	## The places of every name an expression reads, at any depth, the
	## bodies of the functions written in it included.
	places_in : Ast.Expression -> List(Ast.Where)
	places_in = |tree| KavaBindings.expression(KavaBindings.fresh_walk, tree).bindings.at.keys()

	## The places of the names a write reads.
	reads_of : KavaBindings.VariableWrite -> List(Ast.Where)
	reads_of = |write| match write.assigned {
		Given(value) => KavaBindings.places_in(value)
		Mixed(places, _) => places
		Counted(places, _, _) => places
		ItemOf(places) => places
	}

	## The line of a write through which a variable's own value comes back
	## to it: a value that names it anywhere (`n = n + 1`, `n = c ? n + k :
	## 0`, `n = Math.max(n, k)`), directly or through other locals (`m = n
	## + k; n = m`). Such a variable is rewritten from itself, so its size
	## can't be traced.
	self_written : KavaBindings.Bindings, KavaBindings.Variable -> Try(U64, [NotSelf])
	self_written = |bindings, variable| {
		start = KavaBindings.key_of(variable)
		# `Start`: the variable itself, whose own write's line is the one said.
		var $waiting = [{ variable, line: Start }]
		var $seen = Set.empty()
		while !$waiting.is_empty() {
			next = $waiting.last() ?? crash "KavaBindings.self_written: one waiting"
			$waiting = $waiting.drop_last(1)
			for write in KavaBindings.facts_of(bindings, next.variable).writes {
				line = match next.line {
					Start => write.line
					Through(first) => first
				}
				for at in KavaBindings.reads_of(write) {
					match bindings.at.get(at) ?? Free("") {
						Bound(reached) => {
							key = KavaBindings.key_of(reached)
							if key == start {
								return Ok(line)
							}
							if !$seen.contains(key) {
								$seen = $seen.insert(key)
								$waiting = $waiting.append({
									variable: reached,
									line: Through(line),
								})
							}
						}
						Free(_) => {}
					}
				}
			}
		}
		Err(NotSelf)
	}

	## The scope a program's own names live in, as `of` numbers it: the
	## program's block is the first scope `enter_scope` enters (1) when it is
	## scoped, and the walk's start (0) when it isn't.
	program_scope : Ast.Program -> U64
	program_scope = |tree| match tree.scoping {
		Scoped(_) => 1
		Unscoped => 0
	}
}
