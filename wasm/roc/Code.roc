## This module holds the small builders the runtime's longer routines are
## written with (wasm/roc/NumberText.roc, Printing.roc, Remainder.roc): each
## gives a `List(Wasm.Instruction)`, so a routine reads as nested
## expressions, `op(get(a), i64(10), I64Mul)`, instead of a flat run of
## stack instructions. They only join lists: the bytes are Wasm.roc's.
import Wasm

Code :: [].{

	## The parts, one after the other.
	seq : List(List(Wasm.Instruction)) -> List(Wasm.Instruction)
	seq = |parts| {
		var $out = []
		for part in parts {
			$out = $out.concat(part)
		}
		$out
	}

	## A local's value.
	get : U64 -> List(Wasm.Instruction)
	get = |local| [LocalGet(local)]

	## A value set into a local.
	set : U64, List(Wasm.Instruction) -> List(Wasm.Instruction)
	set = |local, value| value.append(LocalSet(local))

	i32 : I32 -> List(Wasm.Instruction)
	i32 = |value| [I32Const(value)]

	i64 : I64 -> List(Wasm.Instruction)
	i64 = |value| [I64Const(value)]

	f64 : F64 -> List(Wasm.Instruction)
	f64 = |value| [F64Const(value)]

	## An address known when the module is made, an `i32`.
	at : U64 -> List(Wasm.Instruction)
	at = |address| [I32Const(address.to_i32_wrap())]

	## A binary operation of two values.
	op : List(Wasm.Instruction), List(Wasm.Instruction), Wasm.Instruction -> List(Wasm.Instruction)
	op = |left, right, operation| left.concat(right).append(operation)

	## A unary operation, or a conversion, of a value.
	un : List(Wasm.Instruction), Wasm.Instruction -> List(Wasm.Instruction)
	un = |value, operation| value.append(operation)

	## A call of a function by its index with its arguments.
	call : U64, List(List(Wasm.Instruction)) -> List(Wasm.Instruction)
	call = |function, arguments| Code.seq(arguments).append(Call(function))

	## The value, returned.
	ret : List(Wasm.Instruction) -> List(Wasm.Instruction)
	ret = |value| value.append(Return)

	## The body run when the `i32` test is nonzero.
	when : List(Wasm.Instruction), List(Wasm.Instruction) -> List(Wasm.Instruction)
	when = |test, body| test.append(If(Empty)).concat(body).append(End)

	## One body or the other, by the `i32` test.
	choose : List(Wasm.Instruction), List(Wasm.Instruction), List(Wasm.Instruction) -> List(Wasm.Instruction)
	choose = |test, yes, no| test.append(If(Empty)).concat(yes).append(Else).concat(no).append(End)

	## The body run again while the `i32` test is nonzero, the test first.
	## The body's own labels are its own: it holds no `br` past itself.
	repeat_while : List(Wasm.Instruction), List(Wasm.Instruction) -> List(Wasm.Instruction)
	repeat_while = |test, body|
		[Block(Empty), Loop(Empty)]
			.concat(test)
			.concat([I32Eqz, BrIf(1)])
			.concat(body)
			.concat([Br(0), End, End])

	## An `i32` at an address, and one stored there.
	load32 : List(Wasm.Instruction) -> List(Wasm.Instruction)
	load32 = |address| address.append(I32Load({ align: 2, offset: 0 }))

	store32 : List(Wasm.Instruction), List(Wasm.Instruction) -> List(Wasm.Instruction)
	store32 = |address, value| address.concat(value).append(I32Store({ align: 2, offset: 0 }))

	## An `i64` at an address plus an offset.
	load64 : List(Wasm.Instruction), U64 -> List(Wasm.Instruction)
	load64 = |address, offset| address.append(I64Load({ align: 3, offset }))

	## A byte stored at an address.
	store8 : List(Wasm.Instruction), List(Wasm.Instruction) -> List(Wasm.Instruction)
	store8 = |address, value| address.concat(value).append(I32Store8({ align: 0, offset: 0 }))
}

# A loop's shape: the test, its exit, the body and the jump back.
expect {
	made = Code.repeat_while(Code.get(0), Code.set(0, Code.i32(0)))
	made.len() == 10
}
