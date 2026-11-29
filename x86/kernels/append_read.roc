# append_read.roc: x86/kernels/append_read.js in Roc, its loops as `var`
# and `while`, so their shapes match. `Str.concat` of a string only this
# loop holds appends in place, growing by the builtins' geometric step.
# The size comes from the command line, so nothing of the work is known
# when Roc compiles it.

size_given : List(Str), U64 -> U64
size_given = |arguments, place|
	match arguments.get(place) {
		Ok(word) =>
			match U64.from_str(word) {
				Ok(given) => given
				Err(_) => crash "usage: give the kernel's size as a whole number"
			}
		Err(_) => crash "usage: give the kernel's size"
	}

main! = |arguments| {
	size = size_given(arguments, 0)
	var $text = ""
	var $i = 0
	while $i < size {
		$text = Str.concat($text, "ab")
		$i = $i + 1
	}
	bytes = $text.to_utf8()
	var $sum = 0
	var $j = 0
	while $j < bytes.len() {
		byte = bytes.get($j) ?? 0
		$sum = ($sum * 31 + byte.to_u64()) % 1000003
		$j = $j + 1
	}
	echo!("${bytes.len().to_str()} ${$sum.to_str()}\n")
	Ok({})
}
