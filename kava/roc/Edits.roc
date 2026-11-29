## This module holds the changes KavaScript makes to a program's text, each
## a span of bytes replaced by a text (`Edit`), and applies them. Every byte
## no edit covers is copied as it was written, so a program with no
## additions comes out byte for byte the same.
##
## **A LINE BREAK IS NEVER REMOVED.** An edit's span may cross lines (a
## ghost block, a `size` generator), and the line breaks inside it are written after
## its text, so every line of the output is the line of the program it came
## from, and node's own messages point at the program's lines. Inserted text
## is written on one line for the same reason.
##
## A deletion takes the spaces beside it as well (`deletion`), so `f(a)
## requires a > 0 {` becomes `f(a) {`, not `f(a)  {`, and an addition on a
## line of its own leaves the line empty.
Edits :: [].{
	Edit : {
		start : U64,
		end : U64,
		text : Str,
	}

	## Which spaces a deletion takes: those before it (`x: T` loses ` : T`'s
	## space before), those after it (`own a` loses `own `), or, for a
	## statement, those after it unless it is alone on its line.
	Side : [SpacesBefore, SpacesAfter]

	insertion : U64, Str -> Edits.Edit
	insertion = |at, text| {
		start: at,
		end: at,
		text: text,
	}

	## What a deletion takes: the bytes `start` to `end`, and the spaces on
	## `side`.
	Cut : {
		start : U64,
		end : U64,
		side : Edits.Side,
	}

	## The deletion of a cut's bytes, with the spaces on its side; the whole
	## line's spaces when nothing else stands on the line.
	deletion : List(U8), Edits.Cut -> Edits.Edit
	deletion = |src, cut| {
		start = cut.start
		end = cut.end
		var $before = start
		while $before > 0 and Edits.is_space_at(src, $before - 1) {
			$before = $before - 1
		}
		var $after = end
		while Edits.is_space_at(src, $after) {
			$after = $after + 1
		}
		starts_line = $before == 0 or src.get($before - 1) == Ok('\n')
		ends_line = $after >= src.len() or src.get($after) == Ok('\n')
		if starts_line and ends_line {
			{
				start: $before,
				end: $after,
				text: "",
			}
		} else {
			match cut.side {
				SpacesBefore => {
					start: $before,
					end: end,
					text: "",
				}
				SpacesAfter => {
					start: start,
					end: $after,
					text: "",
				}
			}
		}
	}

	## Whether the byte at `at` is a space or a tab; past the end, none is.
	is_space_at : List(U8), U64 -> Bool
	is_space_at = |src, at| match src.get(at) {
		Ok(byte) => byte == ' ' or byte == '\t' or byte == '\r'
		Err(OutOfBounds) => False
	}

	## Which of two numbered edits comes first: the one that starts first;
	## at one start an insertion before an edit that replaces bytes, since
	## the insertion can only go there (counted mode's `{` opening a loop's
	## body before a trap's swap of the step that is the body); and else the
	## one given first.
	order_of : {
		edit : Edits.Edit,
		order : U64,
	},
	{ edit : Edits.Edit, order : U64 } -> [Before, Same, After]
	order_of = |left, right| {
		if left.edit.start < right.edit.start {
			Before
		} else if left.edit.start > right.edit.start {
			After
		} else if left.edit.end == left.edit.start and right.edit.end > right.edit.start {
			Before
		} else if right.edit.end == right.edit.start and left.edit.end > left.edit.start {
			After
		} else if left.order < right.order {
			Before
		} else if left.order > right.order {
			After
		} else {
			Same
		}
	}

	## The text with every edit made, the edits taken in the order of their
	## starts and, at one start, in the order given. Two edits that overlap
	## are a fault of KavaScript's own, named by the place of the second.
	text_with : List(U8), List(Edits.Edit) -> Try(Str, [Overlapping(U64)])
	text_with = |src, edits| {
		var $numbered = []
		var $count = 0
		for each in edits {
			$numbered = $numbered.append({ edit: each, order: $count })
			$count = $count + 1
		}
		ordered = $numbered.sort_with(Edits.order_of)
		var $out = []
		var $at = 0
		for each in ordered {
			change = each.edit
			if change.start < $at {
				return Err(Overlapping(change.start))
			}
			$out = List.concat($out, src.sublist({ start: $at, len: change.start - $at }))
			$out = List.concat($out, change.text.to_utf8())
			removed = src.sublist({ start: change.start, len: change.end - change.start })
			$out = List.concat($out, removed.keep_if(|byte| byte == '\n'))
			$at = change.end
		}
		$out = List.concat($out, src.sublist({ start: $at, len: src.len() - $at }))
		Ok(Str.from_utf8($out) ?? crash "Edits.text_with: edits cut only between characters")
	}

	## The text with every deletion's bytes made spaces, each line break kept,
	## so each byte stands where it stood: the program as the compiler reads
	## it, whose every name keeps its line and column for the facts placed
	## by them (KavaOwnership). Only deletions are taken: an edit with a text
	## is a fault of kava's own.
	blank_additions : List(U8), List(Edits.Edit) -> Try(Str, [Unblankable(U64)])
	blank_additions = |src, edits| {
		var $out = src
		for each in edits {
			if !each.text.is_empty() {
				return Err(Unblankable(each.start))
			}
			var $at = each.start
			while $at < each.end {
				if $out.get($at) != Ok('\n') {
					$out = $out.set(
						$at,
						' ',
					) ?? crash "Edits.blank_additions: an edit's bytes are the program's"
				}
				$at = $at + 1
			}
		}
		whole = "Edits.blank_additions: a space stands for whole characters"
		Ok(Str.from_utf8($out) ?? crash whole)
	}

	## An insertion at a replacement's start goes before it, whichever was
	## given first.
	expect {
		swapped = {
			start: 1,
			end: 4,
			text: "(n = n + 1)",
		}
		opened = Edits.insertion(1, "{ ")
		Edits.text_with("xn++;".to_utf8(), [swapped, opened]) == Ok("x{ (n = n + 1);")
	}

	## A blanked addition keeps its bytes' places as spaces, and the line break.
	expect Edits.blank_additions(
		"f(own a,\n b)".to_utf8(),
		[
			{
				start: 2,
				end: 6,
				text: "",
			},
		],
	) == Ok("f(    a,\n b)")

	## A clause's deletion takes the spaces before it.
	expect {
		src = "function f(a) requires a > 0 {\n".to_utf8()
		cut = Edits.deletion(
			src,
			{
				start: 14,
				end: 28,
				side: SpacesBefore,
			},
		)
		Edits.text_with(src, [cut]) == Ok("function f(a) {\n")
	}

	## A ghost statement's deletion takes the spaces after it, keeping its line.
	expect {
		src = "  ghost total += 1;\nx\n".to_utf8()
		cut = Edits.deletion(
			src,
			{
				start: 2,
				end: 19,
				side: SpacesAfter,
			},
		)
		Edits.text_with(src, [cut]) == Ok("\nx\n")
	}

	## An argument's `own` is deleted with the space after it.
	expect {
		src = "f(own a)".to_utf8()
		cut = Edits.deletion(
			src,
			{
				start: 2,
				end: 5,
				side: SpacesAfter,
			},
		)
		Edits.text_with(src, [cut]) == Ok("f(a)")
	}

	## A deletion across lines keeps each line break.
	expect {
		src = "ghost {\n    a\n}\nb".to_utf8()
		cut = Edits.deletion(
			src,
			{
				start: 0,
				end: 15,
				side: SpacesAfter,
			},
		)
		Edits.text_with(src, [cut]) == Ok("\n\n\nb")
	}

	## Insertions at one place are written in the order given.
	expect {
		src = "ab".to_utf8()
		Edits.text_with(
			src,
			[
				Edits.insertion(1, "y"),
				Edits.insertion(1, "z"),
				Edits.insertion(0, "x"),
			],
		) == Ok("xayzb")
	}
}
