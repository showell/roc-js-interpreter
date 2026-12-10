## This module holds the runtime's machine code encoded once, when js-x86 is
## built (Roc evaluates its constants then), so a compile copies the bytes
## of each unit it keeps (RuntimePosts) and patches only the fields that
## name a label in another unit, rather than encoding the runtime again.
##
## An instruction's bytes depend on it alone: no alignment, no absolute
## address, and every label it names held in a fixed field (a rel32, or a
## distance's 8 bytes). So a unit's bytes are the same wherever it is
## placed, but for those fields. A field naming a label of its own unit is
## patched here, once; one naming a label of another unit is kept, with that
## label's place, for a compile to patch.
import Assembly
import RuntimePosts

RuntimeBytes :: [].{

	## One unit of the runtime encoded: its bytes from its first segment on,
	## each segment's first byte, the fields a compile patches, and, for each
	## segment it may be kept from, the lowest segment its fields from there
	## on reach inside the unit (a field reaching before the segment kept
	## from names a label the compile dropped).
	UnitBytes : {
		bytes : List(U8),
		starts : List(U64),
		references : List(RuntimeBytes.UnitReference),
		lowest_reached : List(U64),
	}

	## A field of a unit that names a label outside it: a runtime label (its
	## place), or one the runtime doesn't mark (`Foreign`).
	UnitReference : {
		at : U64,
		kind : Assembly.ReferenceKind,
		label : Str,
		target : [Runtime(RuntimeBytes.Place), Foreign],
	}

	## Where a runtime label is marked: its unit, its offset in the unit's
	## bytes, and its segment.
	Place : { unit : U64, offset : U64, segment : U64 }

	## Every unit of the runtime, encoded, in its order.
	units : List(RuntimeBytes.UnitBytes)
	units = joined_units.map(unit_bytes)

	## Every runtime label's place.
	places : Dict(Str, RuntimeBytes.Place)
	places = {
		var $places = Dict.empty()
		var $unit = 0
		while $unit < joined_units.len() {
			joined = joined_units.get($unit) ?? crash "RuntimeBytes.places: a unit"
			for (label, offset) in joined.marks.to_list() {
				segment = joined.mark_segments.get(label) ?? crash "RuntimeBytes.places: a mark's segment"
				$places = $places.insert(label, { unit: $unit, offset, segment })
			}
			$unit = $unit + 1
		}
		$places
	}

	## The runtime's bytes, every unit kept from its first segment.
	length : U64
	length = units.fold(0, |sum, unit| sum + unit.bytes.len())
}

## A unit's segments encoded and joined: its bytes, each segment's first
## byte, its marks and each one's segment, and its fields, each with its
## segment.
Joined : {
	bytes : List(U8),
	starts : List(U64),
	marks : Dict(Str, U64),
	mark_segments : Dict(Str, U64),
	references : List({ reference : Assembly.Reference, segment : U64 }),
}

joined_units : List(Joined)
joined_units = RuntimePosts.done_segments.map(joined_of)

joined_of : List(List(Assembly.Statement)) -> Joined
joined_of = |segments| {
	var $bytes = []
	var $starts = []
	var $marks = Dict.empty()
	var $mark_segments = Dict.empty()
	var $references = []
	var $segment = 0
	while $segment < segments.len() {
		statements = segments.get($segment) ?? crash "RuntimeBytes.joined_of: a segment"
		encoded = match Assembly.encoded(statements) {
			Ok(it) => it
			Err(DuplicateLabel(label)) => crash "RuntimeBytes.joined_of: ${label} marked twice"
		}
		base = $bytes.len()
		$starts = $starts.append(base)
		$bytes = $bytes.concat(encoded.bytes)
		for (label, at) in encoded.marks.to_list() {
			$marks = $marks.insert(label, base + at)
			$mark_segments = $mark_segments.insert(label, $segment)
		}
		for reference in encoded.references {
			$references = $references.append({
				reference: { ..reference, at: base + reference.at },
				segment: $segment,
			})
		}
		$segment = $segment + 1
	}
	{
		bytes: $bytes,
		starts: $starts,
		marks: $marks,
		mark_segments: $mark_segments,
		references: $references,
	}
}

## A unit joined, its own fields patched, the rest kept for a compile.
unit_bytes : Joined -> RuntimeBytes.UnitBytes
unit_bytes = |joined| {
	var $bytes = joined.bytes
	var $kept = []
	var $reached = List.map_with_index(joined.starts, |_, segment| segment)
	for { reference, segment } in joined.references {
		match joined.marks.get(reference.label) {
			Ok(target) => {
				$bytes = Assembly.patched($bytes, { reference, target })
				target_segment = joined.mark_segments.get(reference.label) ?? crash "RuntimeBytes.unit_bytes: a mark's segment"
				was = $reached.get(segment) ?? crash "RuntimeBytes.unit_bytes: a segment"
				if target_segment < was {
					$reached = $reached.set(segment, target_segment) ?? crash "RuntimeBytes.unit_bytes: a segment"
				}
			}
			Err(_) => {
				target = match RuntimeBytes.places.get(reference.label) {
					Ok(place) => Runtime(place)
					Err(_) => Foreign
				}
				$kept = $kept.append({
					at: reference.at,
					kind: reference.kind,
					label: reference.label,
					target,
				})
			}
		}
	}
	# The lowest segment reached from each segment on, from the last back.
	reached = $reached
	var $lowest = reached
	var $back = reached.len()
	var $low = reached.len()
	while $back > 0 {
		$back = $back - 1
		here = reached.get($back) ?? crash "RuntimeBytes.unit_bytes: a segment"
		if here < $low {
			$low = here
		}
		$lowest = $lowest.set($back, $low) ?? crash "RuntimeBytes.unit_bytes: a segment"
	}
	{
		bytes: $bytes,
		starts: joined.starts,
		references: $kept,
		lowest_reached: $lowest,
	}
}
