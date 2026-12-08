# The city race, benchmark_races/city/city.js, in Roc, as an executable (CityRace.roc,
# which city_wasm.roc shares, holds the day): ROUNDS days in a little
# simulated city, each day with the seed 2026 + its round, and the same
# output as the JS, byte for byte: the first day's transcript, the finale's
# lights, the seven ledgers and the midnight report. Built with --opt=speed
# for the race.
import CityRace exposing [lit_in]

size_given : List(Str), U64 -> U64
size_given = |arguments, place|
	match arguments.get(place) {
		Ok(word) =>
			match U64.from_str(word) {
				Ok(given) if given >= 1 => given
				_ => crash "usage: city ROUNDS SIZE, each at least 1"
			}
		Err(_) => crash "usage: city ROUNDS SIZE, each at least 1"
	}

# ROUNDS and SIZE come from the command line, as the JS reads them from
# process.argv, so nothing of the race is known when Roc compiles it: Roc
# runs at compile time any call whose arguments are all known then.
main! = |arguments| {
	rounds = size_given(arguments, 0)
	size = size_given(arguments, 1)

	# ── The days, each stage's checksum kept in a ledger of its own ──

	var $ledgers = CityRace.stages.map(|_| CityRace.fresh_checksum)
	var $last_city = []
	for round in 0..<rounds {
		talk = if (round == 0) Talking else Quiet
		{ sums, residents, transcript_lines } = CityRace.day(
			{ seed: CityRace.first_seed + round, talk, size },
		)
		for line in transcript_lines {
			echo!("${line}\n")
		}
		$ledgers = $ledgers.map_with_index(
			|
				ledger,
				stage,
			| ledger.add([CityRace.item_at(sums, stage).to_str()]),
		)
		$last_city = residents
	}

	# ── The finale: evening falls on the last day's city ──
	# A loop over the hours, then the report, as the JS's.

	echo!("${rounds.to_str()} days in the city; the last waits for evening\n")
	for hour in 19..<23 {
		echo!("${hour.to_str()}:00, lights on in ${lit_in($last_city, hour).to_str()} homes\n")
	}
	var $combined = CityRace.fresh_checksum
	for ledger in $ledgers {
		$combined = $combined.add([ledger.sum.to_str()])
	}
	stage_sums = CityRace.stages.map_with_index(
		|
			stage,
			place,
		| "${stage} ${CityRace.item_at($ledgers, place).sum.to_str()}",
	)
	echo!("ledgers: ${Str.join_with(stage_sums, ", ")}\n")
	# The JS's `done` is `typeof combined.value === "function"`, always true.
	report = Fields([
		{ name: "rounds", shown: Number(rounds.to_i64_wrap()) },
		{ name: "size", shown: Number(size.to_i64_wrap()) },
		{ name: "done", shown: Flag(True) },
		{ name: "combined", shown: Number($combined.sum.to_i64_wrap()) },
	])
	echo!("midnight: ${CityRace.shown_text(report)}\n")
	Ok({})
}
