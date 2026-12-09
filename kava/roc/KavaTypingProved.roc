## This module holds what the type rules (KavaTyping.roc) proved, which the
## compilers read (kava/README.md, "What the type rules hand on"): each
## expression's and binding's type by its place, each function's signature,
## and each integer operation's trap.
import KavaTypes
import js.Ast

KavaTypingProved :: [].{

	## A place an integer's operation traps, by the token that places it.
	Trap : {
		at : Ast.Where,
		kind : [
			Overflow,
			Remainder,
			Negated,
			Compound(Str),
			Stepped(Ast.Step, Ast.Fixity),
			Divided,
			Floored,
			Converted(KavaTypes.Shape),
			Kept,
			Wrapped,
			Absolute,
			Powered,
			Indexed,
			Stored,
			Missing,
		],
		scalar : KavaTypes.Shape,
	}

	## What the pass found: each trap's place, and each declared field's,
	## whose value the tree doesn't hold; and the types it proved, for the
	## compilers (kava/README.md's "What the type rules hand on"): each named
	## local's and parameter's by its declaring place, each operation's by
	## its node and the place its bytecode carries, and each function's
	## signature by its site. A place with no proved type is absent.
	Proved : {
		traps : List(KavaTypingProved.Trap),
		declared_fields : List(Ast.Where),
		bindings : Dict(Ast.Where, KavaTypes.Shape),
		expressions : Dict(KavaTypingProved.Site, KavaTypes.Shape),
		signatures : Dict(Ast.Where, KavaTypingProved.Signature),
	}

	## Nothing proved: an untyped program's, which the pass doesn't walk.
	nothing_proved : KavaTypingProved.Proved
	nothing_proved = {
		traps: [],
		declared_fields: [],
		bindings: Dict.empty(),
		expressions: Dict.empty(),
		signatures: Dict.empty(),
	}

	## An operation by its node and the place the js bytecode carries for it. An
	## operation's node is its kind, as the bytecode names it: `Binary` an
	## operator's `Binary(op, at)`, a compound assignment's too (`x += e`, at the
	## assignment); `Unary` a `Unary(op, at)`; `Step` a `++` or `--`
	## (`UpdateLocal`'s and the others' `step.at`); `Call` a call's `Call`,
	## `CallMethod` or conversion, at its `(`; `Member` a property read's
	## `GetProperty(key, at)`, at its `.`; `Index` an item read's `GetIndex(at)`,
	## at its `[`; `ArrayLit` an array written out in a typed place that keeps it,
	## at its `[` (`KavaTypingExpressions.array_type`): a declaration, an
	## argument, a `return`, a `?:` arm, an item, a field, but not a place that
	## only reads its items (`KavaTypingSweep.without_consumed_site`: a Set's
	## source, a spread's); `Rest` a destructuring's rest copy of a typed array,
	## at the rest's name (`KavaTypingExpressions.take_apart`).
	Site : { node : [Binary, Unary, Step, Call, Member, Index, ArrayLit, Rest], at : Ast.Where }

	## A type the pass proved, or none.
	Proof : [Proved(KavaTypes.Shape), Unknown]

	## A function's types as the pass judged them: each name its parameters
	## bind, in order, and its result, `Unknown` where none is proved.
	Signature : {
		name : Str,
		parameters : List({ name : Str, proof : KavaTypingProved.Proof }),
		result : KavaTypingProved.Proof,
	}
}
