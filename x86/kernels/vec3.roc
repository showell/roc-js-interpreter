# vec3.roc: x86/kernels/vec3.js in Roc, each object a record and the loop
# `var` and `while`, so the shapes match.
# Each size comes from the command line, in the order of the JS file's
# `const` lines, so nothing of the work is known when Roc compiles it: Roc
# runs at compile time any call whose arguments are all known then.

Vec3 : { x : F64, y : F64, z : F64 }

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

vec3_add : Vec3, Vec3 -> Vec3
vec3_add = |a, b| { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z }

vec3_dot : Vec3, Vec3 -> F64
vec3_dot = |a, b| a.x * b.x + a.y * b.y + a.z * b.z

vec3_cross : Vec3, Vec3 -> Vec3
vec3_cross = |a, b| {
	x: a.y * b.z - a.z * b.y,
	y: a.z * b.x - a.x * b.z,
	z: a.x * b.y - a.y * b.x,
}

main! = |arguments| {
	steps = size_given(arguments, 0)
	a = { x: 0.5, y: 0.25, z: 0.125 }
	b = { x: 0.25, y: 0.5, z: 1.0 }
	var $sum = { x: 0.0, y: 0.0, z: 0.0 }
	var $d = 0.0
	var $i = 0
	while $i < steps {
		$d = $d + vec3_dot(a, b)
		$sum = vec3_add($sum, vec3_cross(a, b))
		$i = $i + 1
	}
	eighths = match (($d + $sum.x + $sum.y + $sum.z) * 8.0).to_u64_try() {
		Ok(whole) => whole
		Err(_) => crash "the total times 8 is no whole number"
	}
	echo!("${eighths.to_str()}\n")
	Ok({})
}
