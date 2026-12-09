## This module holds a program's flow for the static cost check
## (KavaCostCheck.roc): its tables made in one pass over the bindings
## (`flow_of`): each variable's writes and readers, the numeric and typed
## names, the top level, the functions' scopes; and the facts read from
## them: which values are numbers, and which callee a span's family can't
## capture (`is_beyond_capture`).

import js.Ast
import KavaBindings
import KavaLengths
import KavaState
import KavaCostTypes

KavaCostFlow :: [].{

	## The flow of a program, its tables made in one pass over the bindings.
	flow_of : KavaState.State, KavaBindings.Bindings -> KavaCostTypes.ProgramFlow
	flow_of = |reader, bindings| {
		var $function_serials = Set.empty()
		for scope in bindings.functions {
			$function_serials = $function_serials.insert(scope.serial)
		}
		function_serials = $function_serials
		# Whether a scope lies inside a function, read up its parents.
		is_in_function = |serial| {
			var $at = serial
			var $inside = False
			var $steps = 0
			while $at != 0 and !$inside and $steps <= bindings.parents.len() {
				$inside = function_serials.contains($at)
				parented = "KavaCostFlow.flow_of: every scope but the program's has a parent"
				$at = bindings.parents.get($at) ?? crash parented
				$steps = $steps + 1
			}
			$inside
		}
		lengths = KavaLengths.of(reader, bindings)
		var $writes = Dict.empty()
		var $readers = Dict.empty()
		var $top_level = Set.empty()
		for entry in bindings.facts.to_list() {
			key = KavaBindings.key_of(entry.0)
			if !is_in_function(entry.0.scope) {
				$top_level = $top_level.insert(key)
			}
			var $own = []
			for write in entry.1.writes {
				reads = KavaBindings.reads_of(write).map(
					|at| KavaCostFlow.place_key(bindings.at.get(at) ?? Free("")),
				)
				$own = $own.append({ assigned: write.assigned, reads })
				for read in reads {
					$readers = $readers.insert(read, ($readers.get(read) ?? []).append(key))
				}
			}
			$writes = $writes.insert(key, $own)
		}
		var $typed = Set.empty()
		for typed in reader.typed_names {
			is_container = match typed.shape {
				Items(_) => True
				Text => True
				Keyed(_, _) => True
				Members(_) => True
				_ => False
			}
			if is_container {
				named = KavaState.token_at(reader, typed.index)
				placed = { line: named.line, column: named.column }
				match bindings.at.get(placed) ?? Free("") {
					Bound(variable) => {
						$typed = $typed.insert(KavaBindings.key_of(variable))
					}
					Free(_) => {}
				}
			}
		}
		var $scopes = Dict.empty()
		var $top_functions = Set.empty()
		for scope in bindings.functions {
			name = scope.name
			parented = "KavaCostFlow.flow_of: a function's scope has a parent"
			outer = bindings.parents.get(scope.serial) ?? crash parented
			$scopes = $scopes.insert(name, ($scopes.get(name) ?? []).append(scope))
			if !is_in_function(outer) {
				$top_functions = $top_functions.insert(name)
			}
		}
		# A name declared twice anywhere (nested and top-level, or twice)
		# is looked up by name below, so a call of it fails closed.
		var $named = Set.empty()
		var $twice = Set.empty()
		for entry in bindings.declarations.to_list() {
			if $named.contains(entry.1) {
				$twice = $twice.insert(entry.1)
			}
			$named = $named.insert(entry.1)
		}
		twice = $twice
		var $functions = Set.empty()
		for entry in bindings.declarations.to_list() {
			is_unique = !twice.contains(entry.1)
			if is_unique and KavaBindings.is_declared_function(bindings, entry.0) {
				$functions = $functions.insert(KavaBindings.key_of(entry.0))
			}
		}
		var $spans = Dict.empty()
		for declared in reader.functions {
			var $at = declared.first
			while $at > 0 and KavaState.token_at(reader, $at).kind != Name("function") {
				$at = $at - 1
			}
			span = { first: $at, past: declared.past }
			$spans = $spans.insert(declared.name, ($spans.get(declared.name) ?? []).append(span))
		}
		{
			writes: $writes,
			readers: $readers,
			numeric: numeric_of(lengths),
			top_level: $top_level,
			typed: $typed,
			lengths,
			scopes: $scopes,
			spans: $spans,
			top_functions: $top_functions,
			functions: $functions,
			keeps: Dict.empty(),
			holds: Dict.empty(),
		}
	}

	## Whether a function reached by a call is one a span's family can't be
	## captured by: a top-level function, when the family holds no top-level
	## name.
	is_beyond_capture : KavaCostTypes.Judging, { callee : Str, family : Set(Str) } -> Bool
	is_beyond_capture = |judging, { callee, family }| {
		is_top = judging.flow.top_functions.contains(callee)
		# A top-level variable or a free name, which any function may reach.
		is_shared = |key| key.starts_with("free ") or judging.flow.top_level.contains(key)
		is_top and !family.to_list().any(is_shared)
	}

	## A place's key: its variable's, or a free name's.
	place_key : KavaBindings.NamePlace -> Str
	place_key = |place| match place {
		Bound(variable) => KavaBindings.key_of(variable)
		Free(free) => "free ${free}"
	}

	## Whether a value is a number: a number written out, an array's or a
	## string's length (KavaLengths), a sum of numbers, any other arithmetic,
	## or a local that holds one (the flow's `numeric`); never a string.
	is_number_value : KavaCostTypes.ProgramFlow, Ast.Expression -> Bool
	is_number_value = |flow, given| match number_reads(flow.lengths, given) {
		Number(read) => read.all(|variable| flow.numeric.contains(KavaBindings.key_of(variable)))
		NotNumber => False
	}
}

## What a value is as a number, read without following a name: a number
## when each variable it reads holds one (`Number`, those variables), or
## none whatever they hold.
NumberRead : [Number(List(KavaBindings.Variable)), NotNumber]

number_reads : KavaLengths.Lengths, Ast.Expression -> NumberRead
number_reads = |lengths, given| match given {
	Number(_, _) => Number([])
	Member(_, _, _) if KavaLengths.is_length(lengths, given) => Number([])
	Unary(Negate, operand, _) => number_reads(lengths, operand)
	Binary(Add, left_side, right_side, _) => {
		match (number_reads(lengths, left_side), number_reads(lengths, right_side)) {
			(Number(left_read), Number(right_read)) => Number(left_read.concat(right_read))
			_ => NotNumber
		}
	}
	Binary(_, _, _, _) => Number([])
	Name(name, _, at) => match KavaBindings.place_at(lengths.bindings, { at, name }) {
		Bound(variable) => Number([variable])
		Free(_) => NotNumber
	}
	_ => NotNumber
}

## The keys of the variables that hold a number, worked out once for the
## program: a variable is given a value, and each value it is given
## plainly is a number (`number_reads`), each variable that value reads
## holding one too; never a string, whose growing costs its length. A
## variable fails when one of its values is no number or it is given
## none, and so does every variable whose value reads one that fails,
## each told once, through `readers`. A cycle of reads with no failure
## on it holds numbers (`n = n + 1`).
numeric_of : KavaLengths.Lengths -> Set(Str)
numeric_of = |lengths| {
	bindings = lengths.bindings
	var $readers = Dict.empty()
	var $failed = []
	for (variable, facts) in bindings.facts.to_list() {
		var $is_number = False
		var $fails = False
		for write in facts.writes {
			match write.assigned {
				Given(value) => {
					$is_number = True
					match number_reads(lengths, value) {
						Number(read) => {
							for source in read {
								if bindings.facts.contains(source) {
									$readers = $readers.insert(
										source,
										($readers.get(source) ?? []).append(variable),
									)
								} else {
									$fails = True
								}
							}
						}
						NotNumber => {
							$fails = True
						}
					}
				}
				Mixed(_, _) => {}
				Counted(_, _, _) => {}
				ItemOf(_) => {}
			}
		}
		if $fails or !$is_number {
			$failed = $failed.append(variable)
		}
	}
	readers = $readers
	var $not_number = Set.from_list($failed)
	var $told = $failed
	while !$told.is_empty() {
		var $next = []
		for told in $told {
			for reader in readers.get(told) ?? [] {
				if !$not_number.contains(reader) {
					$not_number = $not_number.insert(reader)
					$next = $next.append(reader)
				}
			}
		}
		$told = $next
	}
	not_number = $not_number
	var $numeric = Set.empty()
	for (variable, _) in bindings.facts.to_list() {
		if !not_number.contains(variable) {
			$numeric = $numeric.insert(KavaBindings.key_of(variable))
		}
	}
	$numeric
}
