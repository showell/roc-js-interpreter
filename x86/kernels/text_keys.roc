# text_keys.roc: x86/kernels/text_keys.js in Roc, the dictionary a Dict
# keyed by Str and the loops `var` and `while`, so their shapes match.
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

## The name at `place`, a function of its own because the JS reads it in
## one expression, so the two loops keep one shape.
name_at : List(Str), U64 -> Str
name_at = |names, place|
	match names.get(place) {
		Ok(name) => name
		Err(_) => crash "no name at ${place.to_str()}"
	}

## The value under `name`.
value_named : Dict(Str, U64), Str -> U64
value_named = |values, name|
	match values.get(name) {
		Ok(value) => value
		Err(_) => crash "no value named ${name}"
	}

main! = |arguments| {
	keys = size_given(arguments, 0)
	lookups = size_given(arguments, 1)
	var $names = []
	var $values = Dict.empty()
	var $k = 0
	while $k < keys {
		name = "acct-${$k.to_str()}"
		$names = $names.append(name)
		$values = $values.insert(name, $k * 3)
		$k = $k + 1
	}
	var $sum = 0
	var $i = 0
	while $i < lookups {
		$sum = ($sum + value_named($values, name_at($names, ($i * 7) % keys))) % 1000000007
		$i = $i + 1
	}
	echo!("${$sum.to_str()}\n")
	Ok({})
}
