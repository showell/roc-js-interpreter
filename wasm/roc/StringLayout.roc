## This module is a string's layout in memory and the counting of its UTF-16
## units, the one home of both, in plain Roc with nothing of WebAssembly's,
## so another target can import it as it is.
##
## **A string at its address is a header of two words, then its text**:
##
##     0   the count of its bytes, 8 bytes, least significant first
##     8   the count of its UTF-16 units, its JavaScript `.length`, 8 bytes
##     16  its bytes, in UTF-8, then zeros to the next multiple of 8
##
## The first word and the text are js-x86's layout; the second word is new
## (Steve, 2026-11-29), so `.length` is one load and not a walk of the bytes.
## Whoever makes a string keeps the word true: a constant's is counted here
## when the module is made, `+` adds the two strings' counts, a number's text
## (ASCII) counts its bytes, and anything that cuts a string counts the piece
## once, from its bytes, by `code_units`. wasm (wasm/roc/Strings.roc) holds
## this layout; js-x86 is to adopt it, importing this module rather than
## spelling the layout again.
StringLayout :: [].{

	## Where a string's count of bytes is, from its address.
	bytes_offset : U64
	bytes_offset = 0

	## Where its count of UTF-16 units is.
	units_offset : U64
	units_offset = 8

	## Where its text starts: the header's size.
	text_offset : U64
	text_offset = 16

	## The UTF-16 units of a text's UTF-8: each byte that starts a character
	## (any but a continuation byte, 0x80 to 0xBF) is one, and each that
	## starts one of 4 bytes (a lead byte from 0xF0, past U+FFFF: a surrogate
	## pair) one more.
	code_units : List(U8) -> U64
	code_units = |text| {
		var $units = 0
		for byte in text {
			if byte < 0x80 or byte >= 0xC0 {
				$units = $units + 1
			}
			if byte >= 0xF0 {
				$units = $units + 1
			}
		}
		$units
	}

	## A string's bytes as memory holds them, its units counted from its text.
	laid_out : List(U8) -> List(U8)
	laid_out = |text| StringLayout.laid_out_counted(text, StringLayout.code_units(text))

	## A string's bytes as memory holds them, given its units: for a text whose
	## bytes aren't UTF-8 (js-x86's instance mark, the one byte 0xFE).
	laid_out_counted : List(U8), U64 -> List(U8)
	laid_out_counted = |text, units| {
		out = word_bytes(text.len()).concat(word_bytes(units)).concat(text)
		over = out.len() - (out.len() // 8) * 8
		if over == 0 {
			out
		} else {
			out.concat(List.repeat(0, 8 - over))
		}
	}
}

## A count's 8 bytes, least significant first.
word_bytes : U64 -> List(U8)
word_bytes = |count| {
	var $out = []
	var $left = count
	for _ in 0..<8 {
		$out = $out.append(($left - ($left // 256) * 256).to_u8_wrap())
		$left = $left // 256
	}
	$out
}

## A text's layout: its bytes' count, its units' count, the bytes, the zeros
## to 8.
expect {
	header = [2, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0]
	StringLayout.laid_out(['h', 'i']) == header.concat(['h', 'i', 0, 0, 0, 0, 0, 0])
}

## The empty string is its two words alone.
expect StringLayout.laid_out([]) == List.repeat(0, 16)

## UTF-16's units of 1-, 2-, 3- and 4-byte characters: "aé日😀" is 1 + 2 + 3 +
## 4 bytes and 1 + 1 + 1 + 2 units.
expect {
	text = Str.to_utf8("aé日😀")
	text.len() == 10 and StringLayout.code_units(text) == 5
}

## A count past 255 spans its word's bytes.
expect {
	laid = StringLayout.laid_out_counted([0xFE], 300)
	laid.take_first(16) == [1, 0, 0, 0, 0, 0, 0, 0, 44, 1, 0, 0, 0, 0, 0, 0]
}
