app [main!] {
	js: "../../js/roc/main.roc",
	kava: "../../kava/roc/main.roc",
	pf: platform "../../native/platform/main.roc",
}

# The JavaScript subset compiled to a static Linux x86-64 executable: the
# program is parsed and compiled to bytecode by js/roc's own front end, as
# js-vm compiles it, then lowered to machine code (Lowering.roc), assembled
# (Assembly.roc) and wrapped as an executable (Elf.roc), every byte here.
#
#   js-x86 "<program>"
#   js-x86 "<program>" inlined    # the sites Inlining put in line
#   js-x86 "<program>" versioned  # the loops Versioning placed twice
#   js-x86 "<program>" guardsflip # the executable, every side exit also taken often
#   js-x86 "<program>" labels     # each label's offset in the code
#   js-x86 "<program>" posts      # how the post-passes ran (RuntimePosts)
#   js-x86 "<program>" counted    # the executable, counting its blocks (Counter)
#   js-x86 "<program>" countmap   # each counter's place in the uncounted code
#   js-x86 "<program>" remarks    # what the passes did and didn't do (Remarks)
#   js-x86 "<program>" facts      # what the lowering proved, place by place (Facts)
#
# It runs on the native platform (native/README.md), whose one effect,
# Echo.write!, writes text to stdout, so it prints the executable's bytes
# as hex (X86.hex_text: two lowercase digits a byte, a space between) and
# nothing else; x86/fib.shale turns the hex back into the file. A program
# the parser refuses, one the bytecode compiler refuses, and one that uses
# what the lowering doesn't compile yet each end with a line
# `js-x86: <why>` and exit 1.
#
#   js-x86 "<program>" stop=<phase>
#
# runs the compile only as far as one phase and prints one number of what
# it made, for x86/buildtime.shale's phase profile:
# the time of each phase is the difference of two such runs. The phases are
# in `stopped_at`.
#
#   js-x86 kava [file=<name>] "<program>" [<mode>]
#
# compiles a KavaScript program (kava/README.md) in any of those modes,
# its file's name the one its traps' messages give (`program.kava` unless
# named), as checked mode's do: `kava: i32 overflow: a + b (sum.kava, line
# 4)`. It
# is read by kava's own front end (kava.KavaProgram, a package): the
# reader's facts, kava's static rules and ownership rules judged, and the
# subset's tree of its text with the additions blanked out, each byte where
# it was, which is the tree compiled here. One parser, one tree: the facts
# the program states are carried forward, never stripped and inferred
# again. A program kava refuses ends with a line `js-x86: kava: <why> (line
# <n>, column <n>)` and exit 1. The proved types' traps are compiled
# (TypedLowering.roc): each throws the Error checked mode throws. A `.js`
# program, given without `kava`, compiles as it always has.
import pf.Echo
import js.Ast
import js.Compile
import js.Parser
import kava.KavaFacts
import kava.KavaOwnership
import kava.KavaProgram
import kava.KavaProved
import kava.KavaTyping
import Assembly
import Counter
import Elf
import Facts
import Forwarding
import Jumps
import LaidOut
import Lowering
import LoweringBasics
import Moves
import Registers
import Remarks
import RuntimeCode
import RuntimePosts
import X86

main! = |arguments| {
	(src, rest) = match (arguments.get(0), arguments.get(1)) {
		(Ok("kava"), Ok(named)) if named.starts_with("file=") =>
			match arguments.get(2) {
				Ok(text) => (
					{ text, dialect: Annotated(named.drop_prefix("file=")) },
					arguments.drop_first(3),
				)
				Err(_) => return write_usage!()
			}
		(Ok("kava"), Ok(text)) => {
			unnamed = Annotated("program.kava")
			({ text, dialect: unnamed }, arguments.drop_first(2))
		}
		(Ok(text), _) => ({ text, dialect: Plain }, arguments.drop_first(1))
		_ => return write_usage!()
	}
	match (rest.get(0), rest.get(1)) {
		(Err(_), _) => write_program!(src, { flip: False })
		(Ok("guardsflip"), Err(_)) => write_program!(src, { flip: True })
		(Ok("inlined"), Err(_)) => write_inlined!(src)
		(Ok("versioned"), Err(_)) => write_versioned!(src)
		(Ok("labels"), Err(_)) => write_labels!(src)
		(Ok("posts"), Err(_)) => write_posts!(src)
		(Ok("counted"), Err(_)) => write_counted!(src)
		(Ok("countmap"), Err(_)) => write_count_map!(src)
		(Ok("remarks"), Err(_)) => write_remarks!(src)
		(Ok("registers"), Err(_)) => write_registers!(src)
		(Ok("facts"), Err(_)) => write_facts!(src)
		(Ok(phase), Err(_)) => write_stopped!(src, phase)
		_ => write_usage!()
	}
}

write_usage! : () => Try({}, [Exit(I8)])
write_usage! = || {
	lowerings = "inlined | versioned | guardsflip | labels | posts | remarks | registers | facts"
	modes = "${lowerings} | counted | countmap | stop=<phase>"
	Echo.write!("usage: js-x86 [kava [file=<name>]] \"<program>\" [${modes}]\n")
	Err(Exit(2))
}

## A program to compile: its text, and whether it is plain JavaScript,
## compiled as it is, or KavaScript with its annotations, read by kava's
## front end first, from the file it names.
Source : { text : Str, dialect : [Plain, Annotated(Str)] }

## A program's tree, what kava's ownership rules found in it, the traps
## its type rules found, its functions' signatures, the kinds its types
## prove and the declaration places they prove integers (nothing for
## JavaScript), or why it has none.
Read : {
	tree : Ast.Program,
	found : KavaOwnership.Found,
	traps : List(KavaFacts.Trapped),
	signatures : List(LoweringBasics.Signature),
	kinds : LoweringBasics.ProvedKinds,
	integers : Dict(Ast.Where, { low : I64, high : I64 }),
}

## The program read: JavaScript by the subset's parser, KavaScript by
## kava's front end, whose tree is the same parser's of its text with the
## additions blanked out.
read_of : Source -> Try(Read, Str)
read_of = |{ text, dialect }| {
	placed = |fault| "${fault.why} (line ${fault.line.to_str()}, column ${fault.column.to_str()})"
	match dialect {
		Plain =>
			match Parser.program_of(text, Core) {
				Ok(tree) => {
					unannotated = { moves: [], appends: [], takes: [], take_calls: [] }
					Ok({
						tree,
						found: unannotated,
						traps: [],
						signatures: [],
						kinds: LoweringBasics.nothing_proved,
						integers: Dict.empty(),
					})
				}
				Err(fault) => Err(placed(fault))
			}
		Annotated(file) =>
			match KavaProgram.read({
				file,
				text,
				claims: Checked,
				additions: EnforcedOnly,
			}) {
				# A class's declared field isn't compiled yet, so a program with one
				# is refused (KavaTyping.compile_refusal).
				Ok(read) =>
					match KavaTyping.compile_refusal(read.typing) {
						Err(fault) => Err("kava: ${placed(fault)}")
						Ok({}) => {
							kinds = KavaProved.kinds(
								read.tree,
								{ typing: read.typing, tokens: read.reader.tokens },
							)
							Ok({
								tree: read.tree,
								found: read.found,
								traps: read.traps,
								signatures: LoweringBasics.kava_signatures(
									KavaProved.signatures(read.typing),
								),
								kinds: LoweringBasics.kava_kinds(kinds),
								integers: LoweringBasics.kava_integers(kinds.bindings),
							})
						}
					}
				Err(fault) => Err("kava: ${placed(fault)}")
			}
	}
}

## The line `<phase>: <number>` for a compile stopped after `phase`.
write_stopped! : Source, Str => Try({}, [Exit(I8)])
write_stopped! = |src, phase| {
	match stopped_at(src, phase) {
		Ok(number) => {
			Echo.write!("${phase}: ${number.to_str()}\n")
			Ok({})
		}
		Err(why) => {
			Echo.write!("js-x86: ${why}\n")
			Err(Exit(1))
		}
	}
}

## A compile run as far as `phase`, and a number of what that phase made
## (so no phase's work can be left out as unused): `stop=start` does
## nothing, `parse`, `compile`, `lower` (Lowering with its post-passes),
## `assemble`, `elf` and `hex` each run the phases before them too. The
## rest measure one piece: `runtime-assemble` encodes the runtime's fixed
## statements alone, `runtime-posts` runs the post-passes over them alone,
## and `jumps-again`, `forwarding-again`, `moves-again` and `posts-again`
## lower the program and then run that post-pass (or all four, in
## Lowering's order) over its statements once more.
stopped_at : Source, Str -> Try(U64, Str)
stopped_at = |src, phase| {
	match phase {
		"stop=start" => Ok(0)
		"stop=parse" => {
			match read_of(src) {
				Ok(_) => Ok(1)
				Err(why) => Err(why)
			}
		}
		"stop=compile" => {
			tree = read_of(src)?.tree
			program = Compile.program(tree).map_err(|Unsupported(why)| why)?
			Ok(program.codes.len())
		}
		"stop=lower" => Ok(lowering_of(src, { flip: False })?.statements.len())
		"stop=assemble" => Ok(code_of(lowering_of(src, { flip: False })?.statements)?.len())
		"stop=elf" => Ok(
			Elf.executable(code_of(lowering_of(src, { flip: False })?.statements)?).len(),
		)
		"stop=hex" => Ok(X86.hex_text(executable_of(src)?).count_utf8_bytes())
		"stop=runtime-assemble" => Ok(code_of(RuntimeCode.items)?.len())
		"stop=runtime-posts" => Ok(RuntimePosts.posts_of_whole(RuntimeCode.items).len())
		"stop=jumps-again" => Ok(
			Jumps.thread_jumps(lowering_of(src, { flip: False })?.statements).len(),
		)
		"stop=forwarding-again" => Ok(
			Forwarding.forward_loads(lowering_of(src, { flip: False })?.statements).len(),
		)
		"stop=moves-again" => Ok(
			Moves.trim_moves(lowering_of(src, { flip: False })?.statements).len(),
		)
		"stop=posts-again" => Ok(
			RuntimePosts.posts_of_whole(lowering_of(src, { flip: False })?.statements).len(),
		)
		_ => Err("no phase ${phase}")
	}
}

## The code for `statements`, or why it has none.
code_of : List(Assembly.Statement) -> Try(List(U8), Str)
code_of = |statements|
	match Assembly.assemble(statements) {
		Ok(code) => Ok(code)
		Err(UnknownLabel(label)) => Err("no label ${label}")
		Err(DuplicateLabel(label)) => Err("the label ${label} is marked twice")
	}

## The executable's hex. With `flip`, js-x86's `guardsflip` torture mode,
## each side exit of a versioned loop's fast copy is also taken at every
## eighth of its tests the program makes (LoweringBasics.Versions' `flip`),
## so the exits run and the program must still print node's lines.
write_program! : Source, { flip : Bool } => Try({}, [Exit(I8)])
write_program! = |src, { flip }| {
	executable = match lowering_of(src, { flip: flip }) {
		Ok(lowered) => code_of(lowered.statements).map_ok(Elf.executable)
		Err(why) => Err(why)
	}
	match executable {
		Ok(file) => {
			Echo.write!(X86.hex_text(file))
			Ok({})
		}
		Err(why) => {
			Echo.write!("js-x86: ${why}\n")
			Err(Exit(1))
		}
	}
}

## The line `inlined: <sites> sites, <instructions> instructions` for a
## program that lowers:
## how many call sites Inlining put in line, and the instructions their
## bodies placed, for x86/programs.shale's held count.
write_inlined! : Source => Try({}, [Exit(I8)])
write_inlined! = |src| {
	match lowering_of(src, { flip: False }) {
		Ok(lowered) => {
			sites = lowered.inlined.sites.to_str()
			instructions = lowered.inlined.instructions.to_str()
			Echo.write!("inlined: ${sites} sites, ${instructions} instructions\n")
			Ok({})
		}
		Err(why) => {
			Echo.write!("js-x86: ${why}\n")
			Err(Exit(1))
		}
	}
}

## The line `versioned: <loops> loops, <instructions> instructions` for a
## program that lowers: how many loops Versioning placed twice, and the
## instructions their fast copies hold, for x86/programs.shale's held count.
write_versioned! : Source => Try({}, [Exit(I8)])
write_versioned! = |src| {
	match lowering_of(src, { flip: False }) {
		Ok(lowered) => {
			loops = lowered.versioned.loops.to_str()
			instructions = lowered.versioned.instructions.to_str()
			Echo.write!("versioned: ${loops} loops, ${instructions} instructions\n")
			Ok({})
		}
		Err(why) => {
			Echo.write!("js-x86: ${why}\n")
			Err(Exit(1))
		}
	}
}

## The line `posts: beside` for a program whose post-passes took the
## runtime's as done when js-x86 was built, or `posts: <why>` naming why
## the whole was passed (RuntimePosts), for x86/programs.shale's check.
write_posts! : Source => Try({}, [Exit(I8)])
write_posts! = |src| {
	match lowering_of(src, { flip: False }) {
		Ok(lowered) => {
			Echo.write!("posts: ${lowered.posts}\n")
			Ok({})
		}
		Err(why) => {
			Echo.write!("js-x86: ${why}\n")
			Err(Exit(1))
		}
	}
}

## The remarks of the program's lowering (Remarks.roc), sorted, a line each
## (`Remarks.text_of`), each `count=-`: x86/remarks.shale joins them with
## the counter's counts.
write_remarks! : Source => Try({}, [Exit(I8)])
write_remarks! = |src| {
	match lowering_of(src, { flip: False }) {
		Ok(lowered) => {
			Echo.write!(Remarks.text_of(lowered.remarks))
			Ok({})
		}
		Err(why) => {
			Echo.write!("js-x86: ${why}\n")
			Err(Exit(1))
		}
	}
}

## What Registers weighed and chose in each function of the program's
## lowering (Registers.text_of), a function's lines after another's.
write_registers! : Source => Try({}, [Exit(I8)])
write_registers! = |src| {
	match lowering_of(src, { flip: False }) {
		Ok(lowered) => {
			var $text = ""
			for { index, choice } in lowered.registers {
				label = LoweringBasics.code_label(index)
				$text = $text.concat(
					match choice {
						Trying => "registers ${label}: trying\n"
						Chosen(chosen) => Registers.text_of(label, chosen)
					},
				)
			}
			Echo.write!($text)
			Ok({})
		}
		Err(why) => {
			Echo.write!("js-x86: ${why}\n")
			Err(Exit(1))
		}
	}
}

## The analysis of the program's lowering (Facts.roc), a fact a line
## (`Facts.text_of`): x86/remarks.shale holds it to the kernels' goldens
## beside their remarks.
write_facts! : Source => Try({}, [Exit(I8)])
write_facts! = |src| {
	match lowering_of(src, { flip: False }) {
		Ok(lowered) => {
			Echo.write!(Facts.text_of(lowered.analysis))
			Ok({})
		}
		Err(why) => {
			Echo.write!("js-x86: ${why}\n")
			Err(Exit(1))
		}
	}
}

## A line `<offset> <label>` for each label of the program's code, the
## offset in bytes from the code's start (the executable's 0x400078), for
## reading the code back with a disassembler (x86/profile.shale).
write_labels! : Source => Try({}, [Exit(I8)])
write_labels! = |src| {
	laid = match lowering_of(src, { flip: False }) {
		Ok(lowered) =>
			match Assembly.laid_out(lowered.statements) {
				Ok(it) => it
				Err(_) => {
					Echo.write!("js-x86: the code does not assemble\n")
					return Err(Exit(1))
				}
			}
		Err(why) => {
			Echo.write!("js-x86: ${why}\n")
			return Err(Exit(1))
		}
	}
	var $text = ""
	for (label, at) in laid.marks.to_list() {
		$text = $text.concat("${at.to_str()} ${label}\n")
	}
	Echo.write!($text)
	Ok({})
}

## The executable of js-x86's `counted` mode (Counter): the program's code
## with a counter at each block's start, which writes `x86.counts` in its
## working folder.
write_counted! : Source => Try({}, [Exit(I8)])
write_counted! = |src| {
	made = match lowering_of(src, { flip: False }) {
		Ok(lowered) => code_of(Counter.plan(lowered.statements).counted).map_ok(Elf.executable)
		Err(why) => Err(why)
	}
	match made {
		Ok(file) => {
			Echo.write!(X86.hex_text(file))
			Ok({})
		}
		Err(why) => {
			Echo.write!("js-x86: ${why}\n")
			Err(Exit(1))
		}
	}
}

## Counter's map of the program's counters, for x86/cost.shale.
write_count_map! : Source => Try({}, [Exit(I8)])
write_count_map! = |src| {
	made = match lowering_of(src, { flip: False }) {
		Ok(lowered) => Counter.map_text(Counter.plan(lowered.statements))
		Err(why) => Err(why)
	}
	match made {
		Ok(text) => {
			Echo.write!(text)
			Ok({})
		}
		Err(why) => {
			Echo.write!("js-x86: ${why}\n")
			Err(Exit(1))
		}
	}
}

## The executable a program compiles to, or why it doesn't.
executable_of : Source -> Try(List(U8), Str)
executable_of = |src| {
	lowered = lowering_of(src, { flip: False })?
	Ok(Elf.executable(code_of(lowered.statements)?))
}

## A program's lowering, its side exits taken often with `flip`
## (`write_program!`), or why it has none. KavaScript's owned appends, each
## by the place of its `+`, are appended in place (OwnedLowering.roc).
lowering_of : Source, { flip : Bool } -> Try(Lowering.ProgramLowered, Str)
lowering_of = |src, { flip }| {
	read = read_of(src)?
	program = match Compile.program(read.tree) {
		Ok(compiled) => compiled
		Err(Unsupported(why)) => return Err(why)
	}
	match Lowering.program_lowering_with(program, { flip, proved: proved_of(read) }) {
		Ok(lowered) => Ok(lowered)
		Err(Refused(why)) => Err("refused: ${why}")
	}
}

## What kava's rules proved of a program, as the lowering reads it.
proved_of : Read -> LoweringBasics.Proved
proved_of = |read| {
	appends: read.found.appends.map(|append| append.operator),
	takes: read.found.take_calls,
	traps: KavaProved.traps(read.traps),
	signatures: read.signatures,
	kinds: read.kinds,
	integers: read.integers,
}

## A typed program's conversion is known to the analysis a backend reads
## (`Lowering.program_analysis_with`): `toI32` is no name declared nowhere.
expect {
	text = "function whole(x: number): i32 {\n  return toI32(x);\n}\nconsole.log(whole(3));\n"
	analysed = match read_of({ text, dialect: Annotated("whole.kava") }) {
		Ok(read) =>
			match Compile.program(read.tree) {
				Ok(program) => Lowering.program_analysis_with(program, proved_of(read)).is_ok()
				Err(_) => False
			}
		Err(_) => False
	}
	analysed
}

## Why a KavaScript program's `boolean[]`s stay boxed (LaidOut.roc's remark),
## or `LaidOut` when they are bytes, for the expects.
layout_miss : Str -> Try(Remarks.LayoutMissed, [LaidOut, Unread])
layout_miss = |text| {
	read = read_of({ text, dialect: Annotated("layout.kava") }).map_err(|_| Unread)?
	program = Compile.program(read.tree).map_err(|_| Unread)?
	match LaidOut.decision_of(program, proved_of(read)).boxed_by {
		Ok(remark) =>
			match remark.act {
				Layout({ outcome: Missed(why) }) => Ok(why)
				_ => Err(Unread)
			}
		Err(LaidOut) => Err(LaidOut)
	}
}

## A layout expect's program: a `boolean[]` made, pushed and returned by
## `grown`, then `used` in `main`.
layout_program : Str -> Str
layout_program = |used|
	Str.join_with(
		[
			"function grown(n: i64): boolean[] {",
			"  const flags: boolean[] = [true];",
			"  for (let i: i64 = 0; i < n; i++) flags.push(i % 2 === 0);",
			"  return flags;",
			"}",
			"function main(): void {",
			"  const a: boolean[] = grown(3);",
			used,
			"}",
			"main();",
		],
		"\n",
	)

## A `boolean[]` read, written, its length, joined, printed, and made and
## pushed in a function that returns it, is laid out as bytes; each use off
## the allow-list keeps the program's `boolean[]`s boxed, at the miss its
## remark names: a `for ... of`, a `pop` and a `===` read one off the list,
## and a field read gives one no maker made. (Plants: an allow-list entry
## dropped fails the first; a field read let through fails the last.)
expect {
	laid = layout_program("  a[1] = a[0];\n  console.log(a.length, a.join(), a);")
	stored = Str.concat("  const o: { f: boolean[] } = { f: a };\n", "  console.log(o.f.length);")
	layout_miss(laid) == Err(LaidOut)
		and layout_miss(layout_program("  for (const f of a) console.log(f);")) == Ok(ReadOffList)
		and layout_miss(layout_program("  a.pop();")) == Ok(ReadOffList)
		and layout_miss(layout_program("  console.log(a === a);")) == Ok(ReadOffList)
		and layout_miss(layout_program(stored)) == Ok(MadeElsewhere)
}

## A program's own `log` method given a `boolean[]` reads it as a boxed
## array, so the call is off the list: only the global `console`'s `log`
## prints bytes. (Plant: a `log` let through by its name alone fails it,
## the miss then the method's value, `FunctionAsValue`, in a later code.)
expect {
	logger = "class Logger {\n  log(xs: boolean[]): boolean {\n    return xs[0];\n  }\n}\n"
	used = "  const l: Logger = new Logger();\n  console.log(l.log(a));"
	layout_miss(Str.concat(logger, layout_program(used))) == Ok(ReadOffList)
}

## A top-level `boolean[]` only the top level reads is laid out; one a
## function captures is a cell's, which no maker made, and stays boxed.
expect {
	alone = "const t: boolean[] = [true, false];\nconsole.log(t[1]);"
	captured = Str.concat(
		"const t: boolean[] = [true];\n",
		"function f(): boolean {\n  return t[0];\n}\nconsole.log(f());",
	)
	layout_miss(alone) == Err(LaidOut) and layout_miss(captured) == Ok(MadeElsewhere)
}
