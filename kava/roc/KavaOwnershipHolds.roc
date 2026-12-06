## This module holds what a held container lends for the ownership rules
## (KavaOwnership.roc): what an expression reaches into a held variable,
## the type of what it reaches, the callbacks over its items, and the
## changes in place a `lent` one refuses, kava's `take` among them.
import js.Ast
import js.Lexer
import KavaOwnershipTypes
import KavaOwnershipPaths
import KavaOwnershipNames

KavaOwnershipHolds :: [].{

	## Where an expression's text starts, for the ones an argument's hold can
	## be read at.
	first_place : Ast.Expression -> Try(Ast.Where, [Unplaced])
	first_place = |tree| match tree {
		Name(_, _, at) => Ok(at)
		Member(object, _, _) => KavaOwnershipHolds.first_place(object)
		Index(object, _, _) => KavaOwnershipHolds.first_place(object)
		Call(callee, _, _) => KavaOwnershipHolds.first_place(callee)
		New(_, _, at) => Ok(at)
		_ => Err(Unplaced)
	}

	## Where the text of an expression that reaches into a held variable
	## starts, optional links and chains included (`xs?.[0]`): the held
	## variable's name, which every such expression starts with.
	reach_start : Ast.Expression -> Ast.Where
	reach_start = |tree| match tree {
		Name(_, _, at) => at
		Member(object, _, _) => KavaOwnershipHolds.reach_start(object)
		Index(object, _, _) => KavaOwnershipHolds.reach_start(object)
		Call(callee, _, _) => KavaOwnershipHolds.reach_start(callee)
		OptionalMember(object, _, _) => KavaOwnershipHolds.reach_start(object)
		OptionalIndex(object, _, _) => KavaOwnershipHolds.reach_start(object)
		OptionalCall(callee, _, _) => KavaOwnershipHolds.reach_start(callee)
		Chain(chain) => KavaOwnershipHolds.reach_start(chain)
		_ => crash "KavaOwnershipHolds.reach_start: a held variable is reached through its name"
	}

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
	is_value : KavaOwnershipTypes.Typing -> Bool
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
	reached_shape : KavaOwnershipTypes.Typing, KavaOwnershipTypes.Reach -> KavaOwnershipTypes.Typing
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
	are_items_values : KavaOwnershipTypes.Typing -> Bool
	are_items_values = |typing| match typing {
		Typed(Items(item)) => KavaOwnershipHolds.is_value(Typed(item))
		Typed(Record(fields)) => fields.all(|(_, field)| KavaOwnershipHolds.is_value(Typed(field)))
		Typed(_) => True
		Untyped => False
	}

	## The held variable an expression names, or reaches into.
	held_of : Ast.Expression, KavaOwnershipTypes.Flow -> Try(KavaOwnershipTypes.Reached, [NotHeld])
	held_of = |tree, flow| match tree {
		Name(_, slot, _) =>
			match KavaOwnershipNames.variable_of(flow.walk, slot) {
				Ok(variable) =>
					match KavaOwnershipPaths.tracked_of(flow.path, variable) {
						Ok(tracked) if tracked.mode != Plain => Ok({
							root: tracked,
							shape: tracked.shape,
						})
						_ => Err(NotHeld)
					}
				Err(Unplaced) => Err(NotHeld)
			}
		_ =>
			match KavaOwnershipHolds.part_of(tree, flow) {
				Ok(part) => Ok(part.reached)
				Err(NotPart) => Err(NotHeld)
			}
	}

	## What an expression reaches into a held variable for, when that is no
	## value: the variable, and how.
	part_of : Ast.Expression,
	KavaOwnershipTypes.Flow -> Try(
		{ reached : KavaOwnershipTypes.Reached, reach : KavaOwnershipTypes.Reach },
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
			) if KavaOwnershipHolds.part_methods.contains(method) => {
				(inner, Got(method))
			}
			_ => return Err(NotPart)
		}
		held = match KavaOwnershipHolds.held_of(object, flow) {
			Ok(found) => found
			Err(NotHeld) => return Err(NotPart)
		}
		shape = KavaOwnershipHolds.reached_shape(held.shape, reach)
		if KavaOwnershipHolds.is_value(shape) {
			Err(NotPart)
		} else {
			Ok({ reached: { root: held.root, shape: shape }, reach: reach })
		}
	}

	## Why a use that would keep what it reached in a held variable is
	## refused, with the fix.
	part_kept : KavaOwnershipTypes.Tracked, KavaOwnershipTypes.Reach -> Str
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

	## Methods that change their receiver in place, kava's `take` among them:
	## called on a `lent` parameter, or on anything it holds, they are
	## refused (`change_met`), and so is any call of one in an `expect`
	## (KavaOwnershipExpects.expects_read_only).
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

	## A change in place of what `object` names (`change` says which change):
	## refused when it reaches a `lent` parameter, which is lent to be read
	## alone, with the fix, the parameter lent for change.
	change_met : {
		object : Ast.Expression,
		change : Str,
		at : Ast.Where,
	},
	KavaOwnershipTypes.Flow -> Try({}, Lexer.Fault)
	change_met = |{ object, change, at }, flow| {
		place = KavaOwnershipHolds.first_place(object) ?? at
		fix = |name| "lend it for change instead (`inout ${name}`)"
		root = match KavaOwnershipHolds.held_of(object, flow) {
			Ok(held) => held.root
			Err(NotHeld) => return Ok({})
		}
		name = root.name
		match root.mode {
			LentParameter => {
				lent = "`${name}` is lent, and ${change} would change it"
				Err(KavaOwnershipTypes.fault_at(place, "${lent}: ${fix(name)}"))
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
					Err(KavaOwnershipTypes.fault_at(place, why))
				} else {
					Ok({})
				}
			}
			_ => Ok({})
		}
	}

	## A call of a method that changes its receiver (`changing_methods`),
	## held to `change_met`.
	method_change_met : Ast.Expression, KavaOwnershipTypes.Flow -> Try({}, Lexer.Fault)
	method_change_met = |callee, flow| match callee {
		Member(object, method, at) if KavaOwnershipHolds.changing_methods.contains(method) => {
			KavaOwnershipHolds.change_met({ object, change: "`${method}`", at }, flow)
		}
		OptionalMember(
			object,
			method,
			at,
		) if KavaOwnershipHolds.changing_methods.contains(method) => {
			KavaOwnershipHolds.change_met({ object, change: "`${method}`", at }, flow)
		}
		_ => Ok({})
	}

	## A call of `take`, kava's method that moves an item out of a Map or an
	## Array: placed for the modes to write (a lent receiver, which it would
	## change, is refused before, by `method_change_met`).
	take_met : {
		callee : Ast.Expression,
		call_at : Ast.Where,
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	take_met = |{ callee, call_at, flow }| {
		at = match callee {
			Member(_, "take", dot) => dot
			OptionalMember(_, "take", dot) => dot
			_ => return Ok(flow)
		}
		gathered = flow.gathered
		takes = gathered.takes.append(KavaOwnershipTypes.place_of(at))
		take_calls = gathered.take_calls.append(KavaOwnershipTypes.place_of(call_at))
		Ok({ ..flow, gathered: { ..gathered, takes, take_calls } })
	}

	## Whether a call visits a held container's items with its first
	## argument, a callback, and which of the callback's parameters are
	## items.
	visiting_of : { callee : Ast.Expression, count : U64 },
	KavaOwnershipTypes.Flow -> [
		Visits(
			{
				numbers : List(U64),
				container : KavaOwnershipTypes.Container,
				shape : KavaOwnershipTypes.Typing,
			},
		),
		NoVisit,
	]
	visiting_of = |{ callee, count }, flow| match callee {
		Member(object, method, _) =>
			match (
				KavaOwnershipHolds.held_of(object, flow),
				KavaOwnershipHolds.visited_parameters(method, count),
			) {
				(
					Ok(held),
					Ok(numbers),
				) if !KavaOwnershipHolds.are_items_values(held.shape) => Visits({
					numbers: numbers,
					container: { name: held.root.name, variable: held.root.variable },
					shape: KavaOwnershipHolds.reached_shape(held.shape, Item),
				})
				_ => NoVisit
			}
		_ => NoVisit
	}
}
