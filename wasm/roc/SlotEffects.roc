## This module is the one home of which frame slots each bytecode instruction
## reads and writes (js/roc/Bytecode.roc's `Op`), as wasm's analyses read
## them: the reset's walk and its liveness (PassReset.roc), the lowering's
## counter, presize and hoisting proofs and its top-level constants
## (LowerLoops.roc, LowerHoisting.roc, LowerContext.roc), and the codes a
## program reaches (Kinds.roc).
##
## **IT IS AN ALLOW-LIST.** Every instruction wasm lowers is named here,
## each with its slots, and one that touches none says so. An instruction
## it doesn't name is `Unnamed`, which each user takes as the worst case:
## the walk refuses it, liveness holds every slot live there, and a proof
## that reads writes proves nothing. The ones left unnamed are those the
## lowering refuses wherever they run (LowerInstructions.roc's `instruction_made`): a
## `try` or a `throw`, `??` and `?.`, a spread, a pattern, `new` and the
## rest.
import js.Bytecode

SlotEffects :: [].{

	## The slots an instruction reads, those it writes, and the one whose
	## value it puts on the stack (`Loads`). A slot both read and written
	## (`++`, `s += e`) keeps its earlier value live.
	Effect : {
		reads : List(U64),
		writes : List(U64),
		loads : [Loads(U64), LoadsNone],
	}

	## The instruction's slots, or `Unnamed` for one wasm doesn't lower.
	of : Bytecode.Op -> Try(SlotEffects.Effect, [Unnamed])
	of = |instruction| match instruction {
		LoadLocal(slot) | PeekBoxed(slot) => Ok({ ..read_only(slot), loads: Loads(slot) })
		LoadBoxed({ slot, .. }) => Ok({ ..read_only(slot), loads: Loads(slot) })
		StoreLocal(slot) | SetLocal(slot) | SetBoxed(slot) | NewBox(slot) => Ok(written_only(slot))
		StoreBoxed({ slot, .. }) => Ok(written_only(slot))
		# A fresh box holding what the slot's box holds: the same value.
		CopyBox(slot) => Ok(read_and_written(slot))
		UpdateLocal({ slot, .. }) | AppendLocal({ slot, .. }) => Ok(read_and_written(slot))
		UpdateBoxed({ slot, .. }) => Ok(read_and_written(slot))
		# The array in `slot`, its place in the slot after, moved on.
		IterNext({ slot, .. }) => Ok({ ..read_and_written(slot + 1), reads: [slot, slot + 1] })
		# The boxes it captures, read where the closure is made.
		MakeClosure({ captures, .. }) => Ok({ ..untouched, reads: captures })
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined => Ok(untouched)
		Pop | Duplicate | DuplicatePair | Nip | Swap | Rotate => Ok(untouched)
		LoadBuiltin(_) | MissingName(_) | Unary(_, _) | Binary(_, _) => Ok(untouched)
		TemplatePart(_, _) | MakeArray(_) | NewObject => Ok(untouched)
		NewInstance(_) | SetField(_) => Ok(untouched)
		GetProperty(_, _) | GetIndex(_) | SetProperty(_, _) | SetIndex(_) => Ok(untouched)
		UpdateProperty(_) | Call(_) | MethodLookup(_, _) | CallMethod(_) => Ok(untouched)
		IterStart(_) => Ok(untouched)
		Jump(_) | Loop(_) | JumpIfFalse(_) | SkipIfFalsy(_) | SkipIfTruthy(_) => Ok(untouched)
		JumpIfSame(_) | Return | Finish => Ok(untouched)
		_ => Err(Unnamed)
	}
}

## An instruction that reads and writes no slot.
untouched : SlotEffects.Effect
untouched = { reads: [], writes: [], loads: LoadsNone }

read_only : U64 -> SlotEffects.Effect
read_only = |slot| { ..untouched, reads: [slot] }

written_only : U64 -> SlotEffects.Effect
written_only = |slot| { ..untouched, writes: [slot] }

## A slot read and written, its earlier value kept live.
read_and_written : U64 -> SlotEffects.Effect
read_and_written = |slot| { ..untouched, reads: [slot], writes: [slot] }

## An instruction wasm doesn't lower is unnamed; one that touches no slot
## says so.
expect {
	SlotEffects.of(Refuse("no")) == Err(Unnamed)
		and SlotEffects.of(Pop) == Ok(untouched)
		and SlotEffects.of(IterNext({ slot: 4, exit: 2 }))
			== Ok({
				..untouched,
				reads: [4, 5],
				writes: [5],
			})
}
