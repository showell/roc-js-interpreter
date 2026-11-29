# sum_i32.roc: x86/kernels/sum_i32.kava in Roc, its loop as `var` and
# `while`, so the shapes match; Roc's I32 add traps on overflow, as the
# kava's does.
# The size comes from the command line, the JS file's `const` line, so
# nothing of the work is known when Roc compiles it: Roc runs at compile
# time any call whose arguments are all known then.

size_given : List(Str), U64 -> I32
size_given = |arguments, place|
	match arguments.get(place) {
		Ok(word) =>
			match I32.from_str(word) {
				Ok(given) => given
				Err(_) => crash "usage: give the kernel's size as a whole number"
			}
		Err(_) => crash "usage: give the kernel's size"
	}

## The sum of each counter's low byte, below `count`.
total : I32 -> I32
total = |count| {
	var $sum = 0
	var $i = 0
	while $i < count {
		$sum = $sum + $i.bitwise_and(255)
		$i = $i + 1
	}
	$sum
}

main! = |arguments| {
	echo!("${total(size_given(arguments, 0)).to_str()}\n")
	Ok({})
}
