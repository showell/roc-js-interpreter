app [main!] { js: "../../js/roc/main.roc", kava: "../../kava/roc/main.roc" }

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
# It runs on Roc's default platform, whose one effect writes text to
# stdout, so it prints the executable's bytes as hex (X86.hex_text: two
# lowercase digits a byte, a space between) and nothing else; x86/fib.shale
# turns the hex back into the file. A program the parser refuses, one the
# bytecode compiler refuses, and one that uses what the lowering doesn't
# compile yet each end with a line `js-x86: <why>` and exit 1.
#
#   js-x86 "<program>" stop=<phase>
#
# runs the compile only as far as one phase and prints one number of what
# it made, for x86/buildtime.shale's phase profile (x86/buildrace/PROFILE.md):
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
import js.Ast
import js.Compile
import js.Parser
import kava.KavaFacts
import kava.KavaOwnership
import kava.KavaProgram
import kava.KavaTyping
import Assembly
import Counter
import Elf
import Facts
import Forwarding
import Jumps
import Lowering
import LoweringBasics
import Moves
import Remarks
import RuntimeCode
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
		(Ok("facts"), Err(_)) => write_facts!(src)
		(Ok(phase), Err(_)) => write_stopped!(src, phase)
		_ => write_usage!()
	}
}

write_usage! : () => Try({}, [Exit(I8)])
write_usage! = || {
	lowerings = "inlined | versioned | guardsflip | labels | posts | remarks | facts"
	modes = "${lowerings} | counted | countmap | stop=<phase>"
	echo!("usage: js-x86 [kava [file=<name>]] \"<program>\" [${modes}]\n")
	Err(Exit(2))
}

## A program to compile: its text, and whether it is plain JavaScript,
## compiled as it is, or KavaScript with its annotations, read by kava's
## front end first, from the file it names.
Source : { text : Str, dialect : [Plain, Annotated(Str)] }

## A program's tree, what kava's ownership rules found in it, the traps
## its type rules found and its typed functions' signatures (nothing for
## JavaScript), or why it has none.
Read : {
	tree : Ast.Program,
	found : KavaOwnership.Found,
	traps : List(KavaFacts.Trapped),
	signatures : List(LoweringBasics.Signature),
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
					unannotated = { moves: [], appends: [], takes: [] }
					Ok({ tree, found: unannotated, traps: [], signatures: [] })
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
				# is refused (KavaTyping.compile_refusal); nor is kava's `take`
				# (KavaChecks.take_method).
				Ok(read) =>
					match (KavaTyping.compile_refusal(read.typing), read.found.takes.first()) {
						(Err(fault), _) => Err("kava: ${placed(fault)}")
						(Ok({}), Ok(take)) => {
							at = "(line ${take.line.to_str()}, column ${take.column.to_str()})"
							Err("kava: `take` isn't compiled yet ${at}")
						}
						(Ok({}), Err(ListWasEmpty)) => Ok({
							tree: read.tree,
							found: read.found,
							traps: read.traps,
							signatures: read.reader.signatures.map(
								|signature| proved_signature(read.reader.tokens, signature),
							),
						})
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
			echo!("${phase}: ${number.to_str()}\n")
			Ok({})
		}
		Err(why) => {
			echo!("js-x86: ${why}\n")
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
		"stop=runtime-posts" => Ok(posts(RuntimeCode.items).len())
		"stop=jumps-again" => Ok(
			Jumps.thread_jumps(lowering_of(src, { flip: False })?.statements).len(),
		)
		"stop=forwarding-again" => Ok(
			Forwarding.forward_loads(lowering_of(src, { flip: False })?.statements).len(),
		)
		"stop=moves-again" => Ok(
			Moves.trim_moves(lowering_of(src, { flip: False })?.statements).len(),
		)
		"stop=posts-again" => Ok(posts(lowering_of(src, { flip: False })?.statements).len())
		_ => Err("no phase ${phase}")
	}
}

## Lowering's post-passes, in its order.
posts : List(Assembly.Statement) -> List(Assembly.Statement)
posts = |statements| {
	forwarded = Forwarding.forward_loads(Jumps.thread_jumps(statements))
	Jumps.thread_jumps(Moves.trim_moves(forwarded))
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
			echo!(X86.hex_text(file))
			Ok({})
		}
		Err(why) => {
			echo!("js-x86: ${why}\n")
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
			echo!("inlined: ${sites} sites, ${instructions} instructions\n")
			Ok({})
		}
		Err(why) => {
			echo!("js-x86: ${why}\n")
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
			echo!("versioned: ${loops} loops, ${instructions} instructions\n")
			Ok({})
		}
		Err(why) => {
			echo!("js-x86: ${why}\n")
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
			echo!("posts: ${lowered.posts}\n")
			Ok({})
		}
		Err(why) => {
			echo!("js-x86: ${why}\n")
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
			echo!(Remarks.text_of(lowered.remarks))
			Ok({})
		}
		Err(why) => {
			echo!("js-x86: ${why}\n")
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
			echo!(Facts.text_of(lowered.analysis))
			Ok({})
		}
		Err(why) => {
			echo!("js-x86: ${why}\n")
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
					echo!("js-x86: the code does not assemble\n")
					return Err(Exit(1))
				}
			}
		Err(why) => {
			echo!("js-x86: ${why}\n")
			return Err(Exit(1))
		}
	}
	var $text = ""
	for (label, at) in laid.marks.to_list() {
		$text = $text.concat("${at.to_str()} ${label}\n")
	}
	echo!($text)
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
			echo!(X86.hex_text(file))
			Ok({})
		}
		Err(why) => {
			echo!("js-x86: ${why}\n")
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
			echo!(text)
			Ok({})
		}
		Err(why) => {
			echo!("js-x86: ${why}\n")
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
	proved = {
		appends: read.found.appends.map(|append| append.operator),
		traps: read.traps.map(lowered_trap),
		signatures: read.signatures,
	}
	match Lowering.program_lowering_with(program, { flip, proved }) {
		Ok(lowered) => Ok(lowered)
		Err(Refused(why)) => Err("refused: ${why}")
	}
}

## A typed function kava read, as the lowering reads it
## (LoweringBasics.Signature): placed by its site's token, as kava's type
## rules place it on the tree, each parameter of a type kava's rules prove
## (`KavaTyping.scalar_of`) the kind of its values, any other `Value`.
proved_signature = |tokens, { site, parameters, result: _ }| {
	here = match tokens.get(site) {
		Ok(token) => { line: token.line, column: token.column }
		Err(_) => crash "JsToX86.proved_signature: a signature's site is a token"
	}
	kinds = parameters.map(
		|{ name, shape }| {
			kind = match shape {
				Typed(written, _) =>
					match KavaTyping.scalar_of(written) {
						Typed(proved) => kind_of_type(proved)
						Untyped => Value
					}
				Untyped => Value
			}
			{ name, kind }
		},
	)
	{ at: here, parameters: kinds }
}

## The kind of a value of a type kava's rules prove: every number type's a
## double's bits as a value holds them (an `i32` too: a call may pass it
## from anywhere, as a value), and a string's, a boolean's, an array's and
## a record's their kinds; any other (`bigint`, a class's instance) `Value`.
kind_of_type = |proved|
	match proved {
		Number | Whole32 | Whole64 => Number
		Text => String
		Boolean => Boolean
		Items(_) => Array
		Record(_) => Object
		_ => Value
	}

## A trap kava found, as the lowering reads it (LoweringBasics.Trap).
lowered_trap : KavaFacts.Trapped -> LoweringBasics.Trap
lowered_trap = |{ trap, overflow, zero, before, after }| {
	kind = match trap.kind {
		Remainder | Compound("%=") => Remainder
		Divided => Divided
		Converted(_) => Converted
		Kept => Kept
		_ => Arithmetic
	}
	scalar = if trap.scalar == Whole32 {
		Whole32
	} else {
		Whole64
	}
	{
		at: trap.at,
		scalar,
		kind,
		overflow,
		zero,
		before,
		after,
	}
}
