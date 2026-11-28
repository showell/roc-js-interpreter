# Rocco's packages/linalg/Pose.roc (rocco-engine, Braeden Foster's,
# github.com/Pixelsprout/rocco-engine, at b1194ae), in F64 and restyled to
# this repository's lints: names spelled out, groups stacked. Every
# expression is Rocco's, in Rocco's order; x86/rocco/README.md lists the
# renames.

import Vector
import Rotation

## A position and a rotation, such as a Group's in the Scene. The host composes
## Poses with the same rule as `compose`.
Pose := [].{

	## A position and a rotation (Rocco's `pos` and `rot`). Without a parent
	## they are in world space.
	Pose : { position : Vector.Vector, rotation : Rotation.Rotation }

	## At the origin, with no rotation.
	identity : Pose.Pose
	identity = { position: Vector.zero, rotation: Rotation.identity }

	## The world Pose of `local`, a Pose given in the space of `parent`. The
	## result turns by `local.rotation` first, then by `parent.rotation`.
	compose : Pose.Pose, Pose.Pose -> Pose.Pose
	compose = |parent, local| {
		position: Vector.add(parent.position, Rotation.rotate(local.position, parent.rotation)),
		rotation: Rotation.multiply(parent.rotation, local.rotation),
	}

	## The Pose in the space of `parent` that `compose(parent, _)` sends to
	## `world`. Use it to keep a Node in place when it changes parent.
	## `parent.rotation` must be unit length.
	relative : Pose.Pose, Pose.Pose -> Pose.Pose
	relative = |parent, world| {
		undo = Rotation.conjugate(parent.rotation)
		{
			position: Rotation.rotate(Vector.subtract(world.position, parent.position), undo),
			rotation: Rotation.multiply(undo, world.rotation),
		}
	}
}

pi : F64
pi = 3.1415927

near_point : Vector.Vector, Vector.Vector -> Bool
near_point = |left, right| Vector.length(Vector.subtract(left, right)) < 0.0001

# A turn and its negation are the same turn.
near_turn : Rotation.Rotation, Rotation.Rotation -> Bool
near_turn = |left, right| {
	dot = left.x * right.x + left.y * right.y + left.z * right.z + left.w * right.w
	(dot.abs() - 1.0).abs() < 0.0001
}

near : Pose.Pose, Pose.Pose -> Bool
near = |left, right| near_point(
	left.position,
	right.position,
) and near_turn(left.rotation, right.rotation)

parent : Pose.Pose
parent = {
	position: {
		x: 1.0,
		y: 2.0,
		z: 3.0,
	},
	rotation: Rotation.from_axis_angle(
		{
			x: 1.0,
			y: 2.0,
			z: 3.0,
		},
		0.8,
	),
}

local : Pose.Pose
local = {
	position: {
		x: 0.3,
		y: -1.0,
		z: 2.0,
	},
	rotation: Rotation.from_axis_angle(
		{
			x: -2.0,
			y: 0.5,
			z: 1.0,
		},
		1.3,
	),
}

expect near(Pose.compose(Pose.identity, local), local)

expect near(Pose.compose(parent, Pose.identity), parent)

# A parent a quarter turn about +y sends a child at local +z to world +x.
expect {
	turned = {
		position: {
			x: 5.0,
			y: 0.0,
			z: 0.0,
		},
		rotation: Rotation.from_yaw(pi / 2.0),
	}
	child = {
		position: {
			x: 0.0,
			y: 1.0,
			z: 2.0,
		},
		rotation: Rotation.identity,
	}
	wanted = {
		position: {
			x: 7.0,
			y: 1.0,
			z: 0.0,
		},
		rotation: Rotation.from_yaw(pi / 2.0),
	}
	near(Pose.compose(turned, child), wanted)
}

# The child's rotation turns first, then the parent's.
expect {
	world = Pose.compose(parent, local)
	forward = {
		x: 0.0,
		y: 0.0,
		z: 1.0,
	}
	through_both = Rotation.rotate(Rotation.rotate(forward, local.rotation), parent.rotation)
	near_point(Rotation.rotate(forward, world.rotation), through_both)
}

# A point in the child's space lands in the same place through the world Pose.
expect {
	world = Pose.compose(parent, local)
	point = {
		x: -0.4,
		y: 0.9,
		z: 1.7,
	}
	in_parent = Vector.add(local.position, Rotation.rotate(point, local.rotation))
	through_parent = Vector.add(parent.position, Rotation.rotate(in_parent, parent.rotation))
	near_point(Vector.add(world.position, Rotation.rotate(point, world.rotation)), through_parent)
}

expect near(Pose.relative(parent, Pose.compose(parent, local)), local)

expect {
	world = {
		position: {
			x: -6.0,
			y: 0.5,
			z: 4.0,
		},
		rotation: Rotation.from_yaw(2.2),
	}
	near(Pose.compose(parent, Pose.relative(parent, world)), world)
}

expect near(Pose.relative(parent, parent), Pose.identity)
