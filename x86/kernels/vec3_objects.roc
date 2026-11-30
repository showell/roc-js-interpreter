# vec3_objects.roc: x86/kernels/vec3_objects.js in Roc, each object a record and the
# loop `var` and `while`, so the shapes match.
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

vec3_add : { x : U64, y : U64, z : U64 }, { x : U64, y : U64, z : U64 } -> { x : U64, y : U64, z : U64 }
vec3_add = |a, b| { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z }

vec3_scale : { x : U64, y : U64, z : U64 }, U64 -> { x : U64, y : U64, z : U64 }
vec3_scale = |a, s| { x: a.x * s, y: a.y * s, z: a.z * s }

main! = |arguments| {
	steps = size_given(arguments, 0)
	v = { x: 1, y: 2, z: 3 }
	var $sum = 0
	var $i = 0
	while $i < steps {
		w = { x: $i % 7, y: $i % 5, z: $i % 3 }
		r = vec3_add(v, vec3_scale(w, 2))
		$sum = ($sum + r.x + r.y + r.z) % 1000003
		$i = $i + 1
	}
	echo!("${$sum.to_str()}\n")
	Ok({})
}
