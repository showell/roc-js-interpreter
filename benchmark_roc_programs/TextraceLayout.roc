# Rocco's text layout: the part of packages/ui/Ui.roc (rocco-engine
# b1194ae) that measures, cuts and wraps a line of text, matching the Clay
# layout library, in F64, restyled to this repository's lints with every
# expression kept (benchmark_races/text/README.md lists each change). Ui.roc's
# panels, colours and trees are left out: the race uses none of them.
import TextraceFont

## Measures, cuts and wraps text as Rocco's host draws it. Sizes are in
## logical pixels.
TextraceLayout := [].{

	## The size of one line of `text` at `size`, in logical pixels, as the host
	## measures it. A newline measures as `?`, so use `wrapped_lines` for more
	## than one line.
	measure : Str, F64 -> { width : F64, height : F64 }
	measure = |text, size| {
		scale = size / TextraceFont.bake_size
		{ width: pen_width(Str.to_utf8(text)) * scale, height: TextraceFont.line_height * scale }
	}

	## Cuts one line of `text` to `width` at `size` and ends it with `...`. A
	## string that fits comes back unchanged. The cut never leaves a space
	## before the `...`. With no room for `...`, it gives `""`.
	fit : Str, { size : F64, width : F64 } -> Str
	fit = |text, { size, width }| {
		scale = size / TextraceFont.bake_size
		bytes = Str.to_utf8(text)
		if pen_width(bytes) * scale <= width {
			return text
		}
		# The pen before byte i has walked the whole prefix of i bytes, so three
		# dots from it sum the same floats as measure("${prefix}...", size).
		var $pen = pen_start
		var $kept = NoRoom
		var $index = 0
		var $prefix_end = Empty
		for byte in bytes {
			is_char_start = byte.bitwise_and(0xC0) != 0x80
			if is_char_start and $prefix_end != Space {
				dotted = pen_byte(pen_byte(pen_byte($pen, '.'), '.'), '.')
				if dotted.x * scale <= width {
					$kept = Prefix($index)
				}
			}
			$pen = pen_byte($pen, byte)
			$index = $index + 1
			$prefix_end = if byte == ' ' {
				Space
			} else {
				Other
			}
		}
		match $kept {
			NoRoom => ""
			Prefix(length) =>
				match Str.from_utf8(bytes.sublist({ start: 0, len: length })) {
					Ok(prefix) => "${prefix}..."
					Err(_) => crash "TextraceLayout.fit: a cut at a character start is valid UTF-8"
				}
		}
	}

	## The lines that the host draws for a `Words` Text of `text` at `size` in
	## a Panel whose room for the text is `width`: the Panel width minus its
	## padding. The host breaks lines at spaces and newlines with Clay's rule.
	## A word wider than `width` takes a line of its own, and the other lines
	## then wrap at that word's width. A line can end with a space, as Clay
	## draws it.
	wrapped_lines : Str, { size : F64, width : F64 } -> List(Str)
	wrapped_lines = |text, { size, width }| {
		bytes = Str.to_utf8(text)
		{ pieces, min_width, preferred } = split_pieces(bytes, size / TextraceFont.bake_size)
		# Clay shrinks a Text in a narrow parent, but not below its widest word,
		# and not at all when the overflow is within its epsilon of 0.01.
		overflow = width - preferred
		box = if overflow < -0.01 {
			F64.max(min_width, preferred + overflow)
		} else {
			preferred
		}
		if preferred <= box and !Str.contains(text, "\n") {
			return [text]
		}
		var $lines = []
		var $line_width = 0.0
		var $line_length = 0
		var $line_start = 0
		for piece in pieces {
			match piece {
				Break({ start }) => {
					$lines = $lines.append(
						line_text(
							bytes,
							{
								start: $line_start,
								length: $line_length,
								trim: Trimmed,
							},
						),
					)
					$line_width = 0.0
					$line_length = 0
					$line_start = start
				}
				Word(word) => {
					if $line_length > 0 and $line_width + word.width > box {
						$lines = $lines.append(
							line_text(
								bytes,
								{
									start: $line_start,
									length: $line_length,
									trim: Trimmed,
								},
							),
						)
						$line_width = 0.0
						$line_length = 0
						$line_start = word.start
					}
					if $line_length == 0 and word.width > box {
						$lines = $lines.append(
							line_text(
								bytes,
								{
									start: word.start,
									length: word.length,
									trim: Whole,
								},
							),
						)
						$line_start = word.start + word.length
					} else {
						$line_width = $line_width + word.width
						$line_length = $line_length + word.length
					}
				}
			}
		}
		if $line_length > 0 {
			$lines = $lines.append(
				line_text(
					bytes,
					{
						start: $line_start,
						length: $line_length,
						trim: Whole,
					},
				),
			)
		}
		$lines
	}
}

# The pen walks a line the way font_pen_next does in engine/font.odin. x is in
# pixels at TextraceFont.bake_size.
Pen : { x : F64, previous : [LineStart, After(U8)] }

pen_start : Pen
pen_start = { x: 0.0, previous: LineStart }

# Takes one byte of UTF-8. A character outside the font stands in as '?', so a
# continuation byte adds nothing. The kerning goes before the advance, as in
# the host.
pen_byte : Pen, U8 -> Pen
pen_byte = |pen, byte|
	if byte.bitwise_and(0xC0) == 0x80 {
		pen
	} else {
		char = if byte >= TextraceFont.first and byte <= TextraceFont.last {
			byte
		} else {
			'?'
		}
		kerned = match pen.previous {
			LineStart => pen.x
			After(previous) => pen.x + kerning(previous, char)
		}
		{ x: kerned + advance(char), previous: After(char) }
	}

# A Word holds its trailing space, if it has one. A Break is a newline, and
# start is the byte after it.
TextPiece : [
	Word(
		{
			start : U64,
			length : U64,
			width : F64,
		},
	),
	Break({ start : U64 }),
]

# The pieces of a text, the widest word's width and the widest line's.
TextPieces : {
	pieces : List(TextPiece),
	min_width : F64,
	preferred : F64,
}

# Splits the text into Clay's measured words (clay.h, Clay__MeasureTextCached).
# Each word is measured alone, then the space is added, in Clay's float order.
split_pieces : List(U8), F64 -> TextPieces
split_pieces = |bytes, scale| {
	space = pen_width([' ']) * scale
	var $pieces = []
	var $start = 0
	var $index = 0
	var $line = 0.0
	var $preferred = 0.0
	var $min_width = 0.0
	for byte in bytes {
		if byte == ' ' or byte == '\n' {
			length = $index - $start
			width = if length > 0 {
				pen_width(bytes.sublist({ start: $start, len: length })) * scale
			} else {
				0.0
			}
			$min_width = F64.max(width, $min_width)
			if byte == ' ' {
				$pieces = $pieces.append(
					Word({
						start: $start,
						length: length + 1,
						width: width + space,
					}),
				)
				$line = $line + (width + space)
			} else {
				if length > 0 {
					$pieces = $pieces.append(Word({ start: $start, length, width }))
				}
				$pieces = $pieces.append(Break({ start: $index + 1 }))
				$line = $line + width
				$preferred = F64.max($line, $preferred)
				$line = 0.0
			}
			$start = $index + 1
		}
		$index = $index + 1
	}
	length = $index - $start
	if length > 0 {
		width = pen_width(bytes.sublist({ start: $start, len: length })) * scale
		$pieces = $pieces.append(Word({ start: $start, length, width }))
		$line = $line + width
		$min_width = F64.max(width, $min_width)
	}
	{
		pieces: $pieces,
		min_width: $min_width,
		preferred: F64.max($line, $preferred),
	}
}

# Trimmed drops one last space, as Clay does when a line ends at a wrap or a
# newline. An empty line stays empty where Clay would give a length of -1.
line_text : List(U8),
{
	start : U64,
	length : U64,
	trim : [Trimmed, Whole],
} -> Str
line_text = |bytes, { start, length, trim }| {
	kept = match trim {
		Trimmed if length > 0 and bytes.get(start + length - 1) == Ok(' ') => length - 1
		_ => length
	}
	match Str.from_utf8(bytes.sublist({ start, len: kept })) {
		Ok(line) => line
		Err(_) => crash "TextraceLayout.wrapped_lines: a cut at a space or a newline is valid UTF-8"
	}
}

pen_width : List(U8) -> F64
pen_width = |bytes| bytes.fold(pen_start, pen_byte).x

advance : U8 -> F64
advance = |char| match TextraceFont.advances.get((char - TextraceFont.first).to_u64()) {
	Ok(found) => found
	Err(_) => crash "TextraceLayout.advance: a font character is inside the table"
}

kerning : U8, U8 -> F64
kerning = |first, second| match TextraceFont.kerning_pairs.get(
	(first - TextraceFont.first).to_u64(),
) {
	Ok(row) => row.find_first(|pair| pair.second == second).map_ok(|pair| pair.advance) ?? 0.0
	Err(_) => crash "TextraceLayout.kerning: a font character is inside the table"
}

## Not Rocco's: a character's advance is its row of TextraceFont.advances,
## from the first character on.
expect advance(' ') == 7.225806 and advance('~') == 14.32258

## One glyph at the bake size measures its advance and one line height.
expect TextraceLayout.measure("A", 32.0) == { width: 16.154839, height: 32.0 }

## The width and the height scale with the size.
expect TextraceLayout.measure("A", 16.0) == { width: 16.154839 / 2.0, height: 16.0 }

## A kerning pair moves the next glyph. A pair with no kerning adds nothing.
expect {
	a_advance : F64
	a_advance = 16.154839
	a_to_v_kerning : F64
	a_to_v_kerning = -1.7290323
	kerned = TextraceLayout.measure("AV", 32.0).width == a_advance + a_to_v_kerning + 15.2
	kerned and TextraceLayout.measure("AB", 32.0).width == a_advance + 15.974194
}

## An empty string is zero wide and one line high.
expect TextraceLayout.measure("", 32.0) == { width: 0.0, height: 32.0 }

## A character outside the font measures as a question mark.
expect {
	question = TextraceLayout.measure("?", 32.0)
	[
		TextraceLayout.measure("é", 32.0),
		TextraceLayout.measure("\t", 32.0),
		TextraceLayout.measure("\u(7f)", 32.0),
	] == [question, question, question]
		and TextraceLayout.measure("A€", 32.0) == TextraceLayout.measure("A?", 32.0)
}

## A string that fits comes back unchanged.
expect TextraceLayout.fit("Hello", { size: 18.0, width: 1000.0 }) == "Hello"

## A cut drops the space before the dots.
expect TextraceLayout.fit(
	"Hello world",
	{ size: 18.0, width: TextraceLayout.measure("Hello ...", 18.0).width },
) == "Hello..."

## A width with room for the dots only gives the dots.
expect TextraceLayout.fit(
	"Hello",
	{ size: 18.0, width: TextraceLayout.measure("...", 18.0).width },
) == "..."

## A width with no room for the dots gives an empty string.
expect TextraceLayout.fit("Hello", { size: 18.0, width: 1.0 }) == ""

## A cut keeps a character outside ASCII whole.
expect TextraceLayout.fit(
	"héllo wörld",
	{ size: 18.0, width: TextraceLayout.measure("h?llo...", 18.0).width },
) == "héllo..."

## The Agent Town feed line fits the width it is cut to.
expect {
	head = "04:41 owner.report owner-P2 if the reviewer finds a problem"
	summary = "${head} in the diff, fix it on branch phase3-hud-cut in a new commit"
	cut = TextraceLayout.fit(summary, { size: 18.0, width: 420.0 })
	Str.ends_with(cut, "...") and TextraceLayout.measure(cut, 18.0).width <= 420.0
}

## An empty string is one empty line.
expect TextraceLayout.wrapped_lines("", { size: 20.0, width: 100.0 }) == [""]

## A string that fits is one line, trailing space included.
expect TextraceLayout.wrapped_lines("one two ", { size: 20.0, width: 1000.0 }) == ["one two "]

## A newline breaks the line, two newlines give an empty line, and a last newline adds none.
expect [
	TextraceLayout.wrapped_lines("a\n\nb", { size: 20.0, width: 1000.0 }),
	TextraceLayout.wrapped_lines("ab\n", { size: 20.0, width: 1000.0 }),
] == [["a", "", "b"], ["ab"]]

## A word wider than the box takes a line of its own, with its space, and the box widens to it.
expect TextraceLayout.wrapped_lines("aaa aaa", { size: 20.0, width: 1.0 }) == ["aaa ", "aaa"]

## A word in the middle of a line needs room for its trailing space.
expect TextraceLayout.wrapped_lines(
	"aa aa aa",
	{ size: 20.0, width: TextraceLayout.measure("aa aa", 20.0).width + 1.0 },
) == ["aa", "aa aa"]

## A wide word before a newline gives an empty line where Clay gives length -1.
expect TextraceLayout.wrapped_lines("Wide \nx", { size: 20.0, width: 1.0 }) == ["Wide ", "", "x"]

## A second space between two words becomes a line that is empty after its space drops.
expect TextraceLayout.wrapped_lines(
	"aa  aa",
	{ size: 20.0, width: TextraceLayout.measure("aa", 20.0).width + 1.0 },
) == ["aa ", "", "aa"]

## A text wider than the box by less than Clay's epsilon of 0.01 stays on one line.
expect {
	width = TextraceLayout.measure("one two", 20.0).width
	kept = TextraceLayout.wrapped_lines(
		"one two",
		{ size: 20.0, width: width - 0.005 },
	) == ["one two"]
	kept and TextraceLayout.wrapped_lines(
		"one two",
		{ size: 20.0, width: width - 0.02 },
	) == ["one", "two"]
}
