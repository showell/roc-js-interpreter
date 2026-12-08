# Rocco's packages/linalg/Quat.roc (rocco-engine, Braeden Foster's,
# github.com/Pixelsprout/rocco-engine, at b1194ae), in F64 and restyled to
# this repository's lints: names spelled out, groups stacked. Every
# expression is Rocco's, in Rocco's order; benchmark_races/rocco/README.md lists the
# renames.

import RoccoVector

## Rotations as unit quaternions (Rocco's Quat). The record has the same shape
## as Rocco's `Vocabulary.Quat`. Angles are in radians.
RoccoRotation := [].{

	## A rotation as a unit quaternion.
	Rotation : {
		x : F64,
		y : F64,
		z : F64,
		w : F64,
	}

	## No rotation.
	identity : RoccoRotation.Rotation
	identity = {
		x: 0.0,
		y: 0.0,
		z: 0.0,
		w: 1.0,
	}

	## A turn of `yaw` about `+y`, the way the host turns a Draw, so `+z` goes
	## to (sin, 0, cos).
	from_yaw : F64 -> RoccoRotation.Rotation
	from_yaw = |yaw| {
		up = {
			x: 0.0,
			y: 1.0,
			z: 0.0,
		}
		from_axis_angle(up, yaw)
	}

	## A turn of `angle` about `axis`. The axis need not be unit length.
	from_axis_angle : RoccoVector.Vector, F64 -> RoccoRotation.Rotation
	from_axis_angle = |axis, angle| {
		half = angle / 2.0
		sine = half.sin()
		unit_axis = RoccoVector.normalize(axis)
		{
			x: unit_axis.x * sine,
			y: unit_axis.y * sine,
			z: unit_axis.z * sine,
			w: half.cos(),
		}
	}

	# The Hamilton product, the same as Odin's outer * inner (Rocco's `mul`).
	## The two turns as one. The result applies `inner` first, then `outer`.
	multiply : RoccoRotation.Rotation, RoccoRotation.Rotation -> RoccoRotation.Rotation
	multiply = |outer, inner| {
		x: outer.w * inner.x + outer.x * inner.w + outer.y * inner.z - outer.z * inner.y,
		y: outer.w * inner.y - outer.x * inner.z + outer.y * inner.w + outer.z * inner.x,
		z: outer.w * inner.z + outer.x * inner.y - outer.y * inner.x + outer.z * inner.w,
		w: outer.w * inner.w - outer.x * inner.x - outer.y * inner.y - outer.z * inner.z,
	}

	## The turn that undoes `turn`, which must be unit length.
	conjugate : RoccoRotation.Rotation -> RoccoRotation.Rotation
	conjugate = |turn| {
		x: -turn.x,
		y: -turn.y,
		z: -turn.z,
		w: turn.w,
	}

	## The shortest turn that sends `from` to `to`. Both must be unit length.
	between : RoccoVector.Vector, RoccoVector.Vector -> RoccoRotation.Rotation
	between = |from, to| {
		scalar = 1.0 + RoccoVector.dot(from, to)
		if scalar < 0.000001 {
			side = if from.x.abs() < 0.9 {
				{
					x: 1.0,
					y: 0.0,
					z: 0.0,
				}
			} else {
				{
					x: 0.0,
					y: 0.0,
					z: 1.0,
				}
			}
			axis = RoccoVector.normalize(RoccoVector.cross(from, side))
			{
				x: axis.x,
				y: axis.y,
				z: axis.z,
				w: 0.0,
			}
		} else {
			crossed = RoccoVector.cross(from, to)
			# Rocco's one sum, left to right, its first three terms named.
			crossed_squared = crossed.x * crossed.x + crossed.y * crossed.y + crossed.z * crossed.z
			norm = (crossed_squared + scalar * scalar).sqrt()
			{
				x: crossed.x / norm,
				y: crossed.y / norm,
				z: crossed.z / norm,
				w: scalar / norm,
			}
		}
	}

	## Turns `vector` by `turn`, which must be unit length.
	rotate : RoccoVector.Vector, RoccoRotation.Rotation -> RoccoVector.Vector
	rotate = |vector, turn| {
		axis_part = {
			x: turn.x,
			y: turn.y,
			z: turn.z,
		}
		twice_cross = RoccoVector.scale(RoccoVector.cross(axis_part, vector), 2.0)
		RoccoVector.add(
			vector,
			RoccoVector.add(
				RoccoVector.scale(twice_cross, turn.w),
				RoccoVector.cross(axis_part, twice_cross),
			),
		)
	}
}

pi : F64
pi = 3.1415927

near : RoccoVector.Vector, RoccoVector.Vector -> Bool
near = |left, right| RoccoVector.length(RoccoVector.subtract(left, right)) < 0.0001

plus_x : RoccoVector.Vector
plus_x = {
	x: 1.0,
	y: 0.0,
	z: 0.0,
}

plus_y : RoccoVector.Vector
plus_y = {
	x: 0.0,
	y: 1.0,
	z: 0.0,
}

plus_z : RoccoVector.Vector
plus_z = {
	x: 0.0,
	y: 0.0,
	z: 1.0,
}

one_two_three : RoccoVector.Vector
one_two_three = {
	x: 1.0,
	y: 2.0,
	z: 3.0,
}

## rotate by identity leaves a point where it is.
expect RoccoRotation.rotate(one_two_three, RoccoRotation.identity) == one_two_three

## Turning +z a quarter turn about +y gives +x.
expect near(RoccoRotation.rotate(plus_z, RoccoRotation.from_yaw(pi / 2.0)), plus_x)

## from_axis_angle's axis need not be unit length.
expect {
	long_z = {
		x: 0.0,
		y: 0.0,
		z: 2.0,
	}
	near(RoccoRotation.rotate(plus_x, RoccoRotation.from_axis_angle(long_z, pi / 2.0)), plus_y)
}

## multiply(about_x, about_y) applies about_y first. about_y turns +z to +x and
## about_x keeps it. The other order sends +z to -y.
expect {
	about_x = RoccoRotation.from_axis_angle(plus_x, pi / 2.0)
	about_y = RoccoRotation.from_yaw(pi / 2.0)
	near(RoccoRotation.rotate(plus_z, RoccoRotation.multiply(about_x, about_y)), plus_x)
}

## rotate matches the closed-form turn about +y.
expect {
	point = one_two_three
	yaw = 0.7
	cosine = yaw.cos()
	sine = yaw.sin()
	closed_form = {
		x: point.x * cosine + point.z * sine,
		y: point.y,
		z: point.z * cosine - point.x * sine,
	}
	near(RoccoRotation.rotate(point, RoccoRotation.from_yaw(yaw)), closed_form)
}

## The conjugate undoes the turn.
expect {
	turn = RoccoRotation.from_axis_angle(one_two_three, 0.8)
	point = {
		x: 0.3,
		y: -1.0,
		z: 2.0,
	}
	near(
		RoccoRotation.rotate(RoccoRotation.rotate(point, turn), RoccoRotation.conjugate(turn)),
		point,
	)
}

## between(start, end) turns start onto end.
expect {
	minus_z = RoccoVector.negate(plus_z)
	near(RoccoRotation.rotate(plus_y, RoccoRotation.between(plus_y, minus_z)), minus_z)
}

## between a vector and itself is no turn.
expect RoccoRotation.between(plus_y, plus_y) == RoccoRotation.identity

## Opposite vectors have no single axis. Any half turn that sends start to its
## opposite will do.
expect {
	opposite = RoccoVector.negate(plus_y)
	near(RoccoRotation.rotate(plus_y, RoccoRotation.between(plus_y, opposite)), opposite)
}

## between opposite vectors works about any start, +x too.
expect {
	opposite = RoccoVector.negate(plus_x)
	near(RoccoRotation.rotate(plus_x, RoccoRotation.between(plus_x, opposite)), opposite)
}
