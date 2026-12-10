## This module prints the lexer's tokens of a text as lines, an oracle that a
## port of the lexer to another language is held to byte for byte. The same
## line rules (the escapes and the number bits below) are AstLines', which
## prints the parser's tree.
##
## THE FORMAT, `kava-tokens 1`. The output is lines, each ended by one `\n`,
## its fields separated by one TAB:
##
##   kava-tokens 1
##   token  <kind fields>  <line>  <column>  <before>  <opens.line>  <opens.column>
##   ...                                      (one line a token, End last)
##
## or, when the lexer refuses the text, the header and then one line:
##
##   fault  <line>  <column>  <why>
##
## A token line gives every field of `Lexer.Token` in declaration order:
## `kind`, `line`, `column`, `before`, `opens` (a TokenPlace, its `line` then
## its `column`). `kind` is the TokenKind's tag, then its payload:
##
##   Number  <bits>  <spelling>    bits as below; spelling `Integer` or `Decimal`
##   Text  <string>
##   Name  <string>
##   Punct  <string>
##   TemplateWhole  <string>
##   TemplateHead  <string>
##   TemplateMiddle  <string>
##   TemplateTail  <string>
##   End                            (no payload)
##
## `before` is `SameLine` or `NewLine`. Lines and columns are decimal U64s.
##
## AN F64 is printed as its 64 bits (`F64.to_bits`), 16 lowercase hex digits,
## most significant first: 1.0 is `3ff0000000000000`. Nothing else is printed
## for it.
##
## A STRING is printed byte for byte except: TAB as `\t`, newline (0x0A) as
## `\n`, backslash as `\\`, and every other byte below 0x20, and 0x7F, as
## `\xNN`, two lowercase hex digits (carriage return is `\x0d`). Bytes from
## 0x80 up (UTF-8 past ASCII) are printed as they are.
import Lexer

TokenLines :: [].{
	header : Str
	header = "kava-tokens 1"

	## The text's tokens as lines (the format above), or its fault.
	lines_of : Str -> Str
	lines_of = |text| {
		match Lexer.tokens_of(text) {
			Ok(tokens) => {
				var $out = "${TokenLines.header}\n"
				for { kind, line, column, before, opens } in tokens {
					before_text = match before {
						SameLine => "SameLine"
						NewLine => "NewLine"
					}
					place_fields = [
						line.to_str(),
						column.to_str(),
						before_text,
						opens.line.to_str(),
						opens.column.to_str(),
					]
					fields = TokenLines.kind_fields(kind).concat(place_fields)
					$out = Str.concat($out, "token\t${Str.join_with(fields, "\t")}\n")
				}
				$out
			}
			Err(fault) => Str.concat("${TokenLines.header}\n", TokenLines.fault_line(fault))
		}
	}

	## A fault's line: `fault`, its line, its column and its why, as it is.
	fault_line : Lexer.Fault -> Str
	fault_line = |{ why, line, column }| {
		fields = ["fault", line.to_str(), column.to_str(), TokenLines.escaped_text(why)]
		"${Str.join_with(fields, "\t")}\n"
	}

	kind_fields : Lexer.TokenKind -> List(Str)
	kind_fields = |kind| match kind {
		Number(value, spelling) => [
			"Number",
			TokenLines.f64_bits(value),
			TokenLines.spelling_text(spelling),
		]
		Text(text) => ["Text", TokenLines.escaped_text(text)]
		Name(text) => ["Name", TokenLines.escaped_text(text)]
		Punct(text) => ["Punct", TokenLines.escaped_text(text)]
		TemplateWhole(text) => ["TemplateWhole", TokenLines.escaped_text(text)]
		TemplateHead(text) => ["TemplateHead", TokenLines.escaped_text(text)]
		TemplateMiddle(text) => ["TemplateMiddle", TokenLines.escaped_text(text)]
		TemplateTail(text) => ["TemplateTail", TokenLines.escaped_text(text)]
		End => ["End"]
	}

	spelling_text : Lexer.Spelling -> Str
	spelling_text = |spelling| match spelling {
		Integer => "Integer"
		Decimal => "Decimal"
	}

	## An F64's 64 bits as 16 lowercase hex digits, most significant first.
	f64_bits : F64 -> Str
	f64_bits = |value| {
		var $rest = value.to_bits()
		var $digits = []
		for _ in List.repeat({}, 16) {
			$digits = List.concat([TokenLines.hex_digit($rest.rem_by(16).to_u8_wrap())], $digits)
			$rest = $rest.div_trunc_by(16)
		}
		Str.from_utf8($digits) ?? crash "TokenLines.f64_bits: hex digits are ASCII"
	}

	## The ASCII byte of a hex digit, 0 to 15, lowercase.
	hex_digit : U8 -> U8
	hex_digit = |digit| if digit < 10 {
		'0' + digit
	} else {
		'a' + digit - 10
	}

	## A string with the escapes of the format above.
	escaped_text : Str -> Str
	escaped_text = |text| {
		var $out = []
		for byte in text.to_utf8() {
			$out = List.concat($out, TokenLines.escaped_byte(byte))
		}
		Str.from_utf8($out) ?? crash "TokenLines.escaped_text: only ASCII bytes are replaced"
	}

	escaped_byte : U8 -> List(U8)
	escaped_byte = |byte| {
		if byte == '\t' {
			['\\', 't']
		} else if byte == '\n' {
			['\\', 'n']
		} else if byte == '\\' {
			['\\', '\\']
		} else if byte < 0x20 or byte == 0x7F {
			[
				'\\',
				'x',
				TokenLines.hex_digit(byte.div_trunc_by(16)),
				TokenLines.hex_digit(byte.rem_by(16)),
			]
		} else {
			[byte]
		}
	}
}

## An F64 is printed as its bits: 1.0 is 0x3ff0000000000000.
expect TokenLines.f64_bits(1.0) == "3ff0000000000000"

## A string's tab, newline, backslash and carriage return are escaped.
expect TokenLines.escaped_text("a\tb\nc\\d\r") == "a\\tb\\nc\\\\d\\x0d"

## A text's tokens, a template's pieces among them, and a lexer's fault.
expect {
	tokens = TokenLines.lines_of("`a\${b}`")
	head = "token\tTemplateHead\ta\t1\t1\tNewLine\t1\t3\n"
	fault = TokenLines.lines_of("\"open")
	tokens.contains(head) and fault == "kava-tokens 1\nfault\t1\t1\ta string that never ends\n"
}
