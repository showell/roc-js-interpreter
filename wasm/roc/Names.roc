## This module holds a module's name section (the WebAssembly spec's custom
## section `name`, its function names' subsection), so a profiler and a
## stack name each of the program's functions. JsToWasm.roc appends it after
## the bytes Wasm.roc writes (`Wasm.module_bytes`), the last section, so the
## module's own sections are untouched: an engine reads the section for
## names alone, and a module with it prints what it printed without.
##
## Each code is named by the name its closure is made with (a top-level
## declaration's, a nested one's or a method's), and the program's own code
## `main`; a code no closure names stays unnamed. The runtime's routines,
## which follow the codes, are named `runtime.` and their own names
## (Printing.routine_names), so a profile says which one took the time.
## The names come from the compiled program (js/roc's Compile), whose codes
## are the lowered program's one for one: the program wasm lowers
## (Kinds.roc) has each code rewritten in its place and none added
## (x86/roc/CountedWalks.roc, Inlining.roc), so a code's index names the
## same function in both.
import js.Bytecode
import js.Compile
import js.Parser

Names :: [].{

	## The name section of `program`'s codes, each code's function being
	## `first` (the module's imported functions' count) more than its
	## index, and of the runtime's `routines` after them, by their names in
	## order: the id 0, its size, `name`, then the subsection 1 of each named
	## function's index and name. Nothing when no function is named.
	section : Bytecode.Program, { first : U64, routines : List(Str) } -> List(U8)
	section = |program, { first, routines }| {
		unnamed : Dict(U64, Str)
		unnamed = Dict.empty()
		var $made = unnamed
		for each in program.codes {
			for instruction in each.ops {
				match instruction {
					MakeClosure({ code, definition, .. }) => {
						$made = $made.insert(code, definition.unbox().name)
					}
					_ => {}
				}
			}
		}
		var $count = 0
		var $map = []
		$made = $made.insert(program.main, "main")
		for index in 0..<program.codes.len() {
			match $made.get(index) {
				Ok(name) => {
					$count = $count + 1
					$map = append_name(append_unsigned($map, first + index), name)
				}
				Err(_) => {}
			}
		}
		var $routine = first + program.codes.len()
		for name in routines {
			$count = $count + 1
			$map = append_name(append_unsigned($map, $routine), "runtime.${name}")
			$routine = $routine + 1
		}
		if $count == 0 {
			[]
		} else {
			entries = append_unsigned([], $count).concat($map)
			subsection = append_unsigned([1], entries.len()).concat(entries)
			contents = append_name([], "name").concat(subsection)
			append_unsigned([0], contents.len()).concat(contents)
		}
	}
}

## A program of one function `f`, after two imports: `f`'s code is
## function 2, and the program's own, compiled last, is function 3, `main`.
expect {
	source = "function f() { return 1; } f();"
	tree = Parser.program_of(source, Core) ?? crash "Names: a program that parses"
	program = Compile.program(tree) ?? crash "Names: a program that compiles"
	named = [0x02, 0x02, 0x01, 0x66, 0x03, 0x04, 0x6d, 0x61, 0x69, 0x6e]
	header = [0x00, 0x11, 0x04, 0x6e, 0x61, 0x6d, 0x65, 0x01, 0x0a]
	Names.section(program, { first: 2, routines: [] }) == header.concat(named)
}

## A runtime routine after those two codes is function 4, `runtime.` its
## name.
expect {
	source = "function f() { return 1; } f();"
	tree = Parser.program_of(source, Core) ?? crash "Names: a program that parses"
	program = Compile.program(tree) ?? crash "Names: a program that compiles"
	routine = [0x04, 0x09].concat(Str.to_utf8("runtime.r"))
	named = [0x03, 0x02, 0x01, 0x66, 0x03, 0x04, 0x6d, 0x61, 0x69, 0x6e].concat(routine)
	header = [0x00, 0x1c, 0x04, 0x6e, 0x61, 0x6d, 0x65, 0x01, 0x15]
	Names.section(program, { first: 2, routines: ["r"] }) == header.concat(named)
}

## `value`'s unsigned LEB128 appended to `out`.
append_unsigned : List(U8), U64 -> List(U8)
append_unsigned = |out, value| {
	low = value.rem_by(128).to_u8_wrap()
	rest = value.div_trunc_by(128)
	if rest == 0 {
		out.append(low)
	} else {
		append_unsigned(out.append(low + 128), rest)
	}
}

## A name's length and its UTF-8 bytes appended to `out`.
append_name : List(U8), Str -> List(U8)
append_name = |out, name| {
	bytes = name.to_utf8()
	append_unsigned(out, bytes.len()).concat(bytes)
}
