app [race_bytes] { pf: platform "wasm_platform/main.roc" }

# The city race in Roc as a WebAssembly module (CityRace.roc, which city.roc
# shares), on the Roc wasm races' platform. Its host reads ROUNDS and SIZE
# from the module's WASI arguments, so nothing of the race is known when Roc
# compiles it, and writes the bytes this answers to stdout: the lines
# city.roc prints, the same, as benchmark_races/run_city_race.shale holds both to node's.
import CityRace

## The race's lines, each ending in a newline, as the bytes the host writes.
## The loop is city.roc's `main!`, each `echo!` a line appended.
race_bytes : List(U64) -> List(U8)
race_bytes = |numbers| {
	{ rounds, size } = match numbers {
		[given_rounds, given_size] if given_rounds >= 1 and given_size >= 1 =>
			{ rounds: given_rounds, size: given_size }
		_ => crash "usage: city ROUNDS SIZE, each at least 1"
	}

	# ── The days, each stage's checksum kept in a ledger of its own ──

	var $out = []
	var $ledgers = CityRace.stages.map(|_| CityRace.fresh_checksum)
	var $last_city = []
	for round in 0..<rounds {
		talk = if (round == 0) Talking else Quiet
		{ sums, residents, transcript_lines } = CityRace.day(
			{ seed: CityRace.first_seed + round, talk, size },
		)
		for line in transcript_lines {
			$out = $out.append("${line}\n")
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

	$out = $out.append("${rounds.to_str()} days in the city; the last waits for evening\n")
	for hour in 19..<23 {
		lit = CityRace.lit_in($last_city, hour).to_str()
		$out = $out.append("${hour.to_str()}:00, lights on in ${lit} homes\n")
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
	$out = $out.append("ledgers: ${Str.join_with(stage_sums, ", ")}\n")
	# The JS's `done` is `typeof combined.value === "function"`, always true.
	report = Fields([
		{ name: "rounds", shown: Number(rounds.to_i64_wrap()) },
		{ name: "size", shown: Number(size.to_i64_wrap()) },
		{ name: "done", shown: Flag(True) },
		{ name: "combined", shown: Number($combined.sum.to_i64_wrap()) },
	])
	$out = $out.append("midnight: ${CityRace.shown_text(report)}\n")
	Str.join_with($out, "").to_utf8()
}
