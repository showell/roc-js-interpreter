# The big-daddy race, x86/bigdaddy/bigdaddy_race.js, in Roc: a day in a
# little simulated city, its six stages and the evening's count, run ROUNDS
# times, each day with the seed 2026 + its round. The same seeded source,
# the same checksums, the same Maps and Sets (Dict and Set, both in the
# order of insertion, as the JS's), the same algorithms in the same loop
# order, and the same output, byte for byte: the first day's transcript,
# the finale's lights, the seven ledgers and the midnight report. Built with
# --opt=speed for the race.
#
# Where the JS changes a value in place (a district's count, a corner's
# streets), the port builds the new value and inserts it back; where it
# throws and catches, the port gives back a `Try`. README.md's
# "The Roc contestant" lists each difference the languages force.

## The census's word lists, the newsletter's sentences and the stages'
## names, as the JS's constants.
first_names : List(Str)
first_names = ["ada", "bo", "cy", "dee", "eli", "fay", "gus", "hal", "ivy", "jo"]

last_names : List(Str)
last_names = ["stone", "brook", "hill", "marsh", "wood"]

districts : List(Str)
districts = ["harbor", "market", "old town", "uplands"]

jobs : List(Str)
jobs = ["baker", "nurse", "doctor", "teacher", "smith", "clerk", "none"]

news : List(Str)
news = [
	"The market opens early, and the bakers sell bread by the harbor.",
	"A doctor and a nurse walk the uplands; the old town sleeps.",
	"Teachers say the smith fixed the bell, and the bell rings again!",
]

stages : List(Str)
stages = ["census", "clerk", "sort", "streets", "sieve", "words", "evening"]

## The marks the newsletter's words lose before they are counted.
marks : List(Str)
marks = [",", ".", ";", "!"]

checksum_modulus : U64
checksum_modulus = 1000003

## node's `console.log` breaks a value over lines past this width.
break_length : U64
break_length = 80

## The JS's `makeRandom`: `(state * 75 + 74) % 65537`, then the state below
## the bound. Its state is the number it last made.
RandomSource := { state : U64 }.{

	## The next number below `bound`, and the source after it.
	draw : RandomSource, U64 -> { random : RandomSource, value : U64 }
	draw = |random, bound| {
		state = (random.state * 75 + 74) % 65537
		{ random: { state }, value: state % bound }
	}
}

## The JS's `makeChecksum`: a running hash of every character added, seeded
## with 7.
Checksum := { sum : U64 }.{

	## The checksum after each text's characters, in order: the JS's
	## `add(...values)`, its `String(value)` written by the caller. The texts
	## are ASCII, so a byte is a character.
	add : Checksum, List(Str) -> Checksum
	add = |checksum, texts| {
		var $sum = checksum.sum
		for text in texts {
			for byte in text.iter_utf8() {
				$sum = ($sum * 31 + byte.to_u64()) % checksum_modulus
			}
		}
		{ sum: $sum }
	}
}

fresh_checksum : Checksum
fresh_checksum = { sum: 7 }

Resident : {
	id : I64,
	name : Str,
	district : Str,
	age : U64,
	house : U64,
	job : Str,
}

## A district's people in the census and their ages summed.
DistrictCount : { people : U64, total_age : U64 }

## One way out of a corner: the corner it reaches and the street's length.
Street : { to : Str, length : U64 }

## A word of the newsletter and how often it was used.
Usage : { word : Str, count : U64 }

## Whether a day prints its transcript: only the first does.
Talk : [Talking, Quiet]

## A value as node's `console.log` shows it: a string quoted, a number, a
## boolean, an object's fields, a Map's entries or an array's items.
Shown := [
	Text(Str),
	Number(I64),
	Flag(Bool),
	Fields(List({ name : Str, shown : Shown })),
	Entries(List({ key : Shown, mapped : Shown })),
	Items(List(Shown)),
]

# The item at `index`; the race reads only places below the length.
item_at : List(a), U64 -> a
item_at = |items, index|
	match items.get(index) {
		Ok(item) => item
		Err(OutOfBounds) => crash "bigdaddy: no item at ${index.to_str()}"
	}

# What `entries` holds under `key`; the race reads only keys it has put.
value_at : Dict(Str, v), Str -> v
value_at = |entries, key|
	match entries.get(key) {
		Ok(found) => found
		Err(KeyNotFound) => crash "bigdaddy: ${key} read before it was put"
	}

flag_text : Bool -> Str
flag_text = |flag| if (flag) "true" else "false"

## The JS's `parseNumber`: the digits read one at a time.
parse_number : Str -> U64
parse_number = |text| {
	var $number = 0.U64
	for digit in text.iter_utf8() {
		$number = $number * 10 + (digit - 48).to_u64()
	}
	$number
}

## `a < b` of two ASCII strings, as the JS compares them: byte by byte, and
## a prefix first. The two walks allocate nothing, as the JS's compare.
is_before : { left : Str, right : Str } -> Bool
is_before = |{ left, right }| {
	var $lefts = left.iter_utf8()
	var $rights = right.iter_utf8()
	while True {
		match ($lefts.next(), $rights.next()) {
			(One(left_byte), One(right_byte)) => {
				if left_byte.item != right_byte.item {
					return left_byte.item < right_byte.item
				}
				$lefts = left_byte.rest
				$rights = right_byte.rest
			}
			(Done, One(_)) => return True
			(One(_), Done) | (Done, Done) => return False
			(Skip(_), _) | (_, Skip(_)) => crash "bigdaddy: a string's bytes skipped one"
		}
	}
}

## Two strings sort by their first byte that differs.
expect is_before({ left: "old town", right: "uplands" })

## A string sorts before a longer one it begins.
expect is_before({ left: "in", right: "inn" })

## No string sorts before itself.
expect !is_before({ left: "the", right: "the" })

## The JS's `byDistrictThenAge`: by district, the eldest first, then by id.
district_then_age_order : Resident, Resident -> [Before, Same, After]
district_then_age_order = |left, right|
	if left.district != right.district {
		if (is_before({ left: left.district, right: right.district })) Before else After
	} else if left.age != right.age {
		if (right.age < left.age) Before else After
	} else if left.id < right.id {
		Before
	} else if left.id > right.id {
		After
	} else {
		Same
	}

## The JS's `mergeSort`: each half sorted, then merged, the left first on a
## tie, and what is left of each half put after.
merge_sort : List(a), (a, a -> [Before, Same, After]) -> List(a)
merge_sort = |items, compare|
	if items.len() <= 1 {
		items
	} else {
		middle = items.len() // 2
		left = merge_sort(items.take_first(middle), compare)
		right = merge_sort(items.drop_first(middle), compare)
		var $merged = []
		var $i = 0.U64
		var $j = 0.U64
		while $i < left.len() and $j < right.len() {
			left_item = item_at(left, $i)
			right_item = item_at(right, $j)
			if compare(left_item, right_item) != After {
				$merged = $merged.append(left_item)
				$i = $i + 1
			} else {
				$merged = $merged.append(right_item)
				$j = $j + 1
			}
		}
		List.join([$merged, left.drop_first($i), right.drop_first($j)])
	}

## The homes whose lights are on at `hour`: each turns them on at an hour
## of its own, from 18:00 to 23:00.
lit_in : List(Resident), U64 -> U64
lit_in = |residents, hour| residents.keep_if(|resident| 18 + resident.house % 6 <= hour).len()

## The JS's `sectorOf`.
sector_of : Str -> Str
sector_of = |job|
	match job {
		"nurse" | "doctor" => "health"
		"baker" | "smith" => "trade"
		"teacher" => "schools"
		_ => "other"
	}

## The JS's `perksOf`, its benefits: health workers get both, 2 and then 1
## (its switch falls through), teachers the second.
benefits_of : Str -> U64
benefits_of = |sector|
	match sector {
		"health" => 2 + 1
		"schools" => 1
		_ => 0
	}

## A street corner's name, as the JS's `corner`.
corner : { x : U64, y : U64 } -> Str
corner = |{ x, y }| "${x.to_str()},${y.to_str()}"

## node's layout of a value's parts inside `open` and `close`: on one line
## when they fit the break length at `depth` columns in, else one part a
## line, indented two more. (node also groups an array of more than six
## items, and keeps only the three innermost levels on one line; nothing
## the race prints is either.)
laid_out : List(Str),
{
	open : Str,
	close : Str,
	depth : U64,
} -> Str
laid_out = |parts, { open, close, depth }| {
	count = parts.len()
	start = count + depth + open.count_utf8_bytes() + 10
	total = parts.fold(count + start, |sum, part| sum + part.count_utf8_bytes())
	joined = Str.join_with(parts, ", ")
	fits = count + start + count <= break_length and total <= break_length
	if fits and !joined.contains("\n") {
		"${open} ${joined} ${close}"
	} else {
		indentation = "\n${" ".repeat(depth)}"
		between = Str.join_with(parts, ",${indentation}  ")
		"${open}${indentation}  ${between}${indentation}${close}"
	}
}

## A value as node's `console.log` writes it at the line's start.
shown_text : Shown -> Str
shown_text = |shown| shown_text_from(shown, 0)

## A value as node's `console.log` writes it, `depth` columns in.
shown_text_from : Shown, U64 -> Str
shown_text_from = |shown, depth|
	match shown {
		Text(text) => "'${text}'"
		Number(number) => number.to_str()
		Flag(flag) => flag_text(flag)
		Fields(fields) => {
			parts = fields.map(|field| "${field.name}: ${shown_text_from(field.shown, depth + 2)}")
			laid_out(parts, { open: "{", close: "}", depth })
		}
		Entries(entries) => {
			parts = entries.map(
				|entry| {
					key = shown_text_from(entry.key, depth + 2)
					"${key} => ${shown_text_from(entry.mapped, depth + 2)}"
				},
			)
			laid_out(parts, { open: "Map(${entries.len().to_str()}) {", close: "}", depth })
		}
		Items(items) => {
			parts = items.map(|item| shown_text_from(item, depth + 2))
			laid_out(parts, { open: "[", close: "]", depth })
		}
	}

## The census written as text, one line a resident, with the source after
## it.
census_text : RandomSource, U64 -> { random : RandomSource, text : Str }
census_text = |random, size| {
	var $random = random
	var $text = ""
	for _ in 0..<(size * 20) {
		first = $random.draw(first_names.len())
		last = first.random.draw(last_names.len())
		district = last.random.draw(districts.len())
		job = district.random.draw(jobs.len())
		age = job.random.draw(70)
		house = age.random.draw(size * 300)
		$random = house.random
		name = "${item_at(first_names, first.value)} ${item_at(last_names, last.value)}"
		job_name = item_at(jobs, job.value)
		# A resident with no job leaves the last field out.
		fields = [
			name,
			item_at(districts, district.value),
			(18 + age.value).to_str(),
			(1 + house.value).to_str(),
		]
		all_fields = if (job_name != "none") fields.append(job_name) else fields
		$text = Str.concat($text, "  ${Str.join_with(all_fields, " ; ")}\n")
	}
	{ random: $random, text: $text }
}

## The census read back: a resident a line that isn't blank, the job
## "retired" where the line has none.
census_residents : Str -> List(Resident)
census_residents = |text| {
	var $residents = []
	for line in text.split_on("\n") {
		if line.trim() != "" {
			fields = line.split_on(";").map(Str.trim)
			id = $residents.len().to_i64_wrap()
			parsed = match fields {
				[name, district, age_text, house_text] => {
					{
						name,
						district,
						age_text,
						house_text,
						job: "retired",
					}
				}
				[name, district, age_text, house_text, job, ..] => {
					{ name, district, age_text, house_text, job }
				}
				_ => crash "bigdaddy: a census line of fewer than four fields"
			}
			resident = {
				id,
				name: parsed.name,
				district: parsed.district,
				age: parse_number(parsed.age_text),
				house: parse_number(parsed.house_text),
				job: parsed.job,
			}
			$residents = $residents.append(resident)
		}
	}
	$residents
}

## The JS's `lookUp`: a missing id reads `name` of null, a TypeError.
looked_up : Dict(I64, Resident), I64 -> Try(Str, [TypeError(Str)])
looked_up = |registry, id|
	match registry.get(id) {
		Ok(person) => Ok(person.name)
		Err(KeyNotFound) => Err(TypeError("Cannot read properties of null (reading 'name')"))
	}

## A resident in the registry is found by id.
expect looked_up(
	Dict.single(
		0,
		{
			id: 0,
			name: "ada wood",
			district: "harbor",
			age: 40,
			house: 9,
			job: "smith",
		},
	),
	0,
) == Ok("ada wood")

## A missing id, such as -1, is node's TypeError.
expect looked_up(
	Dict.empty(),
	-1,
) == Err(TypeError("Cannot read properties of null (reading 'name')"))

## The JS's `checkAge`: an age past 130 is a RangeError.
checked_age : U64 -> Try(U64, [RangeError(Str)])
checked_age = |age|
	if age > 130 {
		Err(RangeError("no one is ${age.to_str()}"))
	} else {
		Ok(age)
	}

## 130 is an age.
expect checked_age(130) == Ok(130)

## 187, the oldest's 87 and 100 more, is node's RangeError.
expect checked_age(187) == Err(RangeError("no one is 187"))

## A street's length, 1 to 5 blocks, with the source after it.
street_length : RandomSource -> { random : RandomSource, length : U64 }
street_length = |random| {
	drawn = random.draw(5)
	{ random: drawn.random, length: 1 + drawn.value }
}

## The JS's `connect`: the streets with a street both ways between two
## corners, unless either is closed.
linked_streets : Dict(Str, List(Street)),
{
	closed : Set(Str),
	one : Str,
	other : Str,
	length : U64,
} -> Dict(Str, List(Street))
linked_streets = |streets, { closed, one, other, length }|
	if closed.contains(one) or closed.contains(other) {
		streets
	} else {
		var $streets = streets
		for { from, to } in [{ from: one, to: other }, { from: other, to: one }] {
			if !$streets.contains(from) {
				$streets = $streets.insert(from, [])
			}
			$streets = $streets.insert(from, value_at($streets, from).append({ to, length }))
		}
		$streets
	}

## Dijkstra's algorithm from `start`, picking the nearest open corner by a
## scan of every distance found, in the order found.
shortest_walks : Dict(Str, List(Street)),
Str -> {
	distance : Dict(Str, U64),
	previous : Dict(Str, Str),
}
shortest_walks = |streets, start| {
	var $distance = Dict.single(start, 0)
	var $previous = Dict.empty()
	var $done = Set.empty()
	var $searching = True
	while $searching {
		var $nearest = Err(Nobody)
		for (place, blocks) in $distance.to_list() {
			if !$done.contains(place) {
				closer = match $nearest {
					Ok(near) => blocks < value_at($distance, near)
					Err(Nobody) => True
				}
				if closer {
					$nearest = Ok(place)
				}
			}
		}
		match $nearest {
			Ok(near) => {
				$done = $done.insert(near)
				ways = match streets.get(near) {
					Ok(found) => found
					Err(KeyNotFound) => []
				}
				for { to, length } in ways {
					near_blocks = value_at($distance, near)
					through = near_blocks + length
					if !$distance.contains(to) or through < value_at($distance, to) {
						$distance = $distance.insert(to, through)
						$previous = $previous.insert(to, near)
					}
				}
			}
			Err(Nobody) => {
				$searching = False
			}
		}
	}
	{ distance: $distance, previous: $previous }
}

## The first closed corner in reading order, or "none": the JS's labelled
## `break` out of both loops is the `return`.
first_closed : Set(Str), U64 -> Str
first_closed = |closed, width| {
	for y in 0..<width {
		for x in 0..<width {
			if closed.contains(corner({ x, y })) {
				return corner({ x, y })
			}
		}
	}
	"none"
}

## The first closed corner in reading order is the lower row's.
expect first_closed(Set.from_list(["1,2", "2,1"]), 3) == "2,1"

## A city with no corner closed says "none".
expect first_closed(Set.empty(), 3) == "none"

## The corners from city hall to `far` along the shortest walk, or none
## when `far` can't be reached.
corners_walked : Dict(Str, U64), { previous : Dict(Str, Str), far : Str } -> List(Str)
corners_walked = |distance, { previous, far }| {
	var $walk = []
	var $at = if (distance.contains(far)) Ok(far) else Err(KeyNotFound)
	while $at.is_ok() {
		match $at {
			Ok(place) => {
				$walk = $walk.prepend(place)
				$at = previous.get(place)
			}
			Err(KeyNotFound) => {}
		}
	}
	$walk
}

## The day's result: each stage's checksum in `stages`' order, the
## residents for the finale, and the lines the first day prints.
Day : {
	sums : List(U64),
	residents : List(Resident),
	transcript_lines : List(Str),
}

## One day in the city, as the JS's `day`.
day : {
	seed : U64,
	talk : Talk,
	size : U64,
} -> Day
day = |{ seed, talk, size }| {
	var $random = { state: seed }
	var $checksum = fresh_checksum
	var $sums = []
	var $lines = []
	talking = talk == Talking

	# ── Stage 1: the census, written as text and read back ──

	census = census_text($random, size)
	$random = census.random
	residents = census_residents(census.text)

	var $sectors = Dict.empty()
	for { job, .. } in residents {
		sector = sector_of(job)
		before = match $sectors.get(sector) {
			Ok(count) => count
			Err(KeyNotFound) => 0.U64
		}
		$sectors = $sectors.insert(sector, before + 1)
	}

	var $by_district = Dict.empty()
	var $oldest = Err(Nobody)
	var $any_doctor = False
	var $all_adults = True
	var $benefits = 0.U64
	for person in residents {
		{ district, age, job, .. } = person
		counted : DistrictCount
		counted = match $by_district.get(district) {
			Ok(found) => found
			Err(KeyNotFound) => { people: 0, total_age: 0 }
		}
		$by_district = $by_district.insert(
			district,
			{ people: counted.people + 1, total_age: counted.total_age + age },
		)
		$oldest = match $oldest {
			Ok(older) => if (age > older.age) Ok(person) else Ok(older)
			Err(Nobody) => Ok(person)
		}
		$any_doctor = $any_doctor or job == "doctor"
		$all_adults = $all_adults and age >= 18
		$benefits = $benefits + benefits_of(sector_of(job))
	}
	oldest = match $oldest {
		Ok(person) => person
		Err(Nobody) => crash "bigdaddy: a census with no one in it"
	}

	for (district, { people, total_age }) in $by_district.to_list() {
		$checksum = $checksum.add([district, people.to_str(), total_age.to_str()])
	}
	for (sector, count) in $sectors.to_list() {
		$checksum = $checksum.add([sector, count.to_str()])
	}
	$sums = $sums.append($checksum.sum)
	if talking {
		people = residents.len().to_str()
		places = $by_district.len().to_str()
		sum = $checksum.sum.to_str()
		counted_text = "${people} residents in ${places} districts"
		$lines = $lines.append("census: ${counted_text}, checksum ${sum}")
		oldest_shown = Fields([
			{ name: "id", shown: Number(oldest.id) },
			{ name: "name", shown: Text(oldest.name) },
			{ name: "district", shown: Text(oldest.district) },
			{ name: "age", shown: Number(oldest.age.to_i64_wrap()) },
			{ name: "house", shown: Number(oldest.house.to_i64_wrap()) },
			{ name: "job", shown: Text(oldest.job) },
			{ name: "sector", shown: Text(sector_of(oldest.job)) },
		])
		sectors_shown = $sectors.to_list().map(
			|(sector, count)| { key: Text(sector), mapped: Number(count.to_i64_wrap()) },
		)
		flags = Items([
			Flag($any_doctor),
			Flag($all_adults),
			Number($benefits.to_i64_wrap()),
		])
		report = Fields([
			{ name: "oldest", shown: oldest_shown },
			{ name: "sectors", shown: Entries(sectors_shown) },
			{ name: "flags", shown: flags },
		])
		$lines = $lines.append(shown_text(report))
	}

	# ── Stage 2: the clerk's office, where lookups can fail ──

	registry = Dict.from_list(residents.map(|resident| (resident.id, resident)))
	var $lookups = 0.U64
	var $missing = 0.U64
	var $last_message = ""
	for id in [3, -1, residents.len().to_i64_wrap(), 7] {
		match looked_up(registry, id) {
			Ok(name) => {
				$checksum = $checksum.add([name])
			}
			Err(TypeError(message)) => {
				$missing = $missing + 1
				$last_message = message
			}
		}
		$lookups = $lookups + 1
	}
	refused = match checked_age(oldest.age + 100) {
		Ok(_) => ""
		Err(RangeError(message)) => "RangeError: ${message}"
	}
	$checksum = $checksum.add([$lookups.to_str(), $missing.to_str(), refused])
	$sums = $sums.append($checksum.sum)
	if talking {
		lookups = "${$lookups.to_str()} lookups"
		missing = "${$missing.to_str()} missing (\"${$last_message}\")"
		sum = $checksum.sum.to_str()
		$lines = $lines.append("clerk: ${lookups}, ${missing}, ${refused}, checksum ${sum}")
	}

	# ── Stage 3: the residents in order, by merge sort, checked by sort ──

	ordered = merge_sort(residents, district_then_age_order)
	expected = residents.sort_with(district_then_age_order)
	var $agrees = True
	for place in 0..<ordered.len() {
		if $agrees and item_at(ordered, place).id != item_at(expected, place).id {
			$agrees = False
		}
	}
	var $place = 0.U64
	for resident in ordered {
		if $place % 25 == 0 {
			$checksum = $checksum.add([resident.id.to_str()])
		}
		$place = $place + 1
	}
	eldest = districts.map(
		|district|
			match ordered.find_first(|resident| resident.district == district) {
				Ok(resident) => resident.name
				Err(NotFound) => "nobody"
			},
	)
	$checksum = $checksum.add([flag_text($agrees)])
	$sums = $sums.append($checksum.sum)
	if talking {
		sorted = ordered.len().to_str()
		sum = $checksum.sum.to_str()
		agrees = flag_text($agrees)
		sorted_text = "${sorted} sorted, agrees with sort: ${agrees}"
		$lines = $lines.append("sort: ${sorted_text}, checksum ${sum}")
		eldest_shown = shown_text(Items(eldest.map(|name| Text(name))))
		$lines = $lines.append("eldest by district: ${eldest_shown}")
	}

	# ── Stage 4: the shortest walk from city hall to each district ──

	width = 4 + size // 2
	var $closed = Set.empty()
	for y in 0..<width {
		for x in 0..<width {
			if (x + y) % 2 == 1 {
				drawn = $random.draw(9)
				$random = drawn.random
				if drawn.value == 0 {
					$closed = $closed.insert(corner({ x, y }))
				}
			}
		}
	}
	$closed = $closed.remove(corner({ x: 0, y: 0 }))

	var $streets = Dict.empty()
	for y in 0..<width {
		for x in 0..<width {
			here = corner({ x, y })
			if x + 1 < width {
				across = street_length($random)
				$random = across.random
				east = corner({ x: x + 1, y })
				$streets = linked_streets(
					$streets,
					{
						closed: $closed,
						one: here,
						other: east,
						length: across.length,
					},
				)
			}
			if y + 1 < width {
				down = street_length($random)
				$random = down.random
				south = corner({ x, y: y + 1 })
				$streets = linked_streets(
					$streets,
					{
						closed: $closed,
						one: here,
						other: south,
						length: down.length,
					},
				)
			}
		}
	}

	{ distance, previous } = shortest_walks($streets, corner({ x: 0, y: 0 }))
	first = first_closed($closed, width)
	far = corner({ x: width - 1, y: width - 1 })
	walk = corners_walked(distance, { previous, far })
	total_distance = distance.fold(0, |sum, _, blocks| sum + blocks)
	straight = ((width - 1) * (width - 1) * 2).to_f64().sqrt()
	$checksum = $checksum.add([
		distance.len().to_str(),
		total_distance.to_str(),
		walk.len().to_str(),
		first,
	])
	$sums = $sums.append($checksum.sum)
	if talking {
		far_text = match distance.get(far) {
			Ok(blocks) => blocks.to_str()
			Err(KeyNotFound) => "unreachable"
		}
		# Math.round of a positive number: the floor of it plus a half.
		hundredths = (straight * 100.0 + 0.5).to_u64_wrap().to_str()
		corners = "${width.to_str()}x${width.to_str()} corners"
		closed = "${$closed.len().to_str()} closed (first ${first})"
		reachable = "${distance.len().to_str()} reachable"
		$lines = $lines.append("streets: ${corners}, ${closed}, ${reachable}")
		away = "the far corner is ${far_text} blocks away"
		crow = "${hundredths} hundredths as the crow flies"
		$lines = $lines.append("  ${away}, ${crow}, ${walk.len().to_str()} corners on the way")
		$lines = $lines.append("  checksum ${$checksum.sum.to_str()}")
	}

	# ── Stage 5: which house numbers are prime, by the sieve of Eratosthenes ──

	limit = size * 300
	var $is_prime = List.with_capacity(limit + 1)
	for number in 0..<(limit + 1) {
		$is_prime = $is_prime.append(number >= 2)
	}
	var $prime = 2.U64
	while $prime * $prime <= limit {
		if item_at($is_prime, $prime) {
			var $multiple = $prime * $prime
			while $multiple <= limit {
				$is_prime = match $is_prime.set($multiple, False) {
					Ok(sieved) => sieved
					Err(OutOfBounds) => crash "bigdaddy: a multiple past the sieve"
				}
				$multiple = $multiple + $prime
			}
		}
		$prime = $prime + 1
	}
	var $prime_count = 0.U64
	for prime in $is_prime {
		if prime {
			$prime_count = $prime_count + 1
		}
	}
	lucky = residents.keep_if(|{ house, .. }| item_at($is_prime, house))
	largest = match $is_prime.find_last_index(|prime| prime) {
		Ok(place) => place.to_str()
		Err(NotFound) => "-1"
	}
	$checksum = $checksum.add([$prime_count.to_str(), lucky.len().to_str(), largest])
	$sums = $sums.append($checksum.sum)
	if talking {
		primes = "${$prime_count.to_str()} primes up to ${limit.to_str()}, the largest ${largest}"
		lucky_text = "${lucky.len().to_str()} residents live at a prime"
		sum = $checksum.sum.to_str()
		$lines = $lines.append("sieve: ${primes}; ${lucky_text}, checksum ${sum}")
	}

	# ── Stage 6: the newsletter, and its words counted ──

	var $newsletter = ""
	for issue in 1..<(size * 4 + 1) {
		drawn = $random.draw(residents.len())
		$random = drawn.random
		{ name, district, .. } = item_at(residents, drawn.value)
		sentence = item_at(news, issue % news.len())
		$newsletter = Str.concat(
			$newsletter,
			"${sentence} ${name.with_ascii_uppercased()} of ${district} writes in. ",
		)
	}

	var $counts = Dict.empty()
	for raw in $newsletter.split_on(" ") {
		var $word = raw.with_ascii_lowercased()
		for mark in marks {
			$word = $word.replace_each(mark, "")
		}
		if $word != "" {
			before = match $counts.get($word) {
				Ok(count) => count
				Err(KeyNotFound) => 0.U64
			}
			$counts = $counts.insert($word, before + 1)
		}
	}
	ranked : List(Usage)
	ranked = $counts.to_list().map(|(word, count)| { word, count }).sort_with(
		|left, right|
			if left.count != right.count {
				if (right.count < left.count) Before else After
			} else if is_before({ left: left.word, right: right.word }) {
				Before
			} else {
				After
			},
	)
	longest = Set.from_list($counts.keys()).to_list().fold(
		"",
		|best, word| if (word.count_utf8_bytes() > best.count_utf8_bytes()) word else best,
	)
	for { word, count } in ranked.take_first(10) {
		$checksum = $checksum.add([word, count.to_str()])
	}
	$checksum = $checksum.add([longest])
	$sums = $sums.append($checksum.sum)
	if talking {
		most = ranked.take_first(4).map(
			|{ word, count }| Items([Text(word), Number(count.to_i64_wrap())]),
		)
		headline = match $newsletter.split_first(".") {
			Ok({ before, .. }) => "${before}."
			Err(NotFound) => ""
		}
		# `"headline:".padEnd(12)`.
		label = "headline:"
		padding = " ".repeat(12 - label.count_utf8_bytes())
		distinct = "${$counts.len().to_str()} distinct"
		sum = $checksum.sum.to_str()
		$lines = $lines.append("words: ${distinct}, the longest \"${longest}\", checksum ${sum}")
		$lines = $lines.append("most used: ${shown_text(Items(most))}")
		$lines = $lines.append("${label}${padding}${headline}")
	}

	# ── The evening's count: the lights on at each hour, 19:00 to 22:00 ──

	for hour in 19..<23 {
		$checksum = $checksum.add([hour.to_str(), lit_in(residents, hour).to_str()])
	}
	$sums = $sums.append($checksum.sum)

	{ sums: $sums, residents, transcript_lines: $lines }
}

size_given : List(Str), U64 -> U64
size_given = |arguments, place|
	match arguments.get(place) {
		Ok(word) =>
			match U64.from_str(word) {
				Ok(given) if given >= 1 => given
				_ => crash "usage: bigdaddy ROUNDS SIZE, each at least 1"
			}
		Err(_) => crash "usage: bigdaddy ROUNDS SIZE, each at least 1"
	}

# ROUNDS and SIZE come from the command line, as the JS reads them from
# process.argv, so nothing of the race is known when Roc compiles it: Roc
# runs at compile time any call whose arguments are all known then.
main! = |arguments| {
	rounds = size_given(arguments, 0)
	size = size_given(arguments, 1)

	# ── The days, each stage's checksum kept in a ledger of its own ──

	var $ledgers = stages.map(|_| fresh_checksum)
	var $last_city = []
	for round in 0..<rounds {
		talk = if (round == 0) Talking else Quiet
		{ sums, residents, transcript_lines } = day({ seed: 2026 + round, talk, size })
		for line in transcript_lines {
			echo!("${line}\n")
		}
		$ledgers = $ledgers.map_with_index(
			|
				ledger,
				stage,
			| ledger.add([item_at(sums, stage).to_str()]),
		)
		$last_city = residents
	}

	# ── The finale: evening falls on the last day's city ──
	# The JS runs it on timers: a timeout cleared, which prints nothing, and
	# an interval from 19:00 to 22:00 that ends by scheduling the report.
	# Their callbacks run after the line below, in this order.

	echo!("${rounds.to_str()} days in the city; the last waits for evening\n")
	for hour in 19..<23 {
		echo!("${hour.to_str()}:00, lights on in ${lit_in($last_city, hour).to_str()} homes\n")
	}
	var $combined = fresh_checksum
	for ledger in $ledgers {
		$combined = $combined.add([ledger.sum.to_str()])
	}
	stage_sums = stages.map_with_index(
		|
			stage,
			place,
		| "${stage} ${item_at($ledgers, place).sum.to_str()}",
	)
	echo!("ledgers: ${Str.join_with(stage_sums, ", ")}\n")
	# The JS's `done` is `typeof combined.value === "function"`, always true.
	report = Fields([
		{ name: "rounds", shown: Number(rounds.to_i64_wrap()) },
		{ name: "size", shown: Number(size.to_i64_wrap()) },
		{ name: "done", shown: Flag(True) },
		{ name: "combined", shown: Number($combined.sum.to_i64_wrap()) },
	])
	echo!("midnight: ${shown_text(report)}\n")
	Ok({})
}
