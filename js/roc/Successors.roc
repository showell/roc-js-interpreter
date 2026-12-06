## This module is the one home of each bytecode instruction's successors
## (Bytecode.roc's `Op`), its edges in the code's control-flow graph: where
## control may go after it, on to the next place, to a jump's target, to a
## handler, or out of the function. The compilers' walks and
## rewrites read it, each through the view that is its reading: every
## target (`target_of`), the places a way goes on to (`next_places`), the
## places a jump lands on (`jump_landing`) and those a forward jump lands
## on (`forward_landing`).
##
## A target is a place of the same code: every jump is relative to the
## instruction after it (Bytecode.roc's header). Whether a target lies past
## the code's end is each reader's comparison with the code's size.
import Bytecode

Successors :: [].{

	## The shape of an instruction's successors: how control leaves it.
	Shape : [
		# On to the next place only.
		Falls,
		# A `Jump`: forward to its target only.
		Jumps(U64),
		# A `Loop`: back to its target only.
		Loops(Successors.Destination),
		# A conditional jump: to its target, or on to the next place.
		Branches(U64),
		# An `IterNext`: on to the next place with the next item, or past the
		# array's end to its exit.
		Steps(U64),
		# An `EnterTry`: on to the next place, a throw before its `LeaveTry`
		# landing at the handler.
		Guards({ handler : U64, kind : Bytecode.Handling }),
		# A `Return` or the program's `Finish`.
		Returns,
		# A `Throw` or a `Rethrow`.
		Throws,
		# An instruction that throws or refuses whenever it runs, laid out
		# with code after it: a name declared nowhere, a variable read before
		# its declaration, a constant assigned, a constant stepped, a refusal.
		Faults,
	]

	## A `Loop`'s target: a place, or before the code's start when it goes
	## back further than the place after it.
	Destination : [At(U64), BeforeStart]

	## How control leaves the instruction at `at`.
	of : Bytecode.Op, U64 -> Successors.Shape
	of = |instruction, at| match instruction {
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined => Falls
		Pop | Duplicate | DuplicatePair | Nip | Swap | Rotate => Falls
		LoadLocal(_) | StoreLocal(_) | SetLocal(_) | LoadBoxed(_) | PeekBoxed(_) => Falls
		StoreBoxed(_) | SetBoxed(_) | NewBox(_) | CopyBox(_) | LoadBuiltin(_) => Falls
		AppendLocal(_) | UpdateLocal(_) | UpdateBoxed(_) => Falls
		UpdateProperty(_) | UpdateIndex(_) => Falls
		Unary(_, _) | Binary(_, _) | TemplatePart(_, _) => Falls
		MakeArray(_) | NewArray | AppendItem | AppendSpread(_) | NewObject | NewInstance(_) => Falls
		InstanceOf(_) | SetField(_) | SpreadFields(_) => Falls
		GetProperty(_, _) | GetIndex(_) | SetProperty(_, _) | SetIndex(_) => Falls
		MakeClosure(_) | Call(_) | CallSpread(_) | MethodLookup(_, _) | CallMethod(_) => Falls
		CallMethodSpread(_) | CallIndexed(_) | Construct(_) | IterStart(_) => Falls
		DestructureItems(_) | ItemOf(_) | ItemsFrom(_) | CheckDestructurable(_) => Falls
		PropertiesLeft(_) | LeaveTry => Falls
		Jump(skip) => Jumps(at + 1 + skip)
		Loop(back) =>
			if back <= at + 1 {
				Loops(At(at + 1 - back))
			} else {
				Loops(BeforeStart)
			}
		JumpIfFalse(skip) | SkipIfFalsy(skip) | SkipIfTruthy(skip) => Branches(at + 1 + skip)
		SkipIfDefined(skip) | SkipIfNotUndefined(skip) => Branches(at + 1 + skip)
		JumpIfSame(skip) | ShortIfNullish(skip) => Branches(at + 1 + skip)
		IterNext({ slot: _, exit }) => Steps(at + 1 + exit)
		EnterTry({ handler, kind }) => Guards({ handler: at + 1 + handler, kind })
		Return | Finish => Returns
		Throw(_) | Rethrow => Throws
		MissingName(_) | ThrowUnready(_) | ThrowConstant(_) => Faults
		UpdateFixed(_) | Refuse(_) => Faults
	}

	## Every place a shape names, a handler's included: what a rewrite that
	## moves instructions re-aims. A `Loop` before the code's start names no
	## place a rewrite can aim at, and stops the compiler.
	target_of : Successors.Shape -> Try(U64, [NoJump])
	target_of = |shape| match shape {
		Jumps(target) | Loops(At(target)) | Branches(target) | Steps(target) => Ok(target)
		Guards({ handler, kind: _ }) => Ok(handler)
		Loops(BeforeStart) => crash "Successors.target_of: a Loop before the code's start"
		Falls | Returns | Throws | Faults => Err(NoJump)
	}

	## The places control may go to from the instruction at `at`, a jump's
	## target first: a handler's way counts, and a fault, laid out with code
	## after it, goes on to that code. A `Loop` before the code's start stops
	## the compiler.
	next_places : Successors.Shape, U64 -> List(U64)
	next_places = |shape, at| match shape {
		Jumps(target) | Loops(At(target)) => [target]
		Branches(target) | Steps(target) => [target, at + 1]
		Guards({ handler, kind: _ }) => [handler, at + 1]
		Falls | Faults => [at + 1]
		Loops(BeforeStart) => crash "Successors.next_places: a Loop before the code's start"
		Returns | Throws => []
	}

	## The place a jump lands on: a `Jump`'s, a `Loop`'s, a conditional
	## jump's or an `IterNext`'s exit; a handler is reached by a throw, not a
	## jump, and a `Loop` before the code's start lands nowhere.
	jump_landing : Successors.Shape -> Try(U64, [NoJump])
	jump_landing = |shape| match shape {
		Jumps(target) | Loops(At(target)) | Branches(target) | Steps(target) => Ok(target)
		Loops(BeforeStart) | Guards(_) | Falls | Returns | Throws | Faults => Err(NoJump)
	}

	## The place a forward jump lands on: a `Jump`'s or a conditional jump's,
	## never a `Loop`'s, an `IterNext`'s exit or a handler.
	forward_landing : Successors.Shape -> Try(U64, [NoJump])
	forward_landing = |shape| match shape {
		Jumps(target) | Branches(target) => Ok(target)
		Loops(_) | Steps(_) | Guards(_) | Falls | Returns | Throws | Faults => Err(NoJump)
	}
}

## A forward jump and a loop's jump back, each to its target; `Loop(0)` goes
## back to the place after it.
expect {
	actual = [
		Successors.of(Jump(3), 5),
		Successors.of(Loop(4), 9),
		Successors.of(Loop(0), 9),
		Successors.of(Loop(11), 9),
	]
	actual == [
		Jumps(9),
		Loops(At(6)),
		Loops(At(10)),
		Loops(BeforeStart),
	]
}

## Every shape's targets, as a rewrite re-aims them (a `Loop` before the
## start crashes, so it isn't here).
expect {
	[
		(Jumps(14), Ok(14)),
		(Loops(At(4)), Ok(4)),
		(Branches(13), Ok(13)),
		(Steps(15), Ok(15)),
		(Guards({ handler: 16, kind: Catching }), Ok(16)),
		(Falls, Err(NoJump)),
		(Faults, Err(NoJump)),
		(Returns, Err(NoJump)),
		(Throws, Err(NoJump)),
	].all(|(shape, target)| Successors.target_of(shape) == target)
}

## Every shape's next places at place 10, a jump's target first (a `Loop`
## before the start crashes, so it isn't here).
expect {
	[
		(Jumps(14), [14]),
		(Loops(At(4)), [4]),
		(Branches(13), [13, 11]),
		(Steps(15), [15, 11]),
		(Guards({ handler: 16, kind: Catching }), [16, 11]),
		(Falls, [11]),
		(Faults, [11]),
		(Returns, []),
		(Throws, []),
	].all(|(shape, places)| Successors.next_places(shape, 10) == places)
}

## Where every shape's jump lands: no handler, no `Loop` before the start.
expect {
	[
		(Jumps(14), Ok(14)),
		(Loops(At(4)), Ok(4)),
		(Loops(BeforeStart), Err(NoJump)),
		(Branches(13), Ok(13)),
		(Steps(15), Ok(15)),
		(Guards({ handler: 16, kind: Catching }), Err(NoJump)),
		(Falls, Err(NoJump)),
		(Faults, Err(NoJump)),
		(Returns, Err(NoJump)),
		(Throws, Err(NoJump)),
	].all(|(shape, landing)| Successors.jump_landing(shape) == landing)
}

## Where every shape's forward jump lands: no `Loop` (`Loop(0)` among them),
## no `IterNext` exit, no handler.
expect {
	[
		(Jumps(14), Ok(14)),
		(Loops(At(11)), Err(NoJump)),
		(Loops(At(4)), Err(NoJump)),
		(Loops(BeforeStart), Err(NoJump)),
		(Branches(13), Ok(13)),
		(Steps(15), Err(NoJump)),
		(Guards({ handler: 16, kind: Catching }), Err(NoJump)),
		(Falls, Err(NoJump)),
		(Faults, Err(NoJump)),
		(Returns, Err(NoJump)),
		(Throws, Err(NoJump)),
	].all(|(shape, landing)| Successors.forward_landing(shape) == landing)
}
