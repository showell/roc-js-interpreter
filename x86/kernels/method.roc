# method.roc: x86/kernels/method.js in Roc, the instance a record, its
# method a function, and the loop `var` and `while`, so the shapes match.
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

## The Park-Miller generator, its seed the number it last drew.
Random := { seed : U64 }.{
	next : Random -> Random
	next = |random| { seed: (random.seed * 48271) % 2147483647 }
}

## A generator whose first draw follows `start`.
random_from : U64 -> Random
random_from = |start| { seed: start }

main! = |arguments| {
	steps = size_given(arguments, 0)
	var $random = random_from(20261126)
	var $sum = 0
	var $i = 0
	while $i < steps {
		$random = $random.next()
		$sum = ($sum + $random.seed % 500) % 1000000007
		$i = $i + 1
	}
	echo!("${$sum.to_str()}\n")
	Ok({})
}
