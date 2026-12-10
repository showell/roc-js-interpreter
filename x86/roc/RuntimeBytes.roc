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
import Runtime
import RuntimePosts

RuntimeBytes :: [].{

	## One unit of the runtime encoded: its bytes from its first segment on,
	## each segment's first byte, the fields a compile patches, and, for each
	## segment it may be kept from, the lowest segment its fields from there
	## on reach inside the unit (a field reaching before the segment kept
	## from names a label the compile dropped), and the lowest segment past
	## the first its fields reach (a unit of data whose opening labels up to
	## it are dropped has a field naming a label the compile dropped).
	UnitBytes : {
		bytes : List(U8),
		starts : List(U64),
		references : List(RuntimeBytes.UnitReference),
		lowest_reached : List(U64),
		lowest_opening : U64,
	}

	## A field of a unit that names a label outside it: a runtime label (its
	## place), or one the runtime doesn't mark (`Foreign`).
	UnitReference : {
		at : U64,
		kind : Assembly.ReferenceKind,
		label : Str,
		target : [Runtime(RuntimeBytes.LabelPlace), Foreign],
	}

	## Where a runtime label is marked: its unit, its offset in the unit's
	## bytes, and its segment.
	LabelPlace : {
		unit : U64,
		offset : U64,
		segment : U64,
	}

	## Every unit of the runtime, encoded, in its order.
	units : List(RuntimeBytes.UnitBytes)
	units = joined_units.map(unit_bytes)

	## Every runtime label's place.
	places : Dict(Str, RuntimeBytes.LabelPlace)
	places = {
		var $places = Dict.empty()
		var $unit = 0
		while $unit < joined_units.len() {
			joined = joined_units.get($unit) ?? crash "RuntimeBytes.places: a unit"
			for (label, offset) in joined.marks.to_list() {
				segment = joined.mark_segments.get(label) ?? crash "RuntimeBytes.places: a segment"
				$places = $places.insert(label, { unit: $unit, offset, segment })
			}
			$unit = $unit + 1
		}
		$places
	}

	## The runtime's bytes, every unit kept from its first segment.
	length : U64
	length = units.fold(0, |sum, unit| sum + unit.bytes.len())

	## The code of a layout (RuntimePosts' `posts`): each own piece encoded,
	## each unit kept copied from its segment on, then every field that names
	## a label outside its own unit patched. The bytes `Assembly.laid_out`
	## makes of the layout's statements, or its refusals: a label no statement
	## kept marks (a field of a unit kept reaching a segment dropped among
	## them), or one marked twice.
	code_of_parts : List(RuntimePosts.CodePart) -> Try(
		List(U8),
		[UnknownLabel(Str), DuplicateLabel(Str)],
	)
	code_of_parts = |parts| {
		var $bytes = []
		var $own_marks = Dict.empty()
		var $references = []
		var $kept = List.repeat(Unkept, units.len())
		for piece in parts {
			match piece {
				Own(statements) => {
					encoded = Assembly.encoding(statements)?
					base = $bytes.len()
					$bytes = $bytes.concat(encoded.bytes)
					for (label, at) in encoded.marks.to_list() {
						if $own_marks.contains(label) {
							return Err(DuplicateLabel(label))
						}
						$own_marks = $own_marks.insert(label, base + at)
					}
					for { at, kind, label } in encoded.references {
						$references = $references.append({
							at: base + at,
							kind,
							label,
							target: Foreign,
						})
					}
				}
				Kept({ unit, from, dropped }) => {
					encoded = units.get(unit) ?? crash "RuntimeBytes.code_of_parts: a unit"
					start = encoded.starts.get(from) ?? crash "RuntimeBytes: past the end"
					if (encoded.lowest_reached.get(from) ?? from) < from {
						before = "${unit.to_str()} before its segment ${from.to_str()}"
						return Err(UnknownLabel("a label of runtime unit ${before}"))
					}
					if dropped >= encoded.lowest_opening {
						opening = "${unit.to_str()}'s opening labels"
						return Err(UnknownLabel("a label among runtime unit ${opening}"))
					}
					base = $bytes.len()
					$kept = $kept.set(
						unit,
						KeptAt({ from, dropped, base, start }),
					) ?? crash "RuntimeBytes.code_of_parts: a unit"
					$bytes = $bytes.concat(encoded.bytes.drop_first(start))
					for reference in encoded.references {
						if reference.at >= start {
							$references = $references.append({
								..reference,
								at: base + reference.at - start,
							})
						}
					}
				}
			}
		}
		kept = $kept
		own_marks = $own_marks
		# A label marked by an own piece and by a unit kept is marked twice.
		for (label, _) in own_marks.to_list() {
			match RuntimeBytes.places.get(label) {
				Ok(place) if kept_address(kept, place).is_ok() => return Err(DuplicateLabel(label))
				_ => {}
			}
		}
		references = $references
		var $out = $bytes
		for reference in references {
			match address_of(reference, { kept, own_marks }) {
				Ok(target) => {
					$out = Assembly.patch_field(
						$out,
						{
							reference: {
								at: reference.at,
								kind: reference.kind,
								label: reference.label,
							},
							target,
						},
					)
				}
				Err(_) => {
					# The label `Assembly.laid_out` names: the first unknown
					# rel32's, else the first unknown distance's.
					unknown = references.drop_if(
						|resolved| address_of(resolved, { kept, own_marks }).is_ok(),
					)
					first = unknown.find_first(|field| field.kind == Rel32) ?? reference
					return Err(UnknownLabel(first.label))
				}
			}
		}
		Ok($out)
	}
}

## Where a unit stands in a compile's code: not kept, or kept from a
## segment, its opening labels up to segment `dropped` taken out (a unit
## of data's), copied to `base`, the segment's first byte at `start` in the
## unit's own bytes.
UnitPlaced : [
	Unkept,
	KeptAt(
		{
			from : U64,
			dropped : U64,
			base : U64,
			start : U64,
		},
	),
]

## A label's address in the code, if its unit is kept from its segment or
## before and the label isn't an opening label taken out.
kept_address : List(UnitPlaced), RuntimeBytes.LabelPlace -> Try(U64, [Unplaced])
kept_address = |kept, { unit, offset, segment }|
	match kept.get(unit) {
		Ok(
			KeptAt({ from, dropped, base, start }),
		) if segment >= from and (segment == 0 or segment > dropped) =>
			Ok(base + offset - start)
		_ => Err(Unplaced)
	}

## The address a field names: a runtime label's in its unit kept, else the
## label's in an own piece (a unit passed with the program, the program's,
## the tail's).
address_of : RuntimeBytes.UnitReference,
{
	kept : List(UnitPlaced),
	own_marks : Dict(Str, U64),
} -> Try(U64, [Unplaced])
address_of = |reference, { kept, own_marks }| {
	placed_kept = match reference.target {
		Runtime(place) => kept_address(kept, place)
		Foreign => Err(Unplaced)
	}
	match placed_kept {
		Ok(address) => Ok(address)
		Err(_) =>
			match own_marks.get(reference.label) {
				Ok(address) => Ok(address)
				Err(_) =>
					match reference.target {
						Foreign =>
							match RuntimeBytes.places.get(reference.label) {
								Ok(place) => kept_address(kept, place)
								Err(_) => Err(Unplaced)
							}
						Runtime(_) => Err(Unplaced)
					}
			}
	}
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
		encoded = match Assembly.encoding(statements) {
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
	var $opening = joined.starts.len()
	for { reference, segment } in joined.references {
		match joined.marks.get(reference.label) {
			Ok(target) => {
				$bytes = Assembly.patch_field($bytes, { reference, target })
				label = reference.label
				target_segment = joined.mark_segments.get(label) ?? crash "RuntimeBytes: a segment"
				was = $reached.get(segment) ?? crash "RuntimeBytes.unit_bytes: a segment"
				if target_segment >= 1 and target_segment < $opening {
					$opening = target_segment
				}
				if target_segment < was {
					$reached = $reached.set(
						segment,
						target_segment,
					) ?? crash "RuntimeBytes.unit_bytes: a segment"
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
		lowest_opening: $opening,
	}
}

## The runtime alone, every unit kept from its first segment, is placed as
## its statements assemble: every field of every unit, patched once or by
## the compile, as `Assembly.laid_out` patches it.
expect {
	whole = List.map_with_index(RuntimeBytes.units, |_, unit| Kept({ unit, from: 0, dropped: 0 }))
	statements = RuntimePosts.done_segments.map(|segments| segments.join()).join()
	placed = RuntimeBytes.code_of_parts(whole)
	placed.is_ok() and placed == Assembly.assemble(statements)
}

## A program's code placed by its layout is the code its statements
## assemble to: `seed`'s programs, one with a tail of text, and one whose
## units go through the passes with it after a second try.
expect {
	main = "runtime_bytes_main"
	start = Runtime.start_items(main).append(Mark(main))
	texts = start.concat([
		LeaTo({ to: Rsi, label: "runtime_bytes_text" }),
		JmpTo(Runtime.run_timers),
	])
	retried = start.concat([
		CallTo("runtime_allocate_texts"),
		CallTo("runtime_find_element_kind"),
		JmpTo(Runtime.run_timers),
	])
	tail = [Mark("runtime_bytes_text"), Data([104, 105])]
	programs = RuntimePosts.seed_programs
		.map(|program_statements| { program_statements, tail_statements: [] })
		.concat([
			{ program_statements: texts, tail_statements: tail },
			{ program_statements: retried, tail_statements: [] },
		])
	programs.all(
		|program| {
			done = RuntimePosts.posts(program)
			placed = RuntimeBytes.code_of_parts(done.parts)
			beside = done.way.starts_with("beside")
			beside and placed.is_ok() and placed == Assembly.assemble(done.statements)
		},
	)
}

## A field naming a label of a segment dropped before the one its unit is
## kept from is refused, as `Assembly.laid_out` refuses a label no
## statement marks.
expect {
	found = RuntimeBytes.places.to_list().find_first(
		|(_, place)| {
			unit = RuntimeBytes.units.get(place.unit) ?? crash "a unit"
			place.segment == 1 and unit.starts.len() >= 3
		},
	)
	match found {
		Ok((label, place)) =>
			RuntimeBytes.code_of_parts([
				Own([JmpTo(label)]),
				Kept({
					unit: place.unit,
					from: 2,
					dropped: 0,
				}),
			])
				== Err(UnknownLabel(label))
		Err(_) => False
	}
}

## A field naming an opening label a unit of data's Jumps took out is
## refused, as `Assembly.laid_out` refuses a label no statement marks: the
## label stays in `places` but is not placed.
expect {
	found = RuntimeBytes.places.to_list().find_first(
		|(_, place)| {
			unit = RuntimeBytes.units.get(place.unit) ?? crash "a unit"
			place.segment == 1 and unit.lowest_opening > 1
		},
	)
	match found {
		Ok((label, place)) => {
			kept = Kept({
				unit: place.unit,
				from: 0,
				dropped: 1,
			})
			RuntimeBytes.code_of_parts([Own([JmpTo(label)]), kept]) == Err(UnknownLabel(label))
		}
		Err(_) => False
	}
}
