## The typed IR between the analysis and the code writer: what x86 writes a
## program from once its kinds have settled (Lowering's `finished_code`).
##
## It starts as a typed view over the bytecode: every op is
## `Legacy(Bytecode.Op)`, at the bytecode's own place, with the facts the
## analysis settled at attached to that place. The places, the slots, the
## stack and the labels are the bytecode's, so the code written from it is
## byte for byte the code written from the bytecode. Each family of
## operations then moves from `Legacy` to typed ops of its own, and the count
## of `Legacy` ops falls to zero.
##
## x86's package exposes it (x86/roc/main.roc), and wasm builds one for its
## settled codes too (wasm/roc/Lower.roc's `program_module`), its lines
## carrying none of x86's facts. It lives with x86 while its facts are
## still written in x86's kinds (LoweringBasics.State): once a line's facts
## are a backend's own, it moves to a package of its own.
import js.Bytecode
import LoweringBasics

Intermediate :: [].{

	## A program as the backend writes it: each code it keeps, in the order
	## the codes are written, and whether it has a `try`. `backend` is what
	## a backend writes a code with beside the IR (x86: `Lowering.WrittenWith`)
	## until its families read the IR alone. Read by `Lowering.finished_code`.
	Program(backend) : {
		codes : List(Intermediate.Code(backend)),

		## Whether the program has a `try`, whose handlers read the frame
		## where no jump shows it (Lowering's `functions_trimmed`).
		trying : Bool,
	}

	## One code, by its index in the bytecode program: its lines in order,
	## its variables, and the facts the analysis settled at for the code as
	## a whole. Read by Lowering's `written_function`.
	Code(backend) : {
		index : U64,

		## One for each of the bytecode's instructions, the `n`th at place
		## `n`: a place unreached keeps its line, as the bytecode does.
		lines : List(Intermediate.Line),

		## None while every op is `Legacy`: a `Legacy` op names the
		## bytecode's slots and stack places itself. Each typed op names its
		## variables here.
		variables : List(Intermediate.Variable),

		## The slots that never hold an `Integer`: each met an `Integer` on
		## one way and another kind on another (x86/README.md, "An integer
		## kind"). Read by the walk's `integers_made`, `integer_literal` and
		## `versioned_items`.
		demoted : List(U64),

		## The bounds a loop head's `Integer` slot widens through
		## (`integer_thresholds`). Read at each jump back to a head.
		thresholds : List(I64),
		backend : backend,
	}

	## One line of a code: the command at a bytecode place, and what the
	## analysis settled at there. The place is the key of its remarks and
	## facts (Remarks.roc, Facts.roc) and of its label, a versioned loop's
	## copies each at their own places.
	Line : {
		at : U64,
		command : Intermediate.Command,

		## At a loop's head, the state its last widening left there: what
		## arrives meets it. Read where the walk reaches the place.
		widened : [Widened(LoweringBasics.State), Unwidened],

		## At a loop's head, the slots it may not take to hold no fraction
		## (IndexLowering's `at_loop_head`). Read where the walk reaches it.
		doubted : List(U64),

		## At a loop's head, whether its `Integer`s have spent their
		## thresholds and widen to ±2^53 at once (`integers_widened`). Read
		## at each jump back to it.
		spent : Bool,
	}

	## A command of the IR. `Legacy` is a bytecode instruction the backend lowers
	## as it did before the IR, from the kinds at its place; the typed ops
	## replace it, one family of operations at a time.
	Command : [Legacy(Bytecode.Op)]

	## A variable: where it lives and the family of values it holds, for its
	## whole life. Read by the typed ops' lowering.
	Variable : { home : Intermediate.Home, family : Intermediate.Family }

	## Where a variable lives: a frame slot of the bytecode's, a place on
	## the bytecode's stack (by depth), or a temporary of the IR's own that
	## neither names.
	Home : [
		Slot(U64),
		Stack(U64),
		Fresh(U64),
	]

	## The values a variable holds, and so how it is held: an integer, a
	## double, a truth, or a NaN-boxed value (Boxing.roc).
	Family : [Integer, F64, Bool, Box]
}
