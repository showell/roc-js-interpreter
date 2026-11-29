# Rocco's packages/linalg/Vec3.roc (rocco-engine, Braeden Foster's,
# github.com/Pixelsprout/rocco-engine, at b1194ae), in F64 and restyled to
# this repository's lints: names spelled out, groups stacked. Every
# expression is Rocco's, in Rocco's order; x86/rocco/README.md lists the
# renames.

## Arithmetic on 3D vectors (Rocco's Vec3). The record has the same shape as
## Rocco's `Vocabulary.Vec3`.
Vector := [].{

	## A point or a direction in 3D.
	Vector : {
		x : F64,
		y : F64,
		z : F64,
	}

	## (0, 0, 0).
	zero : Vector.Vector
	zero = {
		x: 0.0,
		y: 0.0,
		z: 0.0,
	}

	## (1, 1, 1), a scale that changes nothing (Rocco's `one`).
	identity_scale : Vector.Vector
	identity_scale = {
		x: 1.0,
		y: 1.0,
		z: 1.0,
	}

	## `left + right`, one axis at a time.
	add : Vector.Vector, Vector.Vector -> Vector.Vector
	add = |left, right| {
		x: left.x + right.x,
		y: left.y + right.y,
		z: left.z + right.z,
	}

	## `left - right`, one axis at a time (Rocco's `sub`).
	subtract : Vector.Vector, Vector.Vector -> Vector.Vector
	subtract = |left, right| {
		x: left.x - right.x,
		y: left.y - right.y,
		z: left.z - right.z,
	}

	## The vector that points the other way (Rocco's `neg`).
	negate : Vector.Vector -> Vector.Vector
	negate = |vector| {
		x: -vector.x,
		y: -vector.y,
		z: -vector.z,
	}

	## Multiplies each axis by `factor`.
	scale : Vector.Vector, F64 -> Vector.Vector
	scale = |vector, factor| {
		x: vector.x * factor,
		y: vector.y * factor,
		z: vector.z * factor,
	}

	## The dot product.
	dot : Vector.Vector, Vector.Vector -> F64
	dot = |left, right| left.x * right.x + left.y * right.y + left.z * right.z

	## The cross product, right-handed: `cross(x, y)` is `z`.
	cross : Vector.Vector, Vector.Vector -> Vector.Vector
	cross = |left, right| {
		x: left.y * right.z - left.z * right.y,
		y: left.z * right.x - left.x * right.z,
		z: left.x * right.y - left.y * right.x,
	}

	## The length.
	length : Vector.Vector -> F64
	length = |vector| dot(vector, vector).sqrt()

	## The vector with length 1 in the same direction. Zero stays zero, so you
	## never divide by a zero length.
	normalize : Vector.Vector -> Vector.Vector
	normalize = |vector| {
		size = length(vector)
		if size == 0.0 {
			zero
		} else {
			scale(vector, 1.0 / size)
		}
	}

	## The point `along.fraction` of the way from `from` to `along.toward`: a
	## fraction of 0 gives `from` and 1 gives `toward`. (Rocco's `lerp(a, b,
	## t)`, its last two arguments a record here.)
	lerp : Vector.Vector, { toward : Vector.Vector, fraction : F64 } -> Vector.Vector
	lerp = |from, along| add(from, scale(subtract(along.toward, from), along.fraction))
}

## A vector of three numbers, for the expects.
vector_of : F64, { y : F64, z : F64 } -> Vector.Vector
vector_of = |x, { y, z }| { x, y, z }

expect Vector.zero == vector_of(0.0, { y: 0.0, z: 0.0 })

expect Vector.identity_scale == vector_of(1.0, { y: 1.0, z: 1.0 })

expect Vector.add(
	vector_of(1.0, { y: 2.0, z: 3.0 }),
	vector_of(4.0, { y: -5.0, z: 0.5 }),
) == vector_of(5.0, { y: -3.0, z: 3.5 })

expect Vector.subtract(
	vector_of(1.0, { y: 2.0, z: 3.0 }),
	vector_of(4.0, { y: -5.0, z: 0.5 }),
) == vector_of(-3.0, { y: 7.0, z: 2.5 })

expect Vector.negate(vector_of(1.0, { y: -2.0, z: 0.0 })) == vector_of(-1.0, { y: 2.0, z: 0.0 })

expect Vector.scale(vector_of(1.0, { y: -2.0, z: 3.0 }), 2.0) == vector_of(2.0, { y: -4.0, z: 6.0 })

expect Vector.dot(vector_of(1.0, { y: 2.0, z: 3.0 }), vector_of(4.0, { y: -5.0, z: 6.0 })) == 12.0

# Right-handed: x cross y is z.
expect Vector.cross(
	vector_of(1.0, { y: 0.0, z: 0.0 }),
	vector_of(0.0, { y: 1.0, z: 0.0 }),
) == vector_of(0.0, { y: 0.0, z: 1.0 })

expect Vector.length(vector_of(3.0, { y: 0.0, z: 4.0 })) == 5.0

expect Vector.normalize(vector_of(0.0, { y: 0.0, z: -4.0 })) == vector_of(0.0, { y: 0.0, z: -1.0 })

expect Vector.normalize(Vector.zero) == Vector.zero

expect {
	from = vector_of(0.0, { y: 2.0, z: -4.0 })
	along = { toward: vector_of(4.0, { y: 2.0, z: 4.0 }), fraction: 0.25 }
	Vector.lerp(from, along) == vector_of(1.0, { y: 2.0, z: -2.0 })
}
