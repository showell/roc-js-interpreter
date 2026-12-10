## This module lowers what the x86-64 compiler knows of JavaScript's
## builtins: `console.log` of the stack's top values, a global builtin read
## (`console`, `NaN`, `Infinity`, the error classes, `Map` and `Set`, the
## timers, the static objects), node's throws for a constant assigned and
## for a variable used before its declaration has run, the methods of
## arrays, strings, iterators, `Map` and `Set` (`array_method_items`), a
## `+=` that isn't of numbers (`appended_items`), the static objects'
## properties and functions (`Math`, `Object`, `String`, `Array`), the
## timers' calls, and `new` of an error class.
##
## It stands apart from Lowering because each builtin is a family read
## whole beside the runtime routines it calls, and none of them needs the
## walk: Lowering's dispatch hands each its site and state, and takes back
## what it lowered.
import js.Ast
import js.ValueRules
import Assembly
import Boxing
import Emit
import HeapElementKinds
import ItemLayouts
import LoweringBasics
import NumberReading
import RawArrays
import Runtime
import RuntimeBuilders
import StringMethods
import X86

BuiltinLowering :: [].{

	## `console.log` of the values on top of the stack: each written as node
	## writes it, a space between, then a newline.
	log_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	log_items = |site, { state, count }| {
		base = state.stack_kinds.len() - count
		for argument in 0..<count {
			kind = LoweringBasics.kind_below(state, count - 1 - argument)
			if !(kind == Number or LoweringBasics.is_value_kind(kind)) {
				return LoweringBasics.refusal(
					site,
					"console.log of ${LoweringBasics.kind_phrase(kind)} is not compiled yet",
				)
			}
		}
		# A first argument of two or more may be a format string: one that
		# holds a directive stops (`Runtime.format_check`). The first
		# argument's kind is read only when there is one: `console.log()`
		# has none, and `count - 1` would be below zero.
		logged = |_| {
			format = if count >= 2 and LoweringBasics.kind_below(state, count - 1) != Number {
				Ok(LoweringBasics.stack_place(site.code, base))
			} else {
				Err(Unchecked)
			}
			var $written = []
			for argument in 0..<count {
				place = LoweringBasics.stack_place(site.code, base + argument)
				$written = $written.append(
					match LoweringBasics.kind_below(state, count - 1 - argument) {
						Number => Printed(place)
						_ => Written(place)
					},
				)
			}
			builtin_plan_items(Logged({ format, arguments: $written }))
		}
		Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(site, logged),
				LoweringBasics.with_top(LoweringBasics.without_top(state, count + 2), Undefined),
			),
		)
	}

	## A builtin read: `console`, `NaN` and `Infinity`, and no other yet.
	builtin_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		place : U64,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	builtin_items = |site, { state, place }| {
		top = LoweringBasics.stack_place(site.code, state.stack_kinds.len())
		match Ast.global_names_of(Core).get(place) {
			Ok("console") => Ok(LoweringBasics.falling([], LoweringBasics.with_top(state, Console)))
			Ok("NaN") => Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| builtin_plan_items(
							ConstantStored({ bits: 0x7FF8000000000000, to: top }),
						),
					),
					LoweringBasics.with_top(state, Number),
				),
			)
			Ok("Infinity") => Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| builtin_plan_items(
							ConstantStored({ bits: 0x7FF0000000000000, to: top }),
						),
					),
					LoweringBasics.with_top(state, Number),
				),
			)
			Ok(name) if error_names.contains(name) => Ok(
				LoweringBasics.falling([], LoweringBasics.with_top(state, ErrorClass(name))),
			)
			Ok(name) if name == "Map" or name == "Set" =>
				Ok(
					LoweringBasics.falling(
						[],
						LoweringBasics.with_top(state, CollectionClass(name)),
					),
				)
			Ok(name) if timer_names.contains(name) => Ok(
				LoweringBasics.falling([], LoweringBasics.with_top(state, TimerFunction(name))),
			)
			Ok(name) if static_names.contains(name) => Ok(
				LoweringBasics.falling([], LoweringBasics.with_top(state, Static(name))),
			)
			Ok(name) => LoweringBasics.refusal(site, "the builtin `${name}` is not compiled yet")
			Err(_) => crash "BuiltinLowering.builtin_items: a builtin's place"
		}
	}

	## node's TypeError for a constant assigned or stepped, thrown.
	constant_assigned_items : LoweringBasics.Site -> LoweringBasics.Lowered
	constant_assigned_items = |site| {
		statements: LoweringBasics.site_items(
			site,
			|_| builtin_plan_items(
				ErrorThrown({
					class_label: Runtime.error_name_label("TypeError"),
					message_label: Runtime.constant_assigned_text,
				}),
			),
		),
		falls: Ends,
		branch: NoBranch,
		result: GivesNothing,
	}

	## node's ReferenceError for a variable read or written before its
	## declaration has run, thrown.
	unready_items : LoweringBasics.Site, Str -> LoweringBasics.Lowered
	unready_items = |site, name| {
		statements: LoweringBasics.site_items(
			site,
			|_| builtin_plan_items(
				ErrorThrown({
					class_label: Runtime.error_name_label("ReferenceError"),
					message_label: LoweringBasics.text_label(
						site,
						ValueRules.unready_message(name),
					),
				}),
			),
		),
		falls: Ends,
		branch: NoBranch,
		result: GivesNothing,
	}

	## The methods of an array compiled here.
	array_methods : List(Str)
	array_methods = [
		"push",
		"pop",
		"map",
		"filter",
		"forEach",
		"reduce",
		"join",
		"slice",
		"concat",
		"some",
		"every",
		"find",
		"findIndex",
		"indexOf",
		"includes",
		"sort",
		"reverse",
		"splice",
		"lastIndexOf",
		"shift",
		"unshift",
		"fill",
	]

	## KavaScript's `take(k)` (kava/LANGUAGE.md 2.10), by the receiver's tag
	## as the program runs: an Array's `splice(k, 1)[0]`, a Map's `get(k)`
	## then `delete(k)`, and on anything else the Error checked and strip
	## modes throw. Its answer, a value, takes the receiver's place.
	take_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		receiver : X86.Mem,
		argument : X86.Mem,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	take_items = |site, { state, receiver, argument }| {
		receiver_kind = LoweringBasics.kind_below(state, 2)
		match receiver_kind {
			Numbers | Integers(_) => {
				return LoweringBasics.refusal(site, "`take` of an array of numbers")
			}
			_ => {}
		}
		taken = |_|
			builtin_plan_items(
				Took({
					receiver,
					argument,
					# What `get` gave, held while `delete` runs: the lookup's place.
					held: LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 2),
					key: if LoweringBasics.is_integer(LoweringBasics.kind_below(state, 0)) {
						IntegerKey
					} else {
						ValueKey
					},
					array_label: LoweringBasics.inner_label(site, "take_array"),
					map_label: LoweringBasics.inner_label(site, "take_map"),
					other_label: LoweringBasics.inner_label(site, "take_other"),
					done_label: LoweringBasics.inner_label(site, "take_done"),
				}),
			)
		after = LoweringBasics.with_top(LoweringBasics.without_top(state, 3), Value)
		Ok(LoweringBasics.falling(LoweringBasics.site_items(site, taken), after))
	}

	## The methods of a Map or a Set compiled here, by their numbers in
	## `Runtime.collection_method`: those that walk it last, an array's too.
	collection_methods : List(Str)
	collection_methods = ["get", "set", "has", "delete", "clear", "add"].concat(iterator_methods)

	## The methods that give an iterator, of an array, a Map or a Set.
	iterator_methods : List(Str)
	iterator_methods = ["keys", "values", "entries"]

	## The methods of a string compiled here: those it shares with an array,
	## whose routines take either, `concat`, and StringMethods' table.
	string_methods : List(Str)
	string_methods = ["indexOf", "includes", "slice", "lastIndexOf", "concat"]
		.concat(StringMethods.method_names)

	## A string method of StringMethods' table called (its header): on a
	## known string, the method's routine called directly; on a `Value`,
	## `runtime_string_method`, which calls the same routine when the value
	## is a string and the value's own property of that name otherwise, its
	## arguments in the routine's registers (in an array to
	## `runtime_string_method_listed` past two).
	string_method_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		name : Str,
		count : U64,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	string_method_items = |site, { state, name, count }| {
		receiver = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - count - 2)
		base = state.stack_kinds.len() - count
		after = |kind| LoweringBasics.with_top(LoweringBasics.without_top(state, count + 2), kind)
		{ method, number } = match StringMethods.numbered_method(name) {
			Ok(numbered) => numbered
			Err(NotAStringMethod) => crash "BuiltinLowering.string_method_items: a table's method"
		}
		argument = |at|
			if at < count {
				Given(LoweringBasics.stack_place(site.code, base + at))
			} else {
				Missing
			}
		called = |way|
			StringMethodCalled({
				receiver,
				first: argument(0),
				second: argument(1),
				count: count.to_i64_wrap(),
				way,
			})
		if LoweringBasics.kind_below(state, count + 1) == String {
			called_directly = |_| builtin_plan_items(called(Direct(method.routine)))
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(site, called_directly),
					after(string_method_kind(name)),
				),
			)
		} else if count <= 2 {
			dispatched = |_|
				builtin_plan_items(
					called(
						Dispatched({
							name_label: LoweringBasics.text_label(site, name),
							number: number.to_i64_wrap(),
						}),
					),
				)
			Ok(LoweringBasics.falling(LoweringBasics.site_items(site, dispatched), after(Value)))
		} else {
			listed = |_|
				builtin_plan_items(
					StringMethodListed({
						arguments: LoweringBasics.stack_places(site, { base, count }),
						receiver,
						name_label: LoweringBasics.text_label(site, name),
						number: number.to_i64_wrap(),
					}),
				)
			Ok(LoweringBasics.falling(LoweringBasics.site_items(site, listed), after(Value)))
		}
	}

	## A known string's `concat`: each argument added to it as `+` adds, in
	## turn.
	string_concat_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
	} -> LoweringBasics.Lowered
	string_concat_items = |site, { state, count }| {
		receiver = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - count - 2)
		base = state.stack_kinds.len() - count
		added = |_|
			builtin_plan_items(
				StringConcatenated({
					receiver,
					pieces: LoweringBasics.stack_places(site, { base, count }),
				}),
			)
		after = LoweringBasics.with_top(LoweringBasics.without_top(state, count + 2), String)
		LoweringBasics.falling(LoweringBasics.site_items(site, added), after)
	}

	## An array's `push` of each argument in turn, its answer the length
	## after the last, its `pop`, its `map`, `filter`, `forEach` and `reduce`
	## of a function, its `join` and `slice`, or a string's `charAt`: the
	## receiver lies below the method looked up, and the answer takes its
	## place.
	array_method_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		name : Str,
		count : U64,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	array_method_items = |site, { state, name, count }| {
		receiver = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - count - 2)
		base = state.stack_kinds.len() - count
		argument = |at| LoweringBasics.stack_place(site.code, base + at)
		after = |kind| LoweringBasics.with_top(LoweringBasics.without_top(state, count + 2), kind)
		receiver_kind = LoweringBasics.kind_below(state, count + 1)
		# An array laid out raw, by its layout's lowering (RawArrays').
		raw = RawArrays.of_kind(receiver_kind)
		planned = |plan, kind|
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(site, |_| builtin_plan_items(plan({}))),
					after(kind),
				),
			)
		# Any method of an array laid out raw but its layout's `join`, which
		# the arm below takes of the copy (LaidOut.roc lets only its layout's
		# methods reach it): a push of one item when its layout takes `push`
		# (`raw_push_items`), else refused.
		match raw {
			Ok(lowering) if !(name == "join" and lowering.methods.contains("join")) =>
				return if name == "push" and count == 1 and lowering.methods.contains("push") {
					raw_pushed = |_|
						RawPushed({
							layout: lowering.layout,
							receiver,
							pushed: argument(0),
							pushed_kind: LoweringBasics.kind_below(state, 0),
							way: LoweringBasics.slow_way(site, "push"),
							answer: if LoweringBasics.is_answer_dropped(site) {
								Dropped
							} else {
								Made
							},
						})
					planned(raw_pushed, Number)
				} else {
					LoweringBasics.refusal(site, "the method `${name}` of ${lowering.refusal_name}")
				}
			_ => {}
		}
		match (name, count) {
			("take", 1) => {
				taking = { state, receiver, argument: argument(0) }
				BuiltinLowering.take_items(site, taking)
			}
			# A number's `toString`, in a radix when one is given
			# (`runtime_number_radix_text`).
			("toString", 0) | ("toString", 1) if is_number_kind(receiver_kind) => {
				texted = |_|
					NumberTexted({
						receiver: { kind: receiver_kind, place: receiver },
						radix: if count == 1 {
							Given({ kind: LoweringBasics.kind_below(state, 0), place: argument(0) })
						} else {
							Missing
						},
					})
				planned(texted, String)
			}
			# A string's `toString` is the string, already in the receiver's place.
			("toString", 0) if receiver_kind == String =>
				Ok(LoweringBasics.falling([], after(String)))
			(_, _) if StringMethods.method_names.contains(name) =>
				BuiltinLowering.string_method_items(site, { state, name, count })
			("concat", _) if receiver_kind == String =>
				Ok(BuiltinLowering.string_concat_items(site, { state, count }))
			("push", 1) if is_pushed_in_line(receiver_kind) => {
				# A `Value` may be an object, whose own `push` answers any value.
				(maybe_object, answer) =
					if receiver_kind == Value {
						(MaybeObject, Value)
					} else {
						(ArrayOnly, Number)
					}
				fast_pushed = |_| {
					way = LoweringBasics.slow_way(site, "push")
					FastPushed({
						receiver,
						pushed: argument(0),
						array: match maybe_object {
							MaybeObject =>
								MaybeArray({
									object_label: LoweringBasics.inner_label(site, "push_object"),
									name_label: LoweringBasics.text_label(site, "push"),
								})
							ArrayOnly => KnownArray
						},
						stored: if LoweringBasics.kind_below(state, 0) == Number {
							Number
						} else {
							Value
						},
						item_label: LoweringBasics.inner_label(site, "push_item"),
						way,
					})
				}
				planned(fast_pushed, answer)
			}
			("push", given) if given > 0 =>
				planned(
					|_| Pushed({
						receiver,
						pushed: LoweringBasics.stack_places(site, { base, count }),
					}),
					Number,
				)
			("pop", 0) => planned(|_| Popped(receiver), Value)
			("map", 1) | ("filter", 1) | ("forEach", 1) => {
				(routine, kind) = match name {
					"map" => (Runtime.map, Array(Boxed))
					"filter" => (Runtime.filter, Array(Boxed))
					_ => (Runtime.for_each, Undefined)
				}
				planned(|_| Walked({ receiver, function: argument(0), routine }), kind)
			}
			("reduce", 1) | ("reduce", 2) | ("slice", 0) | ("slice", 1) | ("slice", 2) => {
				# A slice of a string is a string, of an array an array.
				(routine, kind) = match (name, receiver_kind) {
					("reduce", _) => (Runtime.reduce, Value)
					(_, String) => (Runtime.slice, String)
					(_, Array(Boxed)) => (Runtime.slice, Array(Boxed))
					_ => (Runtime.slice, Value)
				}
				routine_called = |_|
					RoutineCalled({
						receiver,
						loaded: [(Rsi, argument(0)), (Rdx, argument(1))].take_first(count),
						routine,
					})
				planned(routine_called, kind)
			}
			("join", 0) | ("join", 1) => {
				if count == 1 and LoweringBasics.kind_below(state, 0) != String {
					return LoweringBasics.refusal(
						site,
						"`join` with a separator that is not a string",
					)
				}
				joined = |_|
					Joined({
						receiver,
						# A join of an array laid out raw reads its boxed copy, put
						# in the receiver's place (RawArrays' header).
						boxed: raw.map_ok(|lowering| lowering.boxed_label),
						separator: if count == 0 {
							Comma
						} else {
							Separator(argument(0))
						},
					})
				planned(joined, String)
			}
			("some", 1) | ("every", 1) | ("find", 1) | ("findIndex", 1) => {
				(searched, kind) = match name {
					"some" => (0, Boolean)
					"every" => (1, Boolean)
					"find" => (2, Value)
					_ => (3, Number)
				}
				planned(|_| Searched({ receiver, function: argument(0), searched }), kind)
			}
			("indexOf", 1) | ("indexOf", 2) | ("includes", 1) | ("includes", 2) => {
				(sought, kind) = if name == "indexOf" {
					(0, Number)
				} else {
					(1, Boolean)
				}
				index_sought = |_|
					IndexSought({
						receiver,
						target: argument(0),
						from: if count == 2 {
							Ok(argument(1))
						} else {
							Err(NoStart)
						},
						sought,
					})
				planned(index_sought, kind)
			}
			# A `Value` may be a string, whose `concat` is not an array's.
			("concat", _) =>
				planned(
					|_| ArrayConcatenated({
						receiver,
						added: LoweringBasics.stack_places(site, { base, count }),
					}),
					Array(Boxed),
				)
			("sort", 0) | ("sort", 1) | ("reverse", 0) => {
				reordered = |_| {
					order = if name == "reverse" {
						Reversed
					} else if count == 1 {
						Sorted(Given(argument(0)))
					} else {
						Sorted(Missing)
					}
					Reordered({ receiver, order })
				}
				# The receiver itself comes back (LoweringBasics.kept_receiver_kind).
				planned(reordered, LoweringBasics.kept_receiver_kind(receiver_kind))
			}
			(_, _) if collection_methods.contains(name) => {
				numbered = collection_methods.find_first_index(|known| known == name)
				number = numbered ?? crash "BuiltinLowering.array_method_items: a method's number"
				called = |_|
					CollectionCalled({
						receiver,
						arguments: LoweringBasics.stack_places(site, { base, count }),
						name_label: LoweringBasics.text_label(site, name),
						number: number.to_i64_wrap(),
						fast: collection_fast_path(name, count).map_ok(
							|fast| {
								fast,
								key: argument(0),
								mapped: match fast.passes {
									KeyAndValue => Ok(argument(1))
									KeyOnly => Err(NoValue)
								},
								way: LoweringBasics.slow_way(site, "collection"),
							},
						),
					})
				planned(called, Value)
			}
			("splice", _) =>
				planned(
					|_| Spliced({
						receiver,
						arguments: LoweringBasics.stack_places(site, { base, count }),
					}),
					Array(Boxed),
				)
			# `shift` and `unshift` as splices at the start: `splice(0, 1)`'s
			# item, and `splice(0, 0, ...items)` then the length.
			("shift", 0) => planned(|_| Shifted(receiver), Value)
			("unshift", _) =>
				planned(
					|_| Unshifted({
						receiver,
						prepended: LoweringBasics.stack_places(site, { base, count }),
					}),
					Number,
				)
			("lastIndexOf", 1) =>
				planned(|_| LastIndexSought({ receiver, target: argument(0) }), Number)
			# `fill` of one value, over the whole array: the array comes back.
			("fill", 1) =>
				planned(
					|_| Filled({ receiver, filled_with: argument(0) }),
					LoweringBasics.kept_receiver_kind(receiver_kind),
				)
			_ => {
				given = LoweringBasics.count_text(count, "argument")
				LoweringBasics.refusal(site, "`${name}` with ${given} is not compiled yet")
			}
		}
	}

	## `s += e` where either isn't a number: `runtime_add` of the two, stored
	## in the slot and left on the stack.
	appended_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		slot : U64,
		held : LoweringBasics.Kind,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	appended_items = |site, { state, slot, held }| {
		top = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		kind = match LoweringBasics.added_kind((held, LoweringBasics.kind_below(state, 0))) {
			Ok(added) => added
			Err(Unadded) => {
				first = LoweringBasics.kind_phrase(held)
				second = LoweringBasics.kind_phrase(LoweringBasics.kind_below(state, 0))
				return LoweringBasics.refusal(site, "`+=` of ${first} and ${second}")
			}
		}
		slots = state.slots.set(
			slot,
			Ready(kind),
		) ?? crash "BuiltinLowering.appended_items: a slot of the frame"
		Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(site, |_| builtin_plan_items(SlotAdded({ slot, top }))),
				LoweringBasics.with_top(LoweringBasics.without_top({ ..state, slots }, 1), kind),
			),
		)
	}

	## The builtins that are objects of functions: `Math`, `Object`, and
	## `String` and `Number`, which are functions too.
	static_names : List(Str)
	static_names = ["Math", "Object", "String", "Array", "Number"]

	## The builtins the front end declares nowhere (the VM has neither),
	## read where their property follows: `Date`, for `Date.now()`, and
	## `process`, for `process.argv`. Every other use of either is refused, so
	## a program that runs here runs alike in node. Any other of node's
	## globals (`Ast.node_global_names`) is refused as a builtin not compiled,
	## `typeof` of one included; any other name is refused as declared
	## nowhere, which throws in node (`typeof` of one never comes here: the
	## front end makes it `undefined`'s).
	undeclared_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		name : Str,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	undeclared_items = |site, { state, name }| {
		named = LoweringBasics.falling([], LoweringBasics.with_top(state, Static(name)))
		match (name, site.code.ops.get(site.at + 1)) {
			("Date", Ok(MethodLookup(_, _))) | ("Date", Ok(GetProperty(_, _))) => Ok(named)
			("Date", _) => LoweringBasics.refusal(site, "`Date` is compiled only as `Date.now()`")
			("process", Ok(GetProperty("argv", _))) => Ok(named)
			("process", _) => {
				why = "`process` is compiled only as `process.argv`"
				LoweringBasics.refusal(site, why)
			}
			_ if Ast.is_node_global(name) => {
				why = "the builtin `${name}` is not compiled yet"
				LoweringBasics.refusal(site, why)
			}
			_ => LoweringBasics.refusal(site, "`${name}` is declared nowhere, which throws in node")
		}
	}

	## The functions a builtin object holds, compiled or refused by name when
	## called.
	static_members : Str -> List(Str)
	static_members = |owner|
		match owner {
			"Math" => Runtime.math_functions.concat([
				"pow",
				"sin",
				"cos",
				"tan",
				"atan",
				"atan2",
				"exp",
				"fround",
			])
			"Object" => ["keys", "values", "entries"]
			"String" => ["fromCharCode"]
			"Array" => ["isArray", "from", "of"]
			"Date" => ["now"]
			_ => []
		}

	## Whether `owner.name` is a function only x86 refuses, which the
	## analysis types all the same under `AnalysisLimits`
	## (LoweringBasics.Limits): `Math.random`, since x86's runtime has no
	## generator.
	analysis_member : LoweringBasics.Site, { owner : Str, name : Str } -> Bool
	analysis_member = |site, { owner, name }|
		site.context.limits == AnalysisLimits and owner == "Math" and name == "random"

	## Whether a builtin object's function is looked up by name: one of its
	## members, or one the analysis types (`analysis_member`).
	is_looked_up : LoweringBasics.Site, { owner : Str, name : Str } -> Bool
	is_looked_up = |site, { owner, name }|
		BuiltinLowering.static_members(owner).contains(name)
			or BuiltinLowering.analysis_member(site, { owner, name })

	## A property of a builtin object read: `Math.PI` and `Math.E`, or one of
	## its functions, which takes no bytes (`typeof Math.floor`).
	static_property_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		owner : Str,
		key : Str,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	static_property_items = |site, { state, owner, key }| {
		top = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		numbered = LoweringBasics.with_top(LoweringBasics.without_top(state, 1), Number)
		constant = |bits| Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(
					site,
					|_| builtin_plan_items(ConstantStored({ bits, to: top })),
				),
				numbered,
			),
		)
		match (owner, key) {
			# The doubles nearest pi and e.
			("Math", "PI") => constant(0x400921FB54442D18)
			("Math", "E") => constant(0x4005BF0A8B145769)
			# The program's arguments, an array made once (Runtime's
			# `program_arguments`).
			("process", "argv") =>
				Ok(
					LoweringBasics.falling(
						LoweringBasics.site_items(site, |_| builtin_plan_items(ArgumentsRead(top))),
						LoweringBasics.with_top(LoweringBasics.without_top(state, 1), Array(Boxed)),
					),
				)
			_ if BuiltinLowering.analysis_member(site, { owner, name: key }) =>
				Ok(
					LoweringBasics.falling(
						[],
						LoweringBasics.with_top(
							LoweringBasics.without_top(state, 1),
							StaticMethod({ owner, name: key }),
						),
					),
				)
			("Date", _) if key != "now" => LoweringBasics.refusal(
				site,
				"`Date.${key}` is not compiled yet: of `Date`, only `Date.now()` is",
			)
			_ if static_members(owner).contains(key) =>
				Ok(
					LoweringBasics.falling(
						[],
						LoweringBasics.with_top(
							LoweringBasics.without_top(state, 1),
							StaticMethod({ owner, name: key }),
						),
					),
				)
			_ => LoweringBasics.refusal(
				site,
				"the property `${key}` of `${owner}` is not compiled yet",
			)
		}
	}

	## Whether a call of this kind gives back its one argument when that is
	## an `Integer`, which it then takes as it is: `Math.floor`, `ceil`,
	## `round` and `trunc` of a whole number are that number.
	keeps_integer : LoweringBasics.Kind -> Bool
	keeps_integer = |callee|
		match callee {
			StaticMethod({ owner: "Math", name }) =>
				["floor", "ceil", "round", "trunc"].contains(name)
			_ => False
		}

	## A call of a builtin object's function: `Math`'s of numbers, `max` and
	## `min` of any count of them, `pow` as `**`; `Object.keys`, `values` and
	## `entries`. The answer takes the place of the builtin below the function.
	static_call_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
		owner : Str,
		name : Str,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	static_call_items = |site, { state, count, owner, name }| {
		receiver = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - count - 2)
		base = state.stack_kinds.len() - count
		after = |kind| LoweringBasics.with_top(LoweringBasics.without_top(state, count + 2), kind)
		planned = |plan, kind|
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(site, |_| builtin_plan_items(plan({}))),
					after(kind),
				),
			)
		argument = |at| LoweringBasics.stack_place(site.code, base + at)
		# Argument `at`, to be checked a number: refused unless it may be one.
		number_at = |at| {
			kind = LoweringBasics.kind_below(state, count - 1 - at)
			if LoweringBasics.is_value_kind(kind) {
				Ok({ kind, place: argument(at) })
			} else {
				LoweringBasics.refusal(
					site,
					"`${owner}.${name}` of ${LoweringBasics.kind_phrase(kind)}",
				)
			}
		}
		not_a_number = |_| ConstantStored({ bits: 0x7FF8000000000000, to: receiver })
		# `Math.floor` of an `Integer` and its kin are the argument, copied.
		kept_integer =
			count == 1
				and BuiltinLowering.keeps_integer(StaticMethod({ owner, name }))
				and LoweringBasics.is_integer(LoweringBasics.kind_below(state, 0))
		match (owner, name) {
			(_, _) if kept_integer =>
				planned(
					|_| IntegerKept({ from: argument(0), to: receiver }),
					LoweringBasics.kind_below(state, 0),
				)
			("Math", "max") | ("Math", "min") => {
				var $numbers = []
				for at in 0..<count {
					$numbers = $numbers.append(number_at(at)?)
				}
				numbers = $numbers
				extreme = |_|
					ExtremeTaken({
						receiver,
						start: if name == "max" {
							0xFFF0000000000000
						} else {
							0x7FF0000000000000
						},
						numbers,
						routine: Runtime.math_routine(name),
					})
				planned(extreme, Number)
			}
			("Math", "pow") if count >= 2 => {
				base_number = number_at(0)?
				power = number_at(1)?
				planned(|_| Powered({ receiver, base: base_number, power }), Number)
			}
			# The nearest single, in line: no routine.
			("Math", "fround") if count > 0 => {
				number = number_at(0)?
				planned(|_| Frounded({ receiver, number }), Number)
			}
			("Math", "fround") => planned(not_a_number, Number)
			("Math", _) if Runtime.math_functions.contains(name) =>
				if count == 0 {
					planned(not_a_number, Number)
				} else {
					number = number_at(0)?
					planned(
						|_| MathCalled({ receiver, number, routine: Runtime.math_routine(name) }),
						Number,
					)
				}
			("Array", "isArray") => {
				tested = |_|
					ArrayTested({
						receiver,
						tested: if count == 0 {
							Err(NoArgument)
						} else {
							Ok(argument(0))
						},
					})
				planned(tested, Boolean)
			}
			("Array", "of") =>
				planned(
					|_| ArrayMade({
						receiver,
						arguments: LoweringBasics.stack_places(site, { base, count }),
					}),
					Array(Boxed),
				)
			("Array", "from") if count == 1 or count == 2 => {
				made = |_|
					ArrayFrom({
						receiver,
						source: argument(0),
						mapper: if count == 2 {
							Given(argument(1))
						} else {
							Missing
						},
					})
				planned(made, Array(Boxed))
			}
			# The milliseconds since the epoch, whole; any argument is unread,
			# as in node.
			("Date", "now") => planned(|_| TimeRead(receiver), Number)
			("String", "fromCharCode") =>
				planned(
					|_| CharCodesMade({
						receiver,
						codes: LoweringBasics.stack_places(site, { base, count }),
					}),
					String,
				)
			# Refused by x86 alone (LoweringBasics.Limits): a number, whatever it
			# is given, which the analysis types as one.
			("Math", _) if analysis_number(site, name) =>
				Ok(LoweringBasics.falling([], after(Number)))
			("Math", "sin")
			| ("Math", "cos")
			| ("Math", "tan")
			| ("Math", "atan")
			| ("Math", "atan2")
			| ("Math", "exp") => {
				why = "node's last digits are V8's port of fdlibm's"
				LoweringBasics.refusal(site, "`Math.${name}` is not compiled yet: ${why}")
			}
			("Object", _) if count >= 1 and LoweringBasics.is_value_kind(
				LoweringBasics.kind_below(state, count - 1),
			) => {
				listed = match name {
					"keys" => 0
					"values" => 1
					_ => 2
				}
				planned(|_| ObjectListed({ receiver, object: argument(0), listed }), Array(Boxed))
			}
			_ => {
				given = LoweringBasics.count_text(count, "argument")
				LoweringBasics.refusal(site, "`${owner}.${name}` with ${given} is not compiled yet")
			}
		}
	}

	## The timers' builtins.
	timer_names : List(Str)
	timer_names = ["setTimeout", "setInterval", "clearTimeout", "clearInterval"]

	## A call of a timer's builtin: `setTimeout(f, ms)` and `setInterval(f,
	## ms)` give the timer, `clearTimeout(t)` and `clearInterval(t)` clear it;
	## the answer takes the builtin's place.
	timer_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
		name : Str,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	timer_items = |site, { state, count, name }| {
		base = state.stack_kinds.len() - count
		callee = LoweringBasics.stack_place(site.code, base - 1)
		argument = |at| LoweringBasics.stack_place(site.code, base + at)
		if !state.stack_kinds.take_last(count).all(LoweringBasics.is_value_kind) {
			return LoweringBasics.refusal(site, "`${name}` of a value that is not one")
		}
		match (name, count) {
			("setTimeout", 1) | ("setTimeout", 2) | ("setInterval", 1) | ("setInterval", 2) => {
				called = |_|
					builtin_plan_items(
						TimerSet({
							callee,
							function: argument(0),
							delay: if count == 2 {
								Given(argument(1))
							} else {
								Missing
							},
							repeated: if name == "setInterval" {
								1
							} else {
								0
							},
						}),
					)
				Ok(
					LoweringBasics.falling(
						LoweringBasics.site_items(site, called),
						LoweringBasics.with_top(
							LoweringBasics.without_top(state, count + 1),
							Value,
						),
					),
				)
			}
			("clearTimeout", _) | ("clearInterval", _) => {
				cleared = |_|
					builtin_plan_items(
						TimerCleared({
							callee,
							timer: if count == 0 {
								Err(NoTimer)
							} else {
								Ok(argument(0))
							},
						}),
					)
				Ok(
					LoweringBasics.falling(
						LoweringBasics.site_items(site, cleared),
						LoweringBasics.with_top(
							LoweringBasics.without_top(state, count + 1),
							Undefined,
						),
					),
				)
			}
			_ => {
				given = LoweringBasics.count_text(count, "argument")
				counted = "${given} (a timer's arguments past its delay)"
				LoweringBasics.refusal(site, "`${name}` with ${counted} is not compiled yet")
			}
		}
	}

	## The global conversions compiled with a scoped meaning
	## (NumberReading.roc's header): `Number`, `parseInt` and `isNaN`.
	conversion_names : List(Str)
	conversion_names = ["Number", "parseInt", "isNaN"]

	## A call of `Number`, `parseInt` or `isNaN`. A number's `Number` is
	## itself, and `isNaN` of an `Integer` is `false`; any other argument a
	## value may hold goes to NumberReading's routines, which stop at what
	## they don't compile. The answer takes the place of the function.
	conversion_call_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
		name : Str,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	conversion_call_items = |site, { state, count, name }| {
		depth = state.stack_kinds.len()
		callee = LoweringBasics.stack_place(site.code, depth - count - 1)
		argument = |index| LoweringBasics.stack_place(site.code, depth - count + index)
		kind_of = |index| LoweringBasics.kind_below(state, count - 1 - index)
		gone = LoweringBasics.without_top(state, count + 1)
		answered = |conversion, kind|
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| builtin_plan_items(Converted({ callee, conversion })),
					),
					LoweringBasics.with_top(gone, kind),
				),
			)
		refused = |what| LoweringBasics.refusal(site, "`${name}` ${what} is not compiled yet")
		phrase = |index| LoweringBasics.kind_phrase(kind_of(index))
		# A value of a kind the routines take: one with boxed bits that isn't
		# an array, an object or a function.
		is_scalar = |kind|
			match kind {
				Number | Boolean | Undefined | Null | String | Value => True
				_ => False
			}
		match (name, count) {
			("Number", 0) => answered(Zero, Number)
			("Number", 1) =>
				match kind_of(0) {
					Number => answered(Copied(argument(0)), Number)
					Integer(range) => answered(Copied(argument(0)), Integer(range))
					Boolean | Undefined | Null =>
						answered(
							Called({ routine: Runtime.to_number, argument: argument(0) }),
							Number,
						)
					String | Value =>
						answered(
							Called({
								routine: NumberReading.number_of_value,
								argument: argument(0),
							}),
							Number,
						)
					_ => refused("of ${phrase(0)}")
				}
			("isNaN", 1) =>
				match kind_of(0) {
					Integer(_) => answered(KnownFalse, Boolean)
					kind if is_scalar(kind) =>
						answered(
							Called({
								routine: NumberReading.not_a_number_test,
								argument: argument(0),
							}),
							Boolean,
						)
					_ => refused("of ${phrase(0)}")
				}
			("parseInt", 1) | ("parseInt", 2) => {
				match kind_of(0) {
					String | Value => {}
					_ => return refused("of ${phrase(0)}")
				}
				radix =
					if count == 1 {
						NoRadix
					} else {
						match kind_of(1) {
							Number | Undefined | Value => Radix(argument(1))
							Integer(_) => IntegerRadix(argument(1))
							_ => return refused("with a radix of ${phrase(1)}")
						}
					}
				answered(Parsed({ text: argument(0), radix }), Number)
			}
			_ => refused("with ${LoweringBasics.count_text(count, "argument")}")
		}
	}

	## The builtins that make errors with `new`.
	error_names : List(Str)
	error_names = ["Error", "TypeError", "RangeError", "ReferenceError", "SyntaxError"]

	## `new Error(message)` and its kin: an error made with the class's name
	## and the message, which takes the class's place.
	error_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
		name : Str,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	error_items = |site, { state, count, name }| {
		depth = state.stack_kinds.len()
		message =
			if count == 0 {
				NoMessage
			} else {
				given = LoweringBasics.stack_place(site.code, depth - 1)
				match LoweringBasics.kind_below(state, 0) {
					String => Text(given)
					kind if LoweringBasics.is_value_kind(kind) => Message(given)
					kind => return LoweringBasics.refusal(
						site,
						"an error's message of ${LoweringBasics.kind_phrase(kind)}",
					)
				}
			}
		made = |_|
			builtin_plan_items(
				ErrorMade({
					message,
					class_label: Runtime.error_name_label(name),
					made: LoweringBasics.stack_place(site.code, depth - count - 1),
				}),
			)
		Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(site, made),
				LoweringBasics.with_top(LoweringBasics.without_top(state, count + 1), Object),
			),
		)
	}

	## A Map's or a Set's `size` read in line, as `runtime_get_size` reads it,
	## when the value at `place` is a collection whose record's first word is
	## a Map's or a Set's; anything else (an object's own `size`, an
	## iterator's) takes `slow_items`, the slow way `way` names.
	collection_size_items : {
		place : X86.Mem,
		way : { slow : Str, done : Str },
		slow_items : List(Assembly.Statement),
	} -> List(Assembly.Statement)
	collection_size_items = |{ place, way, slow_items }| {
		slow_label = way.slow
		done_label = way.done
		[Emit.load(Rdi, place)]
			.concat(RuntimeBuilders.tag_load_items(Rdi))
			.concat([Emit.cmp_imm(Rcx, Boxing.collection_tag), Emit.jcc(Ne, slow_label)])
			.concat(RuntimeBuilders.unboxed_items(Rdi))
			.concat([
				Emit.load(Rcx, Emit.mem(Rdi, 0)),
				Emit.cmp_imm(Rcx, 2),
				Emit.jcc(Ae, slow_label),
				Emit.load(Rax, Emit.mem(Rdi, 8)),
				Instruction(Cvtsi2sd({ to: Xmm0, from: Rax })),
				Instruction(MovqFromXmm({ to: Rax, from: Xmm0 })),
				Emit.store(place, Rax),
				Emit.jmp(done_label),
				Emit.slow_mark(way),
			])
			.concat(slow_items)
			.append(Emit.mark(done_label))
	}
}

## The kind of what a string method of StringMethods' table gives.
string_method_kind : Str -> LoweringBasics.Kind
string_method_kind = |name|
	match name {
		"charCodeAt" => Number
		"split" => Array(Boxed)
		"startsWith" | "endsWith" => Boolean
		_ => String
	}

## `a.push(x)` of an array laid out raw, by its layout's `lowering`: the item
## stored in line when the length is below the capacity, else the layout's
## `pushed_label`, which grows the items first; the answer is the new length as a
## double, made only when it is read (`LoweringBasics.is_answer_dropped`).
## A loop that pushes keeps no array's facts (LoopInvariants'
## `keeps_facts_of`), so none is loaded again after the call.
raw_push_items :
	{
		layout : ItemLayouts.ItemLayout,
		receiver : X86.Mem,
		pushed : X86.Mem,
		pushed_kind : LoweringBasics.Kind,
		way : { slow : Str, done : Str },
		answer : [Made, Dropped],
	} -> List(Assembly.Statement)
raw_push_items = |
	{
		layout,
		receiver,
		pushed,
		pushed_kind,
		way,
		answer,
	},
| {
	lowering = RawArrays.lowering_of(layout)
	answered = match answer {
		Dropped => []
		Made => [
			Instruction(Cvtsi2sd({ to: Xmm0, from: Rcx })),
			Instruction(MovqFromXmm({ to: Rax, from: Xmm0 })),
			Emit.store(receiver, Rax),
		]
	}
	length_place = Emit.mem(Rdi, 0)
	in_line = [
		[
			Emit.load(Rcx, length_place),
			Emit.load(R8, Emit.mem(Rdi, 8)),
			Emit.cmp(Rcx, R8),
			Emit.jcc(Ae, way.slow),
			Emit.load(Rax, pushed),
		],
		(lowering.prepared)({ register: Rax, kind: pushed_kind }),
		[Emit.load(R8, Emit.mem(Rdi, 16))],
		(lowering.stored)(RawArrays.indexed_place(layout)),
		[Emit.plus_imm(Rcx, 1), Emit.store(length_place, Rcx)],
	].join()
	grown = [
		[
			Emit.jmp(way.done),
			Emit.slow_mark(way),
			Emit.load(Rsi, pushed),
		],
		(lowering.prepared)({ register: Rsi, kind: pushed_kind }),
		[Emit.call(lowering.pushed_label), Emit.mov(Rcx, Rax)],
	].join()
	[
		[Emit.load(Rdi, receiver)],
		RuntimeBuilders.unboxed_items(Rdi),
		in_line,
		answered,
		grown,
		answered,
		[Emit.mark(way.done)],
	].join()
}

## Whether `a.push(x)` on a receiver of this kind takes `fast_push_items`:
## an array (of any items, of numbers or of whole numbers), or a value that
## may be one.
is_pushed_in_line : LoweringBasics.Kind -> Bool
is_pushed_in_line = |kind|
	match kind {
		Array(Boxed) | Numbers | Integers(_) | Value => True
		_ => False
	}

## `a.push(x)` of one argument, its store in line when the guard holds: the
## receiver's tag is an array's (known already for an array's kinds) and its length
## is below its capacity. The element kind is kept true of the item first, as
## `runtime_push_item` keeps it (`HeapElementKinds.kind_kept_items`, which lowers it where
## the item doesn't fit), then the item is stored, the length stepped, and the
## answer is the new length as a double. Nothing is allocated, so no
## collection can come between; the store needs no more upkeep than an item
## written in line (IndexLowering's `item_write_items`). An array at its
## capacity takes `Runtime.push`, which grows it; an object (an instance with
## a `push` of its own) has its property named `push` called, through
## `Runtime.collection_method`'s property path; any other receiver takes
## `Runtime.push`, which stops as it always did.
fast_push_items : {
	receiver : X86.Mem,
	pushed : X86.Mem,
	array : [KnownArray, MaybeArray({ object_label : Str, name_label : Str })],
	stored : HeapElementKinds.ItemStored,
	item_label : Str,
	way : { slow : Str, done : Str },
} -> List(Assembly.Statement)
fast_push_items = |
	{
		receiver,
		pushed,
		array,
		stored,
		item_label,
		way,
	},
| {
	slow_label = way.slow
	done_label = way.done
	tag_tested = match array {
		KnownArray => []
		MaybeArray(_) =>
			RuntimeBuilders.tag_load_items(Rdi)
				.concat([Emit.cmp_imm(Rcx, Boxing.array_tag), Emit.jcc(Ne, slow_label)])
	}
	# An object, a `MaybeArray`'s other way: its tag tested on the slow way,
	# and its own `push` called.
	(object_tested, object_items) = match array {
		KnownArray => ([], [])
		MaybeArray({ object_label, name_label }) =>
			(
				[Emit.load(Rdi, receiver)]
					.concat(RuntimeBuilders.tag_load_items(Rdi))
					.concat([Emit.cmp_imm(Rcx, Boxing.object_tag), Emit.jcc(E, object_label)]),
				[Emit.mark(object_label)]
					.concat(LoweringBasics.arguments_array_items([pushed]))
					.concat([
						Emit.mov(Rdx, Rax),
						Emit.load(Rdi, receiver),
						Emit.address_of(Rsi, name_label),
						# The property path's method number: none of a Map's or
						# a Set's, so a receiver that is neither has its own
						# property called.
						Emit.imm(Rcx, BuiltinLowering.collection_methods.len().to_i64_wrap()),
						Emit.call(Runtime.collection_method),
						Emit.store(receiver, Rax),
						Emit.jmp(done_label),
					]),
			)
	}
	[Emit.load(Rdi, receiver)]
		.concat(tag_tested)
		.concat(RuntimeBuilders.unboxed_items(Rdi))
		.concat([
			Emit.load(Rcx, Emit.mem(Rdi, 0)),
			Emit.load(R8, Emit.mem(Rdi, 8)),
			Emit.cmp(Rcx, R8),
			Emit.jcc(Ae, slow_label),
			Emit.load(Rsi, pushed),
		])
		.concat(HeapElementKinds.kind_kept_items({ bits: Rsi, stored, label: item_label }))
		.concat([
			Emit.load(Rcx, Emit.mem(Rdi, 0)),
			Emit.load(R8, Emit.mem(Rdi, 16)),
			Emit.store(RuntimeBuilders.listed_item(Rcx), Rsi),
			Emit.plus_imm(Rcx, 1),
			Emit.store(Emit.mem(Rdi, 0), Rcx),
			Instruction(Cvtsi2sd({ to: Xmm0, from: Rcx })),
			Instruction(MovqFromXmm({ to: Rax, from: Xmm0 })),
			Emit.store(receiver, Rax),
			Emit.jmp(done_label),
			Emit.slow_mark(way),
		])
		.concat(object_tested)
		.concat([
			Emit.load(Rdi, receiver),
			Emit.load(Rsi, pushed),
			Emit.call(Runtime.push),
			Emit.store(receiver, Rax),
			Emit.jmp(done_label),
		])
		.concat(object_items)
		.append(Emit.mark(done_label))
}

## A call site's fast path of a Map's or a Set's method (`collection_fast_items`):
## the record's first word it holds for (a Map's 0, a Set's 1, or either),
## the routine its guard reaches, whether the call's answer is the
## routine's or the receiver itself (`set` and `add`), and whether the
## routine is passed the key and a value (`set`) or the key alone.
CollectionFast : {
	holds : [MapOnly, SetOnly, MapOrSet],
	routine : Str,
	answer : [Routine, Receiver],
	passes : [KeyAndValue, KeyOnly],
}

## The fast path of `name` called with `count` arguments: `get`, `has`,
## `delete` and `add` of one, `set` of two. Any other call takes the generic
## dispatch.
collection_fast_path : Str, U64 -> Try(CollectionFast, [NoFastPath])
collection_fast_path = |name, count|
	match (name, count) {
		("get", 1) => Ok({
			holds: MapOnly,
			routine: Runtime.collection_get,
			answer: Routine,
			passes: KeyOnly,
		})
		("has", 1) => Ok({
			holds: MapOrSet,
			routine: Runtime.collection_has,
			answer: Routine,
			passes: KeyOnly,
		})
		("delete", 1) => Ok({
			holds: MapOrSet,
			routine: Runtime.collection_delete,
			answer: Routine,
			passes: KeyOnly,
		})
		("set", 2) => Ok({
			holds: MapOnly,
			routine: Runtime.collection_put,
			answer: Receiver,
			passes: KeyAndValue,
		})
		("add", 1) => Ok({
			holds: SetOnly,
			routine: Runtime.collection_put,
			answer: Receiver,
			passes: KeyOnly,
		})
		_ => Err(NoFastPath)
	}

## A Map's or a Set's method called at a site with the routine itself, the
## key in `rsi` and a value in `rdx`, no array of arguments and no lookup by
## name, when the guard in line holds: the receiver's tag is a collection's
## and its record's first word is what the method needs. Anything else (an
## object with a method of that name, an iterator, a Set's `get`) takes
## `slow_items`, the generic dispatch, which answers or stops as it always
## did.
collection_fast_items :
	{
		fast : CollectionFast,
		receiver : X86.Mem,
		key : X86.Mem,
		mapped : Try(X86.Mem, [NoValue]),
		way : { slow : Str, done : Str },
		slow_items : List(Assembly.Statement),
	} -> List(Assembly.Statement)
collection_fast_items = |
	{
		fast,
		receiver,
		key,
		mapped,
		way,
		slow_items,
	},
| {
	slow_label = way.slow
	done_label = way.done
	held = match fast.holds {
		MapOnly => [Emit.test(Rcx, Rcx), Emit.jcc(Ne, slow_label)]
		SetOnly => [Emit.cmp_imm(Rcx, 1), Emit.jcc(Ne, slow_label)]
		MapOrSet => [Emit.cmp_imm(Rcx, 2), Emit.jcc(Ae, slow_label)]
	}
	value = match mapped {
		Ok(place) => [Emit.load(Rdx, place)]
		Err(NoValue) => []
	}
	answered = match fast.answer {
		Routine => [Emit.store(receiver, Rax)]
		Receiver => []
	}
	[Emit.load(Rdi, receiver)]
		.concat(RuntimeBuilders.tag_load_items(Rdi))
		.concat([Emit.cmp_imm(Rcx, Boxing.collection_tag), Emit.jcc(Ne, slow_label)])
		.concat(RuntimeBuilders.unboxed_items(Rdi))
		.append(Emit.load(Rcx, Emit.mem(Rdi, 0)))
		.concat(held)
		.append(Emit.load(Rsi, key))
		.concat(value)
		.append(Emit.call(fast.routine))
		.concat(answered)
		.append(Emit.jmp(done_label))
		.append(Emit.slow_mark(way))
		.concat(slow_items)
		.append(Emit.mark(done_label))
}

## Whether a call of `Math.<name>` is one x86 refuses and the analysis,
## under `AnalysisLimits`, types as a number (LoweringBasics.Limits).
analysis_number : LoweringBasics.Site, Str -> Bool
analysis_number = |site, name|
	site.context.limits == AnalysisLimits and [
		"random",
		"sin",
		"cos",
		"tan",
		"atan",
		"atan2",
		"exp",
	].contains(name)

## What this module's lowerings decided to emit for a builtin: a
## `console.log`, a constant, a throw, or a builtin's method or function
## called.
BuiltinPlan : [
	## `console.log` of `arguments`, a space between and a newline after:
	## the first checked for a format directive at `format` when it may be
	## a format string, each number printed and each other value written.
	Logged(
		{
			format : Try(X86.Mem, [Unchecked]),
			arguments : List([Printed(X86.Mem), Written(X86.Mem)]),
		},
	),

	## A double's `bits` stored at `to`: `NaN`, `Infinity`, `Math.PI` and
	## their kin.
	ConstantStored({ bits : U64, to : X86.Mem }),

	## A new error of the class at `class_label` with the message at
	## `message_label`, thrown.
	ErrorThrown({ class_label : Str, message_label : Str }),

	## `s += e` by `runtime_add`, `e` at `top`: the sum stored in the slot
	## and in `top`.
	SlotAdded({ slot : U64, top : X86.Mem }),

	## A string method of StringMethods' table called with its first two
	## arguments in registers and their `count`, by its routine (`Direct`)
	## on a known string, or by `runtime_string_method` (`Dispatched`) on a
	## value, which is given the name's text and the method's number; the
	## answer at `receiver`.
	StringMethodCalled(
		{
			receiver : X86.Mem,
			first : Argument,
			second : Argument,
			count : I64,
			way : [Direct(Str), Dispatched({ name_label : Str, number : I64 })],
		},
	),

	## A string method of StringMethods' table called on a value with more
	## than two arguments, those at `arguments` in an array, by
	## `runtime_string_method_listed`; the answer at `receiver`.
	StringMethodListed(
		{
			arguments : List(X86.Mem),
			receiver : X86.Mem,
			name_label : Str,
			number : I64,
		},
	),

	## A known string's `concat`: each of `pieces` added to the string at
	## `receiver` as `+` adds, in turn.
	StringConcatenated({ receiver : X86.Mem, pieces : List(X86.Mem) }),

	## `take(k)` of the receiver at `receiver`, `k` at `argument`, by its tag
	## as the program runs (`took_items`): an `IntegerKey` boxed first, a
	## Map's `get` held at `held` while `delete` runs.
	Took(
		{
			receiver : X86.Mem,
			argument : X86.Mem,
			held : X86.Mem,
			key : [IntegerKey, ValueKey],
			array_label : Str,
			map_label : Str,
			other_label : Str,
			done_label : Str,
		},
	),

	## `a.push(x)` of an array laid out raw in `layout` (`raw_push_items`),
	## its slow way `way`; the new length `Made` the answer unless it is
	## `Dropped` unread.
	RawPushed(
		{
			layout : ItemLayouts.ItemLayout,
			receiver : X86.Mem,
			pushed : X86.Mem,
			pushed_kind : LoweringBasics.Kind,
			way : { slow : Str, done : Str },
			answer : [Made, Dropped],
		},
	),

	## `a.push(x)` of one item in line (`fast_push_items`): a `KnownArray`'s,
	## or a `MaybeArray`'s, whose tag is tested and which, as an object, has
	## its own `push` called; the item kept as `stored`.
	FastPushed(
		{
			receiver : X86.Mem,
			pushed : X86.Mem,
			array : [KnownArray, MaybeArray({ object_label : Str, name_label : Str })],
			stored : HeapElementKinds.ItemStored,
			item_label : Str,
			way : { slow : Str, done : Str },
		},
	),

	## An array's `push` of each of `pushed` in turn by `runtime_push`, the
	## last length the answer.
	Pushed({ receiver : X86.Mem, pushed : List(X86.Mem) }),

	## An array's `pop`, the item at the receiver's place.
	Popped(X86.Mem),

	## `map`, `filter` or `forEach` of the function at `function`, by
	## `routine`.
	Walked(
		{
			receiver : X86.Mem,
			function : X86.Mem,
			routine : Str,
		},
	),

	## A method by its runtime `routine` (`reduce`'s or `slice`'s), its
	## arguments (two at most) each `loaded` into its register, and their
	## count in `rcx`.
	RoutineCalled(
		{
			receiver : X86.Mem,
			loaded : List((X86.Register, X86.Mem)),
			routine : Str,
		},
	),

	## `join`, of the `boxed` copy first for an array laid out raw, by a
	## `Comma` or the string at `Separator`'s place.
	Joined(
		{
			receiver : X86.Mem,
			boxed : Try(Str, [NotRaw]),
			separator : [Comma, Separator(X86.Mem)],
		},
	),

	## `some`, `every`, `find` or `findIndex` of the function at `function`,
	## by `runtime_search` and its number `searched`.
	Searched(
		{
			receiver : X86.Mem,
			function : X86.Mem,
			searched : I64,
		},
	),

	## `indexOf` (`sought` 0) or `includes` (1) of `target`, `from` a start
	## when one is given, the count of its arguments in `rcx`.
	IndexSought(
		{
			receiver : X86.Mem,
			target : X86.Mem,
			from : Try(X86.Mem, [NoStart]),
			sought : I64,
		},
	),

	## An array's `concat`: the receiver checked an array and copied, then
	## each of `added` added.
	ArrayConcatenated({ receiver : X86.Mem, added : List(X86.Mem) }),

	## `reverse`, or `sort` by the comparer given or `undefined`.
	Reordered({ receiver : X86.Mem, order : [Reversed, Sorted(Argument)] }),

	## A Map's or a Set's method, or an iterator's, by
	## `runtime_collection_method` with the arguments at `arguments` in an
	## array, the name's text and the method's `number`; behind the guard
	## of its `fast` way when it has one (`collection_fast_items`).
	CollectionCalled(
		{
			receiver : X86.Mem,
			arguments : List(X86.Mem),
			name_label : Str,
			number : I64,
			fast : Try(CollectionFastCall, [NoFastPath]),
		},
	),

	## `splice` of the arguments at `arguments`, in an array.
	Spliced({ receiver : X86.Mem, arguments : List(X86.Mem) }),

	## `shift`: `splice(0, 1)`'s item.
	Shifted(X86.Mem),

	## `unshift`: `splice(0, 0, ...items)`, then the length.
	Unshifted({ receiver : X86.Mem, prepended : List(X86.Mem) }),

	## `lastIndexOf` of `target`.
	LastIndexSought({ receiver : X86.Mem, target : X86.Mem }),

	## `fill` of the value at `filled_with` over the whole array.
	Filled({ receiver : X86.Mem, filled_with : X86.Mem }),

	## A number's `toString`, in `radix` when one is given: the number's
	## text or its digits in that radix, a string, in the receiver's place.
	NumberTexted({ receiver : CheckedNumber, radix : [Given(CheckedNumber), Missing] }),

	## The program's arguments, an array made once (Runtime's
	## `program_arguments`), at a place.
	ArgumentsRead(X86.Mem),

	## `Math.floor` of an `Integer` and its kin: the argument copied.
	IntegerKept({ from : X86.Mem, to : X86.Mem }),

	## `Math.max` or `Math.min`: `start`, then each of `numbers` taken by
	## `routine`.
	ExtremeTaken(
		{
			receiver : X86.Mem,
			start : U64,
			numbers : List(CheckedNumber),
			routine : Str,
		},
	),

	## `Math.pow` of `base` and `power`, as `**`.
	Powered(
		{
			receiver : X86.Mem,
			base : CheckedNumber,
			power : CheckedNumber,
		},
	),

	## `Math.fround`: the number rounded to the nearest single, in line.
	Frounded({ receiver : X86.Mem, number : CheckedNumber }),

	## A `Math` function of one number by its `routine`.
	MathCalled(
		{
			receiver : X86.Mem,
			number : CheckedNumber,
			routine : Str,
		},
	),

	## `Array.isArray` of the value `tested`: `false` with no argument.
	ArrayTested({ receiver : X86.Mem, tested : Try(X86.Mem, [NoArgument]) }),

	## `Array.of` the arguments at `arguments`.
	ArrayMade({ receiver : X86.Mem, arguments : List(X86.Mem) }),

	## `Array.from` of `source`, mapped by `mapper`.
	ArrayFrom(
		{
			receiver : X86.Mem,
			source : X86.Mem,
			mapper : Argument,
		},
	),

	## `Date.now()`: the milliseconds since the epoch, at the place.
	TimeRead(X86.Mem),

	## `String.fromCharCode` of the arguments at `codes`.
	CharCodesMade({ receiver : X86.Mem, codes : List(X86.Mem) }),

	## `Object.keys` (`listed` 0), `values` (1) or `entries` (2) of `object`.
	ObjectListed(
		{
			receiver : X86.Mem,
			object : X86.Mem,
			listed : I64,
		},
	),

	## `setTimeout` or `setInterval` (`repeated` 1) of `function` after
	## `delay`, the timer at `callee`.
	TimerSet(
		{
			callee : X86.Mem,
			function : X86.Mem,
			delay : Argument,
			repeated : I64,
		},
	),

	## `clearTimeout` or `clearInterval` of `timer`, if given; `undefined` at
	## `callee`.
	TimerCleared({ callee : X86.Mem, timer : Try(X86.Mem, [NoTimer]) }),

	## `Number`, `isNaN` or `parseInt` by `conversion`, the answer at `callee`.
	Converted({ callee : X86.Mem, conversion : Conversion }),

	## `new Error(message)` and its kin: an error of the class at
	## `class_label` and the `message`, at `made`: none (`NoMessage`, the
	## empty text), a value known a string (`Text`, its text's address
	## untagged), or any other value (`Message`, made a message's text by
	## `runtime_error_message`).
	ErrorMade(
		{
			message : [NoMessage, Text(X86.Mem), Message(X86.Mem)],
			class_label : Str,
			made : X86.Mem,
		},
	),
]

## How a global conversion's answer is made in `rax`.
Conversion : [
	## `Number()`: 0.
	Zero,

	## A number's `Number`: itself.
	Copied(X86.Mem),

	## A value's by NumberReading's or Runtime's `routine`.
	Called({ routine : Str, argument : X86.Mem }),

	## `isNaN` of an `Integer`: `false`.
	KnownFalse,

	## `parseInt` of `text`, by a radix not given, a value's, or an
	## `Integer`'s made a double.
	Parsed({ text : X86.Mem, radix : [NoRadix, Radix(X86.Mem), IntegerRadix(X86.Mem)] }),
]

## A static function's argument of `kind` at `place`, checked a number
## (`number_items`).
CheckedNumber : { kind : LoweringBasics.Kind, place : X86.Mem }

## A checked number's statements: its check, then its load into `register`.
number_items : X86.Register, CheckedNumber -> List(Assembly.Statement)
number_items = |register, number|
	LoweringBasics.number_check_items(number).append(Emit.load(register, number.place))

## A collection method's fast way at a site: its path, the key it passes,
## the value a `set` maps the key to (`mapped`), and its slow way's labels.
CollectionFastCall : {
	fast : CollectionFast,
	key : X86.Mem,
	mapped : Try(X86.Mem, [NoValue]),
	way : { slow : Str, done : Str },
}

## An argument a call passes in a register: one given at its place, or
## one missing, `undefined`.
Argument : [Given(X86.Mem), Missing]

## An argument loaded into `register`: `undefined` when it is missing.
argument_item : X86.Register, Argument -> Assembly.Statement
argument_item = |register, argument|
	match argument {
		Given(place) => Emit.load(register, place)
		Missing => Emit.imm(register, Boxing.undefined_bits)
	}

## Whether a kind is a number's: a double's or an `Integer`'s.
is_number_kind : LoweringBasics.Kind -> Bool
is_number_kind = |kind|
	match kind {
		Number | Integer(_) => True
		_ => False
	}

## The statements that carry out a builtin plan at a site.
builtin_plan_items : BuiltinPlan -> List(Assembly.Statement)
builtin_plan_items = |plan|
	match plan {
		Logged({ format, arguments }) => {
			checked = match format {
				Ok(first) => [Emit.load(Rdi, first), Emit.call(Runtime.format_check)]
				Err(Unchecked) => []
			}
			var $items = checked
			for (argument, at) in arguments.map_with_index(|argument, at| (argument, at)) {
				if at > 0 {
					$items = $items.concat(Runtime.text_items(Space))
				}
				written = match argument {
					Printed(place) => [Emit.load(Rax, place), Emit.call(Runtime.print_number)]
					Written(place) => [Emit.load(Rdi, place), Emit.call(Runtime.write_value)]
				}
				$items = $items.concat(written)
			}
			$items.concat(Runtime.text_items(Newline))
		}
		ConstantStored(constant) => LoweringBasics.constant_items(constant)
		ErrorThrown({ class_label, message_label }) => [
			Emit.address_of(Rsi, message_label),
			Emit.address_of(Rdi, class_label),
			Emit.call(Runtime.new_error),
			Emit.jmp(Runtime.throw),
		]
		SlotAdded({ slot, top }) => [
			Emit.load(Rdi, LoweringBasics.slot_place(slot)),
			Emit.load(Rsi, top),
			Emit.call(Runtime.add),
			Emit.store(LoweringBasics.slot_place(slot), Rax),
			Emit.store(top, Rax),
		]
		StringMethodCalled({ receiver, first, second, count, way }) => {
			called = match way {
				Direct(routine) => [Emit.call(routine)]
				Dispatched({ name_label, number }) => [
					Emit.address_of(R8, name_label),
					Emit.imm(R9, number),
					Emit.call(StringMethods.method_dispatch),
				]
			}
			[
				[
					Emit.load(Rdi, receiver),
					argument_item(Rsi, first),
					argument_item(Rdx, second),
					Emit.imm(Rcx, count),
				],
				called,
				[Emit.store(receiver, Rax)],
			].join()
		}
		StringMethodListed({ arguments, receiver, name_label, number }) =>
			LoweringBasics.arguments_array_items(arguments)
				.concat([
					Emit.mov(Rdx, Rax),
					Emit.load(Rdi, receiver),
					Emit.address_of(Rsi, name_label),
					Emit.imm(Rcx, number),
					Emit.call(StringMethods.listed_dispatch),
					Emit.store(receiver, Rax),
				])
		ArgumentsRead(top) => [Emit.call(Runtime.program_arguments), Emit.store(top, Rax)]
		IntegerKept(copied) => LoweringBasics.copy_items(copied)
		ExtremeTaken({ receiver, start, numbers, routine }) =>
			LoweringBasics.constant_items({ bits: start, to: receiver })
				.concat(
					numbers.join_map(
						|number|
							number_items(Rsi, number).concat([
								Emit.load(Rdi, receiver),
								Emit.call(routine),
								Emit.store(receiver, Rax),
							]),
					),
				)
		Powered({ receiver, base, power }) =>
			number_items(Rdi, base)
				.concat(number_items(Rsi, power))
				.concat([Emit.call(Runtime.power), Emit.store(receiver, Rax)])
		Frounded({ receiver, number }) =>
			[
				number_items(Rax, number),
				[Emit.to_xmm(Xmm0, Rax)],
				Emit.single_rounded(Xmm0),
				[Instruction(MovqFromXmm({ to: Rax, from: Xmm0 })), Emit.store(receiver, Rax)],
			].join()
		MathCalled({ receiver, number, routine }) =>
			number_items(Rdi, number).concat([Emit.call(routine), Emit.store(receiver, Rax)])
		ArrayTested({ receiver, tested }) => {
			answered = match tested {
				Err(NoArgument) => [Emit.imm(Rax, Boxing.false_bits)]
				Ok(place) =>
					[
						Emit.load(Rax, place),
						Emit.shr(Rax, Boxing.tag_shift),
						# A tag no routine knows stops, never answers false.
						Emit.cmp_imm(Rax, Boxing.last_tag),
						Emit.jcc(A, Runtime.unknown_tag_stop),
						Emit.cmp_imm(Rax, Boxing.array_tag),
						Instruction(Setcc({ condition: E, to: Al })),
					].concat(LoweringBasics.boolean_items)
			}
			answered.append(Emit.store(receiver, Rax))
		}
		ArrayMade({ receiver, arguments }) =>
			LoweringBasics.arguments_array_items(arguments).append(Emit.store(receiver, Rax))
		ArrayFrom({ receiver, source, mapper }) => [
			Emit.load(Rdi, source),
			argument_item(Rsi, mapper),
			Emit.call(Runtime.array_from),
			Emit.store(receiver, Rax),
		]
		TimeRead(receiver) => [Emit.call(Runtime.date_now), Emit.store(receiver, Rax)]
		CharCodesMade({ receiver, codes }) =>
			LoweringBasics.arguments_array_items(codes)
				.concat([
					Emit.mov(Rdi, Rax),
					Emit.call(Runtime.from_char_codes),
					Emit.store(receiver, Rax),
				])
		ObjectListed({ receiver, object, listed }) => [
			Emit.load(Rdi, object),
			Emit.imm(Rsi, listed),
			Emit.call(Runtime.object_listing),
			Emit.store(receiver, Rax),
		]
		TimerSet({ callee, function, delay, repeated }) => [
			Emit.load(Rdi, function),
			argument_item(Rsi, delay),
			Emit.imm(Rdx, repeated),
			Emit.call(Runtime.set_timer),
			Emit.store(callee, Rax),
		]
		TimerCleared({ callee, timer }) => {
			cleared = match timer {
				Ok(place) => [Emit.load(Rdi, place), Emit.call(Runtime.clear_timer)]
				Err(NoTimer) => []
			}
			cleared.concat(
				LoweringBasics.constant_items({
					bits: Boxing.undefined_bits.to_u64_wrap(),
					to: callee,
				}),
			)
		}
		Converted({ callee, conversion }) => {
			converted = match conversion {
				Zero => [Emit.zero(Rax)]
				Copied(place) => [Emit.load(Rax, place)]
				Called({ routine, argument }) => [Emit.load(Rdi, argument), Emit.call(routine)]
				KnownFalse => [Emit.imm(Rax, Boxing.false_bits)]
				Parsed({ text, radix }) => {
					radixed = match radix {
						NoRadix => [Emit.imm(Rsi, Boxing.undefined_bits)]
						Radix(place) => [Emit.load(Rsi, place)]
						IntegerRadix(place) => [
							Emit.load(Rax, place),
							Instruction(Cvtsi2sd({ to: Xmm0, from: Rax })),
							Instruction(MovqFromXmm({ to: Rsi, from: Xmm0 })),
						]
					}
					[
						[Emit.load(Rdi, text)],
						radixed,
						[Emit.call(NumberReading.parse_integer)],
					].join()
				}
			}
			converted.append(Emit.store(callee, Rax))
		}
		ErrorMade({ message, class_label, made }) => {
			messaged = match message {
				NoMessage => [Emit.address_of(Rsi, "runtime_text_empty")]
				Text(place) => [
					Emit.load(Rsi, place),
					Emit.shl(Rsi, 16),
					Emit.shr(Rsi, 16),
				]
				Message(place) => [
					Emit.load(Rdi, place),
					Emit.call(Runtime.error_message),
					Emit.mov(Rsi, Rax),
				]
			}
			messaged.concat([
				Emit.address_of(Rdi, class_label),
				Emit.call(Runtime.new_error),
				Emit.store(made, Rax),
			])
		}
		Took(took) => took_items(took)
		RawPushed(raw) => raw_push_items(raw)
		FastPushed(fast) => fast_push_items(fast)
		Pushed({ receiver, pushed }) =>
			pushed
				.join_map(
					|item| [
						Emit.load(Rdi, receiver),
						Emit.load(Rsi, item),
						Emit.call(Runtime.push),
					],
				)
				.append(Emit.store(receiver, Rax))
		Popped(receiver) => [
			Emit.load(Rdi, receiver),
			Emit.call(Runtime.pop),
			Emit.store(receiver, Rax),
		]
		Walked({ receiver, function, routine }) => [
			Emit.load(Rdi, receiver),
			Emit.load(Rsi, function),
			Emit.call(routine),
			Emit.store(receiver, Rax),
		]
		RoutineCalled({ receiver, loaded, routine }) =>
			[
				[Emit.load(Rdi, receiver)],
				loaded.map(|(register, place)| Emit.load(register, place)),
				[
					Emit.imm(Rcx, loaded.len().to_i64_wrap()),
					Emit.call(routine),
					Emit.store(receiver, Rax),
				],
			].join()
		Joined({ receiver, boxed, separator }) => {
			copied = match boxed {
				Ok(boxed_label) => [
					Emit.load(Rdi, receiver),
					Emit.call(boxed_label),
					Emit.store(receiver, Rax),
				]
				Err(NotRaw) => []
			}
			separated = match separator {
				Comma => [Emit.address_of(Rsi, Runtime.comma_text)]
				Separator(place) => [
					Emit.load(Rsi, place),
					Emit.shl(Rsi, 16),
					Emit.shr(Rsi, 16),
				]
			}
			[
				copied,
				[Emit.load(Rdi, receiver)],
				separated,
				[Emit.call(Runtime.join), Emit.store(receiver, Rax)],
			].join()
		}
		Searched({ receiver, function, searched }) => [
			Emit.load(Rdi, receiver),
			Emit.load(Rsi, function),
			Emit.imm(Rdx, searched),
			Emit.call(Runtime.search),
			Emit.store(receiver, Rax),
		]
		IndexSought({ receiver, target, from, sought }) => {
			(started, count) = match from {
				Ok(start) => ([Emit.load(Rdx, start)], 2)
				Err(NoStart) => ([], 1)
			}
			[Emit.load(Rdi, receiver), Emit.load(Rsi, target)]
				.concat(started)
				.concat([
					Emit.imm(Rcx, count),
					Emit.imm(R8, sought),
					Emit.call(Runtime.index_of),
					Emit.store(receiver, Rax),
				])
		}
		ArrayConcatenated({ receiver, added }) =>
			[Emit.load(Rdi, receiver)]
				.concat(RuntimeBuilders.array_check_items)
				.concat([
					Emit.zero(Rcx),
					Emit.call(Runtime.slice),
					Emit.store(receiver, Rax),
				])
				.concat(
					added.join_map(
						|item| [
							Emit.load(Rdi, receiver),
							Emit.shl(Rdi, 16),
							Emit.shr(Rdi, 16),
							Emit.load(Rsi, item),
							Emit.call(Runtime.concat_item),
						],
					),
				)
		Reordered({ receiver, order }) => {
			ordered = match order {
				Reversed => [Emit.call(Runtime.reverse)]
				Sorted(comparer) => [argument_item(Rsi, comparer), Emit.call(Runtime.sort)]
			}
			[Emit.load(Rdi, receiver)]
				.concat(ordered)
				.append(Emit.store(receiver, Rax))
		}
		CollectionCalled({ receiver, arguments, name_label, number, fast }) => {
			slow_items =
				LoweringBasics.arguments_array_items(arguments)
					.concat([
						Emit.mov(Rdx, Rax),
						Emit.load(Rdi, receiver),
						Emit.address_of(Rsi, name_label),
						Emit.imm(Rcx, number),
						Emit.call(Runtime.collection_method),
						Emit.store(receiver, Rax),
					])
			match fast {
				Ok({ fast: path, key, mapped, way }) =>
					collection_fast_items({
						fast: path,
						receiver,
						key,
						mapped,
						way,
						slow_items,
					})
				Err(NoFastPath) => slow_items
			}
		}
		Spliced({ receiver, arguments }) =>
			LoweringBasics.arguments_array_items(arguments)
				.concat([
					Emit.mov(Rsi, Rax),
					Emit.load(Rdi, receiver),
					Emit.call(Runtime.splice),
					Emit.store(receiver, Rax),
				])
		Shifted(receiver) => [
			Emit.imm(Rdi, 2),
			Emit.call(Runtime.new_array),
			Emit.zero(Rcx),
			Emit.store(Emit.mem(Rdx, 0), Rcx),
			Emit.imm(Rcx, 0x3FF0000000000000),
			Emit.store(Emit.mem(Rdx, 8), Rcx),
			Emit.mov(Rsi, Rax),
			Emit.load(Rdi, receiver),
			Emit.call(Runtime.splice),
			Emit.mov(Rdi, Rax),
			Emit.zero(Rsi),
			Emit.call(Runtime.get_index),
			Emit.store(receiver, Rax),
		]
		Unshifted({ receiver, prepended }) => {
			var $filled = [
				Emit.imm(Rdi, (prepended.len() + 2).to_i64_wrap()),
				Emit.call(Runtime.new_array),
				Emit.zero(Rcx),
				Emit.store(Emit.mem(Rdx, 0), Rcx),
				Emit.store(Emit.mem(Rdx, 8), Rcx),
			]
			for (item, at) in prepended.map_with_index(|item, at| (item, at)) {
				$filled = $filled.concat([
					Emit.load(Rcx, item),
					Emit.store(Emit.mem(Rdx, (16 + 8 * at).to_i64_wrap()), Rcx),
				])
			}
			$filled.concat([
				Emit.mov(Rsi, Rax),
				Emit.load(Rdi, receiver),
				Emit.call(Runtime.splice),
				Emit.load(Rdi, receiver),
				Emit.shl(Rdi, 16),
				Emit.shr(Rdi, 16),
				Emit.load(Rax, Emit.mem(Rdi, 0)),
				Instruction(Cvtsi2sd({ to: Xmm0, from: Rax })),
				Instruction(MovqFromXmm({ to: Rax, from: Xmm0 })),
				Emit.store(receiver, Rax),
			])
		}
		LastIndexSought({ receiver, target }) => [
			Emit.load(Rdi, receiver),
			Emit.load(Rsi, target),
			Emit.call(Runtime.last_index_of),
			Emit.store(receiver, Rax),
		]
		Filled({ receiver, filled_with }) => [
			Emit.load(Rdi, receiver),
			Emit.load(Rsi, filled_with),
			Emit.call(Runtime.fill),
			Emit.store(receiver, Rax),
		]
		# An `Integer` made the double it is first, in its place.
		NumberTexted({ receiver, radix }) => {
			as_double = |number|
				if LoweringBasics.is_integer(number.kind) {
					LoweringBasics.integer_converted_items(number.place)
				} else {
					[]
				}
			radix_items = match radix {
				Given(given) => as_double(given).append(Emit.load(Rsi, given.place))
				Missing => [Emit.imm(Rsi, Boxing.undefined_bits)]
			}
			[
				as_double(receiver),
				radix_items,
				[Emit.load(Rax, receiver.place), Emit.call(Runtime.radix_text)],
				RuntimeBuilders.boxed_string_items,
				[Emit.store(receiver.place, Rax)],
			]
				.join()
		}
		StringConcatenated({ receiver, pieces }) =>
			pieces.join_map(
				|piece| [
					Emit.load(Rdi, receiver),
					Emit.load(Rsi, piece),
					Emit.call(Runtime.add),
					Emit.store(receiver, Rax),
				],
			)
	}

## `take(k)`'s statements (BuiltinLowering.take_items): the receiver's tag
## tested, then an Array's `splice(k, 1)[0]`, a Map's `get(k)` then
## `delete(k)`, or the Error thrown.
took_items :
	{
		receiver : X86.Mem,
		argument : X86.Mem,
		held : X86.Mem,
		key : [IntegerKey, ValueKey],
		array_label : Str,
		map_label : Str,
		other_label : Str,
		done_label : Str,
	} -> List(Assembly.Statement)
took_items = |
	{
		receiver,
		argument,
		held,
		key,
		array_label,
		map_label,
		other_label,
		done_label,
	},
| {
	# The key's bits as a value holds them, in its own place.
	keyed = match key {
		IntegerKey => [
			Emit.load(Rax, argument),
			Instruction(Cvtsi2sd({ to: Xmm0, from: Rax })),
			Instruction(MovqFromXmm({ to: Rax, from: Xmm0 })),
			Emit.store(argument, Rax),
		]
		ValueKey => []
	}
	loaded = [Emit.load(Rdi, receiver)]
	tested = RuntimeBuilders.tag_load_items(Rdi)
		.concat([
			Emit.cmp_imm(Rcx, Boxing.array_tag),
			Emit.jcc(E, array_label),
			Emit.cmp_imm(Rcx, Boxing.collection_tag),
			Emit.jcc(E, map_label),
			Emit.jmp(other_label),
		])
	dispatch = [loaded, tested].join()
	array_items = [
		Emit.mark(array_label),
		Emit.imm(Rdi, 2),
		Emit.call(Runtime.new_array),
		Emit.load(Rcx, argument),
		Emit.store(Emit.mem(Rdx, 0), Rcx),
		Emit.imm(Rcx, 0x3FF0000000000000),
		Emit.store(Emit.mem(Rdx, 8), Rcx),
		Emit.mov(Rsi, Rax),
		Emit.load(Rdi, receiver),
		Emit.call(Runtime.splice),
		Emit.mov(Rdi, Rax),
		Emit.zero(Rsi),
		Emit.call(Runtime.get_index),
		Emit.store(receiver, Rax),
		Emit.jmp(done_label),
	]
	unboxed_receiver = [Emit.load(Rdi, receiver)].concat(RuntimeBuilders.unboxed_items(Rdi))
	got = [
		# A Set's record starts 1; only a Map takes.
		Emit.load(Rcx, Emit.mem(Rdi, 0)),
		Emit.test(Rcx, Rcx),
		Emit.jcc(Ne, other_label),
		Emit.load(Rsi, argument),
		Emit.call(Runtime.collection_get),
		Emit.store(held, Rax),
	]
	deleted = [
		Emit.load(Rsi, argument),
		Emit.call(Runtime.collection_delete),
		Emit.load(Rax, held),
		Emit.store(receiver, Rax),
		Emit.jmp(done_label),
	]
	map_items = [
		[Emit.mark(map_label)],
		unboxed_receiver,
		got,
		unboxed_receiver,
		deleted,
	].join()
	other_items = [
		Emit.mark(other_label),
		Emit.address_of(Rdi, Runtime.error_name_label("Error")),
		Emit.address_of(Rsi, "runtime_text_take_other"),
		Emit.call(Runtime.new_error),
		Emit.jmp(Runtime.throw),
		Emit.mark(done_label),
	]
	[keyed, dispatch, array_items, map_items, other_items].join()
}
