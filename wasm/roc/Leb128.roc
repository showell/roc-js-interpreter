## This module writes integers in LEB128, the variable-length encoding the
## WebAssembly binary format gives every count, index, size and integer
## immediate: seven bits a byte, least significant first, the high bit set
## on every byte but the last. An unsigned number stops when no bits are
## left; a signed one stops when the bits left are all copies of the sign,
## which the last byte's bit 6 carries.
Leb128 :: [].{

	## `value`'s unsigned LEB128 appended to `out`.
	append_unsigned : List(U8), U64 -> List(U8)
	append_unsigned = |out, value| {
		var $rest = value
		var $bytes = out
		var $remaining = Bits
		while $remaining == Bits {
			low = $rest.rem_by(128).to_u8_wrap()
			$rest = $rest.div_trunc_by(128)
			if $rest == 0 {
				$bytes = $bytes.append(low)
				$remaining = Done
			} else {
				$bytes = $bytes.append(low + continuation_bit)
			}
		}
		$bytes
	}

	## `value`'s signed LEB128 appended to `out`, in two's complement.
	append_signed : List(U8), I64 -> List(U8)
	append_signed = |out, value| {
		var $rest = value
		var $bytes = out
		var $remaining = Bits
		while $remaining == Bits {
			low = $rest.mod_by(128)
			$rest = $rest.div_floor_by(128)
			is_last = ($rest == 0 and low < 64) or ($rest == -1 and low >= 64)
			if is_last {
				$bytes = $bytes.append(low.to_u8_wrap())
				$remaining = Done
			} else {
				$bytes = $bytes.append(low.to_u8_wrap() + continuation_bit)
			}
		}
		$bytes
	}

	# The edges of each byte count, and the specification's own examples.
	expect Leb128.append_unsigned([], 0) == [0x00]
	expect Leb128.append_unsigned([], 127) == [0x7F]
	expect Leb128.append_unsigned([], 128) == [0x80, 0x01]
	expect Leb128.append_unsigned([], 16383) == [0xFF, 0x7F]
	expect Leb128.append_unsigned([], 16384) == [0x80, 0x80, 0x01]
	expect Leb128.append_unsigned([], 624485) == [0xE5, 0x8E, 0x26]
	expect Leb128.append_unsigned([], 18446744073709551615) == [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]
	expect Leb128.append_unsigned([0xAA], 1) == [0xAA, 0x01]

	expect Leb128.append_signed([], 0) == [0x00]
	expect Leb128.append_signed([], 63) == [0x3F]
	expect Leb128.append_signed([], 64) == [0xC0, 0x00]
	expect Leb128.append_signed([], 127) == [0xFF, 0x00]
	expect Leb128.append_signed([], 128) == [0x80, 0x01]
	expect Leb128.append_signed([], -1) == [0x7F]
	expect Leb128.append_signed([], -64) == [0x40]
	expect Leb128.append_signed([], -65) == [0xBF, 0x7F]
	expect Leb128.append_signed([], -128) == [0x80, 0x7F]
	expect Leb128.append_signed([], -123456) == [0xC0, 0xBB, 0x78]
	expect Leb128.append_signed([], 9223372036854775807) == [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00]
	expect Leb128.append_signed([], -9223372036854775808) == [0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x7F]
}

## The bit that says another byte follows.
continuation_bit : U8
continuation_bit = 0x80
