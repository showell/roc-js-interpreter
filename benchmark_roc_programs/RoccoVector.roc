# Rocco's packages/linalg/Vec3.roc (rocco-engine, Braeden Foster's,
# github.com/Pixelsprout/rocco-engine, at b1194ae), in F64 and restyled to
# this repository's lints: names spelled out, groups stacked. Every
# expression is Rocco's, in Rocco's order; benchmark_races/rocco/README.md lists the
# renames.

## Arithmetic on 3D vectors (Rocco's Vec3). The record has the same shape as
## Rocco's `Vocabulary.Vec3`.
RoccoVector := [].{

	## A point or a direction in 3D.
	Vector : {
		x : F64,
		y : F64,
		z : F64,
	}

	## (0, 0, 0).
	zero : RoccoVector.Vector
	zero = {
		x: 0.0,
		y: 0.0,
		z: 0.0,
	}

	## (1, 1, 1), a scale that changes nothing (Rocco's `one`).
	identity_scale : RoccoVector.Vector
	identity_scale = {
		x: 1.0,
		y: 1.0,
		z: 1.0,
	}

	## `left + right`, one axis at a time.
	add : RoccoVector.Vector, RoccoVector.Vector -> RoccoVector.Vector
	add = |left, right| {
		x: left.x + right.x,
		y: left.y + right.y,
		z: left.z + right.z,
	}

	## `left - right`, one axis at a time (Rocco's `sub`).
	subtract : RoccoVector.Vector, RoccoVector.Vector -> RoccoVector.Vector
	subtract = |left, right| {
		x: left.x - right.x,
		y: left.y - right.y,
		z: left.z - right.z,
	}

	## The vector that points the other way (Rocco's `neg`).
	negate : RoccoVector.Vector -> RoccoVector.Vector
	negate = |vector| {
		x: -vector.x,
		y: -vector.y,
		z: -vector.z,
	}

	## Multiplies each axis by `factor`.
	scale : RoccoVector.Vector, F64 -> RoccoVector.Vector
	scale = |vector, factor| {
		x: vector.x * factor,
		y: vector.y * factor,
		z: vector.z * factor,
	}

	## The dot product.
	dot : RoccoVector.Vector, RoccoVector.Vector -> F64
	dot = |left, right| left.x * right.x + left.y * right.y + left.z * right.z

	## The cross product, right-handed: `cross(x, y)` is `z`.
	cross : RoccoVector.Vector, RoccoVector.Vector -> RoccoVector.Vector
	cross = |left, right| {
		x: left.y * right.z - left.z * right.y,
		y: left.z * right.x - left.x * right.z,
		z: left.x * right.y - left.y * right.x,
	}

	## The length.
	length : RoccoVector.Vector -> F64
	length = |vector| dot(vector, vector).sqrt()

	## The vector with length 1 in the same direction. Zero stays zero, so you
	## never divide by a zero length.
	normalize : RoccoVector.Vector -> RoccoVector.Vector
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
	lerp : RoccoVector.Vector, { toward : RoccoVector.Vector, fraction : F64 } -> RoccoVector.Vector
	lerp = |from, along| add(from, scale(subtract(along.toward, from), along.fraction))
}

## A vector of three numbers, for the expects.
vector_of : F64, { y : F64, z : F64 } -> RoccoVector.Vector
vector_of = |x, { y, z }| { x, y, z }

## zero is (0, 0, 0).
expect RoccoVector.zero == vector_of(0.0, { y: 0.0, z: 0.0 })

## identity_scale is (1, 1, 1).
expect RoccoVector.identity_scale == vector_of(1.0, { y: 1.0, z: 1.0 })

## add adds each component.
expect RoccoVector.add(
	vector_of(1.0, { y: 2.0, z: 3.0 }),
	vector_of(4.0, { y: -5.0, z: 0.5 }),
) == vector_of(5.0, { y: -3.0, z: 3.5 })

## subtract subtracts each component.
expect RoccoVector.subtract(
	vector_of(1.0, { y: 2.0, z: 3.0 }),
	vector_of(4.0, { y: -5.0, z: 0.5 }),
) == vector_of(-3.0, { y: 7.0, z: 2.5 })

## negate flips each component's sign.
expect RoccoVector.negate(vector_of(1.0, { y: -2.0, z: 0.0 }))
	== vector_of(-1.0, { y: 2.0, z: 0.0 })

## scale multiplies each component by the factor.
expect RoccoVector.scale(
	vector_of(1.0, { y: -2.0, z: 3.0 }),
	2.0,
) == vector_of(2.0, { y: -4.0, z: 6.0 })

## dot sums the components' products.
expect RoccoVector.dot(
	vector_of(1.0, { y: 2.0, z: 3.0 }),
	vector_of(4.0, { y: -5.0, z: 6.0 }),
) == 12.0

## cross is right-handed: x cross y is z.
expect RoccoVector.cross(
	vector_of(1.0, { y: 0.0, z: 0.0 }),
	vector_of(0.0, { y: 1.0, z: 0.0 }),
) == vector_of(0.0, { y: 0.0, z: 1.0 })

## length of (3, 0, 4) is 5.
expect RoccoVector.length(vector_of(3.0, { y: 0.0, z: 4.0 })) == 5.0

## normalize gives a unit vector in the same direction.
expect RoccoVector.normalize(vector_of(0.0, { y: 0.0, z: -4.0 }))
	== vector_of(0.0, { y: 0.0, z: -1.0 })

## normalize leaves the zero vector zero.
expect RoccoVector.normalize(RoccoVector.zero) == RoccoVector.zero

## lerp a quarter of the way goes a quarter of the distance.
expect {
	from = vector_of(0.0, { y: 2.0, z: -4.0 })
	along = { toward: vector_of(4.0, { y: 2.0, z: 4.0 }), fraction: 0.25 }
	RoccoVector.lerp(from, along) == vector_of(1.0, { y: 2.0, z: -2.0 })
}
