app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.22.0/F1JVZPYfWP71s8vk6tHcV1Qx1Ef6CZkwswGoCn8VHZmL.tar.zst" }

# The SAT race's Roc contestant: rocsat's own solver, driven as x86/satrace/sat.js drives its
# transliteration. rocsat's modules (its src/, every file but main.roc) are copied unchanged
# beside this file when it is built, as rocsat's own scripts/check-api-consumer builds its API
# example, so the algorithm is rocsat's and only this driver is ours.
#
# It makes the instances sat.js makes, with the same generators, parameters and order: the
# pigeonhole formulas and cook-levin's Nibble++ search CNFs, sat.c's gates and plus_sat.c's step,
# gate for gate. Then it solves each instance `rounds` times in this one process, through
# rocsat's public facade (`Rocsat.from_cnf`, then `Rocsat.solve` with no assumptions, the path
# rocsat's `solve` command takes), and prints sat.js's lines: an instance a line, from the
# first round, then the count of rounds. Each later round's line is held to the first's, so
# no round's work goes unused.
#
#   SatTwin <workload> <rounds>     # workload: tiny, small, medium or race

import pf.OsStr
import pf.Stdout
import Dimacs
import Model
import Rocsat

## An instance as sat.js makes it: its clauses as signed DIMACS literals.
Instance : { name : Str, num_vars : U64, clauses : List(List(I64)) }

## sat.c's circuit as it is built: its variables so far, its clauses and each gate made.
Circuit : { num_vars : I64, clauses : List(List(I64)), gates : Dict(I64, I64) }

## The Nibble++ machine's state at one step: AX's bits, and whether it has halted or accepted.
Machine : { ax : List(I64), halted : I64, accepted : I64 }

sat_true : I64
sat_true = 2147483647

sat_false : I64
sat_false = -2147483647

gate_and : I64
gate_and = 0

gate_or : I64
gate_or = 1

ax_bits : U64
ax_bits = 4

literal_at : List(I64), U64 -> I64
literal_at = |literals, place| literals.get(place) ?? crash "no literal at ${place.to_str()}"

# rocsat's `hole` family: n + 1 pigeons in n holes, variable (p - 1) * n + h for pigeon p in
# hole h. Every pigeon is in a hole, and no hole holds two.
hole : I64 -> Instance
hole = |n| {
    var $clauses = []
    var $pigeon = 1
    while $pigeon <= n + 1 {
        var $clause = []
        var $slot = 1
        while $slot <= n {
            $clause = $clause.append(($pigeon - 1) * n + $slot)
            $slot = $slot + 1
        }
        $clauses = $clauses.append($clause)
        $pigeon = $pigeon + 1
    }
    var $hole = 1
    while $hole <= n {
        var $first = 1
        while $first <= n + 1 {
            var $second = $first + 1
            while $second <= n + 1 {
                $clauses = $clauses.append([(($first - 1) * n + $hole).negate(), (($second - 1) * n + $hole).negate()])
                $second = $second + 1
            }
            $first = $first + 1
        }
        $hole = $hole + 1
    }
    { name: "hole${n.to_str()}", num_vars: (n * (n + 1)).to_u64_wrap(), clauses: $clauses }
}

# A clause added to the circuit: none when a literal is the constant true, the constant false
# left out, and an empty clause written as sat.c writes it, two that contradict.
with_clause : Circuit, List(I64) -> Circuit
with_clause = |circuit, literals| {
    if literals.contains(sat_true) {
        circuit
    } else {
        kept = literals.keep_if(|x| x != sat_false)
        if kept.is_empty() {
            { ..circuit, clauses: circuit.clauses.append([1]).append([-1]) }
        } else {
            { ..circuit, clauses: circuit.clauses.append(kept) }
        }
    }
}

gate_key : I64, I64, I64 -> I64
gate_key = |kind, a, b| (kind * 2097152 + (a + 1048576)) * 2097152 + (b + 1048576)

# A gate's output: the one made before for the same kind and inputs, else a new Tseitin variable
# and its three clauses.
with_gate : Circuit, I64, I64, I64 -> (Circuit, I64)
with_gate = |circuit, kind, x, y| {
    a = if x < y { x } else { y }
    b = if x < y { y } else { x }
    key = gate_key(kind, a, b)
    match circuit.gates.get(key) {
        Ok(found) => (circuit, found)
        Err(_) => {
            out = circuit.num_vars + 1
            if out >= 1048576 {
                crash "plus_sat: too many variables for gate_key"
            } else {
                made = { ..circuit, num_vars: out, gates: circuit.gates.insert(key, out) }
                if kind == gate_and {
                    first = with_clause(made, [out.negate(), a])
                    second = with_clause(first, [out.negate(), b])
                    (with_clause(second, [out, a.negate(), b.negate()]), out)
                } else {
                    first = with_clause(made, [out, a.negate()])
                    second = with_clause(first, [out, b.negate()])
                    (with_clause(second, [out.negate(), a, b]), out)
                }
            }
        }
    }
}

with_and : Circuit, I64, I64 -> (Circuit, I64)
with_and = |circuit, x, y| {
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
        with_gate(circuit, gate_and, x, y)
    }
}

with_or : Circuit, I64, I64 -> (Circuit, I64)
with_or = |circuit, x, y| {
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
        with_gate(circuit, gate_or, x, y)
    }
}

with_xor : Circuit, I64, I64 -> (Circuit, I64)
with_xor = |circuit, x, y| {
    (with_left, left) = with_and(circuit, x, y.negate())
    (with_right, right) = with_and(with_left, x.negate(), y)
    with_or(with_right, left, right)
}

# `in1` when `s` is true, else `in0`.
with_mux2 : Circuit, I64, I64, I64 -> (Circuit, I64)
with_mux2 = |circuit, s, in0, in1| {
    (with_left, left) = with_and(circuit, in0, s.negate())
    (with_right, right) = with_and(with_left, in1, s)
    with_or(with_right, left, right)
}

## The four values an op (h, l) chooses among: half 0, zero 1, decr 2, mod2 3.
Choices : { half : I64, zero : I64, decr : I64, mod2 : I64 }

with_mux4 : Circuit, I64, I64, Choices -> (Circuit, I64)
with_mux4 = |circuit, h, l, choices| {
    (with_low, low) = with_mux2(circuit, l, choices.half, choices.zero)
    (with_high, high) = with_mux2(with_low, l, choices.decr, choices.mod2)
    with_mux2(with_high, h, low, high)
}

# plus_sat.c's Nibble++ step on a 4-bit AX, for the line whose bits are `h` and `l`.
with_step : Circuit, Machine, I64, I64 -> (Circuit, Machine)
with_step = |circuit, machine, h, l| {
    a = machine.ax
    (c1, low_any) = with_or(circuit, literal_at(a, 0), literal_at(a, 1))
    (c2, high_any) = with_or(c1, literal_at(a, 2), literal_at(a, 3))
    (c3, any_bit) = with_or(c2, low_any, high_any)
    is_zero = any_bit.negate()
    live = machine.halted.negate()
    (c4, op_zero) = with_and(c3, h.negate(), l)
    (c5, op_stops) = with_xor(c4, h, l)
    (c6, live_zero) = with_and(c5, live, op_zero)
    (c7, accepts_now) = with_and(c6, live_zero, is_zero)
    (c8, live_stops) = with_and(c7, live, op_stops)
    (c9, halts_now) = with_and(c8, live_stops, is_zero)
    var $circuit = c9
    var $decr = []
    var $borrow = sat_true
    var $bit = 0
    while $bit < ax_bits {
        (with_bit, decremented) = with_xor($circuit, literal_at(a, $bit), $borrow)
        (with_borrow, borrow) = with_and(with_bit, $borrow, literal_at(a, $bit).negate())
        $circuit = with_borrow
        $decr = $decr.append(decremented)
        $borrow = borrow
        $bit = $bit + 1
    }
    var $ax = []
    var $place = 0
    while $place < ax_bits {
        half = if $place + 1 < ax_bits { literal_at(a, $place + 1) } else { sat_false }
        mod2 = if $place == 0 { literal_at(a, 0) } else { sat_false }
        choices = { half, zero: literal_at(a, $place), decr: literal_at($decr, $place), mod2 }
        (with_bit, chosen) = with_mux4($circuit, h, l, choices)
        $circuit = with_bit
        $ax = $ax.append(chosen)
        $place = $place + 1
    }
    (with_accepted, accepted) = with_or($circuit, machine.accepted, accepts_now)
    (with_halted, halted) = with_or(with_accepted, machine.halted, halts_now)
    (with_halted, { ax: $ax, halted, accepted })
}

# plus_sat_search: a k-line program (line i's bits variables 2i - 1 and 2i) that decides
# `language` (bit n for input n), one run for each of the 16 inputs.
plus_search : U64, I64 -> Instance
plus_search = |language, k| {
    var $circuit = { num_vars: if k > 0 { 2 * k } else { 1 }, clauses: [], gates: Dict.empty() }
    var $outs = []
    var $input = 0
    while $input < 16 {
        var $ax = []
        var $bit = 0
        while $bit < ax_bits {
            set = $input.shr_wrap($bit.to_u8_wrap()).bitwise_and(1) == 1
            $ax = $ax.append(if set { sat_true } else { sat_false })
            $bit = $bit + 1
        }
        var $machine = { ax: $ax, halted: sat_false, accepted: sat_false }
        var $line = 1
        while $line <= k {
            (stepped, next) = with_step($circuit, $machine, 2 * $line - 1, 2 * $line)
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
        $circuit = with_clause($circuit, [if accepts { out } else { out.negate() }])
        $answer = $answer + 1
    }
    { name: "plus${language.to_str()}-${k.to_str()}", num_vars: $circuit.num_vars.to_u64_wrap(), clauses: $circuit.clauses }
}

# Each workload's instances, made in sat.js's order.
workload_instances : Str -> List(Instance)
workload_instances = |workload| match workload {
    "tiny" => [hole(4), plus_search(11, 5), plus_search(11, 6)]
    "small" => [hole(5), hole(7), plus_search(11, 5), plus_search(11, 6), plus_search(47, 9)]
    "medium" => [hole(7), plus_search(47, 9), plus_search(191, 13), plus_search(191, 14)]
    "race" => [hole(8), plus_search(191, 13), plus_search(191, 14), plus_search(49151, 27), plus_search(49151, 28)]
    _ => crash "no workload named ${workload}: tiny, small, medium or race"
}

# rocsat's Dimacs.parse encoding: 2 * (var - 1), plus 1 when negative.
encoded : Instance -> Dimacs.Cnf
encoded = |instance| {
    clauses = instance.clauses.map(|clause| clause.map(|x| if x > 0 { (2 * (x - 1)).to_u32_wrap() } else { (2 * (x.negate() - 1) + 1).to_u32_wrap() }))
    { num_vars: instance.num_vars, clauses }
}

# One solve of the instance by rocsat, as sat.js's `solved` prints it.
solved_line : Instance -> Str
solved_line = |instance| {
    cnf = encoded(instance)
    (st, result) = match Rocsat.solve(Rocsat.from_cnf(cnf, Bool.False), []) {
        Ok(answer) => answer
        Err(_) => crash "rocsat refused ${instance.name}"
    }
    counts = st.engine.stats
    (verdict, check) = match result {
        Sat =>
            match Model.satisfies(Rocsat.model(st), cnf) {
                Ok({}) => ("SAT", ", model checked")
                Err(_) => ("SAT", ", MODEL WRONG")
            }
        Unsat => ("UNSAT", "")
    }
    "${instance.name}: ${verdict}, conflicts ${counts.conflicts.to_str()}, decisions ${counts.decisions.to_str()}, propagations ${counts.propagations.to_str()}${check}"
}

rounds_given : Str -> U64
rounds_given = |word| match U64.from_str(word) {
    Ok(rounds) => rounds
    Err(_) => crash "usage: SatTwin <workload> <rounds>, the rounds a whole number"
}

# The instances as sat.js's "dimacs" mode prints them, so x86/satrace.shale can hold the two
# generators to the same clauses, byte for byte.
dimacs_text : List(Instance) -> Str
dimacs_text = |made| {
    var $text = ""
    for instance in made {
        $text = $text.concat("c instance ${instance.name}\np cnf ${instance.num_vars.to_str()} ${instance.clauses.len().to_str()}\n")
        for clause in instance.clauses {
            words = clause.map(|x| x.to_str()).append("0")
            $text = $text.concat(Str.join_with(words, " ")).concat("\n")
        }
    }
    $text
}

main! : List(OsStr) => Try({}, _)
main! = |args| {
    (workload, mode) = match args.drop_first(1).map(OsStr.display) {
        [word, given] => (word, given)
        _ => crash "usage: SatTwin <workload> <rounds>, or SatTwin <workload> dimacs"
    }
    made = workload_instances(workload)
    if mode == "dimacs" {
        return Stdout.write!(dimacs_text(made))
    }
    rounds = rounds_given(mode)
    var $first = []
    var $round = 1
    while $round <= rounds {
        var $place = 0
        for instance in made {
            line = solved_line(instance)
            if $round == 1 {
                Stdout.line!(line)?
                $first = $first.append(line)
            } else if $first.get($place) != Ok(line) {
                crash "round ${$round.to_str()} of ${instance.name} printed ${line}"
            }
            $place = $place + 1
        }
        $round = $round + 1
    }
    Stdout.line!("${rounds.to_str()} rounds of ${made.len().to_str()} instances")
}
