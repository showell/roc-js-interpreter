# threaded.roc: x86/kernels/threaded.js in Roc, its loop a `while`, so
# their shapes match, with the two tests of `operation === 2` made one
# (Roc's lints refuse an `else if` with no `else`).
# Each size comes from the command line, in the order of the JS file's
# `const` lines, so nothing of the work is known when Roc compiles it: Roc
# runs at compile time any call whose arguments are all known then.

size_given : List(Str), U64 -> U64
size_given = |arguments, place|
	match arguments.get(place) {
		Ok(word) =>
			match U64.from_str(word) {
				Ok(given) => given
				Err(_) => crash "usage: give the kernel's sizes as whole numbers"
			}
		Err(_) => crash "usage: give the kernel's sizes"
	}

main! = |arguments| {
	steps = size_given(arguments, 0)
	var $down = 3
	# A whole number, as node prints it: an unannotated 0 would make it a Dec.
	var $sum : U64
	var $sum = 0
	var $i = 0
	while $i < steps {
		operation = $i % 3
		if operation == 2 {
			$down = if $down == 0 {
				3
			} else {
				$down - 1
			}
		}
		$sum = ($sum + $down) % 65536
		$i = $i + 1
	}
	echo!("${$sum.to_str()}\n")
	Ok({})
}
