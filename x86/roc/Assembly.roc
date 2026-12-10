## This module assembles a program: a list of instructions, labels and data
## becomes the bytes of one piece of code. A jump, a call or a `lea` may name
## a label instead of an offset; it is written with a placeholder rel32, and
## once every label's place is known, each placeholder is patched to the
## distance from the end of its instruction to the label.
##
## The bytes are built by appending into one list and patched with `set`
## while that list has one owner, so neither pass copies it.
import X86

Assembly :: [].{
	Statement := [
		Instruction(X86.Instruction),

		## A label for the next byte.
		Mark(Str),

		## A label for the next byte that starts a slow way: where a fast
		## way's failed test goes, after the fast way's `jmp done`, up to
		## `done`, where the two meet (LoweringBasics.slow_way). ColdPaths
		## moves it out of line, and Registers leaves it out of its counts.
		SlowMark({ label : Str, done : Str }),
		JmpTo(Str),
		JccTo({ condition : X86.Condition, label : Str }),
		CallTo(Str),

		## The label's address, by its distance from the instruction.
		LeaTo({ to : X86.Register, label : Str }),

		## Bytes placed as they are: a string, a table.
		Data(List(U8)),

		## 8 bytes holding the label's address less their own, so a record
		## in the read-only segment can name code with no address fixed.
		Distance(Str),
	]

	## Every label a statement names: a place another way may reach. A while
	## loop walks the statements, not a `for`, whose every step cost the dev
	## build over a thousand instructions on this hot walk.
	named_labels : List(Assembly.Statement) -> Set(Str)
	named_labels = |statements| {
		var $named = Set.empty()
		var $at = 0
		while $at < statements.len() {
			statement = statements.get($at) ?? crash "Assembly.named_labels: a statement"
			$at = $at + 1
			match Assembly.label_named(statement) {
				Ok(label) => {
					$named = $named.insert(label)
				}
				Err(NamesNone) => {}
			}
		}
		$named
	}

	## The label a statement names, the one home of what names a label: a
	## jump, a conditional jump, a call, a `lea` of it, or a distance to it.
	label_named : Assembly.Statement -> Try(Str, [NamesNone])
	label_named = |statement|
		match statement {
			JmpTo(label) | CallTo(label) | Distance(label) => Ok(label)
			JccTo({ condition: _, label }) | LeaTo({ to: _, label }) => Ok(label)
			Instruction(_) | Mark(_) | SlowMark(_) | Data(_) => Err(NamesNone)
		}

	## The instruction a `LeaTo` is, its distance to the label aside (0 until
	## `laid_out` patches it): a `lea` relative to the next instruction, so
	## what it reads and writes is that instruction's (it reads no register).
	lea_of_label : X86.Register -> X86.Instruction
	lea_of_label = |to| Lea({ to, from: Rip(0) })

	## The code for `items`, or the first label one names that none marks,
	## or the first label marked twice.
	assemble : List(Assembly.Statement) -> Try(List(U8), [UnknownLabel(Str), DuplicateLabel(Str)])
	assemble = |items| Assembly.laid_out(items).map_ok(|laid| laid.bytes)

	## The code for `items` with each label's place in it, for reading the
	## code back (js-x86's `labels`), or `assemble`'s refusals.
	laid_out : List(Assembly.Statement) -> Try(
		{ bytes : List(U8), marks : Dict(Str, U64) },
		[UnknownLabel(Str), DuplicateLabel(Str)],
	)
	laid_out = |items| {
		{ bytes, marks, references } = Assembly.encoded(items)?
		var $bytes = bytes
		for reference in references {
			match marks.get(reference.label) {
				Ok(target) => {
					$bytes = Assembly.patched($bytes, { reference, target })
				}
				Err(_) => return Err(UnknownLabel(first_unknown(references, marks)))
			}
		}
		Ok({ bytes: $bytes, marks })
	}

	## A field that names a label: a rel32 (a jump's, a call's, a `lea`'s)
	## that ends at `at`, or a distance's 8 bytes that start at `at`.
	Reference : { at : U64, kind : Assembly.ReferenceKind, label : Str }

	ReferenceKind : [Rel32, Distance8]

	## Statements encoded, every field that names a label left 0: the bytes,
	## each label's place in them, and the fields, in the statements' order.
	Encoded : {
		bytes : List(U8),
		marks : Dict(Str, U64),
		references : List(Assembly.Reference),
	}

	## `items` encoded (`Encoded`), or the first label marked twice.
	encoded : List(Assembly.Statement) -> Try(Assembly.Encoded, [DuplicateLabel(Str)])
	encoded = |items| {
		var $bytes = []
		var $marks = Dict.empty()
		var $references = []
		for item in items {
			match item {
				Instruction(instruction) => {
					$bytes = X86.append_instruction($bytes, instruction)
				}
				Mark(label) | SlowMark({ label, done: _ }) => {
					if $marks.contains(label) {
						return Err(DuplicateLabel(label))
					}
					$marks = $marks.insert(label, $bytes.len())
				}
				JmpTo(label) => {
					$bytes = X86.append_instruction($bytes, Jmp(0))
					$references = $references.append({ at: $bytes.len(), kind: Rel32, label })
				}
				JccTo({ condition, label }) => {
					$bytes = X86.append_instruction($bytes, Jcc({ condition, offset: 0 }))
					$references = $references.append({ at: $bytes.len(), kind: Rel32, label })
				}
				CallTo(label) => {
					$bytes = X86.append_instruction($bytes, Call(0))
					$references = $references.append({ at: $bytes.len(), kind: Rel32, label })
				}
				LeaTo({ to, label }) => {
					$bytes = X86.append_instruction($bytes, Assembly.lea_of_label(to))
					$references = $references.append({ at: $bytes.len(), kind: Rel32, label })
				}
				Distance(label) => {
					$references = $references.append({ at: $bytes.len(), kind: Distance8, label })
					$bytes = $bytes.concat(List.repeat(0, 8))
				}
				Data(data) => {
					$bytes = $bytes.concat(data)
				}
			}
		}
		Ok({ bytes: $bytes, marks: $marks, references: $references })
	}

	## `bytes` with the field of `reference` set for its label at `target`:
	## a rel32 to the distance from its end, a distance to the one from its
	## start.
	patched : List(U8), { reference : Assembly.Reference, target : U64 } -> List(U8)
	patched = |bytes, { reference, target }| {
		distance = target.to_i64_wrap() - reference.at.to_i64_wrap()
		match reference.kind {
			Rel32 => patched_rel32(bytes, { end: reference.at, distance })
			Distance8 => {
				field = X86.append_little_endian([], { value: distance, size: 8 })
				var $out = bytes
				for i in 0..<8 {
					byte = field.get(i) ?? crash "Assembly.patched: a distance has eight bytes"
					$out = $out.set(
						reference.at + i,
						byte,
					) ?? crash "Assembly.patched: the distance lies inside the code"
				}
				$out
			}
		}
	}

	## A jump back to a label behind it: a rel32 back over the `ret` and itself.
	expect Assembly.assemble([
		Mark("top"),
		Instruction(Ret),
		JmpTo("top"),
	]).map_ok(X86.hex_text) == Ok("c3 e9 fa ff ff ff")

	## A conditional jump forward over one instruction to its label.
	expect Assembly.assemble([
		JccTo({ condition: E, label: "out" }),
		Instruction(Ret),
		Mark("out"),
	]).map_ok(X86.hex_text) == Ok("0f 84 01 00 00 00 c3")

	## A call forward to a label marked after the caller's `ret`.
	expect Assembly.assemble([
		CallTo("f"),
		Instruction(Ret),
		Mark("f"),
		Instruction(Ret),
	]).map_ok(X86.hex_text) == Ok("e8 01 00 00 00 c3 c3")

	## An address loaded relative to the next instruction, of the data right
	## after it.
	expect Assembly.assemble([
		LeaTo({ to: Rsi, label: "m" }),
		Mark("m"),
		Data([0x41]),
	]).map_ok(X86.hex_text) == Ok("48 8d 35 00 00 00 00 41")

	## A jump to its own label goes five bytes back.
	expect Assembly.assemble([
		Mark("here"),
		JmpTo("here"),
	]).map_ok(X86.hex_text) == Ok("e9 fb ff ff ff")

	## Two distances, eight bytes each, to a label behind them and one ahead.
	expect Assembly.assemble([
		Mark("m"),
		Instruction(Ret),
		Distance("m"),
		Distance("n"),
		Mark("n"),
	]).map_ok(X86.hex_text) == Ok("c3 ff ff ff ff ff ff ff ff 08 00 00 00 00 00 00 00")

	## A jump to a label no statement marks is refused.
	expect Assembly.assemble([JmpTo("nowhere")]) == Err(UnknownLabel("nowhere"))

	## A label marked twice is refused.
	expect Assembly.assemble([
		Mark("a"),
		Instruction(Ret),
		Mark("a"),
	]) == Err(DuplicateLabel("a"))
}

## The label `laid_out` refuses when some field names one no statement
## marks: the first such rel32's, else the first such distance's.
first_unknown : List(Assembly.Reference), Dict(Str, U64) -> Str
first_unknown = |references, marks| {
	unknown = references.drop_if(|reference| marks.contains(reference.label))
	first = unknown.find_first(|reference| reference.kind == Rel32) ?? (unknown.first() ?? crash "Assembly.first_unknown: no label is unknown")
	first.label
}

## `bytes` with the rel32 that ends at `end` set to `distance`. A program
## is far below the 2 GiB a rel32 reaches, so a distance past it is a bug.
patched_rel32 : List(U8), { end : U64, distance : I64 } -> List(U8)
patched_rel32 = |bytes, { end, distance }| {
	if distance < -2147483648 or distance > 2147483647 {
		crash "Assembly.patched_rel32: a jump past the reach of a rel32"
	}
	field = X86.append_little_endian([], { value: distance, size: 4 })
	var $out = bytes
	for i in 0..<4 {
		byte = field.get(i) ?? crash "Assembly.patched_rel32: a rel32 has four bytes"
		$out = $out.set(
			end - 4 + i,
			byte,
		) ?? crash "Assembly.patched_rel32: the rel32 lies inside the code"
	}
	$out
}
