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
#   js-x86 "<program>" registers  # what Registers weighed and chose, function by function
#   js-x86 "<program>" work       # each lowering tried, kept or refused (LoweringWork)
#   js-x86 "<program>" views      # every view above but guardsflip and registers, from one lowering
#
# `views` prints each mode's text from the one lowering the others each make
# for themselves, in sections a script splits by their counts
# (`write_views!`), so a tier that needs several views lowers once.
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
import LoweringWork
import Moves
import Registers
import Remarks
import RuntimeBytes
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
	plain = { flip: False }
	match (rest.get(0), rest.get(1)) {
		(Err(_), _) => write_view!(lowered_view(lowering_of(src, plain), program_view))
		(Ok("guardsflip"), Err(_)) => {
			flipped = lowering_of(src, { flip: True })
			write_view!(lowered_view(flipped, program_view))
		}
		(Ok("views"), Err(_)) => write_views!(src)
		(Ok(mode), Err(_)) =>
			match view_named(mode) {
				Ok(view) => write_view!(lowered_view(lowering_of(src, plain), view))
				Err(NotFound) => write_stopped!(src, mode)
			}
		_ => write_usage!()
	}
}

write_usage! : () => Try({}, [Exit(I8)])
write_usage! = || {
	lowerings = "inlined | versioned | guardsflip | labels | posts | remarks | registers | facts"
	modes = "${lowerings} | work | counted | countmap | views | stop=<phase>"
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
									KavaProved.signatures(read),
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
## statements alone, `runtime-bytes` reads the runtime's units encoded when
## js-x86 is built (RuntimeBytes), `runtime-posts` runs the post-passes over them alone,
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
		"stop=assemble" => Ok(code_placed(lowering_of(src, { flip: False })?)?.len())
		"stop=elf" => Ok(
			Elf.executable(code_placed(lowering_of(src, { flip: False })?)?).len(),
		)
		"stop=hex" => Ok(X86.hex_text(executable_of(src)?).count_utf8_bytes())
		"stop=runtime-assemble" => Ok(code_of(RuntimeCode.items)?.len())
		"stop=runtime-bytes" => Ok(RuntimeBytes.length)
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
code_of = |statements| laid_of(statements).map_ok(|laid| laid.bytes)

## Code laid out: its bytes, and each label's offset in them
## (Assembly.laid_out).
Laid : { bytes : List(U8), marks : Dict(Str, U64) }

## A view of a program's lowering: the text a mode prints, or why it has
## none, which the mode prints as `js-x86: <why>` and exits 1.
View : Try(Str, Str)

## The text a mode prints for its view, or `js-x86: <why>` and exit 1.
write_view! : View => Try({}, [Exit(I8)])
write_view! = |view| {
	match view {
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

## `view` of a program's lowering, or why the program has none.
lowered_view : Try(Lowering.ProgramLowered, Str), (Lowering.ProgramLowered -> View) -> View
lowered_view = |lowering, view| view(lowering?)

## The view a mode prints, by its name: each mode but the default
## (`program_view`), `guardsflip` (the same view of another lowering) and
## `views` (all of them).
view_named : Str -> Try((Lowering.ProgramLowered -> View), [NotFound])
view_named = |mode| {
	match mode {
		"inlined" => Ok(|lowered| Ok(inlined_text(lowered)))
		"versioned" => Ok(|lowered| Ok(versioned_text(lowered)))
		"posts" => Ok(|lowered| Ok("posts: ${lowered.posts}\n"))
		"labels" => Ok(|lowered| labels_text(laid_of(lowered.statements)))
		"remarks" => Ok(|lowered| Ok(Remarks.text_of(lowered.remarks)))
		"registers" => Ok(|lowered| Ok(registers_text(lowered)))
		"work" => Ok(|lowered| Ok(LoweringWork.text_of(lowered.work, lowered.posts)))
		"facts" => Ok(|lowered| Ok(Facts.text_of(lowered.analysis)))
		"counted" => Ok(|lowered| counted_text(Counter.plan(lowered.statements)))
		"countmap" => Ok(|lowered| Counter.map_text(Counter.plan(lowered.statements)))
		_ => Err(NotFound)
	}
}

## Every view of one lowering, by its mode's name, `default` the
## executable's: what `views` prints, each view the text its own mode
## prints, the code laid out once and Counter's plan made once. `registers`
## is left out: no gate reads it.
views_of : Lowering.ProgramLowered -> List((Str, View))
views_of = |lowered| {
	laid = laid_of(lowered.statements)
	plan = Counter.plan(lowered.statements)
	[
		("default", executable_hex(code_placed(lowered))),
		("inlined", Ok(inlined_text(lowered))),
		("versioned", Ok(versioned_text(lowered))),
		("posts", Ok("posts: ${lowered.posts}\n")),
		("labels", labels_text(laid)),
		("remarks", Ok(Remarks.text_of(lowered.remarks))),
		("facts", Ok(Facts.text_of(lowered.analysis))),
		("counted", counted_text(plan)),
		("countmap", Counter.map_text(plan)),
	]
}

## js-x86's `views`: every view of the program's one lowering (`views_of`),
## each a line `view <mode> <exit> <bytes>`, then the `<bytes>` bytes its
## mode prints, exactly, as that mode exits `<exit>` (0, or 1 after a line
## `js-x86: <why>`), so a script splits them by the counts alone. A program
## with no lowering prints `js-x86: <why>` and exits 1, as every mode does.
write_views! : Source => Try({}, [Exit(I8)])
write_views! = |src| {
	lowered = match lowering_of(src, { flip: False }) {
		Ok(it) => it
		Err(why) => return write_view!(Err(why))
	}
	var $text = ""
	for (name, view) in views_of(lowered) {
		(exit, body) = match view {
			Ok(text) => ("0", text)
			Err(why) => ("1", "js-x86: ${why}\n")
		}
		bytes = body.count_utf8_bytes().to_str()
		$text = $text.concat("view ${name} ${exit} ${bytes}\n${body}")
	}
	Echo.write!($text)
	Ok({})
}

## The executable's hex (X86.hex_text). With `flip`, js-x86's `guardsflip`
## torture mode, each side exit of a versioned loop's fast copy is also
## taken at every eighth of its tests the program makes
## (LoweringBasics.Versions' `flip`), so the exits run and the program must
## still print node's lines.
program_view : Lowering.ProgramLowered -> View
program_view = |lowered| executable_hex(code_placed(lowered))

## The hex of the executable of the code laid out, or why it has none.
executable_text : Try(Laid, Str) -> View
executable_text = |laid| executable_hex(laid.map_ok(|it| it.bytes))

## The hex of the executable of `code`, or why it has none.
executable_hex : Try(List(U8), Str) -> View
executable_hex = |code| code.map_ok(|bytes| X86.hex_text(Elf.executable(bytes)))

## A program's code from its lowering's layout, the runtime's units done
## once copied as js-x86 was built (RuntimeBytes.placed): the bytes
## `code_of` makes of its statements, or why it has none.
code_placed : Lowering.ProgramLowered -> Try(List(U8), Str)
code_placed = |lowered|
	match RuntimeBytes.placed(lowered.layout) {
		Ok(bytes) => Ok(bytes)
		Err(UnknownLabel(label)) => Err("no label ${label}")
		Err(DuplicateLabel(label)) => Err("the label ${label} is marked twice")
	}

## The code for `statements` with each label's place in it, or why it has
## none.
laid_of : List(Assembly.Statement) -> Try(Laid, Str)
laid_of = |statements|
	match Assembly.laid_out(statements) {
		Ok(laid) => Ok(laid)
		Err(UnknownLabel(label)) => Err("no label ${label}")
		Err(DuplicateLabel(label)) => Err("the label ${label} is marked twice")
	}

## The line `inlined: <sites> sites, <instructions> instructions`: how many
## call sites Inlining put in line, and the instructions their bodies
## placed, for x86/programs.shale's held count.
inlined_text : Lowering.ProgramLowered -> Str
inlined_text = |lowered| {
	sites = lowered.inlined.sites.to_str()
	instructions = lowered.inlined.instructions.to_str()
	"inlined: ${sites} sites, ${instructions} instructions\n"
}

## The line `versioned: <loops> loops, <instructions> instructions`: how
## many loops Versioning placed twice, and the instructions their fast
## copies hold, for x86/programs.shale's held count.
versioned_text : Lowering.ProgramLowered -> Str
versioned_text = |lowered| {
	loops = lowered.versioned.loops.to_str()
	instructions = lowered.versioned.instructions.to_str()
	"versioned: ${loops} loops, ${instructions} instructions\n"
}

## What Registers weighed and chose in each function of the program's
## lowering (Registers.text_of), a function's lines after another's.
registers_text : Lowering.ProgramLowered -> Str
registers_text = |lowered| {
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
	$text
}

## A line `<offset> <label>` for each label of the program's code, the
## offset in bytes from the code's start (the executable's 0x400078), for
## reading the code back with a disassembler (x86/profile.shale).
labels_text : Try(Laid, Str) -> View
labels_text = |laid|
	match laid {
		Ok(it) => {
			var $text = ""
			for (label, at) in it.marks.to_list() {
				$text = $text.concat("${at.to_str()} ${label}\n")
			}
			Ok($text)
		}
		Err(_) => Err("the code does not assemble")
	}

## The executable of js-x86's `counted` mode (Counter): the program's code
## with a counter at each block's start, which writes `x86.counts` in its
## working folder.
counted_text : Counter.Plan -> View
counted_text = |plan| executable_text(laid_of(plan.counted))

## Each view `views` prints is the text its own mode prints: the default's
## the executable's, the rest by their names, a mode each.
expect {
	called = "function f(a) { return a + 1; }\n"
	looped = "let s = 0;\nfor (let i = 0; i < 10; i++) { s = f(s); }\n"
	src = { text: "${called}${looped}console.log(s);\n", dialect: Plain }
	match lowering_of(src, { flip: False }) {
		Ok(lowered) => {
			views = views_of(lowered)
			names = views.map(|(name, _)| name)
			named = [
				"default",
				"inlined",
				"versioned",
				"posts",
				"labels",
				"remarks",
				"facts",
				"counted",
				"countmap",
			]
			names == named
				and views.all(
					|(name, view)| {
						alone = if name == "default" {
							Ok(program_view)
						} else {
							view_named(name)
						}
						match alone {
							Ok(mode) => {
								printed = lowered_view(lowering_of(src, { flip: False }), mode)
								printed == view and view.is_ok()
							}
							Err(NotFound) => False
						}
					},
				)
		}
		Err(_) => False
	}
}

## The executable a program compiles to, or why it doesn't.
executable_of : Source -> Try(List(U8), Str)
executable_of = |src| {
	lowered = lowering_of(src, { flip: False })?
	Ok(Elf.executable(code_placed(lowered)?))
}

## A program's lowering, its side exits taken often with `flip`
## (`guardsflip`), or why it has none. KavaScript's owned appends, each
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
	inlined_parameters: [],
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
	match LaidOut.decision_of(program, proved_of(read)).boxed_by.first() {
		Ok(remark) =>
			match remark.act {
				Layout({ layout: _, outcome: Missed(why) }) => Ok(why)
				_ => Err(Unread)
			}
		Err(_) => Err(LaidOut)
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

## A `boolean[]` read, written, its length, joined, printed, walked by
## `for ... of` (slice W1b), and made and pushed in a function that returns
## it, is laid out as bytes; each use off the allow-list keeps the program's
## `boolean[]`s boxed, at the miss its remark names: a `pop` and a `===`
## read one off the list,
## and a field read gives one no maker made. (Plants: an allow-list entry
## dropped fails the first; a field read let through fails the last.)
expect {
	laid = layout_program("  a[1] = a[0];\n  console.log(a.length, a.join(), a);")
	stored = Str.concat("  const o: { f: boolean[] } = { f: a };\n", "  console.log(o.f.length);")
	layout_miss(laid) == Err(LaidOut)
		and layout_miss(layout_program("  for (const f of a) console.log(f);")) == Err(LaidOut)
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
