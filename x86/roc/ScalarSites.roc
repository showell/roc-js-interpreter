## This module decides which object literals are scalar replaced, for both
## backends: each site's fields kept as locals of the code that makes it,
## no object allocated. js-to-wasm lowers its decided sites with a kind of
## their own (wasm/roc/Lower.roc's `Scalar`); js-x86 rewrites the bytecode
## by its plan (`Plan`'s actions). Every rule of which site may be replaced
## lives here, once:
##
## **THE CANDIDATES** (`is_replaceable`): an object literal the escape facts
## (Escapes.roc) prove `Local`, so no value it makes leaves its code by a
## return, a store into the heap, a cell, a call or a throw, and no read of
## its value is `merged`, so every read sees the site's value alone.
##
## **THE USES.** A candidate S is taken only when every instruction that
## sees a value that may be S (its places on the stack, `seen_count`, never
## only those it pops: a skip's kept way pops nothing and still tests it)
## takes it where a heap object's place makes no difference:
## - a literal's own `SetField`, S under the value, of a plain key
##   (ObjectLiterals' `is_plain_key`: no index, no `__proto__`);
## - a `GetProperty`, the object of a `SetProperty` and an `UpdateProperty`
##   (so `++`, `--`, and `+=` as a get then a set) of a key S's literal
##   writes: a key it doesn't write may be `Object.prototype`'s;
## - the stack's moves (`Pop`, `Duplicate`, `DuplicatePair`, `Nip`, `Swap`,
##   `Rotate`) and a plain slot's `StoreLocal` and `SetLocal`.
## Each of the property uses takes S only when the value is S for certain
## (no other site, no parameter, no unknown value). Any other instruction
## that sees S refuses it: `===` and every operator, every test and skip,
## an index, a method, a call, a spread, a template, a destructuring, a
## cell, a return, a throw. So does any instruction but a load or a store
## that names a slot S is stored into (a step, an append, a walk's next
## item). A code with a `try` is left as it is: a throw's landing isn't
## walked (Escapes makes it `Unanalyzed` too).
##
## **MADE AGAIN.** One site's objects share its fields, so S's `NewObject` is
## refused where a value of S may still be reached: on the stack, or in a
## slot S is stored into and that is live there (Versioning's `slot_masks`).
## Not merged implies it (the first arrival at the `NewObject` brings each
## place a value that isn't S, so a place still read from there reads S and
## that value, merged), but it is held here, cheap, as the rule that makes
## sharing the fields sound.
##
## **ONE SITE AT A TIME.** Each candidate is decided alone, from the same
## walk (`Escapes.sources_of`): no rule above asks about another site, so the
## sites a code keeps are those each decided alone, and each instruction
## acts for at most one of them.
import js.Bytecode
import js.Compile
import js.Parser
import Escapes
import KnownFunctions
import LoweringBasics
import ObjectLiterals
import Versioning

ScalarSites :: [].{

	## What a decided site's instruction becomes: its `NewObject` (`Made`),
	## its literal's `SetField`, a `GetProperty`, a `SetProperty`'s and an
	## `UpdateProperty`'s, each naming its site's field by its key.
	Action : [
		Made(U64),
		FieldSet(ScalarSites.Field),
		FieldGet(ScalarSites.Field),
		FieldStore(ScalarSites.Field),
		FieldUpdate(ScalarSites.Field),
	]

	## A field of a decided site: the site, by its `NewObject`'s place, and a
	## key its literal writes.
	Field : { site : U64, key : Str }

	## A code's decided sites, by place, each with its literal's keys in the
	## order it first writes them, and every instruction that acts for one,
	## by its place.
	Plan : {
		sites : List({ site : U64, keys : List(Str) }),
		actions : Dict(U64, ScalarSites.Action),
	}

	## No site decided.
	no_plan : ScalarSites.Plan
	no_plan = { sites: [], actions: Dict.empty() }

	## Each code's plan, by its index, from the program's escape facts
	## (`allocations`, every site of every code, as `Escapes.sites_of`
	## gives them).
	plans_of : LoweringBasics.Known, List(Escapes.Allocation) -> List(ScalarSites.Plan)
	plans_of = |known, allocations|
		known.program.codes.map_with_index(
			|code, index| {
				candidates = allocations
					.keep_if(|site| site.code == index and ScalarSites.is_replaceable(site))
					.map(|site| site.at)
				code_plan(known, { code, index, candidates })
			},
		)

	## Each code's plan, or none anywhere when no code makes an object
	## literal: the escape facts, a fixed point over the whole program, are
	## found only when some code may use them.
	program_plans : LoweringBasics.Known -> List(ScalarSites.Plan)
	program_plans = |known| {
		makes_objects = known.program.codes.any(
			|code| code.ops.any(|instruction| instruction == NewObject),
		)
		if makes_objects {
			ScalarSites.plans_of(known, Escapes.sites_of({ known, states: [] }))
		} else {
			known.program.codes.map(|_| ScalarSites.no_plan)
		}
	}

	## Whether a site is a candidate (the header's "THE CANDIDATES"): an
	## object literal, `Local`, not merged. Read here, never derived: the
	## rule has one home.
	is_replaceable : Escapes.Allocation -> Bool
	is_replaceable = |site| site.kind == Object and site.outcome == Local and !site.merged

}

## The code's plan: each candidate decided alone (the header), and the
## actions of those kept.
code_plan : LoweringBasics.Known,
{
	code : Bytecode.Code,
	index : U64,
	candidates : List(U64),
} -> ScalarSites.Plan
code_plan = |known, { code, index, candidates }| {
	trying = code.ops.any(
		|instruction|
			match instruction {
				EnterTry(_) => True
				_ => False
			},
	)
	if candidates.is_empty() or trying {
		return ScalarSites.no_plan
	}
	stacks = match Escapes.sources_of(known, { index, sites: candidates }) {
		Ok(found) => found
		Err(Unknown) => return ScalarSites.no_plan
	}
	var $sites = []
	var $actions = Dict.empty()
	for site in candidates {
		match site_decided(code, { stacks, site }) {
			Ok(decided) => {
				$sites = $sites.append({ site, keys: decided.keys })
				for (at, action) in decided.actions.to_list() {
					$actions = $actions.insert(at, action)
				}
			}
			Err(Refused) => {}
		}
	}
	{ sites: $sites, actions: $actions }
}

## Whether a stack place may hold a value of `site`, and whether it holds
## nothing else.
SourceOfSite : [NotSite, Certainly, Maybe]

source_of_site : Escapes.StackSource, U64 -> SourceOfSite
source_of_site = |source, site|
	if !source.sites.contains(site) {
		NotSite
	} else if source.sites == [site] and source.parameters.is_empty() and !source.unknown {
		Certainly
	} else {
		Maybe
	}

## The site's actions and its literal's keys, or `Refused` (the header's
## rules), from the stack's sources at each reached place.
site_decided : Bytecode.Code,
{
	stacks : Dict(U64, List(Escapes.StackSource)),
	site : U64,
} -> Try({ keys : List(Str), actions : Dict(U64, ScalarSites.Action) }, [Refused])
site_decided = |code, { stacks, site }| {
	# What the instruction at a place sees `depth` down (1 the top).
	seen = |at, depth| {
		stack = stacks.get(at) ?? []
		if depth == 0 or depth > stack.len() {
			NotSite
		} else {
			match stack.get(stack.len() - depth) {
				Ok(source) => source_of_site(source, site)
				Err(_) => NotSite
			}
		}
	}
	var $places = []
	for at in 0..<code.ops.len() {
		if stacks.contains(at) {
			$places = $places.append(at)
		}
	}
	places = $places
	# The literal's keys, from its own `SetField`s, and the slots a value of
	# the site may be stored into.
	var $keys = []
	var $held = []
	for at in places {
		match code.ops.get(at) {
			Ok(SetField(key)) if seen(at, 2) == Certainly => {
				if !ObjectLiterals.is_plain_key(key) {
					return Err(Refused)
				}
				if !$keys.contains(key) {
					$keys = $keys.append(key)
				}
			}
			Ok(StoreLocal(slot)) | Ok(SetLocal(slot)) if seen(at, 1) != NotSite => {
				if !$held.contains(slot) {
					$held = $held.append(slot)
				}
			}
			_ => {}
		}
	}
	keys = $keys
	held = $held
	live = Versioning.slot_masks(code.ops, held)
	field = |key| { site, key }
	written = |key| keys.contains(key)
	var $actions = Dict.empty()
	for at in places {
		instruction = code.ops.get(at) ?? crash "ScalarSites.site_decided: a reached place"
		# Any slot the site is stored into, named by anything but a load or
		# a store, is read as something else.
		named = Versioning.slots_named(instruction)
		plain_slot = match instruction {
			LoadLocal(_) | StoreLocal(_) | SetLocal(_) => True
			_ => False
		}
		if !plain_slot and named.reads.concat(named.sets).any(|slot| held.contains(slot)) {
			return Err(Refused)
		}
		count = seen_count(instruction)
		var $sees = []
		for depth in 1..<(count + 1) {
			$sees = $sees.append(seen(at, depth))
		}
		sees = $sees
		taken = |depth| sees.get(depth - 1) ?? NotSite
		others_clear = |depth|
			sees.map_with_index(|each, index| (each, index + 1)).all(
				|(each, place)| place == depth or each == NotSite,
			)
		action = match instruction {
			NewObject if at == site => {
				on_stack = (stacks.get(at) ?? []).any(|source| source_of_site(source, site) != NotSite)
				reachable = held.any(
					|slot| Versioning.is_slot_live(live, { tracked: held, slot, place: at }),
				)
				if on_stack or reachable {
					return Err(Refused)
				}
				Ok(Made(site))
			}
			SetField(key) if taken(2) == Certainly and others_clear(2) => Ok(FieldSet(field(key)))
			GetProperty(key, _) if taken(1) == Certainly and written(key) => Ok(FieldGet(field(key)))
			SetProperty(key, _) if taken(2) == Certainly and others_clear(2) and written(key) =>
				Ok(FieldStore(field(key)))
			UpdateProperty({ key, step: _ }) if taken(1) == Certainly and written(key) =>
				Ok(FieldUpdate(field(key)))
			Pop | Duplicate | DuplicatePair | Nip | Swap | Rotate | StoreLocal(_) | SetLocal(_) => Err(Moved)
			_ if sees.all(|each| each == NotSite) => Err(Moved)
			_ => return Err(Refused)
		}
		match action {
			Ok(done) => {
				$actions = $actions.insert(at, done)
			}
			Err(Moved) => {}
		}
	}
	Ok({ keys, actions: $actions })
}

## How many of the stack's top places an instruction sees: every place it
## reads, pops or keeps (Escapes.roc's `step_of`, its `seen` and its
## `taken`, the larger). Each instruction has its own arm, so a new one is a
## compile error here until it is counted.
seen_count : Bytecode.Op -> U64
seen_count = |instruction|
	match instruction {
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined => 0
		LoadLocal(_) | LoadBoxed(_) | PeekBoxed(_) | NewBox(_) | CopyBox(_) | LoadBuiltin(_) => 0
		MissingName(_) | ThrowUnready(_) | ThrowConstant(_) | Refuse(_) | Finish => 0
		UpdateLocal(_) | UpdateBoxed(_) | Jump(_) | Loop(_) | NewArray | NewObject => 0
		MakeClosure(_) | IterNext(_) | LeaveTry => 0
		Pop | Duplicate | StoreLocal(_) | SetLocal(_) | StoreBoxed(_) | SetBoxed(_) => 1
		AppendLocal(_) | UpdateFixed(_) | UpdateProperty(_) | Unary(_, _) => 1
		JumpIfFalse(_) | SkipIfFalsy(_) | SkipIfTruthy(_) | SkipIfDefined(_) => 1
		SkipIfNotUndefined(_) | ShortIfNullish(_) | NewInstance(_) | GetProperty(_, _) => 1
		MethodLookup(_, _) | IterStart(_) | DestructureItems(_) | ItemOf(_) | ItemsFrom(_) => 1
		CheckDestructurable(_) | PropertiesLeft(_) | Return | Throw(_) | EnterTry(_) => 1
		DuplicatePair | Nip | Swap | UpdateIndex(_) | Binary(_, _) | TemplatePart(_, _) => 2
		JumpIfSame(_) | AppendItem | AppendSpread(_) | InstanceOf(_) | SetField(_) => 2
		SpreadFields(_) | GetIndex(_) | SetProperty(_, _) | CallSpread(_) => 2
		Rotate | SetIndex(_) | CallMethodSpread(_) | Rethrow => 3
		MakeArray({ count, at: _ }) => count
		Call({ count, written: _, at: _ }) | Construct({ count, callee: _, at: _ }) => count + 1
		CallMethod({ name: _, site: { count, written: _, at: _ } }) => count + 2
		CallIndexed({ count, written: _, at: _ }) => count + 2
	}

## The decided sites of each code of a program's text, by their literals'
## keys, for the expects.
decided_of : List(Str) -> List(List(List(Str)))
decided_of = |source_lines| {
	src = Str.join_with(source_lines, "\n")
	tree = Parser.program_of(src, Core) ?? crash "ScalarSites.decided_of: a program that parses"
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "ScalarSites.decided_of: a program that compiles"
	}
	makers = KnownFunctions.makers_of(program) ?? crash "ScalarSites.decided_of: its makers"
	known = { program, makers, statics: KnownFunctions.statics_of(program, makers) }
	ScalarSites.program_plans(known).map(|plan| plan.sites.map(|decided| decided.keys))
}

## The sites decided anywhere in a program's text, by their keys.
decided_keys : List(Str) -> List(List(Str))
decided_keys = |source_lines| decided_of(source_lines).join()

## Read, set, stepped and moved through a plain variable: replaced.
expect decided_keys([
	"function f(n) { const o = { x: n, y: 2 }; const q = o; q.x = q.x + 1; o.y++; o.x += 3; return o.x + q.y; }",
	"console.log(f(1));",
]) == [["x", "y"]]

## A key the literal doesn't write: refused (`toString` lives on the prototype).
expect decided_keys([
	"function f(n) { const o = { x: n }; return o.y === undefined; }",
	"console.log(f(1));",
]) == []

## A key added after the literal: refused.
expect decided_keys([
	"function f(n) { const o = { x: n }; o.y = 2; return o.x; }",
	"console.log(f(1));",
]) == []

## Asked which object it is: refused.
expect decided_keys([
	"function f(n) { const o = { x: n }; const q = o; return q === o; }",
	"console.log(f(1));",
]) == []

## Tested by a skip that keeps it on one way (`seen`, not `taken`): refused.
expect decided_keys([
	"function f(n, c) { const p = { x: n }; const r = p || c; return r.x; }",
	"console.log(f(1, 2));",
]) == []

## Tested by a skip whose answer is dropped (`p || f()` as a statement):
## no read is merged, so only the skip's sight of it refuses it; a
## placeholder there would call `f`.
expect decided_keys([
	"let calls = 0;",
	"function bump() { calls = calls + 1; return 0; }",
	"function f(n) { const p = { x: n }; p || bump(); return p.x; }",
	"console.log(f(1), calls);",
]) == []

## Tested as a condition: refused.
expect decided_keys([
	"function f(n) { const p = { x: n }; if (p) { return p.x; } return 0; }",
	"console.log(f(1));",
]) == []

## Read by an index: refused.
expect decided_keys([
	"function f(n) { const p = { x: n }; return p[\"x\"]; }",
	"console.log(f(1));",
]) == []

## A field holding another object (stored, so it escapes) keeps its holder replaced.
expect decided_keys([
	"function f(n) { const a = [n]; const p = { arr: a, n }; return p.arr[0] + p.n; }",
	"console.log(f(1));",
]) == [["arr", "n"]]

## Made again in a loop, its last object dead by then: replaced.
expect decided_keys([
	"function f(n) { let s = 0; for (let i = 0; i < n; i++) { const p = { x: i }; s += p.x; } return s; }",
	"console.log(f(4));",
]) == [["x"]]

## Its last object still read after it is made again: merged, refused.
expect decided_keys([
	"function f(n) { let s = 0; let q = 0; for (let i = 0; i < n; i++) { const p = { x: i };",
	"if (i > 0) { s += q.x; } q = p; } return s; }",
	"console.log(f(4));",
]) == []

## The literal's key order is its first writes'.
expect decided_keys([
	"function f(n) { const p = { b: n, a: 1, c: n ? 1 : 2 }; return p.a + p.b + p.c; }",
	"console.log(f(1));",
]) == [["b", "a", "c"]]

## A `__proto__` key, which the parser never lets a literal write (so this
## builds the bytecode itself): refused, and the same code with a plain key
## decided, so the key rule is what refuses it.
expect {
	src = "function f(n) { const p = { x: n }; return p.x; }\nconsole.log(f(1));"
	tree = Parser.program_of(src, Core) ?? crash "a program that parses"
	program = Compile.program(tree) ?? crash "a program that compiles"
	keyed = |key| {
		codes = program.codes.map(
			|code| {
				..code,
				ops: code.ops.map(
					|instruction|
						match instruction {
							SetField("x") => SetField(key)
							GetProperty("x", at) => GetProperty(key, at)
							other => other
						},
				),
			},
		)
		changed = { ..program, codes }
		makers = KnownFunctions.makers_of(changed) ?? crash "its makers"
		known = { program: changed, makers, statics: KnownFunctions.statics_of(changed, makers) }
		ScalarSites.program_plans(known).join_map(|plan| plan.sites.map(|decided| decided.keys))
	}
	keyed("__proto__") == [] and keyed("y") == [["y"]]
}
