# call_loop.roc: x86/kernels/call_loop.js in Roc, its loops as `var` and
# `while`, so the shapes match.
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

## Eight steps of the mix, a function with a loop of its own because the
## kernel is a call that isn't a leaf.
spin : U64, U64 -> U64
spin = |state, step| {
	var $mixed = state
	var $j = 0
	while $j < 8 {
		$mixed = ($mixed * 31 + step + $j) % 65536
		$j = $j + 1
	}
	$mixed
}

main! = |arguments| {
	calls = size_given(arguments, 0)
	var $state = 0
	var $i = 0
	while $i < calls {
		$state = spin($state, $i)
		$i = $i + 1
	}
	echo!("${$state.to_str()}\n")
	Ok({})
}
