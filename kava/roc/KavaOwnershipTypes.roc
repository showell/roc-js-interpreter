## This module holds the types the ownership rules' parts share (the rules
## are KavaOwnership.roc's header), and the small facts of a place in the
## program's text that every part reads.
import js.Ast
import js.Lexer
import KavaTypes

KavaOwnershipTypes :: [].{

	Hold : [Shared, Owned, Lent, InOut]

	## A held variable's declared type, when it has one: what says whether its
	## items are values (numbers, strings, booleans, bigints), which are never
	## changed in place and so are shared freely.
	Typing : [Typed(KavaTypes.Shape), Untyped]

	## A place in the program's text.
	Place : { line : U64, column : U64 }

	## A parameter's name and how it is held.
	Held : { name : Str, hold : KavaOwnershipTypes.Hold }

	## What the reader found of the annotations, by their places: each name
	## `own let` or `own const` declares, each function's parameters' holds
	## (by the place its function starts at, as the subset's parser places
	## it), and each argument written `own`, `lent` or `inout`.
	Facts : {
		owned : List(
			{
				line : U64,
				column : U64,
				fixed : Bool,
				shape : KavaOwnershipTypes.Typing,
			},
		),
		parameters : List(
			{
				line : U64,
				column : U64,
				holds : List(KavaOwnershipTypes.Held),
				shapes : List({ name : Str, shape : KavaOwnershipTypes.Typing }),
			},
		),
		arguments : List(
			{
				line : U64,
				column : U64,
				hold : KavaOwnershipTypes.Hold,
			},
		),
	}

	## An owned append: the place of the name appended to, where its `+`
	## stands as the compiled code places it, and its form.
	Append : {
		name : KavaOwnershipTypes.Place,
		operator : KavaOwnershipTypes.Place,
		form : [Plus, PlusAssign],
	}

	## How a variable is held; `Part` is an item lent by the container named,
	## a loop's item or a callback's parameter over its items.
	Mode : [
		Plain,
		Owned,
		OwnedConst,
		InOut,
		LentParameter,
		Part(KavaOwnershipTypes.Container),
	]

	## The container a `Part` is an item of: its name, for a message, and
	## its variable, which says which container it is (a nested function's
	## own container may share a lent parameter's name).
	Container : { name : Str, variable : KavaOwnershipTypes.Variable }

	Status : [Live, Spent(U64), MaybeSpent(U64)]

	## A variable, by the scope it lives in (numbered as the walk meets
	## scopes) and its place there (Resolve's).
	Variable : { scope : U64, index : U64 }

	Tracked : {
		variable : KavaOwnershipTypes.Variable,
		name : Str,
		mode : KavaOwnershipTypes.Mode,
		status : KavaOwnershipTypes.Status,
		# The function the variable belongs to, by its scope's number.
		owner : U64,
		shape : KavaOwnershipTypes.Typing,
	}

	## What a way through the program knows: each variable it tracks.
	Path : List(KavaOwnershipTypes.Tracked)

	## A function the program declares, by the variable that names it, and
	## its parameters' holds.
	Callee : {
		variable : KavaOwnershipTypes.Variable,
		name : Str,
		holds : List(KavaOwnershipTypes.Held),
	}

	## What the walk gathers whatever way it takes.
	Gathered : {
		serial : U64,
		moves : List(KavaOwnershipTypes.Place),
		appends : List(KavaOwnershipTypes.Append),
		captured : List(KavaOwnershipTypes.Variable),
		# By the variable that names each, so a call finds its callee at once.
		callees : Dict(KavaOwnershipTypes.Variable, KavaOwnershipTypes.Callee),
		matched : List(KavaOwnershipTypes.Place),
		# Each variable spent anywhere, as it was then, for a `catch`.
		spent : List(KavaOwnershipTypes.Tracked),
		takes : List(KavaOwnershipTypes.Place),
		take_calls : List(KavaOwnershipTypes.Place),
	}

	## Where the walk stands: the facts, the scopes around it by number
	## (innermost last), the function it is in, and whether a pattern being
	## bound declares its names, which takes no assignment's checks.
	Walk : {
		facts : KavaOwnershipTypes.Facts,
		scopes : List(U64),
		function : U64,
		declaring : Bool,
	}

	## The walk at a place in the program: its path, what it gathered, and
	## where it stands.
	Flow : {
		path : KavaOwnershipTypes.Path,
		gathered : KavaOwnershipTypes.Gathered,
		walk : KavaOwnershipTypes.Walk,
	}

	Jump : {
		kind : [Breaks, Continues],
		label : Ast.Label,
		path : KavaOwnershipTypes.Path,
	}

	## Where a statement leaves: the path that falls out of it, if any, its
	## jumps, and what was gathered.
	Out : {
		falls : [Falls(KavaOwnershipTypes.Path), Ends],
		jumps : List(KavaOwnershipTypes.Jump),
		gathered : KavaOwnershipTypes.Gathered,
	}

	## One pass of a loop, from its head: the paths that leave the loop, those
	## that come back to its head, and how the pass ended.
	Pass : {
		leaving_paths : List(KavaOwnershipTypes.Path),
		back_paths : List(KavaOwnershipTypes.Path),
		out : KavaOwnershipTypes.Out,
	}

	## What the value a name stands for is to the code around it.
	Handling : [Kept, Lent, Moved, Handed, LentForChange, Test]

	## A callback over a held container's items: the numbers of its
	## parameters that are the items, the container's name, and the items'
	## type.
	Items : [
		Items(
			{
				numbers : List(U64),
				container : KavaOwnershipTypes.Container,
				shape : KavaOwnershipTypes.Typing,
			},
		),
		NoItems,
	]

	## An expression that reaches into a held variable (`Held`, the variable
	## and the type of what was reached) and how: an item read (`xs[i]`), a
	## field (`o.k`), or a method that gives an item back (`m.get(k)`).
	Reached : { root : KavaOwnershipTypes.Tracked, shape : KavaOwnershipTypes.Typing }

	Reach : [Item, Field(Str), Got(Str)]

	fault_at : Ast.Where, Str -> Lexer.Fault
	fault_at = |at, why| {
		why: why,
		line: at.line,
		column: at.column,
	}

	is_place : Ast.Where, KavaOwnershipTypes.Place -> Bool
	is_place = |at, place| at.line == place.line and at.column == place.column

	place_of : Ast.Where -> KavaOwnershipTypes.Place
	place_of = |at| { line: at.line, column: at.column }
}
