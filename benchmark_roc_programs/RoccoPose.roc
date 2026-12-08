# Rocco's packages/linalg/Pose.roc (rocco-engine, Braeden Foster's,
# github.com/Pixelsprout/rocco-engine, at b1194ae), in F64 and restyled to
# this repository's lints: names spelled out, groups stacked. Every
# expression is Rocco's, in Rocco's order; benchmark_races/rocco/README.md lists the
# renames.

import RoccoVector
import RoccoRotation

## A position and a rotation, such as a Group's in the Scene. The host composes
## Poses with the same rule as `compose`.
RoccoPose := [].{

	## A position and a rotation (Rocco's `pos` and `rot`). Without a parent
	## they are in world space.
	Pose : { position : RoccoVector.Vector, rotation : RoccoRotation.Rotation }

	## At the origin, with no rotation.
	identity : RoccoPose.Pose
	identity = { position: RoccoVector.zero, rotation: RoccoRotation.identity }

	## The world Pose of `local`, a Pose given in the space of `parent`. The
	## result turns by `local.rotation` first, then by `parent.rotation`.
	compose : RoccoPose.Pose, RoccoPose.Pose -> RoccoPose.Pose
	compose = |parent, local| {
		position: RoccoVector.add(
			parent.position,
			RoccoRotation.rotate(local.position, parent.rotation),
		),
		rotation: RoccoRotation.multiply(parent.rotation, local.rotation),
	}

	## The Pose in the space of `parent` that `compose(parent, _)` sends to
	## `world`. Use it to keep a Node in place when it changes parent.
	## `parent.rotation` must be unit length.
	relative : RoccoPose.Pose, RoccoPose.Pose -> RoccoPose.Pose
	relative = |parent, world| {
		undo = RoccoRotation.conjugate(parent.rotation)
		{
			position: RoccoRotation.rotate(
				RoccoVector.subtract(world.position, parent.position),
				undo,
			),
			rotation: RoccoRotation.multiply(undo, world.rotation),
		}
	}
}

pi : F64
pi = 3.1415927

near_point : RoccoVector.Vector, RoccoVector.Vector -> Bool
near_point = |left, right| RoccoVector.length(RoccoVector.subtract(left, right)) < 0.0001

# A turn and its negation are the same turn.
near_turn : RoccoRotation.Rotation, RoccoRotation.Rotation -> Bool
near_turn = |left, right| {
	dot = left.x * right.x + left.y * right.y + left.z * right.z + left.w * right.w
	(dot.abs() - 1.0).abs() < 0.0001
}

near : RoccoPose.Pose, RoccoPose.Pose -> Bool
near = |left, right| near_point(
	left.position,
	right.position,
) and near_turn(left.rotation, right.rotation)

parent : RoccoPose.Pose
parent = {
	position: {
		x: 1.0,
		y: 2.0,
		z: 3.0,
	},
	rotation: RoccoRotation.from_axis_angle(
		{
			x: 1.0,
			y: 2.0,
			z: 3.0,
		},
		0.8,
	),
}

local : RoccoPose.Pose
local = {
	position: {
		x: 0.3,
		y: -1.0,
		z: 2.0,
	},
	rotation: RoccoRotation.from_axis_angle(
		{
			x: -2.0,
			y: 0.5,
			z: 1.0,
		},
		1.3,
	),
}

## compose under the identity parent gives the local Pose.
expect near(RoccoPose.compose(RoccoPose.identity, local), local)

## compose of the identity child gives the parent.
expect near(RoccoPose.compose(parent, RoccoPose.identity), parent)

## A parent a quarter turn about +y sends a child at local +z to world +x.
expect {
	turned = {
		position: {
			x: 5.0,
			y: 0.0,
			z: 0.0,
		},
		rotation: RoccoRotation.from_yaw(pi / 2.0),
	}
	child = {
		position: {
			x: 0.0,
			y: 1.0,
			z: 2.0,
		},
		rotation: RoccoRotation.identity,
	}
	wanted = {
		position: {
			x: 7.0,
			y: 1.0,
			z: 0.0,
		},
		rotation: RoccoRotation.from_yaw(pi / 2.0),
	}
	near(RoccoPose.compose(turned, child), wanted)
}

## The child's rotation turns first, then the parent's.
expect {
	world = RoccoPose.compose(parent, local)
	forward = {
		x: 0.0,
		y: 0.0,
		z: 1.0,
	}
	through_both = RoccoRotation.rotate(
		RoccoRotation.rotate(forward, local.rotation),
		parent.rotation,
	)
	near_point(RoccoRotation.rotate(forward, world.rotation), through_both)
}

## A point in the child's space lands in the same place through the world Pose.
expect {
	world = RoccoPose.compose(parent, local)
	point = {
		x: -0.4,
		y: 0.9,
		z: 1.7,
	}
	in_parent = RoccoVector.add(local.position, RoccoRotation.rotate(point, local.rotation))
	through_parent = RoccoVector.add(
		parent.position,
		RoccoRotation.rotate(in_parent, parent.rotation),
	)
	near_point(
		RoccoVector.add(world.position, RoccoRotation.rotate(point, world.rotation)),
		through_parent,
	)
}

## relative undoes compose.
expect near(RoccoPose.relative(parent, RoccoPose.compose(parent, local)), local)

## compose undoes relative.
expect {
	world = {
		position: {
			x: -6.0,
			y: 0.5,
			z: 4.0,
		},
		rotation: RoccoRotation.from_yaw(2.2),
	}
	near(RoccoPose.compose(parent, RoccoPose.relative(parent, world)), world)
}

## A parent relative to itself is the identity.
expect near(RoccoPose.relative(parent, parent), RoccoPose.identity)
