## This module holds what the wasm lowering (wasm/roc/Lower.roc) knows of a
## program's classes: where each class's parts are made, its methods by
## name, and its instances' shape.
##
## **A class is plain functions by the time it is compiled**
## (js/roc/ClassDesugaring.roc): the program's own code makes, before its
## first call, the class's table (`NewObject`, then a `MakeClosure` and a
## `SetField` a method, set in the box `#methods C`), its constructor
## (`#construct C`, a function of the instance and the constructor's
## parameters) and the function `C` that `new C(...)` calls, whose code
## makes the instance from the table (`NewInstance`) and calls the
## constructor on it. Each is set once, in a box no program can name, so
## each is known for good where it is read: the table has no value at run
## time, and a method call on an instance of a known class is a direct call
## of the method's code, the receiver first (`Method`'s form).
##
## **An instance is an object of a known shape** (wasm/roc/Objects.roc's
## layout, js-x86's entries exactly): its mark (the one byte 0xFE, keyed
## `þ` in the shape, holding the class's number, `table_value`), its
## class's key (`þC`, holding true, js-x86's `class_key`) and then the
## fields its constructor sets, in that order, each made when the instance
## is, so the constructor's writes are stores into keys the shape already
## has. What each field holds is the kind of the constructor's parameter set
## in it, as the lowering's signatures gather it, or a literal's: js-x86's
## facts settle no escaped function's parameters, and a class's constructor
## is one (wasm/README.md, "Where wasm decides").
##
## What isn't compiled is refused by name: a class that extends another, a
## static method, a constructor that does more than set its fields from its
## parameters and literals, and a field of a kind the lowering's objects
## don't hold.
import js.Ast
import js.Bytecode
import Fields
import Objects
import StringLayout

Classes :: [].{

	## A class's parts, by its code and its boxes' slots in the program's own
	## code.
	Class : {
		name : Str,
		# The code `new C(...)` calls, its constructor's and each method's.
		maker : U64,
		construct : U64,
		methods : List({ name : Str, code : U64 }),
		# The slots, in the program's own code, of the boxes holding the
		# table, the constructor and the class's function.
		table_slot : U64,
		construct_slot : U64,
		class_slot : U64,
		# The places, in the program's own code, of the `MakeClosure`s and the
		# table's `NewObject`, which make no value at run time.
		places : List(U64),
		table_place : U64,
	}

	## The program's classes, or the refusal of the first that isn't compiled.
	classes_of : Bytecode.Program -> Try(List(Classes.Class), Str)
	classes_of = |program| {
		main = program.codes.get(program.main) ?? crash "Classes.classes_of: the program's own code"
		var $classes = []
		for index in 0..<program.codes.len() {
			code = program.codes.get(index) ?? crash "Classes.classes_of: a code by its index"
			for instruction in code.ops {
				match instruction {
					NewInstance(names) => {
						made = class_made(program, { main_ops: main.ops, maker: index, names })?
						$classes = $classes.append(made)
					}
					Construct({ callee, at, .. }) => {
						place = "line ${at.line.to_str()}, column ${at.column.to_str()}"
						return Err("${construct_refusal(callee)} (${place})")
					}
					InstanceOf(_) => return Err("`instanceof`")
					_ => {}
				}
			}
		}
		Ok($classes)
	}

	## Why a `new` of anything but a class the program declares is refused,
	## by what it makes: a builtin's name, another name, or no name at all.
	construct_refusal : Ast.Expression -> Str
	construct_refusal = |callee| {
		declared = "only `new C(...)` of a class the program declares is compiled"
		match callee {
			Name(name, _, _) if name == "Map" or name == "Set" => {
				"`new ${name}`: a ${name} isn't compiled yet"
			}
			Name(name, _, _) => {
				undeclared = "`${name}` is no class the program declares"
				"`new ${name}`: ${undeclared}, and ${declared}"
			}
			_ => "a `new` of a value that is no class's name: ${declared}"
		}
	}

	## The class whose instances an object of `shape` is, by its mark and its
	## class's key.
	class_of_shape : List(Classes.Class), Fields.Shape -> Try(Classes.Class, [NoClass])
	class_of_shape = |classes, shape|
		match shape {
			[{ key: marked, .. }, { key, .. }, ..] if marked == mark_key =>
				match classes.find_first(|class| class_key(class.name) == key) {
					Ok(found) => Ok(found)
					Err(_) => Err(NoClass)
				}
			_ => Err(NoClass)
		}

	## The bytes of an instance's mark, laid out as a constant string after the
	## program's others: js-x86's (x86/roc/RuntimeTexts.roc's
	## `instance_mark`), the one byte 0xFE, which no Roc text can hold, so it
	## is no constant of the program's texts. Laid out as StringLayout.roc
	## lays out a string, its one byte counted one unit, then 7 of padding,
	## so what follows stays 8-aligned.
	mark_bytes : List(U8)
	mark_bytes = StringLayout.laid_out_counted([0xFE], 1)

	## What an instance's mark holds: the class's number among the program's
	## classes, as a number. js-x86's mark holds the class's table, an object
	## of its methods, which it reads a method from as the program runs; here
	## every method call is known before the module is made, so no table is
	## made, and the number names the class in its place.
	table_value : List(Classes.Class), Str -> F64
	table_value = |classes, name| {
		for index in 0..<classes.len() {
			match classes.get(index) {
				Ok(class) if class.name == name => return index.to_f64()
				_ => {}
			}
		}
		crash "Classes.table_value: a class among the program's"
	}

	## The class key of a class's instances, js-x86's (`class_key`).
	class_key : Str -> Str
	class_key = |name| "þ${name}"

	## An instance's shape: its class's key, then each field its constructor
	## sets, what it holds the facts' kind of the parameter set in it, or a
	## literal's; or the refusal of a constructor that does more.
	instance_shape : Bytecode.Program,
	{
		class : Classes.Class,
		parameters : List(Try(Fields.Field, Str)),
	} -> Try(Fields.Shape, Str)
	instance_shape = |program, { class, parameters }| {
		why = "Classes.instance_shape: the constructor's code"
		code = program.codes.get(class.construct) ?? crash why
		ops = code.ops
		more = "set `this`'s fields from its parameters and literals"
		refused = Err("a constructor that does more than ${more}")
		var $shape = [
			{ key: mark_key, field: Number },
			{ key: class_key(class.name), field: Boolean },
		]
		var $at = 0
		for _ in 0..<ops.len() {
			match (
				ops.get($at),
				ops.get($at + 1),
				ops.get($at + 2),
				ops.get($at + 3),
			) {
				(
					Ok(LoadLocal(0)),
					Ok(value),
					Ok(SetProperty(key, _)),
					Ok(Pop),
				) => {
					field = match value {
						PushNumber(_) => Number
						PushText(_) => Text
						PushBoolean(_) => Boolean
						LoadLocal(slot) if slot > 0 =>
							match parameters.get(slot) {
								Ok(given) => given?
								Err(_) => return refused
							}
						_ => return refused
					}
					if !Objects.is_name(key) {
						return Err("a field `${key}`, which isn't a name")
					}
					if Objects.field_of($shape, key).is_err() {
						$shape = $shape.append({ key, field })
					}
					$at = $at + 4
				}
				(
					Ok(PushUndefined),
					Ok(Return),
					_,
					_,
				) => return Ok($shape)
				_ => return refused
			}
		}
		refused
	}
}

## The class whose code `maker` makes its instances, found in the program's
## own code `main_ops`.
class_made : Bytecode.Program,
{
	main_ops : List(Bytecode.Op),
	maker : U64,
	names : List(Str),
} -> Try(Classes.Class, Str)
class_made = |program, { main_ops, maker, names }| {
	name = match names {
		[one] => one
		_ => return Err("a class that extends another")
	}
	code = program.codes.get(maker) ?? crash "Classes.class_made: the maker's code"
	# The maker's boxes of the table and the constructor, by the names the
	# desugaring gives them, followed to the program's own slots.
	captured = |wanted| {
		for instruction in code.ops {
			match instruction {
				LoadBoxed({ slot, name: read, .. }) if read == wanted => return Ok(slot)
				_ => {}
			}
		}
		Err("a class whose function doesn't read `${wanted}`")
	}
	made_at = find_place(
		main_ops,
		|instruction| match instruction {
			MakeClosure({ code: made, .. }) => made == maker
			_ => False
		},
	)
	closure_place = match made_at {
		Ok(place) => place
		Err(_) => return Err("a class made somewhere but the program's own code")
	}
	captures = match main_ops.get(closure_place) {
		Ok(MakeClosure({ captures: list, .. })) => list
		_ => crash "Classes.class_made: a `MakeClosure` where it was found"
	}
	class_slot = match main_ops.get(closure_place + 1) {
		Ok(SetBoxed(slot)) => slot
		_ => return Err("a class made as a value")
	}
	main_slot = |wanted| {
		maker_slot = captured(wanted)?
		var $capture = Err(Missing)
		for entry in code.entry {
			match entry {
				CapturedBox({ slot, capture: place }) if slot == maker_slot => {
					$capture = Ok(place)
				}
				_ => {}
			}
		}
		match $capture {
			Ok(place) =>
				match captures.get(place) {
					Ok(slot) => Ok(slot)
					Err(_) => Err("a class's box captured from nowhere")
				}
			Err(_) => Err("a class's box captured from nowhere")
		}
	}
	table_slot = main_slot("#methods ${name}")?
	construct_slot = main_slot("#construct ${name}")?
	# The constructor: the `MakeClosure` before its box's `SetBoxed`.
	construct_set = find_place(main_ops, |instruction| sets_box(instruction, construct_slot))
	(construct, construct_place) = match construct_set {
		Ok(place) if place > 0 =>
			match main_ops.get(place - 1) {
				Ok(MakeClosure({ code: made, .. })) => (made, place - 1)
				_ => return Err("a class's constructor made as a value")
			}
		_ => return Err("a class's constructor made as a value")
	}
	# The table: back from its box's `SetBoxed`, each method's `MakeClosure`
	# and `SetField`, to its `NewObject`.
	table_set = find_place(main_ops, |instruction| sets_box(instruction, table_slot))
	table_end = match table_set {
		Ok(place) => place
		Err(_) => return Err("a class's table made as a value")
	}
	var $methods = []
	var $places = [closure_place, construct_place]
	var $back = table_end
	for _ in 0..<table_end {
		if $back < 2 {
			break
		}
		match (main_ops.get($back - 2), main_ops.get($back - 1)) {
			(Ok(MakeClosure({ code: made, .. })), Ok(SetField(key))) => {
				$methods = [{ name: key, code: made }].concat($methods)
				$places = $places.append($back - 2)
				$back = $back - 2
			}
			_ => break
		}
	}
	table_place = match main_ops.get(
		if $back == 0 {
			0
		} else {
			$back - 1
		},
	) {
		Ok(NewObject) if $back > 0 => $back - 1
		_ => return Err("a class with a static method or a parent's method")
	}
	first_call = find_place(main_ops, ends_prefix)
	last = [closure_place, construct_place, table_end].fold(0, U64.max)
	match first_call {
		Ok(place) if place < last => return Err("a class declared after the program's first call")
		_ => {}
	}
	Ok({
		name,
		maker,
		construct,
		methods: $methods,
		table_slot,
		construct_slot,
		class_slot,
		places: $places,
		table_place,
	})
}

## An instance's mark's key in a shape: no program's key, since a
## key the lowering takes is a name.
mark_key : Str
mark_key = "þ"

## Whether an instruction is the `SetBoxed` of a slot.
sets_box : Bytecode.Op, U64 -> Bool
sets_box = |instruction, wanted| match instruction {
	SetBoxed(slot) => slot == wanted
	_ => False
}

## The first place whose instruction `wanted` takes.
find_place : List(Bytecode.Op), (Bytecode.Op -> Bool) -> Try(U64, [Missing])
find_place = |ops, wanted| {
	for at in 0..<ops.len() {
		match ops.get(at) {
			Ok(instruction) if wanted(instruction) => return Ok(at)
			_ => {}
		}
	}
	Err(Missing)
}

## Whether an instruction may run a function or jump: a class's parts made
## after one might be read before they are.
ends_prefix : Bytecode.Op -> Bool
ends_prefix = |instruction| match instruction {
	Call(_) | CallSpread(_) | CallMethod(_) => True
	CallMethodSpread(_) | CallIndexed(_) | Construct(_) => True
	Jump(_) | Loop(_) | JumpIfFalse(_) | SkipIfFalsy(_) | SkipIfTruthy(_) => True
	SkipIfDefined(_) | SkipIfNotUndefined(_) | JumpIfSame(_) | ShortIfNullish(_) => True
	IterNext(_) | EnterTry(_) | Throw(_) | Return | Finish => True
	_ => False
}

## A class's mark holds its number among the program's classes.
expect {
	class = |name| {
		name,
		maker: 0,
		construct: 0,
		methods: [],
		table_slot: 0,
		construct_slot: 0,
		class_slot: 0,
		places: [],
		table_place: 0,
	}
	Classes.table_value([class("P"), class("Q")], "Q") == 1.0
}

## A class's key is js-x86's.
expect Classes.class_key("Account") == "þAccount"
