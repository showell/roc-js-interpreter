# select.roc: x86/kernels/select.js in Roc, its loop as `var` and `while`,
# so the shapes match: a conditional of 7 and 3 on a compare that is false
# 999 times in 1000.
# The size comes from the command line, the JS file's `const` line, so
# nothing of the work is known when Roc compiles it: Roc runs at compile
# time any call whose arguments are all known then.

size_given : List(Str), U64 -> I64
size_given = |arguments, place|
	match arguments.get(place) {
		Ok(word) =>
			match I64.from_str(word) {
				Ok(given) => given
				Err(_) => crash "usage: give the kernel's size as a whole number"
			}
		Err(_) => crash "usage: give the kernel's size"
	}

## The sum of 7 for each counter below the size that is 999 past a
## thousand, and 3 for each other.
main! = |arguments| {
	count = size_given(arguments, 0)
	var $sum = 0.I64
	var $i = 0
	while $i < count {
		$sum = $sum + (
			if $i % 1000 == 999 {
				7
			} else {
				3
			}
		)
		$i = $i + 1
	}
	echo!("${$sum.to_str()}\n")
	Ok({})
}
