## This module holds what a way through the program knows for the ownership
## rules (KavaOwnership.roc): each variable's state on a path, two ways
## joined where they meet, a loop's head settled and a `catch`'s start.
import js.Lexer
import KavaOwnershipTypes

KavaOwnershipPaths :: [].{

	status_join : KavaOwnershipTypes.Status, KavaOwnershipTypes.Status -> KavaOwnershipTypes.Status
	status_join = |one, other| match (one, other) {
		(Live, Live) => Live
		(Spent(line), Spent(_)) => Spent(line)
		(MaybeSpent(line), _) => MaybeSpent(line)
		(_, MaybeSpent(line)) => MaybeSpent(line)
		(Spent(line), Live) => MaybeSpent(line)
		(Live, Spent(line)) => MaybeSpent(line)
	}

	## Two ways met: each variable spent on both is spent, and one spent on
	## one of them only is maybe spent.
	join : KavaOwnershipTypes.Path, KavaOwnershipTypes.Path -> KavaOwnershipTypes.Path
	join = |one, other| {
		var $variables = []
		for mine in one {
			status = match other.find_first(|theirs| theirs.variable == mine.variable) {
				Ok(theirs) => KavaOwnershipPaths.status_join(mine.status, theirs.status)
				Err(NotFound) => KavaOwnershipPaths.status_join(mine.status, Live)
			}
			$variables = $variables.append({ ..mine, status: status })
		}
		for theirs in other {
			if !one.any(|mine| mine.variable == theirs.variable) {
				status = KavaOwnershipPaths.status_join(Live, theirs.status)
				$variables = $variables.append({ ..theirs, status: status })
			}
		}
		$variables
	}

	join_all : KavaOwnershipTypes.Path, List(KavaOwnershipTypes.Path) -> KavaOwnershipTypes.Path
	join_all = |first, others| {
		var $path = first
		for other in others {
			$path = KavaOwnershipPaths.join($path, other)
		}
		$path
	}

	## The paths joined, or `Ends` when there are none.
	join_falls : List(KavaOwnershipTypes.Path) -> [Falls(KavaOwnershipTypes.Path), Ends]
	join_falls = |paths| match paths.first() {
		Ok(first) => Falls(KavaOwnershipPaths.join_all(first, paths.drop_first(1)))
		Err(ListWasEmpty) => Ends
	}

	is_same : KavaOwnershipTypes.Path, KavaOwnershipTypes.Path -> Bool
	is_same = |one, other| {
		is_in_other = |mine| other.any(
			|theirs| theirs.variable == mine.variable and theirs.status == mine.status,
		)
		one.len() == other.len() and one.all(is_in_other)
	}

	## The path without the variables of the scope numbered `serial`, which
	## it has left.
	prune : KavaOwnershipTypes.Path, U64 -> KavaOwnershipTypes.Path
	prune = |path, serial| path.drop_if(|tracked| tracked.variable.scope == serial)

	prune_out : KavaOwnershipTypes.Out, U64 -> KavaOwnershipTypes.Out
	prune_out = |out, serial| {
		falls: match out.falls {
			Falls(path) => Falls(KavaOwnershipPaths.prune(path, serial))
			Ends => Ends
		},
		jumps: out.jumps.map(|jump| { ..jump, path: KavaOwnershipPaths.prune(jump.path, serial) }),
		gathered: out.gathered,
	}

	falling : KavaOwnershipTypes.Flow -> KavaOwnershipTypes.Out
	falling = |flow| {
		falls: Falls(flow.path),
		jumps: [],
		gathered: flow.gathered,
	}

	## The flow a statement after `out` starts from, when one falls there,
	## standing where `walk` stands.
	next_flow : KavaOwnershipTypes.Out,
	KavaOwnershipTypes.Walk -> [
		Reached(KavaOwnershipTypes.Flow),
		Unreached,
	]
	next_flow = |out, walk| match out.falls {
		Falls(path) => Reached({
			path: path,
			gathered: out.gathered,
			walk: walk,
		})
		Ends => Unreached
	}

	tracked_of : KavaOwnershipTypes.Path,
	KavaOwnershipTypes.Variable -> Try(
		KavaOwnershipTypes.Tracked,
		[NotFound],
	)
	tracked_of = |path, variable| path.find_first(|tracked| tracked.variable == variable)

	with_tracked : KavaOwnershipTypes.Path, KavaOwnershipTypes.Tracked -> KavaOwnershipTypes.Path
	with_tracked = |
		path,
		tracked,
	| path.drop_if(|other| other.variable == tracked.variable).append(tracked)

	## The flow with the variable spent at `line`, on its path and among
	## those spent anywhere.
	spend : KavaOwnershipTypes.Flow,
	{
		tracked : KavaOwnershipTypes.Tracked,
		line : U64,
	} -> KavaOwnershipTypes.Flow
	spend = |flow, { tracked, line }| {
		spent = { ..tracked, status: Spent(line) }
		gathered = flow.gathered
		{
			..flow,
			path: KavaOwnershipPaths.with_tracked(flow.path, spent),
			gathered: { ..gathered, spent: gathered.spent.append(spent) },
		}
	}

	## The path with the variable live again: given a new value.
	renew : KavaOwnershipTypes.Path, KavaOwnershipTypes.Variable -> KavaOwnershipTypes.Path
	renew = |path, variable| match KavaOwnershipPaths.tracked_of(path, variable) {
		Ok(tracked) => KavaOwnershipPaths.with_tracked(path, { ..tracked, status: Live })
		Err(NotFound) => path
	}

	with_path : KavaOwnershipTypes.Flow, KavaOwnershipTypes.Path -> KavaOwnershipTypes.Flow
	with_path = |flow, path| { ..flow, path: path }

	## Two ways an expression may take, joined.
	either : KavaOwnershipTypes.Flow, KavaOwnershipTypes.Flow -> KavaOwnershipTypes.Flow
	either = |one, other| { ..other, path: KavaOwnershipPaths.join(one.path, other.path) }

	falls_paths : KavaOwnershipTypes.Out -> List(KavaOwnershipTypes.Path)
	falls_paths = |out| match out.falls {
		Falls(path) => [path]
		Ends => []
	}

	## Whether a jump is a loop's own: unlabelled, or to one of its labels.
	is_loop_jump : List(U64), KavaOwnershipTypes.Jump -> Bool
	is_loop_jump = |labels, jump| match jump.label {
		Unlabelled => True
		Named(label) => labels.contains(label)
	}

	## The paths of a loop's own continues among `jumps`.
	continue_paths : List(U64), List(KavaOwnershipTypes.Jump) -> List(KavaOwnershipTypes.Path)
	continue_paths = |labels, jumps| {
		is_mine = |jump| jump.kind == Continues and KavaOwnershipPaths.is_loop_jump(labels, jump)
		jumps.keep_if(is_mine).map(|jump| jump.path)
	}

	## The jumps but a loop's own continues.
	jumps_kept : List(U64), List(KavaOwnershipTypes.Jump) -> List(KavaOwnershipTypes.Jump)
	jumps_kept = |labels, jumps| {
		is_mine = |jump| jump.kind == Continues and KavaOwnershipPaths.is_loop_jump(labels, jump)
		jumps.drop_if(is_mine)
	}

	## A loop, its head's path settled: `pass` walks one pass from the head to
	## the head again, from `entry`.
	loop_out : {
		entry_flow : KavaOwnershipTypes.Flow,
		labels : List(U64),
		pass : KavaOwnershipTypes.Flow -> Try(KavaOwnershipTypes.Pass, Lexer.Fault),
	} -> Try(KavaOwnershipTypes.Out, Lexer.Fault)
	loop_out = |{ entry_flow, labels, pass }| {
		entry = entry_flow
		var $head = entry.path
		var $gathered = entry.gathered
		var $rounds = 0
		# Each pass walks the same body, so it meets the same moves and takes:
		# a pass after the first starts from the lists as they were at entry,
		# or each would be gathered once a pass and its edits overlap. (An
		# append is kept once by KavaOwnershipNames.with_append.)
		moves_before = entry.gathered.moves.len()
		takes_before = entry.gathered.takes.len()
		take_calls_before = entry.gathered.take_calls.len()
		while $rounds < 16 {
			from = $gathered
			restarted = {
				..from,
				moves: from.moves.take_first(moves_before),
				takes: from.takes.take_first(takes_before),
				take_calls: from.take_calls.take_first(take_calls_before),
			}
			walked = pass({ ..entry, path: $head, gathered: restarted })?
			$gathered = walked.out.gathered
			continues = KavaOwnershipPaths.continue_paths(labels, walked.out.jumps)
			next = KavaOwnershipPaths.join_all(
				entry.path,
				List.concat(walked.back_paths, continues),
			)
			if KavaOwnershipPaths.is_same(next, $head) {
				is_break = |jump| jump.kind == Breaks and KavaOwnershipPaths.is_loop_jump(
					labels,
					jump,
				)
				breaks = walked.out.jumps.keep_if(is_break).map(|jump| jump.path)
				outer = walked.out.jumps.drop_if(
					|jump| KavaOwnershipPaths.is_loop_jump(labels, jump),
				)
				leaving = List.concat(walked.leaving_paths, breaks)
				return Ok({
					falls: KavaOwnershipPaths.join_falls(leaving),
					jumps: outer,
					gathered: $gathered,
				})
			}
			$head = next
			$rounds = $rounds + 1
		}
		rises = "KavaOwnershipPaths.loop_out: a head settles, as a state only rises"
		crash rises
	}

	## Where a `catch` starts: any way out of its block, and anything spent in
	## the block maybe spent, since a throw may come from anywhere in it.
	caught_path : {
		tried : KavaOwnershipTypes.Out,
		flow : KavaOwnershipTypes.Flow,
	} -> KavaOwnershipTypes.Path
	caught_path = |{ tried, flow }| {
		ways_out = KavaOwnershipPaths.falls_paths(tried).concat(tried.jumps.map(|jump| jump.path))
		var $path = KavaOwnershipPaths.join_all(flow.path, ways_out)
		for spent in tried.gathered.spent.drop_first(flow.gathered.spent.len()) {
			line = match spent.status {
				Spent(at) => at
				MaybeSpent(at) => at
				Live => crash "KavaOwnershipPaths.caught_path: a variable spent is spent"
			}
			if flow.walk.scopes.contains(spent.variable.scope) {
				$path = KavaOwnershipPaths.with_tracked(
					$path,
					{ ..spent, status: MaybeSpent(line) },
				)
			}
		}
		$path
	}
}
