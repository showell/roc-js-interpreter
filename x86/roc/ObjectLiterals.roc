## This module holds the object literals the x86-64 lowering builds in line:
## `{ x: a, y: b }` made by its `NewObject` and a `SetField` a key, each
## `SetField` a store of the key's text and the value straight into the
## entry its key takes, where `runtime_set_property` would compare the key
## with every entry already there, ask whether it is an array index and
## check the room.
##
## **A literal is built in line when its keys are known to be new and to be
## no index:** every key is distinct, none starts with a digit (an index key
## goes in among the entries in its order, Runtime's
## `runtime_set_property_index`) and none is `__proto__`. Then the general
## write would append each key in order, so the entry each key takes is its
## place among the keys, and the object is the one the general writes make:
## its count, its capacity (4 in the record, as `runtime_new_object` makes
## it, then 8, 16 and on, an entries block of their own, as
## `runtime_set_property` grows it), its entries in order and its table's
## two words 0. A literal of more than 4 keys has its entries block made at
## its `NewObject`, at the capacity its keys will need, in place of the
## blocks each doubling would have made and left; the 4 entries in the
## record are then left 0, where the general writes left a copy of the
## first 4, which nothing reads.
##
## **The object is valid between the stores:** each `SetField` writes its
## entry, then the count, so a collection in the value's code after it (an
## allocation, a call) finds the object holding the keys written so far,
## its count within its capacity, held in its stack place as before. A
## value that throws leaves the object half built and unreachable.
##
## **Which `SetField`s are a literal's** is read from the bytecode by the
## stack's depth: after its `NewObject` the object is on top, and a
## `SetField` is its own when one value lies above it. A literal whose code
## holds an instruction whose effect on the stack isn't known here (a jump,
## a spread, a closure) takes the general writes, every key of it.
import js.Bytecode
import js.Compile
import js.Parser
import Assembly
import Emit
import Heap
import RuntimeBuilders
import X86

ObjectLiterals :: [].{

	## How the literal whose `NewObject` is at `at` is built: in line, with
	## its count of keys, or by the general writes.
	plan_at : List(Bytecode.Op), U64 -> [InLine(U64), General]
	plan_at = |instructions, at|
		match literal_from(instructions, at) {
			Ok(literal) if is_in_line(literal.keys) => InLine(literal.keys.len())
			_ => General
		}

	## A key the general write appends as it is: not starting with a digit (an
	## index key's test reads it, and `{ 0: a }` is one) and not `__proto__`,
	## which sets an object's prototype. ScalarSites replaces only a literal
	## whose keys are each plain.
	is_plain_key : Str -> Bool
	is_plain_key = |key| {
		first = key.to_utf8().first() ?? 0
		key != "__proto__" and (first < '0' or first > '9')
	}

	## The entry the `SetField` at `at` writes, its place and its literal's
	## count of keys, when its literal is built in line; `General` when it is
	## not.
	entry_at : List(Bytecode.Op), U64 -> [Entry({ place : U64, count : U64 }), General]
	entry_at = |instructions, at| {
		var $from = at
		while $from > 0 {
			$from = $from - 1
			match instructions.get($from) {
				Ok(NewObject) =>
					match literal_from(instructions, $from) {
						Ok(literal) =>
							match literal.sets.find_first_index(|set| set == at) {
								Ok(place) =>
									return if is_in_line(literal.keys) {
										Entry({ place, count: literal.keys.len() })
									} else {
										General
									}
								# A literal inside this one's value, ended before it.
								Err(_) => {}
							}
						Err(Unknown) => return General
					}
				_ => {}
			}
		}
		General
	}

	## The statements after `runtime_new_object` of a literal of `count`
	## keys, its boxed object at `place`: for more than 4, its entries block
	## made at the capacity the general writes would end at, and the record
	## pointed at it. They change `rax`, `rcx` and `rdi`, and may collect.
	made_items : { count : U64, place : X86.Mem } -> List(Assembly.Statement)
	made_items = |{ count, place }|
		if count <= record_entries {
			[]
		} else {
			room = capacity_for(count).to_i64_wrap()
			[
				Emit.imm(Rdi, 16 * room),
				Emit.call(Heap.allocate(Entries)),
				Emit.load(Rdi, place),
			]
				.concat(RuntimeBuilders.unboxed_items(Rdi))
				.concat([
					Emit.store(Emit.mem(Rdi, 16), Rax),
					Emit.imm(Rcx, room),
					Emit.store(Emit.mem(Rdi, 8), Rcx),
				])
		}

	## The statements of a literal's `SetField` built in line: the key's text
	## at `key_label` and the value at `value_place` stored in the entry `place` of
	## the object at `object`, then its count made `place` + 1. They change
	## `rcx`, `rdx`, `rsi` and `rdi`.
	stored_items : {
		written : { place : U64, count : U64 },
		object : X86.Mem,
		value_place : X86.Mem,
		key_label : Str,
	} -> List(Assembly.Statement)
	stored_items = |{ written, object, value_place, key_label }| {
		# The record's own entries, or the entries block made at `NewObject`.
		(base, start, opened) =
			if written.count <= record_entries {
				(Rdi, record_bytes, [])
			} else {
				(
					Rcx,
					0,
					[Emit.load(Rcx, Emit.mem(Rdi, 16))],
				)
			}
		key_place = start + 16 * written.place.to_i64_wrap()
		[Emit.load(Rdi, object)]
			.concat(RuntimeBuilders.unboxed_items(Rdi))
			.concat(opened)
			.concat([
				Emit.address_of(Rsi, key_label),
				Emit.store(Emit.mem(base, key_place), Rsi),
				Emit.load(Rdx, value_place),
				Emit.store(Emit.mem(base, key_place + 8), Rdx),
				Emit.imm(Rdx, (written.place + 1).to_i64_wrap()),
				Emit.store(Emit.mem(Rdi, 0), Rdx),
			])
	}
}

## The entries a new object's record holds (`runtime_new_object`).
record_entries : U64
record_entries = 4

## The bytes of a new object's record before its entries: its count, its
## capacity, its entries' address, its table's address and the count its
## table covers.
record_bytes : I64
record_bytes = 40

## The capacity the general writes end at for `count` keys: 4, doubled each
## time a key finds the entries full (Runtime's `runtime_set_property`).
capacity_for : U64 -> U64
capacity_for = |count| {
	var $room = record_entries
	while $room < count {
		$room = $room * 2
	}
	$room
}

## The capacity starts at 4 and doubles until it holds every key.
expect {
	capacity_for(1) == 4
		and capacity_for(4) == 4
		and capacity_for(5) == 8
		and capacity_for(9) == 16
		and capacity_for(20) == 32
}

## Whether a literal's keys are each new to it and no index, so the general
## writes would append each in order.
is_in_line : List(Str) -> Bool
is_in_line = |keys|
	!keys.is_empty()
		and keys.map_with_index(|key, place| (key, place)).all(
			|
				(key, place),
			| !keys.drop_first(place + 1).contains(key) and ObjectLiterals.is_plain_key(key),
		)

## A literal is written in line when it has keys, each new to it, none an
## index and none `__proto__`.
expect {
	is_in_line(["x", "y", "z"])
		and !is_in_line(["x", "y", "x"])
		and !is_in_line(["0", "y"])
		and !is_in_line(["a", "12"])
		and !is_in_line(["__proto__"])
		and !is_in_line([])
		and is_in_line(["", "a b", "x0"])
}

## A literal, read from its `NewObject`: each key its `SetField`s write, the
## places of those `SetField`s, and the place of the instruction that takes
## the object.
Literal : {
	keys : List(Str),
	sets : List(U64),
	end : U64,
}

## The literal whose `NewObject` is at `from`, or `Unknown` when an
## instruction before its end moves the stack in a way `effect_of` doesn't
## know. `above` counts the values above the object.
literal_from : List(Bytecode.Op), U64 -> Try(Literal, [Unknown])
literal_from = |instructions, from| {
	var $above = 0
	var $keys = []
	var $sets = []
	var $at = from + 1
	while $at < instructions.len() {
		instruction = instructions.get($at) ?? crash "ObjectLiterals.literal_from: an instruction"
		match instruction {
			SetField(key) if $above == 1 => {
				$keys = $keys.append(key)
				$sets = $sets.append($at)
				$above = 0
			}
			_ => {
				effect = effect_of(instruction)?
				if effect.taken > $above {
					return Ok({
						keys: $keys,
						sets: $sets,
						end: $at,
					})
				}
				$above = $above - effect.taken + effect.given
			}
		}
		$at = $at + 1
	}
	Err(Unknown)
}

## How an instruction a literal's values may hold moves the stack: what it
## takes from the top and what it gives back. Inlining's `leaf_effect` and
## `window_effect` count the same, with a literal's own two instructions
## (a `SetField` takes the value and keeps the object below it).
effect_of : Bytecode.Op -> Try({ taken : U64, given : U64 }, [Unknown])
effect_of = |instruction|
	match instruction {
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined => Ok({
			taken: 0,
			given: 1,
		})
		LoadLocal(_) | LoadBoxed(_) | UpdateLocal(_) | LoadBuiltin(_) | NewObject => Ok({
			taken: 0,
			given: 1,
		})
		StoreLocal(_) | Unary(_, _) | GetProperty(_, _) => Ok({ taken: 1, given: 1 })
		SetLocal(_) | Pop | Return | SetField(_) => Ok({ taken: 1, given: 0 })
		Duplicate => Ok({ taken: 1, given: 2 })
		Swap => Ok({ taken: 2, given: 2 })
		Nip | Binary(_, _) | GetIndex(_) => Ok({ taken: 2, given: 1 })
		MethodLookup(_, _) => Ok({ taken: 1, given: 2 })
		CallMethod(
			{ name: _, site: { count, written: _, at: _ } },
		) => Ok({ taken: count + 2, given: 1 })
		Call({ count, written: _, at: _ }) => Ok({ taken: count + 1, given: 1 })
		MakeArray({ count, at: _ }) => Ok({ taken: count, given: 1 })
		_ => Err(Unknown)
	}

## The keys and the `SetField`s' places `literal_from` reads from a
## program's first object literal, for the expects.
first_literal : List(Str) -> Try({ keys : List(Str), sets : List(U64) }, [Unknown, NoLiteral])
first_literal = |source_lines| {
	src = Str.join_with(source_lines, "\n")
	tree = Parser.program_of(src, Core) ?? crash "ObjectLiterals.first_literal: a program"
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "ObjectLiterals.first_literal: a program that compiles"
	}
	for code in program.codes {
		made = code.ops.find_first_index(
			|instruction|
				match instruction {
					NewObject => True
					_ => False
				},
		)
		match made {
			Ok(at) => {
				literal = literal_from(code.ops, at)?
				return Ok({ keys: literal.keys, sets: literal.sets })
			}
			Err(_) => {}
		}
	}
	Err(NoLiteral)
}

## The outer literal's keys skip the inner one's, whose object is its value.
expect
	match first_literal(["const a = { p: 1, q: { r: 2, s: [3] }, t: 4 };", "console.log(a);"]) {
		Ok(found) => found.keys == ["p", "q", "t"]
		Err(_) => False
	}

## A value with a jump in it isn't read: the literal takes the general writes.
expect
	match first_literal(["const c = 1;", "const a = { p: c ? 1 : 2 };", "console.log(a);"]) {
		Err(Unknown) => True
		_ => False
	}
