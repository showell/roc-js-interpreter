# The text race, benchmark_races/text/textrace.js, in Roc: Rocco's text layout over
# Rocco's own corpus, in F64. TextraceLayout.roc, TextraceFont.roc and
# TextraceCorpus.roc beside it are Rocco's packages/ui/ files (Ui.roc's text
# part, Font.roc and TextCorpus.roc at b1194ae) in F64, restyled to this
# repository's lints with every expression kept (benchmark_races/text/README.md).
# This file is the race's loop, written as textrace.js writes it, its loops
# as `var` and `while` so their shapes match. Built with --opt=speed for the
# race.

import TextraceLayout
import TextraceCorpus

## The modulus of the cut texts' hash, as textrace.js's.
hash_modulus : U64
hash_modulus = 1000003

## The hash with every byte of `text` added, as textrace.js's loop over
## `charCodeAt`.
hash_text : U64, Str -> U64
hash_text = |hash, text| Str.to_utf8(text).fold(
	hash,
	|sum, byte| (sum * 31 + byte.to_u64()) % hash_modulus,
)

## The corpus's texts and sizes that are ASCII, in its order: every one but
## "naïve café über", which js-x86 refuses (benchmark_races/text/README.md).
ascii_cases : List(TextraceCorpus.Case)
ascii_cases = TextraceCorpus.cases.keep_if(|case| Str.to_utf8(case.text).all(|byte| byte < 128))

## The three checksums, as textrace.js's `lineCount`, `widthSum` and
## `byteSum`.
Sums : {
	line_count : U64,
	width_sum : I64,
	byte_sum : U64,
}

## One text wrapped at `width`: its lines counted, each measured and cut,
## and the whole text cut, all added to the sums.
text_sums : Sums, { case : TextraceCorpus.Case, width : F64 } -> Sums
text_sums = |sums, { case, width }| {
	lines = TextraceLayout.wrapped_lines(case.text, { size: case.size, width })
	var $width_sum = sums.width_sum
	var $byte_sum = sums.byte_sum
	for line in lines {
		# Truncated toward zero, as the JS's Math.trunc: far below 2^53 here.
		scaled_width = TextraceLayout.measure(line, case.size).width * 1000.0
		$width_sum = $width_sum + scaled_width.to_i64_wrap()
		cut = TextraceLayout.fit(line, { size: case.size, width })
		$byte_sum = hash_text($byte_sum, cut)
	}
	whole = TextraceLayout.fit(case.text, { size: case.size, width })
	{
		line_count: sums.line_count + lines.len(),
		width_sum: $width_sum,
		byte_sum: hash_text($byte_sum, whole),
	}
}

size_given : List(Str), U64 -> U64
size_given = |arguments, place|
	match arguments.get(place) {
		Ok(word) =>
			match U64.from_str(word) {
				Ok(given) if given >= 1 => given
				_ => crash "usage: textrace ROUNDS WIDTHS, each at least 1"
			}
		Err(_) => crash "usage: textrace ROUNDS WIDTHS, each at least 1"
	}

# The sizes come from the command line, in the order of the JS file's
# `const` lines, so nothing of the race is known when Roc compiles it: Roc
# runs at compile time any call whose arguments are all known then.
main! = |arguments| {
	rounds = size_given(arguments, 0)
	widths = size_given(arguments, 1)
	cases = ascii_cases
	var $sums = {
		line_count: 0,
		width_sum: 0,
		byte_sum: 0,
	}
	var $round = 0
	while $round < rounds {
		var $k = 0
		while $k < widths {
			width = (8 + 24 * $k + $round % 4).to_f64()
			for case in cases {
				$sums = text_sums($sums, { case, width })
			}
			$k = $k + 1
		}
		$round = $round + 1
	}
	texts = cases.len().to_str()
	echo!("${rounds.to_str()} rounds of ${texts} texts at ${widths.to_str()} widths\n")
	echo!("lines ${$sums.line_count.to_str()}\n")
	echo!("widths ${$sums.width_sum.to_str()}\n")
	echo!("bytes ${$sums.byte_sum.to_str()}\n")
	Ok({})
}
