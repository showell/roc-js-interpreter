## This module holds one instruction of every kind Bytecode.roc's `Op` has,
## for the expects that hold a reading of the instructions over all of
## them (Successors.roc's views beside the walks that read them). `kind_index`
## names every kind with no catch-all, so a kind added to `Op` fails to
## compile here, and its expect then fails until `sample_instructions` holds one.
import Bytecode
import Successors

InstructionSamples :: [].{

	## One instruction of each kind, in `kind_index`'s order. A jump's count is
	## 2, a `Loop`'s 3, so the readers see both a forward target and a
	## target before a code's start.
	sample_instructions : List(Bytecode.Op)
	sample_instructions = {
		at = { line: 1, column: 1 }
		named = { slot: 1, name: "v", at }
		site = { count: 1, written: "f", at }
		step = { delta: 1.0, fixity: Prefix, at }
		definition = {
			name: "f",
			parameters: [],
			binding: Plain,
			names: [],
			statements: [],
			capture: CapturesNothing,
			form: Ordinary,
			at,
		}
		[
			PushNumber(1.0),
			PushText("t"),
			PushBoolean(True),
			PushNull,
			PushUndefined,
			Pop,
			Duplicate,
			DuplicatePair,
			Nip,
			Swap,
			Rotate,
			LoadLocal(1),
			StoreLocal(1),
			SetLocal(1),
			LoadBoxed(named),
			PeekBoxed(1),
			StoreBoxed({
				slot: 1,
				name: "v",
				kind: Mutable,
				at,
			}),
			SetBoxed(1),
			NewBox(1),
			CopyBox(1),
			LoadBuiltin(0),
			MissingName({ name: "v", at }),
			ThrowUnready({ name: "v", at }),
			ThrowConstant(at),
			Refuse("no"),
			AppendLocal({ slot: 1, at }),
			UpdateLocal({ slot: 1, step }),
			UpdateBoxed({
				slot: 1,
				name: "v",
				kind: Mutable,
				step,
			}),
			UpdateFixed(at),
			UpdateProperty({ key: "k", step }),
			UpdateIndex(step),
			Unary(Not, at),
			Binary(Add, at),
			TemplatePart("t", at),
			Jump(2),
			Loop(3),
			JumpIfFalse(2),
			SkipIfFalsy(2),
			SkipIfTruthy(2),
			SkipIfDefined(2),
			SkipIfNotUndefined(2),
			JumpIfSame(2),
			ShortIfNullish(2),
			MakeArray({ count: 2, at: { line: 1, column: 1 } }),
			NewArray,
			AppendItem,
			AppendSpread({ source: Null, at }),
			NewObject,
			NewInstance(["C"]),
			InstanceOf("C"),
			SetField("k"),
			SpreadFields(at),
			GetProperty("k", at),
			GetIndex(at),
			SetProperty("k", at),
			SetIndex(at),
			MakeClosure({
				code: 1,
				captures: [1],
				definition: Box.box(definition),
			}),
			Call(site),
			CallSpread({ written: "f", at }),
			MethodLookup("m", at),
			CallMethod({ name: "m", site }),
			CallMethodSpread({ name: "m", written: "f", at }),
			CallIndexed(site),
			Construct({ count: 1, callee: Null, at }),
			IterStart({ source: Null, at }),
			IterNext({ slot: 1, exit: 2 }),
			DestructureItems({ origin: Argument, at }),
			ItemOf(0),
			ItemsFrom(0),
			CheckDestructurable({ properties: [], origin: Argument, at }),
			PropertiesLeft({ keys: [], at }),
			EnterTry({ handler: 2, kind: Catching }),
			LeaveTry,
			Rethrow,
			Return,
			Throw(at),
			Finish,
		]
	}

	## Each kind's place in `sample_instructions`.
	kind_index : Bytecode.Op -> U64
	kind_index = |instruction| match instruction {
		PushNumber(_) => 0
		PushText(_) => 1
		PushBoolean(_) => 2
		PushNull => 3
		PushUndefined => 4
		Pop => 5
		Duplicate => 6
		DuplicatePair => 7
		Nip => 8
		Swap => 9
		Rotate => 10
		LoadLocal(_) => 11
		StoreLocal(_) => 12
		SetLocal(_) => 13
		LoadBoxed(_) => 14
		PeekBoxed(_) => 15
		StoreBoxed(_) => 16
		SetBoxed(_) => 17
		NewBox(_) => 18
		CopyBox(_) => 19
		LoadBuiltin(_) => 20
		MissingName(_) => 21
		ThrowUnready(_) => 22
		ThrowConstant(_) => 23
		Refuse(_) => 24
		AppendLocal(_) => 25
		UpdateLocal(_) => 26
		UpdateBoxed(_) => 27
		UpdateFixed(_) => 28
		UpdateProperty(_) => 29
		UpdateIndex(_) => 30
		Unary(_, _) => 31
		Binary(_, _) => 32
		TemplatePart(_, _) => 33
		Jump(_) => 34
		Loop(_) => 35
		JumpIfFalse(_) => 36
		SkipIfFalsy(_) => 37
		SkipIfTruthy(_) => 38
		SkipIfDefined(_) => 39
		SkipIfNotUndefined(_) => 40
		JumpIfSame(_) => 41
		ShortIfNullish(_) => 42
		MakeArray(_) => 43
		NewArray => 44
		AppendItem => 45
		AppendSpread(_) => 46
		NewObject => 47
		NewInstance(_) => 48
		InstanceOf(_) => 49
		SetField(_) => 50
		SpreadFields(_) => 51
		GetProperty(_, _) => 52
		GetIndex(_) => 53
		SetProperty(_, _) => 54
		SetIndex(_) => 55
		MakeClosure(_) => 56
		Call(_) => 57
		CallSpread(_) => 58
		MethodLookup(_, _) => 59
		CallMethod(_) => 60
		CallMethodSpread(_) => 61
		CallIndexed(_) => 62
		Construct(_) => 63
		IterStart(_) => 64
		IterNext(_) => 65
		DestructureItems(_) => 66
		ItemOf(_) => 67
		ItemsFrom(_) => 68
		CheckDestructurable(_) => 69
		PropertiesLeft(_) => 70
		EnterTry(_) => 71
		LeaveTry => 72
		Rethrow => 73
		Return => 74
		Throw(_) => 75
		Finish => 76
	}
}

## How control leaves every kind of instruction at place 10: Successors' reading
## of each, written out.
expect {
	actual = InstructionSamples.sample_instructions.map(
		|instruction| Successors.of(instruction, 10),
	)
	expected = [
		List.repeat(Falls, 21),
		[Faults, Faults, Faults, Faults, Falls, Falls, Falls, Faults],
		List.repeat(Falls, 5),
		[Jumps(13), Loops(At(8))],
		List.repeat(Branches(13), 7),
		List.repeat(Falls, 22),
		[Steps(13)],
		List.repeat(Falls, 5),
		[
			Guards({ handler: 13, kind: Catching }),
			Falls,
			Throws,
			Returns,
			Throws,
			Returns,
		],
	].join()
	actual == expected
}

## `sample_instructions` holds each kind once, in `kind_index`'s order.
expect InstructionSamples.sample_instructions.map_with_index(
	|instruction, at| InstructionSamples.kind_index(instruction) == at,
).all(|same| same)

## Bytecode's `Op` has 77 kinds. A new op: add its sample to
## InstructionSamples and raise the count.
expect InstructionSamples.sample_instructions.len() == 77
