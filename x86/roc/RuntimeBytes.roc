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
##
## **WHAT A COMPILE MAKES IS WHAT `Assembly.laid_out` MAKES** of the parts'
## statements (`RuntimePosts.statements_of`), bytes or refusal alike.
import Assembly
import LoweringBasics
import Runtime
import RuntimeCode
import RuntimePosts

RuntimeBytes :: [].{

	## One unit of the runtime encoded: its bytes from its first segment on,
	## each segment's first byte, the fields naming a label outside it, and
	## two bounds on the fields inside it, patched here: for each segment it
	## may be kept from, the lowest segment its fields from there on reach,
	## and the lowest segment past the first any of its fields reach (a unit
	## of data's opening labels up to it can't be taken out unnamed).
	UnitBytes : {
		bytes : List(U8),
		starts : List(U64),
		outside_fields : List(RuntimeBytes.UnitField),
		lowest_reached : List(U64),
		lowest_opening : U64,
	}

	## A field of a unit that names a label: where it is in the unit's bytes,
	## the segment holding it, and its label, a runtime label (its place), one
	## the runtime doesn't mark (`Foreign`), or one of the unit's own that a
	## compile took out (`TakenOut`).
	UnitField : {
		at : U64,
		kind : Assembly.ReferenceKind,
		label : Str,
		segment : U64,
		target : [Runtime(RuntimeBytes.LabelPlace), Foreign, TakenOut],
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

	## Every runtime label's place. A label two units mark stops the build.
	places : Dict(Str, RuntimeBytes.LabelPlace)
	places = {
		var $places = Dict.empty()
		var $unit = 0
		while $unit < joined_units.len() {
			joined = joined_units.get($unit) ?? crash "RuntimeBytes.places: a unit"
			for (label, offset) in joined.marks.to_list() {
				if $places.contains(label) {
					crash "RuntimeBytes.places: ${label} is marked twice"
				}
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

	## The code of `parts` (RuntimePosts' `posts`): each own part encoded,
	## each unit kept copied from its segment on, then every field that names
	## a label outside its own unit patched. The bytes `Assembly.laid_out`
	## makes of the parts' statements, or its refusal: a label marked twice,
	## or a label no statement kept marks (one in a segment a unit was kept
	## past, or an opening label taken out, among them).
	code_of_parts : List(RuntimePosts.CodePart) -> Try(
		List(U8),
		[UnknownLabel(Str), DuplicateLabel(Str)],
	)
	code_of_parts = |parts| {
		var $bytes = []
		var $own_marks = Dict.empty()
		var $fields = []
		var $unit_places = List.repeat(Unkept, units.len())
		for part in parts {
			match part {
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
						$fields = $fields.append({
							at: base + at,
							kind,
							label,
							segment: 0,
							target: Foreign,
						})
					}
				}
				Kept({ unit, from, dropped }) => {
					unit_encoded = units.get(unit) ?? crash "RuntimeBytes.code_of_parts: a unit"
					start = unit_encoded.starts.get(from) ?? crash "RuntimeBytes: past the end"
					base = $bytes.len()
					$unit_places = $unit_places.set(
						unit,
						KeptAt({ from, dropped, base, start }),
					) ?? crash "RuntimeBytes.code_of_parts: a unit"
					$bytes = $bytes.concat(unit_encoded.bytes.drop_first(start))
					# A field inside the unit naming a label taken out is one
					# `laid_out` refuses: it stands among the fields, unplaced.
					reached_back = (unit_encoded.lowest_reached.get(from) ?? from) < from
					unit_fields = if reached_back or dropped >= unit_encoded.lowest_opening {
						taken_out_fields(unit, { from, dropped })
					} else {
						unit_encoded.outside_fields
					}
					for field in unit_fields {
						if field.segment >= from {
							$fields = $fields.append({ ..field, at: base + field.at - start })
						}
					}
				}
			}
		}
		unit_places = $unit_places
		own_marks = $own_marks
		# A label marked by an own part and by a unit kept is marked twice.
		for (label, _) in own_marks.to_list() {
			match RuntimeBytes.places.get(label) {
				Ok(place) if kept_address(
					unit_places,
					place,
				).is_ok() => return Err(DuplicateLabel(label))
				_ => {}
			}
		}
		fields = $fields
		var $out = $bytes
		for field in fields {
			match address_of(field, { unit_places, own_marks }) {
				Ok(target) => {
					reference = {
						at: field.at,
						kind: field.kind,
						label: field.label,
					}
					$out = Assembly.patch_field($out, { reference, target })
				}
				Err(_) => {
					unknown = fields
						.drop_if(|other| address_of(other, { unit_places, own_marks }).is_ok())
						.map(
							|other| {
								at: other.at,
								kind: other.kind,
								label: other.label,
							},
						)
					return Err(UnknownLabel(Assembly.unknown_label(unknown)))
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

## Whether a label of segment `segment` is placed when its unit stands kept
## from `from`, its opening labels up to `dropped` taken out.
is_placed : U64, { from : U64, dropped : U64 } -> Bool
is_placed = |segment, { from, dropped }| segment >= from and (segment == 0 or segment > dropped)

## A label's address in the code, if its unit is kept and it is placed.
kept_address : List(UnitPlaced), RuntimeBytes.LabelPlace -> Try(U64, [Unplaced])
kept_address = |unit_places, { unit, offset, segment }|
	match unit_places.get(unit) {
		Ok(KeptAt({ from, dropped, base, start })) if is_placed(segment, { from, dropped }) =>
			Ok(base + offset - start)
		_ => Err(Unplaced)
	}

## The address a field names: a runtime label's in its unit kept, else the
## label's in an own part (a unit passed with the program, the program's,
## the tail's); a label taken out has none.
address_of : RuntimeBytes.UnitField,
{
	unit_places : List(UnitPlaced),
	own_marks : Dict(Str, U64),
} -> Try(U64, [Unplaced])
address_of = |field, { unit_places, own_marks }| {
	from_unit = match field.target {
		Runtime(place) => kept_address(unit_places, place)
		Foreign | TakenOut => Err(Unplaced)
	}
	match (from_unit, field.target) {
		(Ok(address), _) => Ok(address)
		(Err(_), TakenOut) => Err(Unplaced)
		(Err(_), Runtime(_)) => own_marks.get(field.label).map_err(|_| Unplaced)
		(Err(_), Foreign) =>
			match own_marks.get(field.label) {
				Ok(address) => Ok(address)
				Err(_) =>
					match RuntimeBytes.places.get(field.label) {
						Ok(place) => kept_address(unit_places, place)
						Err(_) => Err(Unplaced)
					}
			}
	}
}

## A unit's fields when it is kept so that some field inside it names a
## label taken out: those outside it and those taken out, in their order.
taken_out_fields : U64, { from : U64, dropped : U64 } -> List(RuntimeBytes.UnitField)
taken_out_fields = |unit, kept| {
	outside = (RuntimeBytes.units.get(unit) ?? crash "RuntimeBytes: a unit").outside_fields
	inside = inside_fields.get(unit) ?? crash "RuntimeBytes: a unit's fields"
	taken_out = inside
		.drop_if(|field| is_placed(field.target_segment, kept))
		.map(
			|field| {
				at: field.at,
				kind: field.kind,
				label: field.label,
				segment: field.segment,
				target: TakenOut,
			},
		)
	outside.concat(taken_out).sort_with(|one, other| LoweringBasics.place_order(one.at, other.at))
}

## A field inside a unit: where it is, its label, its segment and its
## label's.
InsideField : {
	at : U64,
	kind : Assembly.ReferenceKind,
	label : Str,
	segment : U64,
	target_segment : U64,
}

## Each unit's fields inside it, read only when a compile keeps a unit so
## that one names a label taken out.
inside_fields : List(List(InsideField))
inside_fields = joined_units.map(
	|joined| joined.fields.keep_oks(
		|{ reference, segment }| {
			target_segment = joined.mark_segments.get(reference.label)?
			Ok({
				at: reference.at,
				kind: reference.kind,
				label: reference.label,
				segment,
				target_segment,
			})
		},
	),
)

## A unit's segments encoded and joined: its bytes, each segment's first
## byte, its marks and each one's segment, and its fields, each with its
## segment.
Joined : {
	bytes : List(U8),
	starts : List(U64),
	marks : Dict(Str, U64),
	mark_segments : Dict(Str, U64),
	fields : List({ reference : Assembly.Reference, segment : U64 }),
}

## Every unit of the runtime, its segments encoded and joined, in its order.
joined_units : List(Joined)
joined_units = RuntimePosts.done_segments.map(joined_of)

## One unit's segments encoded one by one and joined. A label two segments
## mark stops the build.
joined_of : List(List(Assembly.Statement)) -> Joined
joined_of = |segments| {
	var $bytes = []
	var $starts = []
	var $marks = Dict.empty()
	var $mark_segments = Dict.empty()
	var $fields = []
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
			if $marks.contains(label) {
				crash "RuntimeBytes.joined_of: ${label} marked twice"
			}
			$marks = $marks.insert(label, base + at)
			$mark_segments = $mark_segments.insert(label, $segment)
		}
		for reference in encoded.references {
			$fields = $fields.append({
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
		fields: $fields,
	}
}

## A unit joined, its fields inside it patched, those outside it kept for a
## compile.
unit_bytes : Joined -> RuntimeBytes.UnitBytes
unit_bytes = |joined| {
	var $bytes = joined.bytes
	var $outside = []
	var $reached = List.map_with_index(joined.starts, |_, segment| segment)
	var $opening = joined.starts.len()
	for { reference, segment } in joined.fields {
		match joined.marks.get(reference.label) {
			Ok(target) => {
				$bytes = Assembly.patch_field($bytes, { reference, target })
				label = reference.label
				target_segment = joined.mark_segments.get(label) ?? crash "RuntimeBytes: a segment"
				if target_segment >= 1 and target_segment < $opening {
					$opening = target_segment
				}
				was = $reached.get(segment) ?? crash "RuntimeBytes.unit_bytes: a segment"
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
				$outside = $outside.append({
					at: reference.at,
					kind: reference.kind,
					label: reference.label,
					segment,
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
		outside_fields: $outside,
		lowest_reached: $lowest,
		lowest_opening: $opening,
	}
}

## Whether `parts` place as their statements assemble, bytes or refusal.
same_as_laid_out : List(RuntimePosts.CodePart) -> Bool
same_as_laid_out = |parts|
	RuntimeBytes.code_of_parts(parts) == Assembly.assemble(RuntimePosts.statements_of(parts))

## A unit kept alone from `from`, its opening labels up to `dropped` taken
## out, after an own part that marks every label outside the unit it names
## (a byte of data after each), then `more_statements`.
alone_kept : U64,
{
	from : U64,
	dropped : U64,
	more_statements : List(Assembly.Statement),
} -> List(RuntimePosts.CodePart)
alone_kept = |unit, { from, dropped, more_statements }| {
	segments = RuntimePosts.done_segments.get(unit) ?? crash "a unit"
	whole = segments.join()
	marked = whole.keep_oks(
		|statement|
			match statement {
				Mark(label) | SlowMark({ label, done: _ }) => Ok(label)
				_ => Err(NoMark)
			},
	)
	outside = Assembly.named_labels(whole).to_list().drop_if(|label| marked.contains(label))
	marks = outside.map(|label| [Mark(label), Data([0x90])]).join()
	[Own(marks.concat(more_statements)), Kept({ unit, from, dropped })]
}

## The units each of whose segments but the last ends with a rel32 (a call,
## a conditional jump, a `lea`), at the segment after one, and whether its
## fields from there on reach a segment before it.
rel32_cuts : List(
	{
		unit : U64,
		from : U64,
		reaches_back : Bool,
	},
)
rel32_cuts = {
	var $out = []
	var $unit = 0
	while $unit < RuntimeBytes.units.len() {
		segments = RuntimePosts.done_segments.get($unit) ?? crash "a unit"
		encoded = RuntimeBytes.units.get($unit) ?? crash "a unit"
		var $from = 1
		while $from < segments.len() {
			before = segments.get($from - 1) ?? crash "a segment"
			ends_with_rel32 = match before.last() {
				Ok(CallTo(_)) | Ok(JccTo(_)) | Ok(LeaTo(_)) => True
				_ => False
			}
			if ends_with_rel32 {
				lowest = encoded.lowest_reached.get($from) ?? $from
				$out = $out.append({
					unit: $unit,
					from: $from,
					reaches_back: lowest < $from,
				})
			}
			$from = $from + 1
		}
		$unit = $unit + 1
	}
	$out
}

## The runtime alone, every unit kept from its first segment, is placed as
## its statements assemble: every field of every unit, patched once or by
## the compile, as `Assembly.laid_out` patches it.
expect {
	whole = List.map_with_index(RuntimeBytes.units, |_, unit| Kept({ unit, from: 0, dropped: 0 }))
	same_as_laid_out(whole) and RuntimeBytes.code_of_parts(whole).is_ok()
}

## A program's code placed by its parts is the code its statements
## assemble to: `seed`'s programs, one with a tail of text, one whose units
## go through the passes with it after a second try, and the whole passed
## with the program (one own part, as `posts` gives it apart).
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
	posted = programs.map(RuntimePosts.posts)
	beside = posted.all(
		|done| {
			made = RuntimeBytes.code_of_parts(done.parts)
			laid = Assembly.assemble(done.statements)
			done.way.starts_with("beside") and made.is_ok() and made == laid
		},
	)
	# Some unit is kept from past its first segment.
	kept_later = posted.any(
		|done| done.parts.any(
			|part|
				match part {
					Kept({ unit: _, from, dropped: _ }) => from > 0
					Own(_) => False
				},
		),
	)
	whole = RuntimePosts.posts_of_program({
		program_statements: texts,
		rest_statements: RuntimeCode.items.concat(tail),
	})
	apart = [Own(whole)]
	beside and kept_later and same_as_laid_out(apart) and RuntimeBytes.code_of_parts(apart).is_ok()
}

## A unit kept from a segment whose one before ends with a rel32: the
## segment before is not placed, its rel32 not patched over what comes
## before the unit, byte for byte as `laid_out` makes it; and a distance
## from an own part to a label of the unit kept.
expect {
	match rel32_cuts.find_first(|cut| !cut.reaches_back) {
		Ok({ unit, from, reaches_back: _ }) => {
			kept_label = RuntimeBytes.places.to_list().find_first(
				|(_, place)| place.unit == unit and place.segment >= from,
			)
			more_statements = match kept_label {
				Ok((label, _)) => [Distance(label)]
				Err(_) => []
			}
			parts = alone_kept(unit, { from, dropped: 0, more_statements })
			made = RuntimeBytes.code_of_parts(parts)
			kept_label.is_ok() and same_as_laid_out(parts) and made.is_ok()
		}
		Err(_) => False
	}
}

## A unit kept from a segment whose fields reach one before it: refused
## with the label `laid_out` names; and a label marked by an own part and
## by the unit kept, refused as marked twice, as `laid_out` refuses it
## first.
expect {
	match rel32_cuts.find_first(|cut| cut.reaches_back) {
		Ok({ unit, from, reaches_back: _ }) => {
			refused = alone_kept(unit, { from, dropped: 0, more_statements: [] })
			kept_label = RuntimeBytes.places.to_list().find_first(
				|(_, place)| place.unit == unit and place.segment >= from,
			)
			twice = match kept_label {
				Ok((label, _)) => alone_kept(
					unit,
					{
						from,
						dropped: 0,
						more_statements: [Mark(label)],
					},
				)
				Err(_) => []
			}
			same_as_laid_out(refused)
				and RuntimeBytes.code_of_parts(refused).is_err()
				and same_as_laid_out(twice)
				and RuntimeBytes.code_of_parts(twice).is_err()
		}
		Err(_) => False
	}
}

## A field naming an opening label taken out is refused with that label, as
## `laid_out` refuses it, both from outside the unit and from inside it.
expect {
	outside_named = RuntimeBytes.places.to_list().find_first(
		|(_, place)| {
			encoded = RuntimeBytes.units.get(place.unit) ?? crash "a unit"
			place.segment == 1 and encoded.lowest_opening > 1
		},
	)
	from_outside = match outside_named {
		Ok((label, place)) => {
			parts = alone_kept(
				place.unit,
				{
					from: 0,
					dropped: 1,
					more_statements: [JmpTo(label)],
				},
			)
			made = RuntimeBytes.code_of_parts(parts)
			same_as_laid_out(parts) and made == Err(UnknownLabel(label))
		}
		Err(_) => False
	}
	inside_named = List.map_with_index(
		RuntimeBytes.units,
		|encoded, unit| { unit, opening: encoded.lowest_opening, count: encoded.starts.len() },
	)
		.find_first(|unit| unit.opening < unit.count)
	from_inside = match inside_named {
		Ok({ unit, opening, count: _ }) => {
			parts = alone_kept(unit, { from: 0, dropped: opening, more_statements: [] })
			same_as_laid_out(parts) and RuntimeBytes.code_of_parts(parts).is_err()
		}
		Err(_) => False
	}
	from_outside and from_inside
}

## A unit kept whole has no field taken out: its fields are those outside
## it, as a compile reads them.
expect {
	RuntimeBytes.units
		.map_with_index(
			|encoded, unit| taken_out_fields(
				unit,
				{ from: 0, dropped: 0 },
			) == encoded.outside_fields,
		)
		.all(|same| same)
}
