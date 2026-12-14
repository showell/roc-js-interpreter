## This module holds the type rules' (KavaTyping.roc) walk over an
## expression: its type, held to the place it goes, through patterns,
## operators, writes and calls. Its functions call each other through
## `expression`, so they stay in one module.
import KavaClasses
import KavaCoercions
import KavaTypes
import KavaTypingArguments
import KavaTypingLocals
import KavaTypingReads
import KavaTypingReasons
import KavaTypingShapes
import KavaTypingSweep
import KavaTypingSyntax
import KavaTypingTypes
import js.Ast

KavaTypingExpressions :: [].{

	## An expression held to a typed place: the walk, the fault recorded when
	## it doesn't fit.
	held_to : KavaTypingSweep.Sweep,
	{
		code : Ast.Expression,
		place : Str,
		scalar : KavaTypes.Shape,
	} -> KavaTypingSweep.Sweep
	held_to = |walk, { code, place, scalar }| {
		(after, known) = KavaTypingExpressions.expression(walk, { code: code, want: Want(scalar) })
		at = KavaTypingSyntax.place_of(code, walk.here)
		# A subclass's instance fits its parent's place.
		is_subclass = match (known, scalar) {
			(
				Declared(Instance(child)),
				Instance(ancestor),
			) => KavaClasses.descends(walk.facts.classes, { child, ancestor })
			_ => False
		}
		fitted = if is_subclass {
			Declared(scalar)
		} else {
			known
		}
		if KavaTypingReasons.is_fit(fitted, scalar) {
			return after
		}
		fitting = {
			text: KavaTypingSyntax.text_of(code),
			is_division: KavaTypingSyntax.is_quotient(code),
			place,
			scalar,
		}
		match KavaTypingReasons.fit_why(fitted, fitting) {
			Ok({}) => after
			Err(why) => KavaTypingSweep.with_refusal(after, { at: at, why })
		}
	}

	## An argument held to its parameter's place, as `held_to` holds it; at a
	## rest's place (`rest`), an array passed whole is refused with the fix
	## that fits a rest, its items passed one by one (kava refuses a spread
	## into typed parameters).
	rest_held_to : KavaTypingSweep.Sweep,
	{
		code : Ast.Expression,
		place : Str,
		scalar : KavaTypes.Shape,
		rest : Bool,
	} -> KavaTypingSweep.Sweep
	rest_held_to = |walk, { code, place, scalar, rest }| {
		if !rest {
			return KavaTypingExpressions.held_to(walk, { code, place, scalar })
		}
		(after, known) = KavaTypingExpressions.expression(walk, { code: code, want: Want(scalar) })
		match known {
			Declared(Items(item)) => {
				text = KavaTypingSyntax.text_of(code)
				named = KavaTypingShapes.name_of(Items(item))
				one_each = "each argument there is one item"
				fix = "pass its items one by one"
				scalar_named = KavaTypingShapes.name_of(scalar)
				fits_not = "`${text}` is ${named}, and ${place} is ${scalar_named}"
				why = "${fits_not}: ${one_each}: ${fix}"
				KavaTypingSweep.with_refusal(
					after,
					{ at: KavaTypingSyntax.place_of(code, walk.here), why },
				)
			}
			_ => KavaTypingExpressions.held_to(walk, { code, place, scalar })
		}
	}

	## A pattern that takes a typed value apart: refused when a part could be
	## changed in place, since its names are untyped; otherwise its names are
	## unknown, holding numbers, strings, booleans and bigints alone, but for
	## a top-level rest of an array (`[first, ...rest]`), a fresh copy of the
	## items left over, so of the array's own type, and, in a loop's head
	## (`head`), an item named with a default that is a literal of the item
	## type (`[a = 0]`): past the array's end the item is `undefined` and the
	## default applies, so the name always holds the item type. Any other
	## item taken apart stays unknown, since past the array's end it is
	## `undefined`. A pattern that takes a method out of a typed class's
	## instance (`const { h } = a`) is refused, as reading `a.h` is
	## (`instance_member`): the method's `this` is typed.
	take_apart : KavaTypingSweep.Sweep,
	{
		pattern : Ast.Pattern,
		shape : KavaTypes.Shape,
		at : Ast.Where,
		head : [LoopHead, Declaration],
	} -> KavaTypingSweep.Sweep
	take_apart = |walk, { pattern, shape, at, head }| {
		has_changeable_part = match shape {
			Items(item) => KavaTypingShapes.is_changeable(item)
			Record(fields) => fields.any(|(_, field)| KavaTypingShapes.is_changeable(field))
			_ => False
		}
		if has_changeable_part {
			parts = "its untyped names could change the parts"
			by_name = "read its parts by their typed name instead"
			shape_named = KavaTypingShapes.name_of(shape)
			why = "a pattern takes a ${shape_named} apart, and ${parts}: ${by_name}"
			KavaTypingSweep.with_refusal(walk, { at, why })
		} else {
			match (shape, pattern) {
				(Items(item), ArrayPattern(items, rest)) => {
					var $walk = walk
					for each in items {
						$walk = match each {
							Item(
								Leaf(ToName(name, slot, name_at)),
								Defaulted(default),
							) if head == LoopHead and KavaTypingShapes.is_default_of(
								default,
								item,
							) => {
								KavaTypingReads.part_named(
									$walk,
									{
										name,
										slot,
										at: name_at,
										known: Declared(item),
									},
								)
							}
							Item(inner, _) => KavaTypingExpressions.pattern_unknown(
								$walk,
								{ pattern: inner, why: TakenApart },
							)
							Hole => $walk
						}
					}
					match rest {
						# A fresh copy of the items left over, a typed array made
						# here: its type is kept as a `Rest` site at its name.
						RestOf(Leaf(ToName(name, slot, name_at))) => {
							copied = Declared(shape)
							named = KavaTypingReads.part_named(
								$walk,
								{
									name,
									slot,
									at: name_at,
									known: copied,
								},
							)
							site = { node: Rest, at: name_at }
							KavaTypingSweep.with_expression(named, { site, known: copied })
						}
						RestOf(inner) => KavaTypingExpressions.pattern_unknown(
							$walk,
							{ pattern: inner, why: TakenApart },
						)
						NoRest => $walk
					}
				}
				(Instance(class_name), ObjectPattern(properties, _)) => {
					classes = walk.facts.classes
					is_method = |property| KavaClasses.method_of(
						classes,
						{ class_name, name: property.key },
					).is_ok()
					match properties.find_first(is_method) {
						Ok(property) => {
							method = "`${property.key}` is a method of class `${class_name}`"
							typed_this = "${method}, whose `this` is typed"
							taken_out = "taken out as a value"
							any_this = "${taken_out} it could be called with any other `this`"
							fix = "call it on its instance"
							why = "${typed_this}: ${any_this}: ${fix}"
							KavaTypingSweep.with_refusal(walk, { at, why })
						}
						Err(NotFound) => KavaTypingExpressions.pattern_unknown(
							walk,
							{ pattern, why: TakenApart },
						)
					}
				}
				_ => KavaTypingExpressions.pattern_unknown(walk, { pattern, why: TakenApart })
			}
		}
	}

	## Each name a pattern binds, untyped and unknown.
	pattern_unknown : KavaTypingSweep.Sweep,
	{
		pattern : Ast.Pattern,
		why : KavaTypingTypes.Unknowing,
	} -> KavaTypingSweep.Sweep
	pattern_unknown = |walk, { pattern, why }| {
		var $walk = walk
		for leaf in KavaTypingSyntax.pattern_leaves(pattern) {
			$walk = match leaf {
				ToName(name, slot, at) =>
					match KavaTypingSweep.variable_of($walk, slot) {
						Ok(variable) =>
							match $walk.bindings.get(variable) {
								# A pattern declaring the name: it has no known type.
								Err(KeyNotFound) => KavaTypingSweep.bound(
									$walk,
									{
										variable,
										name,
										binding: Local(Unknown({ subject: name, why })),
									},
								)
								Ok(entry) =>
									match KavaTypingSweep.write_rule(entry.binding) {
										Held(scalar) | Inferred(scalar) => {
											refused = KavaTypingReasons.pattern_write_why(
												name,
												scalar,
											)
											KavaTypingSweep.with_refusal(
												$walk,
												{ at, why: refused },
											)
										}
										_ => $walk
									}
							}
						Err(Unplaced) => $walk
					}
				ToMember(object, _) => KavaTypingExpressions.pattern_place_held(
					$walk,
					{
						target: leaf,
						object,
						key: Err(NoKey),
					},
				)
				ToIndex(object, key) => KavaTypingExpressions.pattern_place_held(
					$walk,
					{
						target: leaf,
						object,
						key: Ok(key),
					},
				)
			}
		}
		$walk
	}

	## R3: a pattern writes no place of a typed value, an array's item or
	## `length`, a record's field, a class's field (adversary passes 1 and 2:
	## `[xs[3]] = [1]` left a hole, `[xs.length] = [4]` three, `[r.a] = ["s"]`
	## put a string in an `i64` field): a pattern can't hold what it writes
	## to a type, so it is written by its plain assignment.
	pattern_place_held : KavaTypingSweep.Sweep,
	{
		target : Ast.Target,
		object : Ast.Expression,
		key : Try(Ast.Expression, [NoKey]),
	} -> KavaTypingSweep.Sweep
	pattern_place_held = |walk, { target, object, key }| {
		here = walk.here
		(after_object, known) = KavaTypingExpressions.free_type(walk, object)
		after = match key {
			Ok(index) => KavaTypingExpressions.free_type(after_object, index).0
			Err(NoKey) => after_object
		}
		match known {
			Declared(shape) => {
				written = KavaTypingSyntax.target_text(target)
				typed = KavaTypingShapes.name_of(shape)
				# The fix is a write kava accepts: an array's `length` isn't
				# written at all, so its fix is a new array.
				fix = match (shape, target) {
					(Items(_), ToMember(_, "length")) => "make a new array: `xs.slice(0, n)`"
					(Items(_), ToMember(_, _)) => {
						"an array's properties aren't written: write its items by index"
					}
					(Keyed(_, _), _) | (Members(_), _) => "change it by its methods"
					_ => "write it by `${written} = <a value>`"
				}
				why = Str.concat(
					"`${written}` is a place of a ${typed}, and a pattern can't hold what it ",
					"writes to a type: ${fix}",
				)
				KavaTypingSweep.with_refusal(
					after,
					{ at: KavaTypingSyntax.place_of(object, here), why },
				)
			}
			_ => after
		}
	}

	## A default's value walked and held as it reaches an untyped name.
	default_kept : KavaTypingSweep.Sweep,
	{
		defaulted : Ast.Expression,
		place : KavaTypingTypes.UntypedPlace,
	} -> KavaTypingSweep.Sweep
	default_kept = |walk, { defaulted, place }| {
		at = KavaTypingSyntax.place_of(defaulted, walk.here)
		(after, known) = KavaTypingExpressions.free_type(walk, defaulted)
		KavaTypingLocals.kept_typed(
			after,
			{
				known,
				text: KavaTypingSyntax.text_of(defaulted),
				place,
				at,
			},
		)
	}

	## Each value walked as it reaches an untyped place, `place` saying which.
	untyped_reached : KavaTypingSweep.Sweep,
	{
		values : List(Ast.Element),
		place : KavaTypingTypes.UntypedPlace,
	} -> KavaTypingSweep.Sweep
	untyped_reached = |walk, reached| KavaTypingExpressions.untyped_read(walk, reached).walk

	## `untyped_reached`'s walk, and what it found each value to be (a
	## spread's, the spread value's own).
	untyped_read : KavaTypingSweep.Sweep,
	{
		values : List(Ast.Element),
		place : KavaTypingTypes.UntypedPlace,
	} -> { walk : KavaTypingSweep.Sweep, given : List(KavaTypingTypes.Known) }
	untyped_read = |walk, { values, place }| {
		# The place is read before the walk is handed on, so nothing keeps the
		# walk given alive while its tables grow (QUADRATIC.md, entry 16).
		here = walk.here
		var $walk = walk
		var $given = []
		for element in values {
			value = match element {
				Single(single) => single
				Spread(spread, _) => spread
			}
			(after, known) = KavaTypingExpressions.free_type($walk, value)
			at = KavaTypingSyntax.place_of(value, here)
			$walk = KavaTypingLocals.kept_typed(
				after,
				{
					known,
					text: KavaTypingSyntax.text_of(value),
					place,
					at,
				},
			)
			$given = $given.append(known)
		}
		{ walk: $walk, given: $given }
	}

	## An expression's type where nothing gives a literal a type.
	free_type : KavaTypingSweep.Sweep,
	Ast.Expression -> (
		KavaTypingSweep.Sweep,
		KavaTypingTypes.Known,
	)
	free_type = |walk, code| KavaTypingExpressions.expression(walk, { code, want: Free })

	## An expression's type, `want` the type its place gives an integer
	## literal.
	expression : KavaTypingSweep.Sweep,
	{ code : Ast.Expression, want : KavaTypingTypes.Want } -> (
		KavaTypingSweep.Sweep,
		KavaTypingTypes.Known,
	)
	expression = |walk, { code, want }| match code {
		Number(value, spelling) => KavaTypingReads.literal(walk, { value, spelling, want })
		Text(_) => (walk, Plain(Text))
		Template(_, parts, _) => {
			here = walk.here
			var $walk = walk
			for part in parts {
				(after, known) = KavaTypingExpressions.free_type($walk, part)
				$walk = KavaTypingArguments.operands_coerced(
					after,
					{
						site: Slot,
						operands: [(part, known)],
						at: KavaTypingSyntax.place_of(part, here),
					},
				)
			}
			($walk, Plain(Text))
		}
		Boolean(_) => (walk, Plain(Boolean))
		Null => (walk, KavaTypingShapes.unknown("null", FitsNoType))
		Undefined => (walk, KavaTypingShapes.unknown("undefined", FitsNoType))
		Name(name, slot, at) => KavaTypingReads.name_read(walk, { name, slot, at, want })
		ArrayLit(items, at) => KavaTypingExpressions.array_type(walk, { items, at, want })
		ObjectLit(parts) => KavaTypingExpressions.object_type(walk, { parts, want })
		Unary(operator, operand, at) => {
			(after, known) = KavaTypingExpressions.unary(walk, { operator, operand, at, want })
			(KavaTypingSweep.with_expression(after, { site: { node: Unary, at }, known }), known)
		}
		Binary(operator, left, right, at) => KavaTypingExpressions.binary(
			walk,
			{
				operator,
				left,
				right,
				at,
				want,
				trap: Operator,
			},
		)
		Logical(logical, left, right) => {
			# Each side may be the value, so each is given the place's type, as
			# `?:`'s are: `const ys: boolean[] = xs || []`.
			(after_left, left_known) = KavaTypingExpressions.expression(walk, { code: left, want })
			(after_right, right_known) = KavaTypingExpressions.expression(
				after_left,
				{ code: right, want },
			)
			operator = match logical {
				And => "&&"
				Or => "||"
				Nullish => "??"
			}
			KavaTypingExpressions.either(
				after_right,
				{
					left,
					left_known,
					right,
					right_known,
					want,
					operator,
				},
			)
		}
		Conditional(test, yes, no) => {
			tested = KavaTypingExpressions.free_type(walk, test).0
			# Each side is given the place's type, so a fresh `[]` or record
			# there fits it, as it would standing alone (queens.kava's
			# `focus >= 0 ? e.before.slice(0, focus) : []`).
			(after_yes, yes_known) = KavaTypingExpressions.expression(tested, { code: yes, want })
			(after_no, no_known) = KavaTypingExpressions.expression(after_yes, { code: no, want })
			KavaTypingExpressions.either(
				after_no,
				{
					left: yes,
					left_known: yes_known,
					right: no,
					right_known: no_known,
					want,
					operator: "?:",
				},
			)
		}
		Assign(target, operator, value, at) => KavaTypingExpressions.assignment_type(
			walk,
			{ target, operator, source: value, at },
		)
		Update(target, step, fixity, at) => KavaTypingExpressions.update(
			walk,
			{ target, step, fixity, at },
		)
		Member(object, key, at) => {
			(after, known) = KavaTypingExpressions.member_read(walk, { code, object, key })
			(KavaTypingSweep.with_expression(after, { site: { node: Member, at }, known }), known)
		}
		Index(object, key, at) => {
			(read_object, object_known) = KavaTypingExpressions.free_type(walk, object)
			after = match object_known {
				Declared(Items(item)) if !KavaTypingShapes.is_read_by_index(item) => {
					array = KavaTypingShapes.name_of(Items(item))
					shared = "an item read of a ${array} would share the item, which can change"
					fix = "loop with `for (const item of ...)`, where each item is lent in place"
					why = "`${KavaTypingSyntax.text_of(code)}`: ${shared}: ${fix}"
					KavaTypingSweep.with_refusal(
						read_object,
						{ at: KavaTypingSyntax.place_of(object, walk.here), why },
					)
				}
				_ => read_object
			}
			(after_key, key_known) = KavaTypingExpressions.free_type(after, key)
			keyed = KavaTypingArguments.operands_coerced(
				after_key,
				{
					site: Key,
					operands: [(key, key_known)],
					at,
				},
			)
			(item_walk, item_known) = KavaTypingReads.item_read(
				keyed,
				{ code, object_known, key, key_known, at },
			)
			(
				KavaTypingSweep.with_expression(
					item_walk,
					{ site: { node: Index, at }, known: item_known },
				),
				item_known,
			)
		}
		Call(callee, arguments, at) => {
			(after, known) = KavaTypingExpressions.call_type(walk, { code, callee, arguments, at })
			(KavaTypingSweep.with_expression(after, { site: { node: Call, at }, known }), known)
		}
		# F25: an optional chain is judged as its plain form, by the same
		# path, and answers its plain form's type: a typed value is never
		# `undefined` or `null`, so `?.` on one is `.` (adversary passes 2
		# and 3, P2-B1, P3-B1).
		OptionalMember(_, _, _) => KavaTypingExpressions.expression(
			walk,
			{ code: KavaTypingSyntax.plain_of(code), want },
		)
		OptionalIndex(_, _, _) => KavaTypingExpressions.expression(
			walk,
			{ code: KavaTypingSyntax.plain_of(code), want },
		)
		OptionalCall(_, _, _) => KavaTypingExpressions.expression(
			walk,
			{ code: KavaTypingSyntax.plain_of(code), want },
		)
		Chain(inner) => KavaTypingExpressions.expression(
			walk,
			{ code: KavaTypingSyntax.plain_of(inner), want },
		)
		# A class's maker makes the instance and hands its arguments to the
		# constructor, which the rules judge itself.
		Function(boxed) if boxed.unbox().form == MakesInstances => (
			walk,
			KavaTypingShapes.unknown("", IsClass),
		)
		# A named function expression, made a call that declares its own
		# name and returns it (Parser's `function_expression`): a shape the
		# program never wrote, at the place of the function it holds, whose
		# every fault would be the shape's, so it is refused in the program's
		# own words.
		Function(boxed) if KavaTypingSyntax.self_name_of(boxed.unbox()).is_ok() => {
			definition = boxed.unbox()
			why_none = "KavaTypingExpressions.expression: the guard found the name"
			name = KavaTypingSyntax.self_name_of(definition) ?? crash why_none
			untyped = "the named function expression `${name}` isn't typed by kava yet"
			why = "${untyped}: declare `function ${name}(...)` by name and call it"
			refused = KavaTypingSweep.with_refusal(walk, { at: definition.at, why })
			(refused, KavaTypingShapes.unknown("", IsFunction))
		}
		Function(boxed) => {
			definition = boxed.unbox()
			signature = KavaTypingSweep.signature_at(walk, definition.at)
			taken = if KavaTypingSweep.has_typed_parameter(signature) and walk.in_class == "" {
				KavaTypingSweep.with_refusal(
					walk,
					{
						at: definition.at,
						why: Str.concat(
							"a function with a typed parameter is called only by its name, ",
							"so it can't be taken as a value here: declare it by name and call it",
						),
					},
				)
			} else {
				walk
			}
			(KavaTypingSweep.function(taken, definition), KavaTypingShapes.unknown("", IsFunction))
		}
		Destructure(pattern, value, at) => {
			# F7: a typed value is taken apart as a declaration's is, so a
			# changeable part never reaches the pattern's untyped names. Its
			# defaults are literals (KavaRules.defaults_held), never typed values.
			(after, known) = KavaTypingExpressions.free_type(walk, value)
			named = match known {
				Declared(shape) => KavaTypingExpressions.take_apart(
					after,
					{ pattern, shape, at, head: Declaration },
				)
				_ => KavaTypingExpressions.pattern_unknown(after, { pattern, why: GivenByPattern })
			}
			(named, KavaTypingShapes.unknown("", Destructuring))
		}
		New(
			Name(class_name, _, name_at),
			arguments,
			_,
		) if KavaTypingSweep.is_typed_class(walk, class_name) => {
			signature = KavaTypingSweep.constructor_of(walk, class_name)
			after = KavaTypingExpressions.direct_call(
				walk,
				{
					name: class_name,
					signature,
					arguments,
					at: name_at,
				},
			).0
			(after, Declared(Instance(class_name)))
		}
		New(
			Name(made, Global(_), _),
			[],
			_,
		) if ["Map", "Set"].contains(made) =>
			match want {
				Want(Keyed(key, value)) if made == "Map" => (walk, Declared(Keyed(key, value)))
				Want(Members(item)) if made == "Set" => (walk, Declared(Members(item)))
				_ => {
					unmade = if made == "Map" {
						MadeUntyped(Map)
					} else {
						MadeUntyped(Set)
					}
					(walk, KavaTypingShapes.unknown(KavaTypingSyntax.text_of(code), unmade))
				}
			}
		# A Set made of an array, at a place typed `Set<T>`: a fresh Set of
		# the array's items when the array is a `T[]` (its items copied in).
		# Any other is an instance whose types aren't proved. The callee, the
		# builtin `Set`, is read for nothing.
		New(
			Name("Set", Global(_), _),
			[Single(source)],
			_,
		) =>
			match want {
				Want(Members(item)) => {
					(walked, known) = KavaTypingExpressions.expression(
						walk,
						{ code: source, want: Want(Items(item)) },
					)
					# The Set reads the source's items and keeps no array.
					after = KavaTypingSweep.without_consumed_site(walked, source)
					if known == Declared(Items(item)) {
						(after, Declared(Members(item)))
					} else {
						(
							after,
							KavaTypingShapes.unknown(
								KavaTypingSyntax.text_of(code),
								UnprovedInstance,
							),
						)
					}
				}
				_ => (
					KavaTypingExpressions.free_type(walk, source).0,
					KavaTypingShapes.unknown(KavaTypingSyntax.text_of(code), UnprovedInstance),
				)
			}
		New(callee, arguments, _) => (
			KavaTypingExpressions.elements_walked(
				KavaTypingExpressions.free_type(walk, callee).0,
				arguments,
			),
			KavaTypingShapes.unknown(KavaTypingSyntax.text_of(code), UnprovedInstance),
		)
		Instance(_, methods) => (
			KavaTypingExpressions.free_type(walk, methods).0,
			KavaTypingShapes.unknown("", IsInstance),
		)
		InstanceOf(value, _, _, _) => (
			KavaTypingExpressions.free_type(walk, value).0,
			Plain(Boolean),
		)
	}

	## A property read: a string's or an array's `length`, a typed class's
	## or a record's field, `Math`'s constant, `process.argv` (a `string[]`:
	## node's, and js-x86's and js-to-wasm's, which the front end declares
	## no `process` for), or a property of no known type.
	member_read : KavaTypingSweep.Sweep,
	{
		code : Ast.Expression,
		object : Ast.Expression,
		key : Str,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	member_read = |walk, { code, object, key }| {
		(after, known) = KavaTypingExpressions.free_type(walk, object)
		text = KavaTypingSyntax.text_of(code)
		match (known, key) {
			(Declared(Text), "length") => (after, Declared(Whole64))
			(Plain(Text), "length") => (after, Plain(Whole64))
			(Declared(Items(_)), "length") => (after, Declared(Whole64))
			(Plain(Items(_)), "length") => (after, Plain(Whole64))
			(Declared(Keyed(_, _)), "size") => (after, Declared(Whole64))
			(Declared(Members(_)), "size") => (after, Declared(Whole64))
			(Declared(Instance(class_name)), _) => KavaTypingExpressions.instance_member(
				after,
				{
					object,
					class_name,
					key,
					use: Read,
					text,
				},
			)
			(Declared(Record(fields)), _) =>
				match fields.find_first(|(field_name, _)| field_name == key) {
					Ok((_, field)) => (after, Declared(field))
					Err(NotFound) => {
						record = KavaTypingShapes.name_of(Record(fields))
						object_text = KavaTypingSyntax.text_of(object)
						why = Str.concat(
							"`${object_text}` is ${record}, which has ",
							"no field `${key}`: add `${key}` to its type",
						)
						(
							KavaTypingSweep.with_refusal(
								after,
								{ at: KavaTypingSyntax.place_of(object, walk.here), why },
							),
							KavaTypingShapes.unknown(text, Refused),
						)
					}
				}
			_ =>
				match object {
					Name("Math", Global(_), _) => (after, Plain(Number))
					Name("process", Undeclared, _) if key == "argv" => (
						after,
						Declared(Items(Text)),
					)
					_ =>
						match known {
							# An array of integer literals alone: its own reason is its
							# property's, the literals agreeing on no type.
							Unknown({ why: IntegerLiteralsAlone, .. }) => {
								array = KavaTypingSyntax.text_of(object)
								(after, KavaTypingShapes.unknown(array, IntegerLiteralsAlone))
							}
							# A property of an object written with no type, or of an item read
							# at an index of no known type: that is why, not the property.
							Unknown({ subject, why: UntypedObjectLiteral }) => (
								after,
								KavaTypingShapes.unknown(subject, UntypedObjectLiteral),
							)
							# A field of an item of an array with no type: the array is why.
							Unknown({ why: ItemOfUntypedArray(array), .. }) => (
								after,
								KavaTypingShapes.unknown(text, FieldOfUntypedItem(array)),
							)
							_ => (after, KavaTypingShapes.unknown(text, UntypedProperty))
						}
				}
		}
	}

	## An array written out, at its `[`. Under a typed place each item is held to
	## the place's item type, so a fresh literal fits whatever its items fit, and
	## the literal's type is kept at its `[` (an `ArrayLit` site): a backend makes
	## the array in that type's layout. Elsewhere the new array is untyped, a
	## typed value can't go in it, and no site is kept, even for items that agree
	## on a type (`KavaTypingReads.agreed_item`): such an array may reach untyped
	## code, so it keeps the untyped layout.
	array_type : KavaTypingSweep.Sweep,
	{
		items : List(Ast.Element),
		at : Ast.Where,
		want : KavaTypingTypes.Want,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	array_type = |walk, { items, at, want }| match want {
		Want(Items(item)) => {
			place = "this ${KavaTypingShapes.name_of(Items(item))}'s item"
			var $walk = walk
			for element in items {
				$walk = match element {
					Single(value) => KavaTypingExpressions.held_to(
						$walk,
						{ code: value, place, scalar: item },
					)
					Spread(value, _) => KavaTypingSweep.without_consumed_site(
						KavaTypingExpressions.held_to(
							$walk,
							{
								code: value,
								place: "this spread",
								scalar: Items(item),
							},
						),
						value,
					)
				}
			}
			known = Declared(Items(item))
			(KavaTypingSweep.with_expression($walk, { site: { node: ArrayLit, at }, known }), known)
		}
		_ => {
			{ walk: reached, given } = KavaTypingExpressions.untyped_read(
				walk,
				{ values: items, place: ArrayLiteral },
			)
			match KavaTypingReads.agreed_item(items, given) {
				Agreed(item) => (reached, Plain(Items(item)))
				LiteralsAlone => (reached, KavaTypingShapes.unknown("", IntegerLiteralsAlone))
				Disagreed => (reached, KavaTypingShapes.unknown("", UntypedArrayLiteral))
			}
		}
	}

	## An object written out. Under a record type it has exactly the record's
	## fields, each held to its type; elsewhere the new object is untyped, and
	## a typed value can't go in it.
	object_type : KavaTypingSweep.Sweep,
	{
		parts : List(Ast.ObjectPart),
		want : KavaTypingTypes.Want,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	object_type = |walk, { parts, want }| match want {
		Want(Record(fields)) => {
			record = KavaTypingShapes.name_of(Record(fields))
			here = walk.here
			var $walk = walk
			var $written = []
			var $index = 0
			for part in parts {
				is_first = $index == 0
				$index = $index + 1
				$walk = match part {
					Field(property) =>
						match fields.find_first(|(field_name, _)| field_name == property.key) {
							Ok((_, field)) => {
								$written = $written.append(property.key)
								place = "`${record}`'s field `${property.key}`"
								KavaTypingExpressions.held_to(
									$walk,
									{ code: property.value, place, scalar: field },
								)
							}
							Err(NotFound) => {
								key = property.key
								why = Str.concat(
									"this object has a field `${key}`, which ",
									"`${record}` lacks: drop it, or add it to the type",
								)
								at = KavaTypingSyntax.place_of(property.value, $walk.here)
								KavaTypingSweep.with_refusal(
									KavaTypingExpressions.free_type($walk, property.value).0,
									{ at, why },
								)
							}
						}
					Spread(value, spread_at) if is_first => {
						(spread, updated) = KavaTypingExpressions.record_updated(
							$walk,
							{ spread: value, fields, at: spread_at },
						)
						$written = List.concat($written, updated)
						spread
					}
					Spread(value, spread_at) => {
						why = Str.concat(
							"a record update spreads one record first, then its new fields: ",
							"write `{ ...a, f: v }`",
						)
						KavaTypingSweep.with_refusal(
							KavaTypingExpressions.free_type($walk, value).0,
							{ at: spread_at, why },
						)
					}
				}
			}
			for (field_name, _) in fields {
				if !$written.contains(field_name) {
					why = Str.concat(
						"this object lacks the field `${field_name}` ",
						"of `${record}`: write `${field_name}: ...`",
					)
					$walk = KavaTypingSweep.with_refusal($walk, { at: here, why })
				}
			}
			($walk, Declared(Record(fields)))
		}
		_ => {
			# The place is read before the walk is handed on (QUADRATIC.md,
			# entry 16).
			here = walk.here
			var $walk = walk
			for part in parts {
				value = match part {
					Field(property) => property.value
					Spread(spread, _) => spread
				}
				(after, known) = KavaTypingExpressions.free_type($walk, value)
				at = KavaTypingSyntax.place_of(value, here)
				place = ObjectLiteral
				$walk = KavaTypingLocals.kept_typed(
					after,
					{
						known,
						text: KavaTypingSyntax.text_of(value),
						place,
						at,
					},
				)
			}
			($walk, KavaTypingShapes.unknown("", UntypedObjectLiteral))
		}
	}

	## A record update's spread, `{ ...a, f: v }` (LANGUAGE.md, "Record
	## update"): `a` is exactly the record type the place wants, so the new
	## record has every field, and the fields after it each hold their type.
	## A field that can change (an array, a record, an instance) would be
	## shared between the two records, so such a record is refused. Gives
	## the fields the spread wrote. Motivated by the bank port's ids idiom,
	## which wrote every field again to change one (kava/tests/bank/ids.kava).
	record_updated : KavaTypingSweep.Sweep,
	{
		spread : Ast.Expression,
		fields : List((Str, KavaTypes.Shape)),
		at : Ast.Where,
	} -> (KavaTypingSweep.Sweep, List(Str))
	record_updated = |walk, { spread, fields, at }| {
		(after, known) = KavaTypingExpressions.free_type(walk, spread)
		record = Record(fields)
		named = KavaTypingShapes.name_of(record)
		text = KavaTypingSyntax.text_of(spread)
		names = fields.map(|(field_name, _)| field_name)
		changeable = fields.find_first(|(_, field)| KavaTypingShapes.is_changeable(field))
		match (known, changeable) {
			(Declared(found), Err(NotFound)) if found == record => (after, names)
			(Declared(found), Ok((shared, _))) if found == record => {
				why = Str.join_with(
					[
						"a record update of `${text}` would share its field `${shared}`,",
						"which can change, between the two records:",
						"build the new record's fields out",
					],
					" ",
				)
				(KavaTypingSweep.with_refusal(after, { at, why }), names)
			}
			(Declared(found), _) => {
				other = KavaTypingShapes.name_of(found)
				why = Str.join_with(
					[
						"a record update spreads a record of the type it makes:",
						"`${text}` is ${other}, not ${named}:",
						"spread a ${named}, or write each field out",
					],
					" ",
				)
				(KavaTypingSweep.with_refusal(after, { at, why }), names)
			}
			(_, _) => {
				place = "the record it updates"
				fitting = {
					text,
					is_division: KavaTypingSyntax.is_quotient(spread),
					place,
					scalar: record,
				}
				said = match KavaTypingReasons.fit_why(known, fitting) {
					Ok({}) => "`${text}` isn't a ${named}"
					Err(why) => why
				}
				why = "a record update spreads a record of the type it makes: ${said}"
				(KavaTypingSweep.with_refusal(after, { at, why }), names)
			}
		}
	}

	elements_walked : KavaTypingSweep.Sweep, List(Ast.Element) -> KavaTypingSweep.Sweep
	elements_walked = |walk, items| {
		var $walk = walk
		for item in items {
			$walk = match item {
				Single(value) => KavaTypingExpressions.free_type($walk, value).0
				Spread(value, _) => KavaTypingExpressions.free_type($walk, value).0
			}
		}
		$walk
	}

	## The type two values agree on, of `&&`, `||`, `??` or `?:` (`operator`).
	## A typed array, record, instance, Map or Set on a side is refused when
	## the two agree on no type of its own (`KavaTypingLocals.joined_kept`).
	either : KavaTypingSweep.Sweep,
	{
		left : Ast.Expression,
		left_known : KavaTypingTypes.Known,
		right : Ast.Expression,
		right_known : KavaTypingTypes.Known,
		want : KavaTypingTypes.Want,
		operator : Str,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	either = |
		walk,
		{
			left,
			left_known,
			right,
			right_known,
			want,
			operator,
		},
	| match (left_known, right_known) {
		(Literal, Literal) =>
			match want {
				Want(scalar) if KavaTypingShapes.is_numeric(scalar) => {
					after = KavaTypingExpressions.expression(
						KavaTypingExpressions.expression(walk, { code: left, want: want }).0,
						{ code: right, want },
					).0
					(after, Declared(scalar))
				}
				_ => (walk, Literal)
			}
		(Literal, Declared(scalar)) if KavaTypingShapes.is_numeric(scalar) => (
			KavaTypingExpressions.expression(walk, { code: left, want: Want(scalar) }).0,
			right_known,
		)
		(Declared(scalar), Literal) if KavaTypingShapes.is_numeric(scalar) => (
			KavaTypingExpressions.expression(walk, { code: right, want: Want(scalar) }).0,
			left_known,
		)
		_ => {
			joined = KavaTypingLocals.join(left_known, right_known)
			kept_left = KavaTypingLocals.joined_kept(
				walk,
				{
					side: left,
					known: left_known,
					other: right,
					other_known: right_known,
					joined,
					operator,
				},
			)
			kept = KavaTypingLocals.joined_kept(
				kept_left,
				{
					side: right,
					known: right_known,
					other: left,
					other_known: left_known,
					joined,
					operator,
				},
			)
			match joined {
				# An unknown side names itself and why, so the fix is its own.
				Unknown(_) =>
					match (left_known, right_known) {
						(Unknown(side), _) => (kept, KavaTypingReads.side_unknown(left, side))
						(_, Unknown(side)) => (kept, KavaTypingReads.side_unknown(right, side))
						_ => (kept, KavaTypingShapes.unknown("", SidesDiffer))
					}
				Literal => (kept, Literal)
				agreed => (kept, agreed)
			}
		}
	}

	## The walk over a built-in's arguments, from the `skip`th, each held to
	## its parameter in the built-in's signature (KavaCoercions.signature);
	## typed code may call no built-in the table doesn't name.
	builtin_called : KavaTypingSweep.Sweep,
	{
		builtin : KavaCoercions.BuiltinCall,
		arguments : List(Ast.Element),
		at : Ast.Where,
		skip : U64,
		receiver : KavaCoercions.Spelling,
	} -> KavaTypingSweep.Sweep
	builtin_called = |walk, call| KavaTypingExpressions.builtin_read(walk, call).walk

	## `builtin_called`'s walk, and what it found each argument from the
	## `skip`th to be: a spread's values have no one proved type.
	builtin_read : KavaTypingSweep.Sweep,
	{
		builtin : KavaCoercions.BuiltinCall,
		arguments : List(Ast.Element),
		at : Ast.Where,
		skip : U64,
		receiver : KavaCoercions.Spelling,
	} -> { walk : KavaTypingSweep.Sweep, given : List(KavaTypingTypes.Known) }
	builtin_read = |walk, { builtin, arguments, at, skip, receiver }| {
		held = if !KavaTypingSweep.is_held_code(walk) {
			Unheld
		} else {
			match KavaCoercions.parameters(builtin, arguments.len()) {
				Ok(parameters) => Listed(parameters)
				Err(why) => Unlisted(why)
			}
		}
		# The count is held in every program, typed or not; the parameters'
		# types only in typed code. `fill`'s second walk (skip 1) was counted
		# by its first.
		spread = KavaTypingExpressions.has_spread(arguments)
		counted = if skip != 0 {
			walk
		} else {
			match KavaCoercions.arity_fault(builtin, { count: arguments.len(), spread, receiver }) {
				Ok({}) => walk
				Err(why) => KavaTypingSweep.with_said_refusal(walk, { at, why })
			}
		}
		var $walk = counted
		var $given = []
		var $index = skip
		for argument in arguments.drop_first(skip) {
			(value, place) = match argument {
				Single(code) => (code, KavaTypingSyntax.place_of(code, at))
				Spread(code, spread_at) => (code, spread_at)
			}
			(after, known) = KavaTypingExpressions.free_type($walk, value)
			seen = match argument {
				Single(_) => known
				Spread(_, _) => KavaTypingShapes.unknown("", Spread)
			}
			$walk = match held {
				Listed(parameters) => KavaTypingArguments.operands_coerced(
					after,
					{
						site: Argument(parameters.get($index) ?? Passed),
						operands: [(value, seen)],
						at: place,
					},
				)
				_ => after
			}
			$given = $given.append(seen)
			$index = $index + 1
		}
		read = match held {
			Unlisted(why) => KavaTypingSweep.with_coercion_refusal($walk, { at, why })
			_ => $walk
		}
		{ walk: read, given: $given }
	}

	## Whether a call's arguments hold a spread, whose count no one can read
	## at the call.
	has_spread : List(Ast.Element) -> Bool
	has_spread = |arguments| arguments.any(
		|argument| match argument {
			Spread(_, _) => True
			Single(_) => False
		},
	)

	## A call's count for a method of an array, typed or inferred, held to
	## the array's arity. A receiver of no proved type is held by the
	## method's name where the walk meets its call (`call`'s member), as
	## KavaRules.arity_held holds every call of an untyped program.
	array_counted : KavaTypingSweep.Sweep,
	{
		method : Str,
		arguments : List(Ast.Element),
		at : Ast.Where,
		receiver : KavaCoercions.Spelling,
	} -> KavaTypingSweep.Sweep
	array_counted = |walk, { method, arguments, at, receiver }| {
		spread = KavaTypingExpressions.has_spread(arguments)
		given = { count: arguments.len(), spread, receiver }
		match KavaCoercions.arity_fault(OfArray(method), given) {
			Ok({}) => walk
			Err(why) => KavaTypingSweep.with_said_refusal(walk, { at, why })
		}
	}

	## A binary operation's type, kept by its bytecode's place: an
	## operator's and a compound assignment's at its `Binary`, a step's at
	## its update. (`divTrunc`'s operands, judged as a subtraction, are the
	## conversion's call.)
	binary : KavaTypingSweep.Sweep,
	{
		operator : Ast.BinaryOperator,
		left : Ast.Expression,
		right : Ast.Expression,
		at : Ast.Where,
		want : KavaTypingTypes.Want,
		trap : KavaTypingTypes.TrapAs,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	binary = |walk, given| {
		(after, known) = KavaTypingExpressions.operation(walk, given)
		kept = match given.trap {
			Operator => KavaTypingSweep.with_expression(
				after,
				{ site: { node: Binary, at: given.at }, known },
			)
			AsCompound(_, _) => KavaTypingSweep.with_expression(
				after,
				{ site: { node: Binary, at: given.at }, known },
			)
			AsStep(_, _, _) => KavaTypingSweep.with_expression(
				after,
				{ site: { node: Step, at: given.at }, known },
			)
			NoTrap => after
		}
		(kept, known)
	}

	operation : KavaTypingSweep.Sweep,
	{
		operator : Ast.BinaryOperator,
		left : Ast.Expression,
		right : Ast.Expression,
		at : Ast.Where,
		want : KavaTypingTypes.Want,
		trap : KavaTypingTypes.TrapAs,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	operation = |
		walk,
		{
			operator,
			left,
			right,
			at,
			want,
			trap,
		},
	| {
		(after_left, left_known) = KavaTypingExpressions.free_type({ ..walk, here: at }, left)
		(after_operands, right_known) = KavaTypingExpressions.free_type(after_left, right)
		spelled = KavaTypingSyntax.operator_spelling(operator)
		# The operation's text and place, made only for a refusal's words: a
		# chain of operators would otherwise write its whole left side's text
		# again at each operator.
		text = || "${KavaTypingSyntax.text_of(left)} ${spelled} ${KavaTypingSyntax.text_of(right)}"
		compares = KavaTypingSyntax.is_comparison(operator)
		place = || KavaTypingSyntax.place_of(left, at)
		is_text = |known| match known {
			Declared(Text) => True
			Plain(Text) => True
			_ => False
		}
		is_concatenated = operator == Add and (is_text(left_known) or is_text(right_known))
		# The conversion JavaScript makes by itself here, held to its
		# allow-list (KavaCoercions.roc).
		coercion = if [Less, LessOrEqual, Greater, GreaterOrEqual].contains(operator) {
			Ok(Compared)
		} else if is_concatenated {
			Ok(Concatenated)
		} else if [Add, Subtract, Multiply, Divide, Remainder, Power].contains(operator) {
			Ok(Arithmetic)
		} else {
			Err(NoCoercion)
		}
		after_right = match coercion {
			Ok(site) => KavaTypingArguments.operands_coerced(
				after_operands,
				{
					site,
					operands: [(left, left_known), (right, right_known)],
					at,
				},
			)
			Err(NoCoercion) => after_operands
		}
		if is_concatenated {
			is_declared_text = match (left_known, right_known) {
				(Declared(_), _) => True
				(_, Declared(_)) => True
				_ => False
			}
			return if is_declared_text {
				(after_right, Declared(Text))
			} else {
				(after_right, Plain(Text))
			}
		}
		# An integer beside a whole number spelled `2.0`, `2.` or `2e0`: the
		# integer literal it means is written as one (decided 2026-12-09).
		decimal_whole = |code| match code {
			Number(value, Decimal) if value.div_trunc_by(1.0) == value => Ok(value)
			Unary(
				Negate,
				Number(value, Decimal),
				_,
			) if value.div_trunc_by(1.0) == value => Ok(-value)
			_ => Err(Integer)
		}
		integer_of = |known| match known {
			Declared(scalar) if KavaTypingShapes.is_integer(scalar) => Ok(scalar)
			_ => Err(NoInteger)
		}
		misspelled = match (
			(integer_of(left_known), decimal_whole(right)),
			(integer_of(right_known), decimal_whole(left)),
		) {
			((Ok(scalar), Ok(value)), _) => Ok((scalar, value))
			(_, (Ok(scalar), Ok(value))) => Ok((scalar, value))
			_ => Err(Spelled)
		}
		match misspelled {
			Ok((scalar, value)) => {
				named = KavaTypingShapes.name_of(scalar)
				whole = KavaTypingSyntax.number_text(value)
				decimal = "is spelled with a decimal point or an exponent"
				takes = "an ${named} takes an integer literal"
				why = "`${text()}`: a literal ${decimal}, and ${takes}: write `${whole}`"
				return (
					KavaTypingSweep.with_refusal(after_right, { at: place(), why }),
					KavaTypingShapes.unknown(text(), Refused),
				)
			}
			Err(Spelled) => {}
		}
		# The operands' one type, each literal side given it.
		operands = match (
			KavaTypingShapes.shape_of(left_known),
			KavaTypingShapes.shape_of(right_known),
		) {
			(Shaped(one, one_declared), Shaped(other, other_declared)) =>
				match KavaTypingShapes.meeting_type(one, other) {
					Ok(met) => Settled(met, one_declared or other_declared, after_right)
					Err(Apart) if one == other => Settled(
						one,
						one_declared or other_declared,
						after_right,
					)
					Err(Apart) if one_declared or other_declared => Mixed(one, other)
					Err(Apart) => Loose
				}
			(Shaped(one, declared), Literally) =>
				if KavaTypingShapes.is_numeric(one) {
					Settled(
						one,
						declared,
						KavaTypingExpressions.expression(
							after_right,
							{ code: right, want: Want(one) },
						).0,
					)
				} else if declared {
					Mixed(one, Number)
				} else {
					Loose
				}
			(Literally, Shaped(other, declared)) =>
				if KavaTypingShapes.is_numeric(other) {
					Settled(
						other,
						declared,
						KavaTypingExpressions.expression(
							after_right,
							{ code: left, want: Want(other) },
						).0,
					)
				} else if declared {
					Mixed(Number, other)
				} else {
					Loose
				}
			(Literally, Literally) =>
				match want {
					Want(scalar) if KavaTypingShapes.is_numeric(scalar) and !compares => {
						relit = KavaTypingExpressions.expression(
							KavaTypingExpressions.expression(
								after_right,
								{ code: left, want: want },
							).0,
							{ code: right, want },
						).0
						Settled(scalar, True, relit)
					}
					_ => Literals
				}
			_ => Loose
		}
		if operator == Power {
			# `**` is an integer power and nothing else (LANGUAGE.md, 2.2). The
			# allow-list: two i32s, two i64s, or one of them with an integer
			# literal that fits its type (or two literals a typed place gives
			# one of those types).
			is_power_type = |scalar| scalar == Whole32 or scalar == Whole64
			allowed = match (
				KavaTypingShapes.shape_of(left_known),
				KavaTypingShapes.shape_of(right_known),
				operands,
			) {
				(
					Shaped(one, True),
					Shaped(other, True),
					Settled(scalar, _, given),
				) if one == other and is_power_type(one) =>
					Ok((scalar, given))
				(
					Shaped(one, True),
					Literally,
					Settled(scalar, _, given),
				) if is_power_type(one) =>
					Ok((scalar, given))
				(
					Literally,
					Shaped(other, True),
					Settled(scalar, _, given),
				) if is_power_type(other) =>
					Ok((scalar, given))
				(
					Literally,
					Literally,
					Settled(scalar, _, given),
				) if is_power_type(scalar) =>
					Ok((scalar, given))
				_ => Err(NotAllowed)
			}
			refused = |why| (
				KavaTypingSweep.with_refusal(after_right, { at: place(), why }),
				KavaTypingShapes.unknown(text(), Refused),
			)
			return match (allowed, trap) {
				(Ok((scalar, given)), Operator) => (
					KavaTypingSweep.with_trap(given, { at, kind: Powered, scalar }),
					Declared(scalar),
				)
				(Ok((scalar, given)), NoTrap) => (given, Declared(scalar))
				(Ok(_), _) => refused("`**=` isn't built: write `x = x ** e`")
				(Err(NotAllowed), _) => {
					# A literal quoted as the source writes it (`power_literals`):
					# one past 2^53 is a number whose double rounds it. A whole
					# number spelled `2.0` never gets here: the parser refuses it
					# (Parser.operand_spelled).
					written = walk.facts.power_literals.get(at) ?? { left: "", right: "" }
					quoted = |code, source| match code {
						Number(_, _) if source != "" => source
						_ => KavaTypingSyntax.text_of(code)
					}
					power_text = "${quoted(left, written.left)} ** ${quoted(right, written.right)}"
					# A literal past 2^53 in size, beside an integer: no integer type
					# holds it (a double that large is a whole number), so it is out
					# of range, as a literal elsewhere is.
					safe = KavaTypes.safe_integer_range
					is_past = |code| match code {
						Number(value, _) => value > safe.high.to_f64() or value < safe.low.to_f64()
						_ => False
					}
					out_of_range = match (
						KavaTypingShapes.shape_of(left_known),
						KavaTypingShapes.shape_of(right_known),
					) {
						(Shaped(scalar, True), _) if is_power_type(scalar) and is_past(right) =>
							Ok((scalar, quoted(right, written.right)))
						(_, Shaped(scalar, True)) if is_power_type(scalar) and is_past(left) =>
							Ok((scalar, quoted(left, written.left)))
						_ => Err(InRange)
					}
					match out_of_range {
						Ok((scalar, literal)) => {
							range = if scalar == Whole32 {
								KavaTypes.integer_range(Whole32)
							} else {
								KavaTypes.integer_range(Whole64)
							}
							named = KavaTypingShapes.name_of(scalar)
							bounds = "from ${range.low.to_str()} to ${range.high.to_str()}"
							none = "no integer type holds it"
							refused("`${literal}` is out of ${named}'s range, ${bounds}: ${none}")
						}
						Err(InRange) => {
							takes = KavaTypingSyntax.power_allowed
							refused("`${power_text}` isn't an integer power: ${takes}")
						}
					}
				}
			}
		}
		match operands {
			Literals =>
				if KavaTypingSyntax.is_comparison(operator) {
					(after_right, Plain(Boolean))
				} else if operator == Divide {
					(after_right, Plain(Number))
				} else {
					(after_right, Literal)
				}
			Loose =>
				if KavaTypingSyntax.is_comparison(operator) {
					(after_right, Plain(Boolean))
				} else {
					match (left_known, right_known) {
						(Unknown(_), _) => (after_right, left_known)
						(_, Unknown(_)) => (after_right, right_known)
						_ => (after_right, KavaTypingShapes.unknown(text(), LooseArithmetic))
					}
				}
			Mixed(one, other) => {
				narrow = if one == Whole32 or (one == Whole64 and other == Number) {
					left
				} else {
					right
				}
				convert = if one == Number or other == Number {
					"toNumber"
				} else {
					"toI64"
				}
				verb = KavaTypingSyntax.verb_of(operator)
				types = "${KavaTypingShapes.name_of(one)} and ${KavaTypingShapes.name_of(other)}"
				fix = "`${convert}(${KavaTypingSyntax.text_of(narrow)})`"
				pair = [one, other]
				is_rounded = pair.contains(Whole64) and pair.contains(Number)
				reason = if is_rounded {
					", and an i64 can exceed 2^53, where a number may round it"
				} else {
					""
				}
				why = "`${text()}` ${verb} ${types}${reason}: convert one (${fix})"
				(
					KavaTypingSweep.with_refusal(after_right, { at: place(), why }),
					KavaTypingShapes.unknown(text(), MixesTypes),
				)
			}
			Settled(scalar, loosely_declared, given) => {
				declared = loosely_declared or want == Want(scalar)
				made = |result| if declared {
					Declared(result)
				} else {
					Plain(result)
				}
				named = KavaTypingShapes.name_of(scalar)
				if KavaTypingSyntax.is_comparison(operator) {
					(given, made(Boolean))
				} else if KavaTypingSyntax.is_bitwise(operator) {
					if scalar == Whole32 {
						if operator == ShiftRightUnsigned {
							(given, made(Whole64))
						} else {
							(given, made(Whole32))
						}
					} else if declared and KavaTypingShapes.is_numeric(scalar) {
						cut = "JavaScript would cut their bits to 32: convert them, `toI32(...)`"
						why = "`${text()}` takes i32s, and its operands are ${named}: ${cut}"
						(
							KavaTypingSweep.with_refusal(given, { at: place(), why }),
							KavaTypingShapes.unknown(text(), Refused),
						)
					} else {
						(given, KavaTypingShapes.unknown(text(), OwnBitwise))
					}
				} else if !KavaTypingShapes.is_numeric(scalar) {
					if declared {
						verb = KavaTypingSyntax.verb_of(operator)
						why = "`${text()}` ${verb} ${named}s, which aren't numbers"
						(
							KavaTypingSweep.with_refusal(given, { at: place(), why }),
							KavaTypingShapes.unknown(text(), Refused),
						)
					} else {
						(given, KavaTypingShapes.unknown(text(), OwnArithmetic))
					}
				} else if scalar == Whole32 and operator == Divide {
					# Every i32 is a number exactly, so `/` on two is JavaScript's
					# number division (the wasm ports' and the campfire's averages).
					(given, made(Number))
				} else if KavaTypingShapes.is_integer(scalar) and declared and operator == Divide {
					left_text = KavaTypingSyntax.text_of(left)
					right_text = KavaTypingSyntax.text_of(right)
					divided = "divTrunc(${left_text}, ${right_text})"
					fraction = "its answer is a fraction"
					fixes = "write `${divided}`, or convert both (`toNumber`)"
					why = "`${text()}` divides ${named}s, and ${fraction}: ${fixes}"
					(KavaTypingSweep.with_refusal(given, { at: place(), why }), Declared(Number))
				} else if KavaTypingShapes.is_integer(scalar) and !declared {
					# JavaScript's own arithmetic on a builtin's answer: no type. The
					# local the builtin was called on, typed only by its first value,
					# is why, so it is named.
					on_left = KavaTypingSyntax.method_receiver(left)
					root = match (on_left, KavaTypingSyntax.method_receiver(right)) {
						(Ok(name), _) => Root(name)
						(_, Ok(name)) => Root(name)
						_ => NoRoot
					}
					(given, KavaTypingShapes.unknown(text(), BuiltinArithmetic(root)))
				} else if KavaTypingShapes.is_integer(scalar) {
					kind = if operator == Remainder {
						Remainder
					} else {
						Overflow
					}
					trapped = match trap {
						Operator => KavaTypingSweep.with_trap(given, { at, kind, scalar })
						AsCompound(operator_text, assigned_at) => KavaTypingSweep.with_trap(
							given,
							{
								at: assigned_at,
								kind: Compound(operator_text),
								scalar,
							},
						)
						AsStep(step, fixity, stepped_at) => KavaTypingSweep.with_trap(
							given,
							{
								at: stepped_at,
								kind: Stepped(step, fixity),
								scalar,
							},
						)
						NoTrap => given
					}
					(trapped, Declared(scalar))
				} else {
					(given, made(scalar))
				}
			}
		}
	}

	unary : KavaTypingSweep.Sweep,
	{
		operator : Ast.UnaryOperator,
		operand : Ast.Expression,
		at : Ast.Where,
		want : KavaTypingTypes.Want,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	unary = |walk, { operator, operand: value, at, want }| {
		here = { ..walk, here: at }
		match (operator, value) {
			(Negate, Number(number, spelling)) => KavaTypingReads.literal(
				here,
				{ value: -number, spelling, want },
			)
			(Negate, _) => {
				(after_signed, known) = KavaTypingExpressions.expression(
					here,
					{ code: value, want: want },
				)
				after = KavaTypingArguments.operands_coerced(
					after_signed,
					{
						site: Signed,
						operands: [(value, known)],
						at,
					},
				)
				match known {
					# An i64's `-` never leaves the range, but `-0` is 0's: its
					# trap is where each backend makes that answer 0.
					Declared(scalar) if KavaTypingShapes.is_integer(scalar) => (
						KavaTypingSweep.with_trap(after, { at, kind: Negated, scalar }),
						known,
					)
					Declared(scalar) if KavaTypingShapes.is_numeric(scalar) => (after, known)
					Plain(Number) => (after, known)
					Literal => (after, Literal)
					_ => (
						after,
						KavaTypingShapes.unknown(KavaTypingSyntax.text_of(value), NoKnownType),
					)
				}
			}
			(BitNot, _) => {
				(after, known) = KavaTypingExpressions.expression(here, { code: value, want: want })
				match known {
					Declared(Whole32) => (after, known)
					Declared(scalar) if KavaTypingShapes.is_numeric(scalar) => {
						operand = KavaTypingSyntax.text_of(value)
						cut = "JavaScript would cut its bits to 32: convert it, `toI32(...)`"
						named = KavaTypingShapes.name_of(scalar)
						why = "`~${operand}` takes an i32, and `${operand}` is ${named}: ${cut}"
						(KavaTypingSweep.with_refusal(after, { at: at, why }), Declared(Whole32))
					}
					Literal => (after, Literal)
					_ => (after, KavaTypingShapes.unknown("", OwnBitwise))
				}
			}
			(Not, _) => (KavaTypingExpressions.free_type(here, value).0, Plain(Boolean))
			(TypeOf, _) => (KavaTypingExpressions.free_type(here, value).0, Plain(Text))
			(Plus, _) => {
				(after_signed, known) = KavaTypingExpressions.free_type(here, value)
				after = KavaTypingArguments.operands_coerced(
					after_signed,
					{
						site: Signed,
						operands: [(value, known)],
						at,
					},
				)
				match known {
					Declared(Number) => (after, known)
					Plain(Number) => (after, known)
					_ => (after, KavaTypingShapes.unknown("", OwnNumberConversion))
				}
			}
		}
	}

	assignment_type : KavaTypingSweep.Sweep,
	{
		target : Ast.Target,
		operator : Ast.AssignmentOperator,
		source : Ast.Expression,
		at : Ast.Where,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	assignment_type = |walk, { target, operator, source: value, at }| {
		here = { ..walk, here: at }
		match target {
			ToName(name, slot, name_at) =>
				match KavaTypingSweep.variable_of(here, slot) {
					Err(Unplaced) => KavaTypingExpressions.free_type(here, value)
					Ok(variable) => {
						binding = KavaTypingSweep.binding_of(here, variable)
						whole = match operator {
							Combine(combined) => Combined(
								Binary(
									combined,
									Name(name, slot, name_at),
									value,
									at,
								),
								combined,
							)
							_ => Alone
						}
						# The value as an untyped local takes it, with no type wanted.
						untyped_value = |walking| match whole {
							Combined(
								Binary(combined, left, right, _),
								_,
							) => KavaTypingExpressions.binary(
								walking,
								{
									operator: combined,
									left,
									right,
									at,
									want: Free,
									trap: AsCompound(KavaTypingSyntax.compound_text(combined), at),
								},
							)
							_ => KavaTypingExpressions.free_type(walking, value)
						}
						written_text = match whole {
							Combined(_, combined) => {
								spelled = KavaTypingSyntax.compound_text(combined)
								"${name} ${spelled} ${KavaTypingSyntax.text_of(value)}"
							}
							Alone => "${name} = ${KavaTypingSyntax.text_of(value)}"
						}
						kept_value = |walking| {
							(after, known) = untyped_value(walking)
							(
								KavaTypingLocals.kept_in_local(
									after,
									{ variable, name, known, at },
								),
								known,
							)
						}
						match binding {
							Callable(callee) if KavaTypingSweep.has_typed_parameter(callee) => {
								why = Str.concat(
									"`${name}` has a typed parameter: it ",
									"takes no new value: declare a new name",
								)
								(
									KavaTypingSweep.with_refusal(
										KavaTypingExpressions.free_type(here, value).0,
										{ at: at, why: why },
									),
									KavaTypingShapes.unknown(name, IsFunction),
								)
							}
							_ => match KavaTypingSweep.write_rule(binding) {
								Held(scalar) =>
									match whole {
										Combined(Binary(combined, left, right, binary_at), _) => {
											compound = Binary(combined, left, right, binary_at)
											compound_written = KavaTypingSyntax.text_of(compound)
											is_division = KavaTypingSyntax.is_quotient(compound)
											(after, known) = KavaTypingExpressions.binary(
												here,
												{
													operator: combined,
													left,
													right,
													at,
													want: Want(scalar),
													trap: AsCompound(
														KavaTypingSyntax.compound_text(combined),
														at,
													),
												},
											)
											held = KavaTypingLocals.local_held(
												after,
												{
													name,
													variable,
													scalar,
													known,
													text: written_text,
													written_as: Writes(compound_written),
													is_division,
													at,
												},
											)
											(held, known)
										}
										_ => {
											(after, known) = KavaTypingExpressions.expression(
												here,
												{ code: value, want: Want(scalar) },
											)
											is_division = KavaTypingSyntax.is_quotient(value)
											held = KavaTypingLocals.local_held(
												after,
												{
													name,
													variable,
													scalar,
													known,
													text: KavaTypingSyntax.text_of(value),
													written_as: Itself,
													is_division,
													at: KavaTypingSyntax.place_of(value, at),
												},
											)
											(held, Declared(scalar))
										}
									}
								Inferred(shape) => {
									(kept, known) = kept_value(here)
									inferred = KavaTypingLocals.inferred_written(
										kept,
										{
											name,
											variable,
											shape,
											known,
											text: written_text,
											at,
										},
									)
									(inferred, known)
								}
								StartsAsLiteral => KavaTypingLocals.literal_written(
									here,
									{
										variable,
										name,
										text: written_text,
										at,
										typed: kept_value,
									},
								)
								Free => kept_value(here)
								NotLocal => KavaTypingExpressions.free_type(here, value)
							}
						}
					}
				}
			ToMember(object, key) => KavaTypingExpressions.member_written(
				here,
				{
					object,
					key,
					change: Assigned(operator, value),
					at,
				},
			)
			ToIndex(object, key) => KavaTypingExpressions.item_written(
				here,
				{
					object,
					key,
					change: Assigned(operator, value),
					at,
				},
			)
		}
	}

	## A property written: a typed record's field held to its type, through
	## the same arithmetic and traps as a typed name; a property of a value
	## with no known type takes no typed value.
	member_written : KavaTypingSweep.Sweep,
	{
		object : Ast.Expression,
		key : Str,
		change : KavaTypingTypes.Change,
		at : Ast.Where,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	member_written = |walk, { object, key, change, at }| {
		(after_object, known) = KavaTypingExpressions.free_type(walk, object)
		written = "${KavaTypingSyntax.text_of(object)}.${key}"
		read = Member(object, key, at)
		# The bug this fixes: a plain `=` (and `&&=`, `||=`, `??=`) to a typed
		# field went on from `walk`, and nothing walked the object again, so
		# the object's traps, sites and refusals were dropped (`rs[i].f = 2`
		# lost its `$kava_item`). Those go on from `after_object`; `+=` and
		# `++` keep `walk`, since their made-up read walks the object again.
		typed_from = match change {
			Assigned(Combine(_), _) => walk
			Assigned(_, _) => after_object
			StepChange(_, _) => walk
		}
		match known {
			Declared(Record(fields)) =>
				match fields.find_first(|(field_name, _)| field_name == key) {
					Ok((_, field)) => KavaTypingExpressions.typed_change(
						typed_from,
						{ read, written, field, change, at },
					)
					Err(NotFound) => {
						record = KavaTypingShapes.name_of(Record(fields))
						object_text = KavaTypingSyntax.text_of(object)
						why = Str.concat(
							"`${object_text}` is ${record}, which has ",
							"no field `${key}`: add `${key}` to its type",
						)
						(
							KavaTypingSweep.with_refusal(after_object, { at, why }),
							KavaTypingShapes.unknown(written, Refused),
						)
					}
				}
			Declared(Instance(class_name)) =>
				match KavaClasses.field_of(walk.facts.classes, { class_name, name: key }) {
					Ok(field) => KavaTypingExpressions.typed_change(
						typed_from,
						{ read, written, field, change, at },
					)
					Err(NotFound) => {
						typed_field = "`${key}: <its type> = <a literal>;`"
						declare = "declare it among `${class_name}`'s members: ${typed_field}"
						lacks = "class `${class_name}` declares no field `${key}`"
						why = "`${written}`: ${lacks}: ${declare}"
						(
							KavaTypingSweep.with_refusal(after_object, { at, why }),
							KavaTypingShapes.unknown(written, Refused),
						)
					}
				}
			_ if KavaClasses.has_typed_member(walk.facts.classes, key) => {
				object_text = KavaTypingSyntax.text_of(object)
				typed_it = "type `${object_text}` as the class it holds"
				reach = "a typed class has a member `${key}`, which this write could reach"
				why = "`${written}`: `${object_text}` has no known type, and ${reach}: ${typed_it}"
				(
					KavaTypingSweep.with_refusal(after_object, { at, why }),
					KavaTypingShapes.unknown(written, Refused),
				)
			}
			Declared(Items(item)) => {
				lost = "its items would no longer be its type"
				slice_instead = "make a new array: `xs.slice(0, n)`"
				why = Str.concat(
					"a ${KavaTypingShapes.name_of(Items(item))}'s ",
					"`${key}` isn't written: ${lost}: ${slice_instead}",
				)
				(
					KavaTypingSweep.with_refusal(after_object, { at, why }),
					KavaTypingShapes.unknown(written, Refused),
				)
			}
			_ =>
				match change {
					Assigned(_, value) => {
						(after, value_known) = KavaTypingExpressions.free_type(after_object, value)
						place = PropertyOf(written)
						text = KavaTypingSyntax.text_of(value)
						kept = KavaTypingLocals.kept_typed(
							after,
							{ known: value_known, text, place, at },
						)
						(kept, KavaTypingShapes.unknown(written, PropertyWritten))
					}
					StepChange(_, _) => (
						after_object,
						KavaTypingShapes.unknown(written, PropertyWritten),
					)
				}
		}
	}

	## An item written: a typed array's held to its item type; a step or a
	## combining assignment reads the item first, which may be `undefined`.
	item_written : KavaTypingSweep.Sweep,
	{
		object : Ast.Expression,
		key : Ast.Expression,
		change : KavaTypingTypes.Change,
		at : Ast.Where,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	item_written = |walk, { object, key, change, at }| {
		(after_object, known) = KavaTypingExpressions.free_type(walk, object)
		(walked_key, key_known) = KavaTypingExpressions.free_type(after_object, key)
		after_key = KavaTypingArguments.operands_coerced(
			walked_key,
			{
				site: Key,
				operands: [(key, key_known)],
				at,
			},
		)
		written = "${KavaTypingSyntax.text_of(object)}[${KavaTypingSyntax.text_of(key)}]"
		match (known, change) {
			(Declared(Items(item)), Assigned(Set, value)) => {
				place = "the ${KavaTypingShapes.name_of(Items(item))}'s item"
				is_index = match key_known {
					Declared(found) => KavaTypingShapes.is_integer(found)
					Plain(found) => KavaTypingShapes.is_integer(found)
					Literal => True
					_ => False
				}
				held = KavaTypingExpressions.held_to(
					after_key,
					{ code: value, place, scalar: item },
				)
				if is_index {
					# R1: a store outside `0..length` traps as it lands; at the
					# length it appends (LANGUAGE.md 2.6).
					(
						KavaTypingSweep.with_trap(held, { at, kind: Stored, scalar: item }),
						Declared(item),
					)
				} else {
					# R2: a typed array's store takes an integer index, as its read
					# does: a string key would write a property past the type, or the
					# array's own length.
					key_text = KavaTypingSyntax.text_of(key)
					why = Str.join_with(
						[
							"`${written}` stores at `${key_text}`, which is no integer: ",
							"an index is a whole number, and a store outside the array traps: ",
							"type the index `i32` where it is declared, ",
							"or convert it: `toI32(...)`",
						],
						"",
					)
					(KavaTypingSweep.with_refusal(held, { at, why }), Declared(item))
				}
			}
			(Declared(Items(item)), _) => {
				items_named = KavaTypingShapes.name_of(Items(item))
				old = "an item of a ${items_named}, which may be `undefined`"
				write_new = "write it a new value: `${written} = <a value>`"
				why = "`${written}` is changed from its old value, ${old}: ${write_new}"
				(
					KavaTypingSweep.with_refusal(after_key, { at, why }),
					KavaTypingShapes.unknown(written, Refused),
				)
			}
			(_, Assigned(_, value)) => {
				(after, value_known) = KavaTypingExpressions.free_type(after_key, value)
				place = ItemOf(written)
				text = KavaTypingSyntax.text_of(value)
				(
					KavaTypingLocals.kept_typed(after, { known: value_known, text, place, at }),
					KavaTypingShapes.unknown(written, ItemWritten),
				)
			}
			_ => (after_key, KavaTypingShapes.unknown(written, ItemWritten))
		}
	}

	## A typed record's field changed: assigned (held to its type), combined
	## (`r.n += e`, its arithmetic and trap a typed name's) or stepped.
	typed_change : KavaTypingSweep.Sweep,
	{
		read : Ast.Expression,
		written : Str,
		field : KavaTypes.Shape,
		change : KavaTypingTypes.Change,
		at : Ast.Where,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	typed_change = |walk, { read, written, field, change, at }| {
		place = "`${written}`"
		match change {
			Assigned(Combine(combined), value) => {
				spelled = KavaTypingSyntax.compound_text(combined)
				trap = AsCompound(spelled, at)
				(after, known) = KavaTypingExpressions.binary(
					walk,
					{
						operator: combined,
						left: read,
						right: value,
						at,
						want: Want(field),
						trap,
					},
				)
				text = "${written} ${spelled} ${KavaTypingSyntax.text_of(value)}"
				fitting = {
					text,
					is_division: KavaTypingSyntax.is_quotient(value),
					place,
					scalar: field,
				}
				match KavaTypingReasons.fit_why(known, fitting) {
					Ok({}) => (after, known)
					Err(why) => (KavaTypingSweep.with_refusal(after, { at, why }), known)
				}
			}
			Assigned(_, value) => (
				KavaTypingExpressions.held_to(walk, { code: value, place, scalar: field }),
				Declared(field),
			)
			StepChange(step, fixity) =>
				if KavaTypingShapes.is_numeric(field) {
					operator = if step == Increment {
						Add
					} else {
						Subtract
					}
					trap = AsStep(step, fixity, at)
					(after, _) = KavaTypingExpressions.binary(
						walk,
						{
							operator,
							left: read,
							right: Number(1.0, Integer),
							at,
							want: Want(field),
							trap,
						},
					)
					(after, Declared(field))
				} else {
					named = KavaTypingShapes.name_of(field)
					why = Str.concat(
						"`${written}` is stepped as a number, ",
						"and it is ${named}: type it as a number",
					)
					(KavaTypingSweep.with_refusal(walk, { at, why }), Declared(field))
				}
		}
	}

	update : KavaTypingSweep.Sweep,
	{
		target : Ast.Target,
		step : Ast.Step,
		fixity : Ast.Fixity,
		at : Ast.Where,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	update = |walk, { target, step, fixity, at }| {
		here = { ..walk, here: at }
		match target {
			ToName(name, slot, name_at) =>
				match KavaTypingSweep.variable_of(here, slot) {
					Err(Unplaced) => (here, KavaTypingShapes.unknown(name, DeclaredNowhere))
					Ok(variable) => {
						operator = if step == Increment {
							Add
						} else {
							Subtract
						}
						stepped = |want| {
							operator,
							left: Name(name, slot, name_at),
							right: Number(1.0, Integer),
							at,
							want,
							trap: AsStep(step, fixity, at),
						}
						stepped_text = KavaTypingSyntax.text_of(Update(target, step, fixity, at))
						match KavaTypingSweep.write_rule(
							KavaTypingSweep.binding_of(here, variable),
						) {
							Held(scalar) | Inferred(scalar) =>
								if KavaTypingShapes.is_numeric(scalar) {
									(after, _) = KavaTypingExpressions.binary(
										here,
										stepped(Want(scalar)),
									)
									(after, Declared(scalar))
								} else {
									named = KavaTypingShapes.name_of(scalar)
									stepping = "`${stepped_text}` steps a number"
									why = "${stepping}, and `${name}` is ${named}"
									(
										KavaTypingSweep.with_refusal(here, { at: at, why }),
										Declared(scalar),
									)
								}
							StartsAsLiteral => KavaTypingLocals.literal_written(
								here,
								{
									variable,
									name,
									text: stepped_text,
									at,
									typed: |walking| KavaTypingExpressions.binary(
										walking,
										stepped(Free),
									),
								},
							)
							Free => KavaTypingExpressions.binary(here, stepped(Free))
							NotLocal => (here, KavaTypingShapes.unknown(name, NoKnownType))
						}
					}
				}
			ToMember(object, key) => KavaTypingExpressions.member_written(
				here,
				{
					object,
					key,
					change: StepChange(step, fixity),
					at,
				},
			)
			ToIndex(object, key) => KavaTypingExpressions.item_written(
				here,
				{
					object,
					key,
					change: StepChange(step, fixity),
					at,
				},
			)
		}
	}

	call_type : KavaTypingSweep.Sweep,
	{
		code : Ast.Expression,
		callee : Ast.Expression,
		arguments : List(Ast.Element),
		at : Ast.Where,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	call_type = |walk, { code, callee, arguments, at }| {
		here = { ..walk, here: at }
		text = KavaTypingSyntax.text_of(code)
		match callee {
			# `new C(...)` of a typed class: its constructor's types.
			Name(name, _, name_at) if KavaTypingSweep.is_typed_class(here, name) => {
				signature = KavaTypingSweep.constructor_of(here, name)
				after = KavaTypingExpressions.direct_call(
					here,
					{ name, signature, arguments, at: name_at },
				).0
				(after, Declared(Instance(name)))
			}
			# `super(...)`: the parent's constructor, given the instance first.
			Name(name, _, name_at) if name.starts_with("#construct ") => {
				parent = name.drop_prefix("#construct ")
				given = arguments.drop_first(1)
				if KavaTypingSweep.is_typed_class(here, parent) {
					signature = KavaTypingSweep.constructor_of(here, parent)
					after = KavaTypingExpressions.direct_call(
						here,
						{
							name: parent,
							signature,
							arguments: given,
							at: name_at,
						},
					).0
					(after, KavaTypingShapes.unknown("", ConstructorCall))
				} else {
					(
						KavaTypingExpressions.elements_walked(here, given),
						KavaTypingShapes.unknown("", ConstructorCall),
					)
				}
			}
			Name(name, slot, name_at) =>
				match KavaTypingSweep.variable_of(here, slot) {
					Ok(variable) =>
						match KavaTypingSweep.binding_of(here, variable) {
							Callable(signature) => {
								(after, known) = KavaTypingExpressions.direct_call(
									here,
									{ name, signature, arguments, at: name_at },
								)
								if here.closure_makers.contains(variable) {
									(after, KavaTypingShapes.unknown(text, ClosureMade(name)))
								} else {
									(after, known)
								}
							}
							binding => {
								# A function value called: a closure a local holds, or a
								# function passed as a parameter, which no type names yet.
								(place, why) = match binding {
									Local(Unknown({ why: ClosureMade(maker), .. })) => (
										FunctionValue(name),
										ClosureUsed({ holder: name, maker }),
									)
									Parameter => (FunctionValue(name), ParameterCalled(name))
									_ => (UntypedCode(name), NamedUntyped(name))
								}
								after = KavaTypingExpressions.untyped_reached(
									KavaTypingExpressions.free_type(here, callee).0,
									{ values: arguments, place },
								)
								(after, KavaTypingShapes.unknown(text, why))
							}
						}
					Err(Unplaced) =>
						if KavaTypingShapes.reserved.contains(name) {
							KavaTypingExpressions.conversion_type(
								here,
								{ name, arguments, at: name_at, text },
							)
						} else {
							# A builtin reads its arguments; a name declared nowhere
							# is untyped code's.
							global = {
								builtin: OfGlobal(name),
								arguments,
								at,
								skip: 0,
								receiver: Unspelled,
							}
							after = match slot {
								Global(_) => KavaTypingExpressions.builtin_called(here, global)
								# A name declared nowhere is a global's (`parseInt`): typed code
								# calls one only as the table names it.
								Undeclared => KavaTypingExpressions.builtin_called(here, global)
								_ => KavaTypingExpressions.untyped_reached(
									here,
									{ values: arguments, place: UntypedCode(name) },
								)
							}
							match (name, slot) {
								("String", Global(_)) => (after, Plain(Text))
								("Number", Global(_)) => (after, Plain(Number))
								_ => (after, KavaTypingShapes.unknown(text, NoKnownAnswer(name)))
							}
						}
				}
			Member(
				Name("Math", Global(_), _),
				method,
				_,
			) => KavaTypingExpressions.math_call(here, { method, arguments, at, text })
			Member(
				Name("Array", Global(_), _),
				"isArray",
				_,
			) => (KavaTypingExpressions.elements_walked(here, arguments), Plain(Boolean))
			Member(
				Name(reader_name, Global(_), _),
				_,
				_,
			) if ["console", "JSON", "String", "Number"].contains(reader_name) => (
				KavaTypingExpressions.elements_walked(here, arguments),
				KavaTypingShapes.unknown(text, BuiltinAnswer),
			)
			Member(object, method, _) => {
				(after, known) = KavaTypingExpressions.free_type(here, object)
				passed = match known {
					# Refused before its answer is judged: no backend has the collation.
					Declared(Text) | Plain(Text) if method == "localeCompare" => {
						why = KavaCoercions.locale_compare_why
						KavaTypingSweep.with_refusal(after, { at, why })
					}
					Declared(Text) => KavaTypingExpressions.builtin_called(
						after,
						{
							builtin: OfText(method),
							arguments,
							at,
							skip: 0,
							receiver: KavaCoercions.receiver_spelled(object),
						},
					)
					Plain(Text) => KavaTypingExpressions.builtin_called(
						after,
						{
							builtin: OfText(method),
							arguments,
							at,
							skip: 0,
							receiver: KavaCoercions.receiver_spelled(object),
						},
					)
					# An inferred array's `join` holds its items as a declared
					# one's does, and its call's count is held.
					Plain(Items(item)) => {
						place = MethodOf(method)
						reached = KavaTypingExpressions.array_counted(
							KavaTypingExpressions.untyped_reached(
								after,
								{ values: arguments, place },
							),
							{
								method,
								arguments,
								at,
								receiver: KavaCoercions.receiver_spelled(object),
							},
						)
						match method {
							"join" => KavaTypingArguments.item_coerced(
								reached,
								{ item_type: item, text, at },
							)
							_ => reached
						}
					}
					Declared(Items(item)) => {
						return KavaTypingExpressions.array_method(
							after,
							{
								item_type: item,
								method,
								arguments,
								text,
								at,
								receiver: KavaCoercions.receiver_spelled(object),
							},
						)
					}
					Declared(Keyed(key_type, value_type)) => {
						return KavaTypingExpressions.typed_map_call(
							after,
							{
								key_type,
								value_type,
								method,
								arguments,
								text,
								at,
							},
						)
					}
					Declared(Members(item_type)) => {
						return KavaTypingExpressions.typed_set_call(
							after,
							{ item_type, method, arguments, text, at },
						)
					}
					Declared(Instance(class_name)) => {
						return KavaTypingExpressions.instance_member(
							after,
							{
								object,
								class_name,
								key: method,
								use: Called(arguments),
								text,
							},
						)
					}
					_ if KavaClasses.has_typed_member(here.facts.classes, method) => {
						place = MethodOf(method)
						reached = KavaTypingExpressions.untyped_reached(
							after,
							{ values: arguments, place },
						)
						object_text = KavaTypingSyntax.text_of(object)
						member = "a typed class has a member `${method}`"
						reach = "${member}, which this call could reach"
						why = Str.concat(
							"`${text}`: `${object_text}` has no known ",
							"type, and ${reach}: type `${object_text}`",
						)
						KavaTypingSweep.with_refusal(reached, { at, why })
					}
					_ => {
						# A local of no type is named, so the fix can say where to type it.
						place = match object {
							Name(receiver, slot, _) =>
								match KavaTypingSweep.variable_of(after, slot) {
									Ok(variable) =>
										match KavaTypingSweep.binding_of(after, variable) {
											Local(_) => MethodOfLocal(method, receiver)
											_ => MethodOf(method)
										}
									Err(Unplaced) => MethodOf(method)
								}
							_ => MethodOf(method)
						}
						untyped = KavaTypingExpressions.untyped_reached(
							after,
							{ values: arguments, place },
						)
						# A receiver of no proved type is held to the method's
						# arity by its name, the array's or the string's or the
						# one both share, unless the program writes a method of
						# that name, which the call may reach.
						reached = match known {
							Unknown(_) if !here.facts.written_methods.contains(method) => {
								spread = KavaTypingExpressions.has_spread(arguments)
								receiver = KavaCoercions.receiver_spelled(object)
								given = { count: arguments.len(), spread, receiver }
								match KavaCoercions.method_arity_fault(method, given) {
									Ok({}) => untyped
									Err(why) => KavaTypingSweep.with_said_refusal(
										untyped,
										{ at, why },
									)
								}
							}
							_ => untyped
						}
						# A `join` of a value with no proved type converts items whose
						# types aren't known.
						match method {
							"join" => KavaTypingArguments.operands_coerced(
								reached,
								{
									site: Joined,
									operands: [(object, known)],
									at,
								},
							)
							_ => reached
						}
					}
				}
				answer = match known {
					Declared(Text) => KavaTypingShapes.text_method(method)
					Plain(Text) => KavaTypingShapes.text_method(method)
					Declared(_) if method == "toString" => Answers(Text)
					Plain(_) if method == "toString" => Answers(Text)
					_ => Unlisted
				}
				match (answer, known) {
					(Answers(scalar), Declared(_)) => (passed, Declared(scalar))
					# `split`'s pieces are a fresh array nothing else holds, so typed.
					(Answers(Items(item)), _) => (passed, Declared(Items(item)))
					(Answers(scalar), _) => (passed, Plain(scalar))
					# A method of a closure's object, `checksum.value()`.
					(_, Unknown({ why: ClosureMade(maker), .. })) => {
						holder = KavaTypingSyntax.text_of(object)
						(passed, KavaTypingShapes.unknown(text, ClosureUsed({ holder, maker })))
					}
					# A method of an object written with no type: the object is why.
					(_, Unknown({ subject, why: UntypedObjectLiteral })) => (
						passed,
						KavaTypingShapes.unknown(subject, UntypedObjectLiteral),
					)
					# A string's method on a value of no known type: the value is why.
					(_, Unknown(_)) if KavaTypingShapes.text_method(method) != Unlisted => {
						receiver = KavaTypingSyntax.text_of(object)
						(passed, KavaTypingShapes.unknown(text, UnknownReceiver(receiver)))
					}
					_ => (passed, KavaTypingShapes.unknown(text, UnlistedMethod(method)))
				}
			}
			_ => {
				after = KavaTypingExpressions.untyped_reached(
					KavaTypingExpressions.free_type(here, callee).0,
					{ values: arguments, place: GivenToUntyped },
				)
				(after, KavaTypingShapes.unknown(text, UntypedCallee))
			}
		}
	}

	## A method of a typed array: a store's values held to its item type,
	## the answers the type rules know, and a refusal wherever the items
	## would reach untyped code that could change them.
	array_method : KavaTypingSweep.Sweep,
	{
		item_type : KavaTypes.Shape,
		method : Str,
		arguments : List(Ast.Element),
		text : Str,
		at : Ast.Where,
		receiver : KavaCoercions.Spelling,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	array_method = |
		given,
		{
			item_type: item,
			method,
			arguments,
			text,
			at,
			receiver,
		},
	| {
		walk = KavaTypingArguments.comparator_placed(given, { method, arguments, item })
		array = KavaTypingShapes.name_of(Items(item))
		hands_over = KavaTypingShapes.is_changeable(item)
		loop = "loop with `for (const item of ...)`, where each item keeps its type"
		handed = Str.concat(
			"`${text}` hands the items of a ${array} to ",
			"untyped code, which could change them: ${loop}",
		)
		{ walk: read, given: arguments_known } = KavaTypingExpressions.builtin_read(
			walk,
			{
				builtin: OfArray(method),
				arguments,
				at,
				skip: 0,
				receiver,
			},
		)
		items_held = if hands_over and [
			"pop",
			"shift",
			"concat",
			"splice",
			"map",
			"forEach",
			"reduce",
			"find",
			"flatMap",
			"filter",
			"some",
			"every",
			"findIndex",
		].contains(method) {
			KavaTypingSweep.with_refusal(read, { at, why: handed })
		} else if hands_over and method == "sort" and !arguments.is_empty() {
			# A comparator written at the call is typed by the items
			# (`KavaTypingArguments.comparator_placed`), so its body is typed code;
			# any other is code the rules don't see. The receiver is a typed
			# array here, so no other value's `sort` meets this rule.
			match arguments {
				[Single(Function(_))] => read
				_ => {
					written = "`(a, b) => compare(a, b)`, where `a` and `b` take the items' type"
					at_call = "write the comparator at the call, ${written}"
					sorted = Str.concat(
						"`${text}` hands the items of a ${array} to a comparator ",
						"the rules don't see, which could change them: ${at_call}",
					)
					KavaTypingSweep.with_refusal(read, { at, why: sorted })
				}
			}
		} else {
			read
		}
		walked = KavaTypingArguments.callbacks_held(
			items_held,
			{
				method,
				arguments,
				given: arguments_known,
				array,
				at,
			},
		)
		match method {
			# A stored value is held to the item type where it is stored (a record
			# written there takes the item's type), and the call's count is held.
			"push" => (
				KavaTypingExpressions.hold_stores(
					KavaTypingExpressions.array_counted(walk, { method, arguments, at, receiver }),
					{ item_type: item, arguments },
				),
				Declared(Whole64),
			)
			"unshift" => (
				KavaTypingExpressions.hold_stores(
					KavaTypingExpressions.array_counted(walk, { method, arguments, at, receiver }),
					{ item_type: item, arguments },
				),
				Declared(Whole64),
			)
			# `fill` takes exactly its value (KavaCoercions.arity_fault): with none,
			# or a spread, its count is refused here.
			"fill" => {
				filled = KavaTypingExpressions.hold_stores(
					KavaTypingExpressions.array_counted(walk, { method, arguments, at, receiver }),
					{ item_type: item, arguments: arguments.take_first(1) },
				)
				(
					KavaTypingExpressions.builtin_called(
						filled,
						{
							builtin: OfArray(method),
							arguments,
							at,
							skip: 1,
							receiver,
						},
					),
					Declared(Items(item)),
				)
			}
			"includes" => (walked, Declared(Boolean))
			"some" => (walked, Declared(Boolean))
			"every" => (walked, Declared(Boolean))
			"indexOf" => (walked, Declared(Whole64))
			"lastIndexOf" => (walked, Declared(Whole64))
			"findIndex" => (walked, Declared(Whole64))
			"join" => (
				KavaTypingArguments.item_coerced(walked, { item_type: item, text, at }),
				Declared(Text),
			)
			"slice" => (walked, Declared(Items(item)))
			"filter" => (walked, Declared(Items(item)))
			"reverse" => (walked, Declared(Items(item)))
			"sort" => (walked, Declared(Items(item)))
			"pop" => (walked, KavaTypingShapes.unknown(text, MayBeUndefined))
			"shift" => (walked, KavaTypingShapes.unknown(text, MayBeUndefined))
			# A fresh copy of the same type when the items are scalars and every
			# argument is an array of that type. Anything else is a new array with
			# no type: a scalar argument is appended as an item, an array of
			# another type mixes two, and an array of arrays or records would
			# share its items.
			"concat" => {
				is_same_array = |known| known == Declared(Items(item))
				# `concat` joins two arrays: a scalar argument, which JavaScript
				# appends as an item, is refused.
				scalar_given = arguments_known.find_first(
					|known| match known {
						Declared(Items(_)) | Plain(Items(_)) => False
						Declared(_) | Plain(_) | Literal => True
						_ => False
					},
				)
				if scalar_given.is_ok() {
					argument_text = match arguments {
						[Single(value)] => KavaTypingSyntax.text_of(value)
						_ => "its argument"
					}
					why = Str.join_with(
						[
							"`${text}`: `concat` joins two arrays, ",
							"and `${argument_text}` is no array: ",
							"push one value with `push(v)`, or pass an array, `xs.concat([v])`",
						],
						"",
					)
					(
						KavaTypingSweep.with_refusal(walked, { at, why }),
						KavaTypingShapes.unknown(text, Refused),
					)
				} else if !hands_over and arguments_known.all(is_same_array) {
					(walked, Declared(Items(item)))
				} else {
					(walked, KavaTypingShapes.unknown(text, NewUntypedArray))
				}
			}
			"splice" => (walked, KavaTypingShapes.unknown(text, NewUntypedArray))
			"map" => (walked, KavaTypingShapes.unknown(text, CallbackAnswer))
			"forEach" => (walked, KavaTypingShapes.unknown(text, IsUndefined))
			"reduce" => (walked, KavaTypingShapes.unknown(text, CallbackAnswer))
			"find" => (walked, KavaTypingShapes.unknown(text, MayBeUndefined))
			"flatMap" => (walked, KavaTypingShapes.unknown(text, CallbackAnswer))
			_ => {
				known = Str.concat(
					"use `push`, `pop`, `includes`, `indexOf`, ",
					"`join`, `slice` or `filter`, or a loop",
				)
				why = Str.concat(
					"`${method}` on a ${array} isn't among ",
					"the methods the type rules know: ${known}",
				)
				(
					KavaTypingSweep.with_refusal(read, { at, why }),
					KavaTypingShapes.unknown(text, Refused),
				)
			}
		}
	}

	## A method of a typed Map (LANGUAGE.md, "Maps and Sets"): each key and value
	## held to its type. `get` gives the value type, and traps (`Missing`) on a
	## key the Map doesn't hold, as an item read outside its array does: a typed
	## program asks `has` first, or knows the key is there. `keys()` and
	## `values()` are walked by `for...of` alone
	## (`KavaTypingDeclarations.iterated_item`). Motivated by the bank port's
	## accounts by name.
	typed_map_call : KavaTypingSweep.Sweep,
	{
		key_type : KavaTypes.Shape,
		value_type : KavaTypes.Shape,
		method : Str,
		arguments : List(Ast.Element),
		text : Str,
		at : Ast.Where,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	typed_map_call = |
		walk,
		{
			key_type,
			value_type,
			method,
			arguments,
			text,
			at,
		},
	| {
		map = KavaTypingShapes.name_of(Keyed(key_type, value_type))
		keyed = KavaTypingExpressions.each_held_to(
			walk,
			{
				arguments: arguments.take_first(1),
				scalar: key_type,
				place: "the ${map}'s key",
			},
		)
		count = arguments.len()
		match method {
			"get" if count == 1 => (
				KavaTypingSweep.with_trap(keyed, { at, kind: Missing, scalar: value_type }),
				Declared(value_type),
			)
			# `take(k)` is `get` then `delete` (LANGUAGE.md 2.10): the value
			# moves out, and a key the Map doesn't hold traps as `get`'s does.
			"take" if count == 1 => (
				KavaTypingSweep.with_trap(keyed, { at, kind: Missing, scalar: value_type }),
				Declared(value_type),
			)
			"has" if count == 1 => (keyed, Declared(Boolean))
			"delete" if count == 1 => (keyed, Declared(Boolean))
			"set" if count == 2 => {
				valued = KavaTypingExpressions.each_held_to(
					keyed,
					{
						arguments: arguments.drop_first(1),
						scalar: value_type,
						place: "the ${map}'s value",
					},
				)
				(valued, Declared(Keyed(key_type, value_type)))
			}
			"keys" | "values" if count == 0 => {
				(
					walk,
					KavaTypingShapes.unknown(text, MapIterator(Keyed(key_type, value_type), text)),
				)
			}
			_ => {
				known = Str.concat(
					"use `get`, `take`, `set`, `has` or `delete`, ",
					"or walk `m.keys()` or `m.values()` with `for...of`",
				)
				KavaTypingExpressions.unknown_method(
					walk,
					{
						method,
						arguments,
						text,
						at,
						owner: map,
						known,
					},
				)
			}
		}
	}

	## A method of a typed Set: each item held to its type.
	typed_set_call : KavaTypingSweep.Sweep,
	{
		item_type : KavaTypes.Shape,
		method : Str,
		arguments : List(Ast.Element),
		text : Str,
		at : Ast.Where,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	typed_set_call = |walk, { item_type, method, arguments, text, at }| {
		set = KavaTypingShapes.name_of(Members(item_type))
		held = KavaTypingExpressions.each_held_to(
			walk,
			{ arguments, scalar: item_type, place: "the ${set}'s item" },
		)
		count = arguments.len()
		match method {
			"has" if count == 1 => (held, Declared(Boolean))
			"delete" if count == 1 => (held, Declared(Boolean))
			"add" if count == 1 => (held, Declared(Members(item_type)))
			_ => {
				known = "use `add`, `has` or `delete`, or walk it with `for...of`"
				KavaTypingExpressions.unknown_method(
					walk,
					{
						method,
						arguments,
						text,
						at,
						owner: set,
						known,
					},
				)
			}
		}
	}

	## The refusal of a Map's or a Set's method the type rules don't know,
	## naming those they do.
	unknown_method : KavaTypingSweep.Sweep,
	{
		method : Str,
		arguments : List(Ast.Element),
		text : Str,
		at : Ast.Where,
		owner : Str,
		known : Str,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	unknown_method = |
		walk,
		{
			method,
			arguments,
			text,
			at,
			owner,
			known,
		},
	| {
		unlisted = "isn't among the methods the type rules know"
		why = Str.join_with(
			["`${text}`: `${method}` on a ${owner}, with these arguments, ${unlisted}:", known],
			" ",
		)
		read = KavaTypingExpressions.elements_walked(walk, arguments)
		(KavaTypingSweep.with_refusal(read, { at, why }), KavaTypingShapes.unknown(text, Refused))
	}

	## Each argument held to one type, at its place's name.
	each_held_to : KavaTypingSweep.Sweep,
	{
		arguments : List(Ast.Element),
		scalar : KavaTypes.Shape,
		place : Str,
	} -> KavaTypingSweep.Sweep
	each_held_to = |walk, { arguments, scalar, place }| {
		var $walk = walk
		for argument in arguments {
			$walk = match argument {
				Single(value) => KavaTypingExpressions.held_to(
					$walk,
					{ code: value, place, scalar },
				)
				Spread(value, _) => {
					named = KavaTypingShapes.name_of(scalar)
					why = "a spread into a ${named}'s place isn't proved: write each argument out"
					at = KavaTypingSyntax.place_of(value, $walk.here)
					KavaTypingSweep.with_refusal(
						KavaTypingExpressions.free_type($walk, value).0,
						{ at, why },
					)
				}
			}
		}
		$walk
	}

	## A member of a typed class's instance, read or called: a declared
	## field's type; a method called with its arguments held to its
	## parameters' types. A method read without a call is a value, and it is
	## refused, typed or not: every method of a typed class has a typed
	## `this`, which a value called another way (`o.g()` with `o.g = a.h`,
	## `h.call(o)`) could run with any other object.
	instance_member : KavaTypingSweep.Sweep,
	{
		object : Ast.Expression,
		class_name : Str,
		key : Str,
		use : [Read, Called(List(Ast.Element))],
		text : Str,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	instance_member = |walk, { object, class_name, key, use, text }| {
		classes = walk.facts.classes
		at = KavaTypingSyntax.place_of(object, walk.here)
		typed_field = "`${key}: <its type> = <a literal>;`"
		declare = "declare it among `${class_name}`'s members: ${typed_field}"
		member = (
			KavaClasses.field_of(classes, { class_name, name: key }),
			KavaClasses.method_of(classes, { class_name, name: key }),
		)
		match (member, use) {
			((Ok(field), _), Read) => (walk, Declared(field))
			((_, Ok(method_at)), Called(arguments)) => {
				signature = KavaTypingSweep.signature_at(walk, method_at)
				KavaTypingExpressions.direct_call(
					walk,
					{ name: "${class_name}.${key}", signature, arguments, at },
				)
			}
			((_, Ok(_)), Read) => {
				typed_this = "`${text}` is a method of class `${class_name}`, whose `this` is typed"
				any_this = "as a value it could be called with any other `this`"
				fix = "call it, `${text}(...)`, or hand on a function that does, `() => ${text}()`"
				why = "${typed_this}: ${any_this}: ${fix}"
				(
					KavaTypingSweep.with_refusal(walk, { at, why }),
					KavaTypingShapes.unknown(text, Refused),
				)
			}
			((Ok(_), _), Called(arguments)) => {
				field_not_method = "`${key}` is a field of class `${class_name}`, not a method"
				why = "`${text}`: ${field_not_method}: call a method it declares"
				(
					KavaTypingSweep.with_refusal(
						KavaTypingExpressions.elements_walked(walk, arguments),
						{ at, why },
					),
					KavaTypingShapes.unknown(text, Refused),
				)
			}
			((Err(NotFound), Err(NotFound)), Called(arguments)) => {
				lacks = "class `${class_name}` has no method `${key}`"
				why = "`${text}`: ${lacks}: declare it among its members"
				(
					KavaTypingSweep.with_refusal(
						KavaTypingExpressions.elements_walked(walk, arguments),
						{ at, why },
					),
					KavaTypingShapes.unknown(text, Refused),
				)
			}
			((Err(NotFound), Err(NotFound)), Read) => {
				why = "`${text}`: class `${class_name}` declares no field `${key}`: ${declare}"
				(
					KavaTypingSweep.with_refusal(walk, { at, why }),
					KavaTypingShapes.unknown(text, Refused),
				)
			}
		}
	}

	## A typed array's store: each value held to its item type, a spread to
	## its own type.
	hold_stores : KavaTypingSweep.Sweep,
	{
		item_type : KavaTypes.Shape,
		arguments : List(Ast.Element),
	} -> KavaTypingSweep.Sweep
	hold_stores = |walk, { item_type: item, arguments }| {
		place = "the ${KavaTypingShapes.name_of(Items(item))}'s item"
		var $walk = walk
		for argument in arguments {
			$walk = match argument {
				Single(value) => KavaTypingExpressions.held_to(
					$walk,
					{ code: value, place, scalar: item },
				)
				Spread(value, _) => KavaTypingSweep.without_consumed_site(
					KavaTypingExpressions.held_to(
						$walk,
						{
							code: value,
							place: "this spread",
							scalar: Items(item),
						},
					),
					value,
				)
			}
		}
		$walk
	}

	## A call of a function the program declares: each argument held to its
	## parameter's type (each of a rest's to its item's), the answer its
	## result's.
	direct_call : KavaTypingSweep.Sweep,
	{
		name : Str,
		signature : KavaTypingTypes.FunctionTypes,
		arguments : List(Ast.Element),
		at : Ast.Where,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	direct_call = |walk, { name, signature, arguments, at }| {
		var $walk = walk
		var $index = 0
		for argument in arguments {
			typed = KavaTypingShapes.filled_parameter(signature, $index)
			$walk = match (argument, typed) {
				(
					Single(value),
					Ok(
						{
							name: parameter,
							scalar: Typed(scalar),
							rest,
						},
					),
				) => {
					place =
						if rest {
							"an item of `${name}`'s rest parameter `${parameter}`"
						} else {
							"`${name}`'s parameter `${parameter}`"
						}
					KavaTypingExpressions.rest_held_to($walk, { code: value, place, scalar, rest })
				}
				(
					Spread(value, spread_at),
					Ok({ scalar: Typed(_), .. }),
				) => KavaTypingSweep.with_refusal(
					KavaTypingExpressions.free_type($walk, value).0,
					{
						at: spread_at,
						why: Str.concat(
							"a spread can't give `${name}`'s typed ",
							"parameters their values: pass each one",
						),
					},
				)
				_ => {
					place = match typed {
						Ok({ name: parameter, .. }) => {
							ParameterOf(name, parameter)
						}
						Err(OutOfBounds) if signature.parameters.is_empty() => {
							ParametersOf(name)
						}
						Err(OutOfBounds) => NoParameterThere(name)
					}
					KavaTypingExpressions.untyped_reached($walk, { values: [argument], place })
				}
			}
			$index = $index + 1
		}
		var $missing = $index
		while $missing < signature.parameters.len() {
			match signature.parameters.get($missing) {
				# A rest given no argument holds an empty array.
				Ok(
					{
						name: parameter,
						scalar: Typed(scalar),
						rest: False,
					},
				) => {
					named = KavaTypingShapes.name_of(scalar)
					$walk = KavaTypingSweep.with_refusal(
						$walk,
						{
							at: at,
							why: Str.concat(
								"`${name}`'s parameter `${parameter}` is ",
								"${named}, and this call gives it no value",
							),
						},
					)
				}
				_ => {}
			}
			$missing = $missing + 1
		}
		match signature.result {
			Typed(scalar) => ($walk, Declared(scalar))
			Void => ($walk, KavaTypingShapes.unknown("", CallVoid(name)))
			Untyped => ($walk, KavaTypingShapes.unknown("", CallUntyped(name)))
		}
	}

	## A call of `Math`'s: of numbers, a `number`. `min`, `max`, `abs` and the
	## roundings (`floor`, `ceil`, `round`, `trunc`) of integers keep their type,
	## the operands met as an operator's are (`KavaTypingShapes.meeting_type`),
	## each literal held to it; an i32's `abs` traps at -2^31, as `-x` does (an
	## i64's range is symmetric, so its `abs` never does). The campfire port
	## clamped and rounded its i32s through `Math` (canvas/campfire/FRICTION.md).
	math_call : KavaTypingSweep.Sweep,
	{
		method : Str,
		arguments : List(Ast.Element),
		at : Ast.Where,
		text : Str,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	math_call = |here, { method, arguments, at, text }| {
		# The call's count is held first (KavaCoercions.arity_fault), the
		# member's arity, `Math.max(a, b)`'s two.
		spread = KavaTypingExpressions.has_spread(arguments)
		counted = { count: arguments.len(), spread, receiver: Unspelled }
		var $walk = match KavaCoercions.arity_fault(OfMath(method), counted) {
			Ok({}) => here
			Err(why) => KavaTypingSweep.with_said_refusal(here, { at, why })
		}
		var $met = Err(NoOperand)
		var $declared = False
		var $literals = []
		var $why = Err(Known)
		for argument in arguments {
			match argument {
				Single(value) => {
					(after, known) = KavaTypingExpressions.free_type($walk, value)
					$walk = KavaTypingArguments.operands_coerced(
						after,
						{
							site: Argument(Number),
							operands: [(value, known)],
							at: KavaTypingSyntax.place_of(value, at),
						},
					)
					shape = match known {
						Declared(found) => {
							$declared = True
							Ok(found)
						}
						Plain(found) => Ok(found)
						Literal => {
							$literals = $literals.append(value)
							Err(Unshaped)
						}
						_ => {
							$why = Ok(MathOnNonNumber)
							Err(Unshaped)
						}
					}
					match (shape, $met) {
						(Ok(found), Err(NoOperand)) if KavaTypingShapes.is_numeric(found) => {
							$met = Ok(found)
						}
						(Ok(found), Ok(before)) =>
							match KavaTypingShapes.meeting_type(before, found) {
								Ok(wider) => {
									$met = Ok(wider)
								}
								Err(Apart) => {
									$why = Ok(MathMixedI64)
								}
							}
						(Ok(_), _) => {
							$why = Ok(MathOnNonNumber)
						}
						_ => {}
					}
				}
				Spread(value, _) => {
					$walk = KavaTypingExpressions.free_type($walk, value).0
					$why = Ok(MathOnSpread)
				}
			}
		}
		declared = $declared
		made = |scalar| if declared {
			Declared(scalar)
		} else {
			Plain(scalar)
		}
		keeps = ["min", "max", "abs", "floor", "ceil", "round", "trunc"].contains(method)
		match $why {
			Ok(why) => {
				return ($walk, KavaTypingShapes.unknown(text, why))
			}
			Err(Known) => {}
		}
		match $met {
			Ok(scalar) if KavaTypingShapes.is_integer(scalar) and keeps => {
				var $held = $walk
				for given in $literals {
					$held = KavaTypingExpressions.expression(
						$held,
						{ code: given, want: Want(scalar) },
					).0
				}
				trapped = if method == "abs" and scalar == Whole32 {
					KavaTypingSweep.with_trap($held, { at, kind: Absolute, scalar })
				} else {
					$held
				}
				(trapped, made(scalar))
			}
			Ok(Whole64) => {
				($walk, KavaTypingShapes.unknown(text, MathOnI64(method)))
			}
			_ => ($walk, made(Number))
		}
	}

	## A conversion, `toI32(x)`, `toI64(x)` or `toNumber(x)`, a wrap,
	## `wrapI32(x)`, or a division, `divTrunc(a, b)` or `divFloor(a, b)`.
	## The campfire port's hash and the raster port's FNV wrote ToInt32 and
	## a floored division out by hand (canvas/campfire/FRICTION.md).
	conversion_type : KavaTypingSweep.Sweep,
	{
		name : Str,
		arguments : List(Ast.Element),
		at : Ast.Where,
		text : Str,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	conversion_type = |walk, { name, arguments, at, text }| {
		if name == "wrapI64" {
			refused = Str.concat(
				"`wrapI64` is refused: an i64 here holds at most ±(2^53 - 1), so 64-bit wrapping ",
				"isn't defined for it: use `wrapI32`, or check the value's range explicitly",
			)
			return (
				KavaTypingSweep.with_refusal(
					KavaTypingExpressions.elements_walked(walk, arguments),
					{ at, why: refused },
				),
				Declared(Whole64),
			)
		}
		if name == "wrapI32" {
			return KavaTypingExpressions.wrap_type(walk, { arguments, at })
		}
		# kava's own search from a position: a string's index, or -1.
		if name == "indexOfFrom" {
			searched = {
				builtin: OfGlobal(name),
				arguments,
				at,
				skip: 0,
				receiver: Unspelled,
			}
			return (KavaTypingExpressions.builtin_called(walk, searched), Declared(Whole64))
		}
		if name == "divTrunc" or name == "divFloor" {
			rounding = if name == "divTrunc" {
				Divided
			} else {
				Floored
			}
			return match arguments {
				[Single(left), Single(right)] => {
					(after, known) = KavaTypingExpressions.binary(
						walk,
						{
							operator: Subtract,
							left,
							right,
							at,
							want: Free,
							trap: NoTrap,
						},
					)
					match known {
						Declared(scalar) if KavaTypingShapes.is_integer(scalar) => (
							KavaTypingSweep.with_trap(after, { at, kind: rounding, scalar }),
							known,
						)
						_ => {
							which = "`${text}` divides two i32s or two i64s"
							floored = "write `Math.floor(a / b)` on numbers"
							given = KavaTypingReasons.description(known)
							why = "${which}, and ${given} isn't one: ${floored}"
							(
								KavaTypingSweep.with_refusal(after, { at: at, why }),
								Declared(Whole64),
							)
						}
					}
				}
				_ => (
					KavaTypingSweep.with_refusal(
						KavaTypingExpressions.elements_walked(walk, arguments),
						{ at: at, why: "`${name}` takes two values, `${name}(a, b)`" },
					),
					Declared(Whole64),
				)
			}
		}
		target = match name {
			"toI32" => Whole32
			"toI64" => Whole64
			_ => Number
		}
		match arguments {
			[Single(value)] => {
				(after, known) = KavaTypingExpressions.free_type(walk, value)
				source = match known {
					Declared(scalar) if KavaTypingShapes.is_numeric(scalar) => Ok(scalar)
					Plain(scalar) if KavaTypingShapes.is_numeric(scalar) => Ok(scalar)
					Literal => Ok(Number)
					_ => Err({})
				}
				match source {
					Ok(scalar) => {
						is_widening = target == Whole64 and scalar == Whole32
						kept = target == Number or target == scalar or is_widening
						kind = if kept {
							Kept
						} else {
							Converted(target)
						}
						(
							KavaTypingSweep.with_trap(after, { at, kind, scalar: target }),
							Declared(target),
						)
					}
					Err({}) => {
						said = match KavaTypingReasons.fit_why(
							known,
							{
								text: KavaTypingSyntax.text_of(value),
								is_division: KavaTypingSyntax.is_quotient(value),
								place: "`${name}`'s value",
								scalar: Number,
							},
						) {
							Err(why) => why
							Ok({}) => "`${KavaTypingSyntax.text_of(value)}` is no number"
						}
						(
							KavaTypingSweep.with_refusal(
								after,
								{
									at: at,
									why: "${said}: `${name}` takes an i32, an i64 or a number",
								},
							),
							Declared(target),
						)
					}
				}
			}
			_ => (
				KavaTypingSweep.with_refusal(
					KavaTypingExpressions.elements_walked(walk, arguments),
					{ at: at, why: "`${name}` takes one value: `${name}(x)`" },
				),
				Declared(target),
			)
		}
	}

	## `wrapI32(x)`: an i32, `x` wrapped as JavaScript's ToInt32 wraps it
	## (a fraction cut off, NaN and the infinities 0), never trapping.
	wrap_type : KavaTypingSweep.Sweep,
	{
		arguments : List(Ast.Element),
		at : Ast.Where,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	wrap_type = |walk, { arguments, at }| match arguments {
		[Single(value)] => {
			(after, known) = KavaTypingExpressions.free_type(walk, value)
			is_number = match known {
				Declared(scalar) => KavaTypingShapes.is_numeric(scalar)
				Plain(scalar) => KavaTypingShapes.is_numeric(scalar)
				Literal => True
				_ => False
			}
			if is_number {
				wrapped = { at, kind: Wrapped, scalar: Whole32 }
				(KavaTypingSweep.with_trap(after, wrapped), Declared(Whole32))
			} else {
				text = KavaTypingSyntax.text_of(value)
				why = "`${text}` is no number: `wrapI32` takes an i32, an i64 or a number"
				(KavaTypingSweep.with_refusal(after, { at, why }), Declared(Whole32))
			}
		}
		_ => (
			KavaTypingSweep.with_refusal(
				KavaTypingExpressions.elements_walked(walk, arguments),
				{ at, why: "`wrapI32` takes one value: `wrapI32(x)`" },
			),
			Declared(Whole32),
		)
	}
}
