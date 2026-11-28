app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.22.0/F1JVZPYfWP71s8vk6tHcV1Qx1Ef6CZkwswGoCn8VHZmL.tar.zst",
}

# SatTwin.roc: the SAT race's Roc contestant, rocsat's own solver driven as
# x86/satrace/sat.js drives its transliteration. rocsat's modules (its src/,
# every file but main.roc) are copied unchanged beside this file when it is
# built, as rocsat's own scripts/check-api-consumer builds its API example,
# so the algorithm is rocsat's and only this driver is ours.
#
# It makes the instances sat.js makes, with the same generators, parameters
# and order: the pigeonhole formulas, and cook-levin's Nibble++ search CNFs,
# sat.c's gates and plus_sat.c's step, gate for gate. Then it solves each
# instance `rounds` times in this one process, through rocsat's public
# facade (`Rocsat.from_cnf`, then `Rocsat.solve` with no assumptions, the
# path rocsat's `solve` command takes), and prints sat.js's lines: an
# instance a line from the first round, then the count of rounds. Each later
# round's line is held to the first's, so no round's work goes unused.
# sat.js's names are spelled out here: a gate's inputs `x` and `y`, a mux a
# `choice`, AX the `accumulator`.
#
#   SatTwin <workload> <rounds>    # workload: tiny, small, medium or race
#   SatTwin <workload> dimacs      # the instances, as sat.js's "dimacs" mode prints them

import pf.OsStr
import pf.Stdout
import Dimacs
import Model
import Rocsat

## An instance as sat.js makes it: its clauses as signed DIMACS literals.
Instance : {
	name : Str,
	variables : U64,
	clauses : List(List(I64)),
}

## sat.c's circuit as it is built: its variables so far, its clauses and
## each gate made, by its key.
Circuit : {
	variables : I64,
	clauses : List(List(I64)),
	gates : Dict(I64, I64),
}

## The Nibble++ machine at one step: AX's bits, and whether it has halted
## or accepted.
Machine : {
	accumulator_bits : List(I64),
	halted : I64,
	accepted : I64,
}

## A gate's two inputs.
Inputs : { x : I64, y : I64 }

## A gate of a kind, AND or OR, on its inputs ordered low to high.
Gate : {
	kind : I64,
	low : I64,
	high : I64,
}

## `if_true` when `selector` is true, else `if_false`.
Choice : {
	selector : I64,
	if_false : I64,
	if_true : I64,
}

## The four values a line's op chooses among, by its bits (high, low):
## halved 0, unchanged 1, decremented 2, parity 3.
ChoiceOfFour : {
	high_bit : I64,
	low_bit : I64,
	halved : I64,
	unchanged : I64,
	decremented : I64,
	parity : I64,
}

## One program line run on the machine: the line's two bits.
Step : {
	machine : Machine,
	high_bit : I64,
	low_bit : I64,
}

sat_true : I64
sat_true = 2147483647

sat_false : I64
sat_false = -2147483647

gate_and : I64
gate_and = 0

gate_or : I64
gate_or = 1

accumulator_width : U64
accumulator_width = 4

literal_at : List(I64), U64 -> I64
literal_at = |literals, place| literals.get(place) ?? crash "no literal at ${place.to_str()}"

# rocsat's `hole` family: holes + 1 pigeons in `holes` holes, variable
# (p - 1) * holes + h for pigeon p in hole h. Every pigeon is in a hole,
# and no hole holds two.
hole : I64 -> Instance
hole = |holes| {
	var $clauses = []
	var $pigeon = 1
	while $pigeon <= holes + 1 {
		var $clause = []
		var $slot = 1
		while $slot <= holes {
			$clause = $clause.append(($pigeon - 1) * holes + $slot)
			$slot = $slot + 1
		}
		$clauses = $clauses.append($clause)
		$pigeon = $pigeon + 1
	}
	var $hole = 1
	while $hole <= holes {
		var $first = 1
		while $first <= holes + 1 {
			var $second = $first + 1
			while $second <= holes + 1 {
				first_in = ($first - 1) * holes + $hole
				second_in = ($second - 1) * holes + $hole
				$clauses = $clauses.append([first_in.negate(), second_in.negate()])
				$second = $second + 1
			}
			$first = $first + 1
		}
		$hole = $hole + 1
	}
	{
		name: "hole${holes.to_str()}",
		variables: (holes * (holes + 1)).to_u64_wrap(),
		clauses: $clauses,
	}
}

# The circuit with a clause added: none when a literal is the constant
# true, the constant false left out, and an empty clause written as sat.c
# writes it, two that contradict.
circuit_clause : Circuit, List(I64) -> Circuit
circuit_clause = |circuit, literals| {
	if literals.contains(sat_true) {
		circuit
	} else {
		# Taken apart first, so the list is the circuit's alone and grows in place.
		{ variables, clauses, gates } = circuit
		kept = literals.keep_if(|x| x != sat_false)
		if kept.is_empty() {
			{
				variables,
				clauses: clauses.append([1]).append([-1]),
				gates,
			}
		} else {
			{ variables, clauses: clauses.append(kept), gates }
		}
	}
}

gate_key : Gate -> I64
gate_key = |gate| (gate.kind * 2097152 + (gate.low + 1048576)) * 2097152 + (gate.high + 1048576)

# The circuit and a gate's output: the one made before for the same kind
# and inputs, else a new Tseitin variable and its three clauses.
circuit_gate : Circuit, Gate -> (Circuit, I64)
circuit_gate = |circuit, gate| {
	key = gate_key(gate)
	# Taken apart before the lookup, so the Dict is this call's alone and the
	# insert below grows it in place: looked up through `circuit`, it was
	# shared, and each insert copied it (plus47-9 took 3.4 s to make).
	{ variables, clauses, gates } = circuit
	match gates.get(key) {
		Ok(found) => ({ variables, clauses, gates }, found)
		Err(_) => {
			out = variables + 1
			if out >= 1048576 {
				crash "plus_sat: too many variables for gate_key"
			} else {
				made = {
					variables: out,
					clauses,
					gates: gates.insert(key, out),
				}
				low = gate.low
				high = gate.high
				if gate.kind == gate_and {
					first = circuit_clause(made, [out.negate(), low])
					second = circuit_clause(first, [out.negate(), high])
					(circuit_clause(second, [out, low.negate(), high.negate()]), out)
				} else {
					first = circuit_clause(made, [out, low.negate()])
					second = circuit_clause(first, [out, high.negate()])
					(circuit_clause(second, [out.negate(), low, high]), out)
				}
			}
		}
	}
}

ordered_gate : I64, Inputs -> Gate
ordered_gate = |kind, { x, y }| {
	if x < y {
		{ kind, low: x, high: y }
	} else {
		{ kind, low: y, high: x }
	}
}

circuit_and : Circuit, Inputs -> (Circuit, I64)
circuit_and = |circuit, inputs| {
	{ x, y } = inputs
	if x == sat_false or y == sat_false {
		(circuit, sat_false)
	} else if x == sat_true {
		(circuit, y)
	} else if y == sat_true {
		(circuit, x)
	} else if x == y {
		(circuit, x)
	} else if x == y.negate() {
		(circuit, sat_false)
	} else {
		circuit_gate(circuit, ordered_gate(gate_and, inputs))
	}
}

circuit_or : Circuit, Inputs -> (Circuit, I64)
circuit_or = |circuit, inputs| {
	{ x, y } = inputs
	if x == sat_true or y == sat_true {
		(circuit, sat_true)
	} else if x == sat_false {
		(circuit, y)
	} else if y == sat_false {
		(circuit, x)
	} else if x == y {
		(circuit, x)
	} else if x == y.negate() {
		(circuit, sat_true)
	} else {
		circuit_gate(circuit, ordered_gate(gate_or, inputs))
	}
}

circuit_exclusive_or : Circuit, Inputs -> (Circuit, I64)
circuit_exclusive_or = |circuit, { x, y }| {
	(with_left, left) = circuit_and(circuit, { x, y: y.negate() })
	(with_right, right) = circuit_and(with_left, { x: x.negate(), y })
	circuit_or(with_right, { x: left, y: right })
}

circuit_choice : Circuit, Choice -> (Circuit, I64)
circuit_choice = |circuit, { selector, if_false, if_true }| {
	(with_left, left) = circuit_and(circuit, { x: if_false, y: selector.negate() })
	(with_right, right) = circuit_and(with_left, { x: if_true, y: selector })
	circuit_or(with_right, { x: left, y: right })
}

circuit_choice_of_four : Circuit, ChoiceOfFour -> (Circuit, I64)
circuit_choice_of_four = |circuit, four| {
	low_choice = {
		selector: four.low_bit,
		if_false: four.halved,
		if_true: four.unchanged,
	}
	(with_low, low) = circuit_choice(circuit, low_choice)
	high_choice = {
		selector: four.low_bit,
		if_false: four.decremented,
		if_true: four.parity,
	}
	(with_high, high) = circuit_choice(with_low, high_choice)
	last_choice = {
		selector: four.high_bit,
		if_false: low,
		if_true: high,
	}
	circuit_choice(with_high, last_choice)
}

# plus_sat.c's Nibble++ step on a 4-bit AX, for one program line.
circuit_step : Circuit, Step -> (Circuit, Machine)
circuit_step = |circuit, step| {
	{ machine, high_bit, low_bit } = step
	bits = machine.accumulator_bits
	(c1, low_any) = circuit_or(circuit, { x: literal_at(bits, 0), y: literal_at(bits, 1) })
	(c2, high_any) = circuit_or(c1, { x: literal_at(bits, 2), y: literal_at(bits, 3) })
	(c3, any_bit) = circuit_or(c2, { x: low_any, y: high_any })
	is_zero = any_bit.negate()
	live = machine.halted.negate()
	(c4, zero_line) = circuit_and(c3, { x: high_bit.negate(), y: low_bit })
	(c5, stopping_line) = circuit_exclusive_or(c4, { x: high_bit, y: low_bit })
	(c6, live_zero) = circuit_and(c5, { x: live, y: zero_line })
	(c7, accepts_now) = circuit_and(c6, { x: live_zero, y: is_zero })
	(c8, live_stops) = circuit_and(c7, { x: live, y: stopping_line })
	(c9, halts_now) = circuit_and(c8, { x: live_stops, y: is_zero })
	var $circuit = c9
	var $decremented = []
	var $borrow = sat_true
	var $bit = 0
	while $bit < accumulator_width {
		bit = literal_at(bits, $bit)
		(with_bit, decremented) = circuit_exclusive_or($circuit, { x: bit, y: $borrow })
		(with_borrow, borrow) = circuit_and(with_bit, { x: $borrow, y: bit.negate() })
		$circuit = with_borrow
		$decremented = $decremented.append(decremented)
		$borrow = borrow
		$bit = $bit + 1
	}
	var $next_bits = []
	var $place = 0
	while $place < accumulator_width {
		halved = if $place + 1 < accumulator_width {
			literal_at(bits, $place + 1)
		} else {
			sat_false
		}
		parity = if $place == 0 {
			literal_at(bits, 0)
		} else {
			sat_false
		}
		four = {
			high_bit,
			low_bit,
			halved,
			unchanged: literal_at(bits, $place),
			decremented: literal_at($decremented, $place),
			parity,
		}
		(with_bit, chosen) = circuit_choice_of_four($circuit, four)
		$circuit = with_bit
		$next_bits = $next_bits.append(chosen)
		$place = $place + 1
	}
	(with_accepted, accepted) = circuit_or($circuit, { x: machine.accepted, y: accepts_now })
	(with_halted, halted) = circuit_or(with_accepted, { x: machine.halted, y: halts_now })
	(with_halted, { accumulator_bits: $next_bits, halted, accepted })
}

# The accumulator's bits for an input: each the constant true or false.
input_bits : U64 -> List(I64)
input_bits = |input| {
	var $bits = []
	var $bit = 0
	while $bit < accumulator_width {
		set = input.shr_wrap($bit.to_u8_wrap()).bitwise_and(1) == 1
		$bits = $bits.append(
			if set {
				sat_true
			} else {
				sat_false
			},
		)
		$bit = $bit + 1
	}
	$bits
}

# plus_sat_search: a program of `lines` lines (line i's bits variables
# 2i - 1 and 2i) that decides `language` (bit n for input n), one run for
# each of the 16 inputs.
plus_search : U64, I64 -> Instance
plus_search = |language, lines| {
	var $circuit = {
		variables: if lines > 0 {
			2 * lines
		} else {
			1
		},
		clauses: [],
		gates: Dict.empty(),
	}
	var $outs = []
	var $input = 0
	while $input < 16 {
		var $machine = {
			accumulator_bits: input_bits($input),
			halted: sat_false,
			accepted: sat_false,
		}
		var $line = 1
		while $line <= lines {
			step = {
				machine: $machine,
				high_bit: 2 * $line - 1,
				low_bit: 2 * $line,
			}
			(stepped, next) = circuit_step($circuit, step)
			$circuit = stepped
			$machine = next
			$line = $line + 1
		}
		$outs = $outs.append($machine.accepted)
		$input = $input + 1
	}
	var $answer = 0
	while $answer < 16 {
		out = literal_at($outs, $answer)
		accepts = language.shr_wrap($answer.to_u8_wrap()).bitwise_and(1) == 1
		$circuit = circuit_clause(
			$circuit,
			[
				if accepts {
					out
				} else {
					out.negate()
				},
			],
		)
		$answer = $answer + 1
	}
	{
		name: "plus${language.to_str()}-${lines.to_str()}",
		variables: $circuit.variables.to_u64_wrap(),
		clauses: $circuit.clauses,
	}
}

# Each workload's instances, made in sat.js's order.
workload_instances : Str -> List(Instance)
workload_instances = |workload| match workload {
	"tiny" => [
		hole(4),
		plus_search(11, 5),
		plus_search(11, 6),
	]
	"small" => [
		hole(5),
		hole(7),
		plus_search(11, 5),
		plus_search(11, 6),
		plus_search(47, 9),
	]
	"medium" => [
		hole(7),
		plus_search(47, 9),
		plus_search(191, 13),
		plus_search(191, 14),
	]
	"race" => [
		hole(8),
		plus_search(191, 13),
		plus_search(191, 14),
		plus_search(49151, 27),
		plus_search(49151, 28),
	]
	_ => crash "no workload named ${workload}: tiny, small, medium or race"
}

# rocsat's Dimacs.parse encoding of a literal: 2 * (var - 1), plus 1 when
# negative.
solver_literal : I64 -> U32
solver_literal = |x| {
	if x > 0 {
		(2 * (x - 1)).to_u32_wrap()
	} else {
		(2 * (x.negate() - 1) + 1).to_u32_wrap()
	}
}

solver_input : Instance -> Dimacs.Cnf
solver_input = |instance| {
	num_vars: instance.variables,
	clauses: instance.clauses.map(|clause| clause.map(solver_literal)),
}

# One solve of the instance by rocsat, its line as sat.js's `solved`
# prints it.
solved_line : Instance -> Str
solved_line = |instance| {
	input = solver_input(instance)
	(state, result) = match Rocsat.solve(Rocsat.from_cnf(input, Bool.False), []) {
		Ok(answer) => answer
		Err(_) => crash "rocsat refused ${instance.name}"
	}
	counts = state.engine.stats
	(verdict, check) = match result {
		Sat =>
			match Model.satisfies(Rocsat.model(state), input) {
				Ok({}) => ("SAT", ", model checked")
				Err(_) => ("SAT", ", MODEL WRONG")
			}
		Unsat => ("UNSAT", "")
	}
	conflicts = counts.conflicts.to_str()
	decisions = counts.decisions.to_str()
	propagations = counts.propagations.to_str()
	counted = "conflicts ${conflicts}, decisions ${decisions}, propagations ${propagations}"
	"${instance.name}: ${verdict}, ${counted}${check}"
}

rounds_given : Str -> U64
rounds_given = |word| match U64.from_str(word) {
	Ok(rounds) => rounds
	Err(_) => crash "usage: SatTwin <workload> <rounds>, the rounds a whole number"
}

# The instances as sat.js's "dimacs" mode prints them, so x86/satrace.shale
# can hold the two generators to the same clauses, byte for byte.
dimacs_text : List(Instance) -> Str
dimacs_text = |made| {
	var $text = ""
	for instance in made {
		variables = instance.variables.to_str()
		count = instance.clauses.len().to_str()
		$text = $text.concat("c instance ${instance.name}\np cnf ${variables} ${count}\n")
		for clause in instance.clauses {
			words = clause.map(|x| x.to_str()).append("0")
			$text = $text.concat(Str.join_with(words, " ")).concat("\n")
		}
	}
	$text
}

# Each instance solved `rounds` times; the first round's lines printed and
# every later round's held to them.
print_rounds! : List(Instance), U64 => Try({}, _)
print_rounds! = |made, rounds| {
	var $first = []
	for instance in made {
		line = solved_line(instance)
		Stdout.line!(line)?
		$first = $first.append(line)
	}
	var $round = 2
	while $round <= rounds {
		var $place = 0
		for instance in made {
			line = solved_line(instance)
			if $first.get($place) != Ok(line) {
				crash "round ${$round.to_str()} of ${instance.name} printed ${line}"
			}
			$place = $place + 1
		}
		$round = $round + 1
	}
	Stdout.line!("${rounds.to_str()} rounds of ${made.len().to_str()} instances")
}

main! : List(OsStr) => Try({}, _)
main! = |arguments| {
	(workload, mode) = match arguments.drop_first(1).map(OsStr.display) {
		[word, given] => (word, given)
		_ => crash "usage: SatTwin <workload> <rounds>, or SatTwin <workload> dimacs"
	}
	made = workload_instances(workload)
	if mode == "dimacs" {
		Stdout.write!(dimacs_text(made))
	} else {
		print_rounds!(made, rounds_given(mode))
	}
}
