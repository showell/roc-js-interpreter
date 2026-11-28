## This module holds the first static check of a `cost` claim, judged once
## the program is read and before any of it runs. kava/cost.shale's
## measurement stays the second opinion, and the only one for the claims
## this check leaves alone.
##
## **THE RULE, DELIBERATELY SIMPLE:** in a function whose claim is O(n) or
## O(1), a call of a builtin whose table cost (KavaCost.builtins) is its
## receiver's length is refused when it sits inside a loop of that function,
## any loop, which is taken to run n times; a receiver that is visibly of a
## constant size, a string or an array written out in place, is let be.
## Claims of O(log n), O(n log n) and O(n^2) aren't checked statically yet,
## nor what a called function does.
import js.Lexer
import KavaCost
import KavaState

KavaCostCheck :: [].{

	## Nothing, or a fault at the first call that breaks the rule, naming
	## the loop's line, the call's line and builtin, and the claim.
	claims_held : KavaState.State -> Try({}, Lexer.Fault)
	claims_held = |reader| {
		for costed in reader.cost_claims {
			claim = costed.claim.claim
			match costed.body {
				Framed(body) if claim == "n" or claim == "1" => {
					KavaCostCheck.body_held(reader, { body: body, claim: claim })?
				}
				_ => {}
			}
		}
		Ok({})
	}

	## Nothing, or a fault at the first call in the body, between its bytes
	## `open` and `close`, that walks its receiver inside one of its loops.
	body_held : KavaState.State,
	{
		body : { open : U64, close : U64 },
		claim : Str,
	} -> Try({}, Lexer.Fault)
	body_held = |reader, costed| {
		is_inside = |index| {
			here = KavaState.token_at(reader, index)
			here.start >= costed.body.open and here.end <= costed.body.close
		}
		is_walk = |site| match site.kind {
			Called(method) => is_inside(site.index) and KavaCostCheck.walks_receiver(method)
			_ => False
		}
		for site in reader.sites.keep_if(is_walk) {
			match site.kind {
				Called(method) => {
					index = site.index
					is_around = |loop| loop.first <= index and index < loop.past
					holds = |loop| is_inside(loop.first) and is_around(loop)
					# A loop is recorded once its body is read, so the innermost
					# comes first.
					match reader.loop_bodies.keep_if(holds).first() {
						Ok(loop) if !KavaCostCheck.is_constant_size(reader, index) => {
							return Err(
								KavaCostCheck.cliff(
									reader,
									{
										index: index,
										method: method,
										loop_line: loop.line,
										claim: costed.claim,
									},
								),
							)
						}
						_ => {}
					}
				}
				_ => {}
			}
		}
		Ok({})
	}

	## Whether the cost table charges a method its receiver's length.
	walks_receiver : Str -> Bool
	walks_receiver = |method| KavaCost.builtins.any(
		|builtin| builtin.method == method and KavaCostCheck.measures_receiver(builtin.measure),
	)

	measures_receiver : KavaCost.Measure -> Bool
	measures_receiver = |measure| match measure {
		ReceiverLength => True
		ReceiverAndArgumentLengths => True
		ReceiverAndArgumentCount => True
		ResultLength => False
		One => False
	}

	## Whether the receiver of the method named at `index` (after its `.`)
	## is a string or an array written out in place, with no spread.
	is_constant_size : KavaState.State, U64 -> Bool
	is_constant_size = |reader, index| {
		receiver_end = index.minus_saturated(2)
		match KavaState.token_at(reader, receiver_end).kind {
			Text(_) => True
			TemplateWhole(_) => True
			Punct("]") => KavaCostCheck.is_array_literal(reader, receiver_end)
			_ => False
		}
	}

	## Whether the `]` at `close` ends an array written out in place, not an
	## index (`xs[i]`), with no spread inside it.
	is_array_literal : KavaState.State, U64 -> Bool
	is_array_literal = |reader, close| {
		open = KavaCostCheck.opening_of(reader, close)
		var $at = open
		while $at < close {
			if KavaState.token_at(reader, $at).kind == Punct("...") {
				return False
			}
			$at = $at + 1
		}
		if open == 0 {
			True
		} else {
			match KavaState.token_at(reader, open - 1).kind {
				Punct(")") => False
				Punct("]") => False
				Punct(_) => True
				Name(word) => ["return", "of", "in", "typeof", "case"].contains(word)
				_ => False
			}
		}
	}

	## The index of the bracket that opens the one that closes at `close`.
	opening_of : KavaState.State, U64 -> U64
	opening_of = |reader, close| {
		var $depth = 0
		var $at = close
		var $done = False
		while !$done {
			$depth = match KavaState.token_at(reader, $at).kind {
				Punct(")") => $depth + 1
				Punct("]") => $depth + 1
				Punct("}") => $depth + 1
				TemplateTail(_) => $depth + 1
				Punct("(") => $depth.minus_saturated(1)
				Punct("[") => $depth.minus_saturated(1)
				Punct("{") => $depth.minus_saturated(1)
				TemplateHead(_) => $depth.minus_saturated(1)
				_ => $depth
			}
			if $depth == 0 or $at == 0 {
				$done = True
			} else {
				$at = $at - 1
			}
		}
		$at
	}

	## The fault at a call that walks its receiver inside a loop.
	cliff : KavaState.State,
	{
		index : U64,
		method : Str,
		loop_line : U64,
		claim : Str,
	} -> Lexer.Fault
	cliff = |reader, found| {
		call = KavaState.token_at(reader, found.index)
		receiver_at = found.index.minus_saturated(2)
		before_receiver = KavaState.token_at(reader, receiver_at.minus_saturated(1)).kind
		is_chained = before_receiver == Punct(".") or before_receiver == Punct("?.")
		(named, walked) = match KavaState.token_at(reader, receiver_at).kind {
			Name(receiver) if !is_chained => {
				spelled = KavaState.one_line(reader, { first: receiver_at, past: found.index + 1 })
				("`${spelled}`", "O(${receiver}.length)")
			}
			_ => ("`${found.method}`", "O(the length of its receiver)")
		}
		runs = "the loop at line ${found.loop_line.to_str()} runs n times"
		each = "${named} at line ${call.line.to_str()} costs ${walked} each time"
		declared = "so the loop can be O(n^2), not the declared O(${found.claim})"
		{
			why: "cost: ${runs} and ${each}, ${declared}",
			line: call.line,
			column: call.column,
		}
	}

	expect KavaCostCheck.walks_receiver("includes") and KavaCostCheck.walks_receiver("splice")

	expect !KavaCostCheck.walks_receiver("has") and !KavaCostCheck.walks_receiver("slice")

	expect !KavaCostCheck.walks_receiver("push")
}
