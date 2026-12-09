## This module holds the shape of a compiled JavaScript program, the bytecode
## VM's input: each function as a flat list of instructions (`Op`) for a
## stack machine, and what a call does before the first of them runs
## (`Entry`). `Compile` makes it from a resolved `Ast` and nothing writes it
## after; `Vm` runs it.
##
## **A FRAME IS A RUN OF SLOTS ON THE OPERAND STACK.** A call's slots start
## at its base: its parameters, then every variable its blocks and loops
## declare, then the hidden slots its `for ... of` loops keep their place
## in, then the boxes of the variables it captures. An instruction names a
## slot by its place from the base. Values the function is working on sit
## above its slots.
##
## **A VARIABLE A CLOSURE MAY CAPTURE LIVES IN A BOX.** Its slot holds a
## reference to a heap cell (`Heap.Cell`'s `Variable`) that the closures
## made over it share, and the `*Boxed` instructions read and write through
## it. Whether a scope's variables are boxed is the parser's `Ast.Capture`:
## a scope with no function literal inside keeps its variables in plain
## slots.
##
## Every jump is relative to the instruction after it: `Jump(n)` and the
## other forward jumps skip `n` instructions, and `Loop(n)` goes back `n`,
## so a compiled piece of code means the same wherever it is placed.
import Ast
import ValueRules

Bytecode :: [].{
	Op := [
		PushNumber(F64),
		PushText(Str),
		PushBoolean(Bool),
		PushNull,
		PushUndefined,
		Pop,
		# a -> a a
		Duplicate,
		# a b -> a b a b
		DuplicatePair,
		# a b -> b
		Nip,
		# a b -> b a
		Swap,
		# a b c -> b c a
		Rotate,
		LoadLocal(U64),
		# A store keeps its value on the stack, an assignment's value; a set
		# takes it, a declaration's.
		StoreLocal(U64),
		SetLocal(U64),
		LoadBoxed(Bytecode.Named),
		# A box's value, or undefined while it is unready, as a compound
		# assignment reads its old value before it checks the variable.
		PeekBoxed(U64),
		StoreBoxed(Bytecode.Assigned),
		# A declaration's value set in its box, which is ready after.
		SetBoxed(U64),
		# A fresh unready box in the slot: a block's or a pass's own variable.
		NewBox(U64),
		# A fresh box holding what the slot's box holds: a C-form `for`'s next
		# pass, whose closures see a variable of their own.
		CopyBox(U64),
		LoadBuiltin(U64),
		# A name declared nowhere, read: refused, or a ReferenceError.
		MissingName({ name : Str, at : Ast.Where }),
		# A variable read or written before its declaration has run.
		ThrowUnready({ name : Str, at : Ast.Where }),
		# A `const` or a builtin assigned.
		ThrowConstant(Ast.Where),
		Refuse(Str),
		# `s += e`, `e` pure: its text appended where the slot holds the string.
		AppendLocal({ slot : U64, at : Ast.Where }),
		UpdateLocal({ slot : U64, step : Bytecode.Update }),
		UpdateBoxed({ slot : U64, name : Str, kind : Bytecode.Kind, step : Bytecode.Update }),
		# `++` or `--` on a `const` or a builtin, its value on the stack.
		UpdateFixed(Ast.Where),
		UpdateProperty({ key : Str, step : Bytecode.Update }),
		UpdateIndex(Bytecode.Update),
		Unary(Ast.UnaryOperator, Ast.Where),
		Binary(Ast.BinaryOperator, Ast.Where),
		# A template's substitution, on the stack above the text so far, made
		# text and joined to it and to the template's next piece.
		TemplatePart(Str, Ast.Where),
		Jump(U64),
		Loop(U64),
		JumpIfFalse(U64),
		# The logical operators' jumps: when the value on the stack settles
		# the operator it is kept and the jump taken; otherwise it is dropped.
		SkipIfFalsy(U64),
		SkipIfTruthy(U64),
		SkipIfDefined(U64),
		# A default's jump: a value that isn't `undefined` is kept and the jump
		# taken; `undefined` is dropped, for the default's code to put its value
		# in its place.
		SkipIfNotUndefined(U64),
		# A `switch`'s case: the two values on top compared by `===`, both
		# dropped, and the jump taken when they are the same.
		JumpIfSame(U64),
		# An optional link: `null` or `undefined` on top ends its chain, which
		# answers `undefined`, by a jump to the chain's end.
		ShortIfNullish(U64),
		# An array literal of `count` items, on the stack, made at its `[`
		# (`at`), where kava keeps a typed literal's type.
		MakeArray({ count : U64, at : Ast.Where }),
		# An array literal with a spread in it, built an element at a time.
		NewArray,
		AppendItem,
		AppendSpread({ source : Ast.Expression, at : Ast.Where }),
		NewObject,
		# A class's fresh instance, marked with its classes' names (`Ast`'s
		# `Instance`).
		NewInstance(List(Str)),
		# value class -> whether the value is an instance of the class named.
		InstanceOf(Str),
		SetField(Str),
		SpreadFields(Ast.Where),
		GetProperty(Str, Ast.Where),
		GetIndex(Ast.Where),
		SetProperty(Str, Ast.Where),
		SetIndex(Ast.Where),
		MakeClosure(
			{
				code : U64,
				# The slots, in the frame making the closure, of the boxes it
				# captures, in the order its code reads them.
				captures : List(U64),
				definition : Box(Ast.FunctionDefinition),
			},
		),
		# A call: the function, then its arguments, on the stack.
		Call(Bytecode.CallSite),
		# A call whose arguments are one array, built with their spreads.
		CallSpread({ written : Str, at : Ast.Where }),
		# What a method call calls, read before its arguments are made: the
		# function a property holds, or, for an array, a string, a Map or a
		# Set, whose methods are called by name, the receiver itself again.
		MethodLookup(Str, Ast.Where),
		# A method call: the receiver, what `MethodLookup` found, then the
		# arguments, on the stack.
		CallMethod({ name : Str, site : Bytecode.CallSite }),
		CallMethodSpread({ name : Str, written : Str, at : Ast.Where }),
		# A method call by a computed key, `o[k](...)`: the receiver, the
		# value its key reads, then the arguments, on the stack. A class's
		# method takes the receiver first, as a `CallMethod`'s does.
		CallIndexed(Bytecode.CallSite),
		Construct({ count : U64, callee : Ast.Expression, at : Ast.Where }),
		# A `for ... of`'s iterable made the array it walks: an array as it is,
		# a string as its characters.
		IterStart({ source : Ast.Expression, at : Ast.Where }),
		# The next item of the array in `slot`, its place in the slot after;
		# past the end, a jump of `exit` instructions.
		IterNext({ slot : U64, exit : U64 }),
		# An array pattern's value made an array to read its items from: an
		# array as it is, anything else iterable as its values.
		DestructureItems({ origin : ValueRules.Origin, at : Ast.Where }),
		# The item at a place of the array on top, in its place; `undefined`
		# past the end.
		ItemOf(U64),
		# The items of the array on top from a place on, a new array in its place.
		ItemsFrom(U64),
		# An object pattern's value checked: `null` and `undefined` throw.
		CheckDestructurable({ properties : List(Ast.PropertyPattern), origin : ValueRules.Origin, at : Ast.Where }),
		# The own properties of the value on top but `keys`, a new object in
		# its place: an object pattern's rest.
		PropertiesLeft({ keys : List(Str), at : Ast.Where }),
		# A `try`'s handler pushed: a throw before its `LeaveTry` lands `handler`
		# instructions on, the stack as it was here, with the value thrown on
		# top, and for a `finally`'s handler the throw's line and column under it.
		EnterTry({ handler : U64, kind : Bytecode.Handling }),
		LeaveTry,
		# A throw a `finally` held, thrown again: its line, its column and the
		# value, on the stack.
		Rethrow,
		Return,
		Throw(Ast.Where),
		Finish,
	].{

		## Two instructions are one when they are the same variant with equal
		## payloads. It exists because Roc gives a nominal type `==` only
		## through an `is_eq` of its own; with it, `==` works on an
		## instruction and on a list of them, and a test compares code
		## directly rather than through a text form.
		##
		## A payload holding a syntax tree is compared whole, by Ast's own
		## `is_eq`, places included. A boxed function definition is unboxed
		## first, since `Box` has no `is_eq`. An `F64` payload is compared by
		## `==`, so an instruction holding NaN is never equal to itself.
		##
		## There is no catch-all arm: after the arms for matching pairs, each
		## variant has its own arm for a pair that doesn't match, so a new
		## variant is a compile error here until it has both. A catch-all
		## would make the new variant compare unequal to itself.
		is_eq : Bytecode.Op, Bytecode.Op -> Bool
		is_eq = |one, other| match (one, other) {
			(PushNumber(x), PushNumber(y)) => x == y
			(PushText(x), PushText(y)) => x == y
			(PushBoolean(x), PushBoolean(y)) => x == y
			(PushNull, PushNull) => True
			(PushUndefined, PushUndefined) => True
			(Pop, Pop) => True
			(Duplicate, Duplicate) => True
			(DuplicatePair, DuplicatePair) => True
			(Nip, Nip) => True
			(Swap, Swap) => True
			(Rotate, Rotate) => True
			(LoadLocal(x), LoadLocal(y)) => x == y
			(StoreLocal(x), StoreLocal(y)) => x == y
			(SetLocal(x), SetLocal(y)) => x == y
			(LoadBoxed(x), LoadBoxed(y)) => x == y
			(PeekBoxed(x), PeekBoxed(y)) => x == y
			(StoreBoxed(x), StoreBoxed(y)) => x == y
			(SetBoxed(x), SetBoxed(y)) => x == y
			(NewBox(x), NewBox(y)) => x == y
			(CopyBox(x), CopyBox(y)) => x == y
			(LoadBuiltin(x), LoadBuiltin(y)) => x == y
			(MissingName(x), MissingName(y)) => x == y
			(ThrowUnready(x), ThrowUnready(y)) => x == y
			(ThrowConstant(x), ThrowConstant(y)) => x == y
			(Refuse(x), Refuse(y)) => x == y
			(AppendLocal(x), AppendLocal(y)) => x == y
			(UpdateLocal(x), UpdateLocal(y)) => x == y
			(UpdateBoxed(x), UpdateBoxed(y)) => x == y
			(UpdateFixed(x), UpdateFixed(y)) => x == y
			(UpdateProperty(x), UpdateProperty(y)) => x == y
			(UpdateIndex(x), UpdateIndex(y)) => x == y
			(Unary(x, x_at), Unary(y, y_at)) => x == y and x_at == y_at
			(Binary(x, x_at), Binary(y, y_at)) => x == y and x_at == y_at
			(TemplatePart(x, x_at), TemplatePart(y, y_at)) => x == y and x_at == y_at
			(Jump(x), Jump(y)) => x == y
			(Loop(x), Loop(y)) => x == y
			(JumpIfFalse(x), JumpIfFalse(y)) => x == y
			(SkipIfFalsy(x), SkipIfFalsy(y)) => x == y
			(SkipIfTruthy(x), SkipIfTruthy(y)) => x == y
			(SkipIfDefined(x), SkipIfDefined(y)) => x == y
			(SkipIfNotUndefined(x), SkipIfNotUndefined(y)) => x == y
			(JumpIfSame(x), JumpIfSame(y)) => x == y
			(ShortIfNullish(x), ShortIfNullish(y)) => x == y
			(MakeArray(x), MakeArray(y)) => x == y
			(NewArray, NewArray) => True
			(AppendItem, AppendItem) => True
			(AppendSpread(x), AppendSpread(y)) => x == y
			(NewObject, NewObject) => True
			(NewInstance(x), NewInstance(y)) => x == y
			(InstanceOf(x), InstanceOf(y)) => x == y
			(SetField(x), SetField(y)) => x == y
			(SpreadFields(x), SpreadFields(y)) => x == y
			(GetProperty(x, x_at), GetProperty(y, y_at)) => x == y and x_at == y_at
			(GetIndex(x), GetIndex(y)) => x == y
			(SetProperty(x, x_at), SetProperty(y, y_at)) => x == y and x_at == y_at
			(SetIndex(x), SetIndex(y)) => x == y
			(MakeClosure(x), MakeClosure(y)) =>
				x.code == y.code
					and x.captures == y.captures
					and Box.unbox(x.definition) == Box.unbox(y.definition)
			(Call(x), Call(y)) => x == y
			(CallSpread(x), CallSpread(y)) => x == y
			(MethodLookup(x, x_at), MethodLookup(y, y_at)) => x == y and x_at == y_at
			(CallMethod(x), CallMethod(y)) => x == y
			(CallMethodSpread(x), CallMethodSpread(y)) => x == y
			(CallIndexed(x), CallIndexed(y)) => x == y
			(Construct(x), Construct(y)) => x == y
			(IterStart(x), IterStart(y)) => x == y
			(IterNext(x), IterNext(y)) => x == y
			(DestructureItems(x), DestructureItems(y)) => x == y
			(ItemOf(x), ItemOf(y)) => x == y
			(ItemsFrom(x), ItemsFrom(y)) => x == y
			(CheckDestructurable(x), CheckDestructurable(y)) =>
				x == y
			(PropertiesLeft(x), PropertiesLeft(y)) => x == y
			(EnterTry(x), EnterTry(y)) => x == y
			(LeaveTry, LeaveTry) => True
			(Rethrow, Rethrow) => True
			(Return, Return) => True
			(Throw(x), Throw(y)) => x == y
			(Finish, Finish) => True
			(PushNumber(_), _) => False
			(PushText(_), _) => False
			(PushBoolean(_), _) => False
			(PushNull, _) => False
			(PushUndefined, _) => False
			(Pop, _) => False
			(Duplicate, _) => False
			(DuplicatePair, _) => False
			(Nip, _) => False
			(Swap, _) => False
			(Rotate, _) => False
			(LoadLocal(_), _) => False
			(StoreLocal(_), _) => False
			(SetLocal(_), _) => False
			(LoadBoxed(_), _) => False
			(PeekBoxed(_), _) => False
			(StoreBoxed(_), _) => False
			(SetBoxed(_), _) => False
			(NewBox(_), _) => False
			(CopyBox(_), _) => False
			(LoadBuiltin(_), _) => False
			(MissingName(_), _) => False
			(ThrowUnready(_), _) => False
			(ThrowConstant(_), _) => False
			(Refuse(_), _) => False
			(AppendLocal(_), _) => False
			(UpdateLocal(_), _) => False
			(UpdateBoxed(_), _) => False
			(UpdateFixed(_), _) => False
			(UpdateProperty(_), _) => False
			(UpdateIndex(_), _) => False
			(Unary(_, _), _) => False
			(Binary(_, _), _) => False
			(TemplatePart(_, _), _) => False
			(Jump(_), _) => False
			(Loop(_), _) => False
			(JumpIfFalse(_), _) => False
			(SkipIfFalsy(_), _) => False
			(SkipIfTruthy(_), _) => False
			(SkipIfDefined(_), _) => False
			(SkipIfNotUndefined(_), _) => False
			(JumpIfSame(_), _) => False
			(ShortIfNullish(_), _) => False
			(MakeArray(_), _) => False
			(NewArray, _) => False
			(AppendItem, _) => False
			(AppendSpread(_), _) => False
			(NewObject, _) => False
			(NewInstance(_), _) => False
			(InstanceOf(_), _) => False
			(SetField(_), _) => False
			(SpreadFields(_), _) => False
			(GetProperty(_, _), _) => False
			(GetIndex(_), _) => False
			(SetProperty(_, _), _) => False
			(SetIndex(_), _) => False
			(MakeClosure(_), _) => False
			(Call(_), _) => False
			(CallSpread(_), _) => False
			(MethodLookup(_, _), _) => False
			(CallMethod(_), _) => False
			(CallMethodSpread(_), _) => False
			(CallIndexed(_), _) => False
			(Construct(_), _) => False
			(IterStart(_), _) => False
			(IterNext(_), _) => False
			(DestructureItems(_), _) => False
			(ItemOf(_), _) => False
			(ItemsFrom(_), _) => False
			(CheckDestructurable(_), _) => False
			(PropertiesLeft(_), _) => False
			(EnterTry(_), _) => False
			(LeaveTry, _) => False
			(Rethrow, _) => False
			(Return, _) => False
			(Throw(_), _) => False
			(Finish, _) => False
		}
	}

	## A box's slot, and its variable's name and the read's place, for the
	## error a read before the declaration throws.
	Named : { slot : U64, name : Str, at : Ast.Where }

	Assigned : { slot : U64, name : Str, kind : Bytecode.Kind, at : Ast.Where }

	## Whether a variable may be assigned: a `const`'s may not.
	## A variable's kind: written freely, a constant (a write throws node's
	## TypeError), or a named function expression's own name (`SelfName`), a
	## constant no instruction writes, since Compile refuses every write.
	Kind : [Mutable, Fixed, SelfName]

	## How `++` or `--` steps a variable or a property, and which value it answers.
	Update : { delta : F64, fixity : Ast.Fixity, at : Ast.Where }

	## How many arguments a call has, the callee as the program wrote it (for
	## node's `o.f is not a function`), and where.
	CallSite : { count : U64, written : Str, at : Ast.Where }

	## What a call does to a slot before the code runs: a fresh unready box
	## for a boxed variable, a box holding the argument for a boxed
	## parameter, and the box of a captured variable from the closure's
	## environment, by its place there.
	Entry : [FreshBox(U64), FilledBox(U64), CapturedBox({ slot : U64, capture : U64 })]

	## A name a `let`, a `const` or a `for ... of` declares, by the slot it
	## sits in and its name's place in the tree: what a backend that reads
	## kava's types by place (wasm/roc/LowerSignatures.roc) reads a slot's type by.
	Declaration : { slot : U64, at : Ast.Where }

	## What a `try`'s handler is for: a `catch`, given the value thrown, or a
	## `finally`, given the throw to finish once it has run.
	Handling : [Catching, Finishing]

	## How a call's arguments reach its frame: each to its parameter's slot,
	## as many as the code has parameters, or all of them in an array in one
	## slot, which a function with patterned, defaulted or rest parameters
	## takes apart in its own code.
	Arguments : [Each(U64), Packed(U64)]

	Code : {
		ops : List(Bytecode.Op),
		frame_size : U64,
		arguments : Bytecode.Arguments,
		entry : List(Bytecode.Entry),
		# Its function's form: a `Method` takes the receiver first.
		form : Ast.Form,
		# Each name its declarations bind, by its slot (`Declared`).
		declarations : List(Bytecode.Declaration),
	}

	## Every function's code, which of them is the program's own, and where
	## the program's own frame keeps a variable named `frame`, if it declares
	## one: on the canvas library, the function the page calls each frame,
	## read once the program has run.
	Program : { codes : List(Bytecode.Code), main : U64, frame : [Declared([Slot(U64), Boxed(U64)]), Undeclared] }
}

## An instruction equals itself and not another variant; payloads of each
## kind (a number, a text, a flag, a slot, a record, an operator, a list)
## must match.
expect {
	here = { line: 1, column: 2 }
	there = { line: 3, column: 4 }
	step = {
		delta: 1.0,
		fixity: Prefix,
		at: here,
	}
	named = {
		slot: 1,
		name: "x",
		at: here,
	}
	assigned = {
		slot: 1,
		name: "x",
		kind: Fixed,
		at: here,
	}
	site = {
		count: 2,
		written: "o.f",
		at: here,
	}
	same : List(Bytecode.Op)
	same = [
		PushNumber(1.5),
		PushText("a"),
		PushBoolean(True),
		Pop,
		LoadLocal(2),
		LoadBoxed(named),
		StoreBoxed(assigned),
		UpdateLocal({ slot: 0, step }),
		Binary(Add, here),
		NewInstance(["A", "B"]),
		CallMethod({ name: "f", site }),
		EnterTry({ handler: 3, kind: Catching }),
		Finish,
	]
	differing : List(Bytecode.Op)
	differing = [
		PushNumber(2.5),
		PushText("b"),
		PushBoolean(False),
		Duplicate,
		LoadLocal(3),
		LoadBoxed({ ..named, name: "y" }),
		StoreBoxed({ ..assigned, kind: Mutable }),
		UpdateLocal({ slot: 0, step: { ..step, delta: -1.0 } }),
		Binary(Add, there),
		NewInstance(["A"]),
		CallMethod({ name: "f", site: { ..site, count: 1 } }),
		EnterTry({ handler: 3, kind: Finishing }),
		Return,
	]
	unequal = same.map_with_index(|instruction, at| differing.get(at) != Ok(instruction))
	same == same and unequal.all(|differs| differs)
}

## A tree in a payload is compared whole, its place included, and NaN never
## equals itself.
expect {
	here = { line: 1, column: 2 }
	elsewhere = { line: 5, column: 6 }
	spread : Ast.Expression, Ast.Where -> Bytecode.Op
	spread = |expression, at| AppendSpread({ source: expression, at })
	same_tree = spread(Number(1.0, Integer), here) == spread(Number(1.0, Integer), here)
	other_tree = spread(Number(1.0, Integer), here) != spread(Number(2.0, Integer), here)
	other_place = spread(Number(1.0, Integer), here) != spread(Number(1.0, Integer), elsewhere)
	zero : F64
	zero = 0.0
	not_a_number = PushNumber(zero / zero)
	same_tree and other_tree and other_place and not_a_number != not_a_number
}

## Lists of instructions compare item by item.
expect {
	at = { line: 1, column: 1 }
	code : List(Bytecode.Op)
	code = [
		LoadLocal(0),
		PushNumber(1.0),
		Binary(Add, at),
		Return,
	]
	same = code == [
		LoadLocal(0),
		PushNumber(1.0),
		Binary(Add, at),
		Return,
	]
	changed = code != [
		LoadLocal(0),
		PushNumber(1.0),
		Binary(Subtract, at),
		Return,
	]
	same and changed and code != [LoadLocal(0), PushNumber(1.0)]
}
