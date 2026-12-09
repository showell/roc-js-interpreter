## This module is js-to-wasm's `counted` mode, an exact dynamic count of
## the WebAssembly instructions a compiled program runs: wasm's rung 1 of
## the ladder (benchmark_races/LADDER.md, wasm/SPLIT.md's "The benchmarks"), as
## x86/roc/Counter.roc is js-x86's. It takes a module and gives it one more
## global, a mutable `i64` from 0 exported as `counted`, and at the start of
## each block of each function the four instructions
##
##     global.get g, i64.const n, i64.add, global.set g
##
## where `n` is the block's static count: the instructions of the module's
## own from that start to the next one, the counter's four left out. The
## host (wasm/host.mjs) prints the global's value when `main` returns.
##
## **Where a block starts.** Wasm's control is structured, so every way
## into the middle of a body is one of a few places, and a block starts at
## each of them:
##
## - the body's first instruction, the function's entry;
## - after a `loop`, where a `br` to the loop lands;
## - after an `if`, its arm that runs when the test is nonzero;
## - after an `else`, where a zero test lands;
## - after an `end`, where a `br` to a `block` lands, and where an `if`
##   with no `else` goes on when its test is zero;
## - after a `BrIf`, which falls through when its test is zero;
## - after a `br`, a `BrTable`, a `return` and an `unreachable`, which
##   never fall through: what follows them is reached only by a label, so
##   it is a block of its own (most often one no way reaches, whose counter
##   never runs).
##
## A `call` returns to the instruction after it, so a block runs on through
## it; the callee's instructions are counted by the callee's own counters,
## and an import's (the host's printing) are not wasm's and count nothing.
## A `block` falls into what follows it and no label lands there, so it
## starts nothing. Between two starts the instructions run straight, all of
## them or, when a call traps, the program's end, so a block's counter
## times its count is exactly what it ran. A start with no instruction
## before the next (the body's end) gets no counter.
##
## The counter's instructions leave wasm's stack as they found it, so they
## are valid at any start, a value-typed `if`'s result on the stack
## included. The counted module is the program's own with the counters put
## in, never the race's build.
import Wasm

Counter :: [].{

	## The module with every function's blocks counted into a new exported
	## global, `counted`.
	counted_module : Wasm.Module -> Wasm.Module
	counted_module = |wasm| {
		global = wasm.globals.len()
		total = {
			value_type: I64,
			mutability: Mutable,
			init: I64Const(0),
		}
		count_into = |function| {
			..function,
			instructions: counted_body(function.instructions, global),
		}
		{
			..wasm,
			globals: wasm.globals.append(total),
			exports: wasm.exports.append({ name: "counted", target: Global(global) }),
			functions: wasm.functions.map(count_into),
		}
	}

	## A body with a counter at each block's start, counting into `global`.
	counted_body : List(Wasm.Instruction), U64 -> List(Wasm.Instruction)
	counted_body = |instructions, global| {
		var $out = []
		for block in blocks_of(instructions) {
			counter = counter_instructions(global, block.len())
			$out = $out.concat(counter).concat(block)
		}
		$out
	}

	## A body cut at each block's start, in order; no block is empty.
	blocks_of : List(Wasm.Instruction) -> List(List(Wasm.Instruction))
	blocks_of = |instructions| {
		var $blocks = []
		var $block = []
		for instruction in instructions {
			$block = $block.append(instruction)
			if ends_block(instruction) {
				$blocks = $blocks.append($block)
				$block = []
			}
		}
		if $block.is_empty() {
			$blocks
		} else {
			$blocks.append($block)
		}
	}
}

## Whether a block starts after an instruction.
ends_block : Wasm.Instruction -> Bool
ends_block = |instruction| match instruction {
	Loop(_) | If(_) | Else | End | BrIf(_) | Br(_) | BrTable(_) | Return | Unreachable => True
	_ => False
}

## The counter of a block of `count` instructions.
counter_instructions : U64, U64 -> List(Wasm.Instruction)
counter_instructions = |global, count| [
	GlobalGet(global),
	I64Const(count.to_i64_wrap()),
	I64Add,
	GlobalSet(global),
]

## A count down of local 0 from N, its loop worked out by hand. The body is
## Wasm.roc's own example's loop:
##
##     block, loop, local.get 0, i32.eqz, br_if 1,
##     local.get 0, i32.const 1, i32.sub, local.set 0, br 0, end, end
##
## Its blocks start at the entry (`block`, `loop`: 2), after the `loop` (the
## test, `local.get`, `i32.eqz`, `BrIf`: 3), after the `BrIf` (the step to
## its `br`: 5), after the `br` (the loop's `end`: 1) and after that `end`
## (the block's `end`: 1). Nothing reaches the last two: the loop is left
## only by the `BrIf`, whose label is the `block`'s, so it lands past both
## `end`s. So N trips run 2 at the entry, 3 at the test N + 1 times and 5 at
## the step N times: 5 + 8N. wasm/counted.shale holds the same arithmetic at
## the host, for a loop js-to-wasm makes.
expect {
	body = [
		Block(Empty),
		Loop(Empty),
		LocalGet(0),
		I32Eqz,
		BrIf(1),
		LocalGet(0),
		I32Const(1),
		I32Sub,
		LocalSet(0),
		Br(0),
		End,
		End,
	]
	Counter.blocks_of(body).map(|block| block.len()) == [2, 3, 5, 1, 1]
}

## The counted body: each block's counter before it, into global 4.
expect {
	body = [
		I32Const(1),
		If(Empty),
		Nop,
		Else,
		Nop,
		End,
		Nop,
	]
	wanted = [
		GlobalGet(4),
		I64Const(2),
		I64Add,
		GlobalSet(4),
		I32Const(1),
		If(Empty),
		GlobalGet(4),
		I64Const(2),
		I64Add,
		GlobalSet(4),
		Nop,
		Else,
		GlobalGet(4),
		I64Const(2),
		I64Add,
		GlobalSet(4),
		Nop,
		End,
		GlobalGet(4),
		I64Const(1),
		I64Add,
		GlobalSet(4),
		Nop,
	]
	body_bytes(Counter.counted_body(body, 4)) == body_bytes(wanted)
}

## An empty body has no counter, and a body ending in a block's start has
## none after it.
expect {
	sizes = Counter.blocks_of([Nop, Return]).map(|block| block.len())
	Counter.counted_body([], 0).is_empty() and sizes == [2]
}

## The counted module has one global more, a mutable i64 from 0, exported as
## `counted` by its index.
expect {
	bytes = Wasm.module_bytes(Counter.counted_module(empty_module))
	global_section = "06 06 01 7e 01 42 00 0b"
	export_section = "07 0b 01 07 63 6f 75 6e 74 65 64 03 00"
	Wasm.hex_text(bytes.drop_first(8)) == "${global_section} ${export_section}"
}

## A module of no parts, for the expects.
empty_module : Wasm.Module
empty_module = {
	types: [],
	function_imports: [],
	functions: [],
	tables: [],
	memories: [],
	globals: [],
	exports: [],
	element_segments: [],
	data_segments: [],
}

## The bytes of a module whose one function's body is `instructions`, for
## the expects: an instruction has no equality of its own (an `F64Const`'s
## double has none), so a body is held by its bytes, as Lower.roc's are.
body_bytes : List(Wasm.Instruction) -> List(U8)
body_bytes = |instructions| {
	function = { type_index: 0, locals: [], instructions }
	Wasm.module_bytes({ ..empty_module, functions: [function] })
}
