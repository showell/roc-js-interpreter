# threaded.roc: x86/kernels/threaded.js in Roc, its loop a `while`, so
# their shapes match.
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
	n = size_given(arguments, 0)
	var $r = 3
	var $s = 0
	var $i = 0
	while $i < n {
		op = $i % 3
		if op == 2 and $r == 0 {
			$r = 3
		} else if op == 2 {
			$r = $r - 1
		}
		$s = ($s + $r) % 65536
		$i = $i + 1
	}
	echo!("${$s.to_str()}\n")
	Ok({})
}
