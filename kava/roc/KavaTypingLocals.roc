## This module holds the type rules' (KavaTyping.roc) untyped local: its
## initializer's type, fixed where it is declared, every later write held to
## it, and a typed value kept in an untyped place refused.
import KavaClasses
import KavaTypes
import KavaTypingReasons
import KavaTypingShapes
import KavaTypingSweep
import KavaTypingSyntax
import KavaTypingTypes
import js.Ast
import js.Lexer

KavaTypingLocals :: [].{

	## A write's value, typed for a local that starts as an integer literal:
	## a read of the local there is the literal it holds, and a typed number
	## given to it is refused, since the local has no type to hold it to.
	literal_written : KavaTypingSweep.Sweep,
	{
		variable : KavaTypingTypes.Variable,
		name : Str,
		text : Str,
		at : Ast.Where,
		typed : KavaTypingSweep.Sweep -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known),
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	literal_written = |walk, { variable, name, text, at, typed }| {
		(after, known) = typed({ ..walk, literal_target: Target(variable) })
		written = { ..after, literal_target: walk.literal_target }
		given = match known {
			Declared(scalar) if KavaTypingShapes.is_numeric(scalar) => Ok(scalar)
			Plain(scalar) if KavaTypingShapes.is_numeric(scalar) => Ok(scalar)
			_ => Err(NoNumber)
		}
		match (given, written.literal_given.get(variable)) {
			(Ok(scalar), Err(KeyNotFound)) => {
				first = {
					name,
					text,
					at,
					first: scalar,
					widest: Meets(scalar),
				}
				(
					{
						..written,
						literal_given: written.literal_given.insert(variable, first),
						faults: written.faults.append(Given(variable)),
					},
					known,
				)
			}
			(Ok(scalar), Ok(before)) => {
				widest = match before.widest {
					Meets(wide) =>
						match KavaTypingShapes.meeting_type(wide, scalar) {
							Ok(met) => Meets(met)
							Err(Apart) => Apart(wide, scalar)
						}
					Apart(one, other) => Apart(one, other)
				}
				more = { ..before, widest }
				({ ..written, literal_given: written.literal_given.insert(variable, more) }, known)
			}
			(Err(NoNumber), _) => (written, known)
		}
	}

	## The refusal of the typed numbers given to a local that starts as an
	## integer literal, placed at the first: the fix names the type they all
	## meet in, or, when two meet in none, a local of its own for one.
	literal_fault : KavaTypingTypes.LiteralGiven -> Lexer.Fault
	literal_fault = |given| {
		name = given.name
		starts = "`${name}` starts as an integer literal, which gives it no type"
		first = KavaTypingShapes.articled_name(given.first)
		fix = match given.widest {
			Meets(met) => {
				named = KavaTypingShapes.name_of(met)
				"type `${name}` where it is declared: `let ${name}: ${named} = ...`"
			}
			Apart(one, other) => {
				one_named = KavaTypingShapes.articled_name(one)
				other_named = KavaTypingShapes.articled_name(other)
				both = "${one_named} and ${other_named}"
				"no one type holds both ${both}: write one to a typed local of its own"
			}
		}
		{
			why: "type: ${starts}, and `${given.text}` gives it ${first}: ${fix}",
			line: given.at.line,
			column: given.at.column,
		}
	}

	## A value written to a local held to its type, refused when it doesn't
	## fit. A number of another number type, and a value of no known type,
	## are refused as at any typed place, with the conversion or the fix at
	## the value's source. Any other value would need the local to have
	## another type than its declaration gave it, so the fix is a local of
	## the value's own (`own_local_why`).
	local_held : KavaTypingSweep.Sweep,
	{
		name : Str,
		variable : KavaTypingTypes.Variable,
		scalar : KavaTypes.Shape,
		known : KavaTypingTypes.Known,
		text : Str,
		# A compound write's value, `t + j` of `t += j`, which a conversion
		# wraps: `t = toI32(t + j)`.
		written_as : [Writes(Str), Itself],
		is_division : Bool,
		at : Ast.Where,
	} -> KavaTypingSweep.Sweep
	local_held = |walk, written| {
		scalar = written.scalar
		known = written.known
		# A subclass's instance fits its parent's place.
		is_subclass = match (known, scalar) {
			(Declared(Instance(child)), Instance(ancestor)) => {
				KavaClasses.descends(walk.facts.classes, { child, ancestor })
			}
			_ => False
		}
		if is_subclass or KavaTypingReasons.is_fit(known, scalar) {
			return walk
		}
		is_number = |given|
			KavaTypingShapes.is_numeric(given) and KavaTypingShapes.is_numeric(scalar)
		at_source = match known {
			Declared(given) => is_number(given)
			Plain(given) => is_number(given)
			Literal => False
			_ => True
		}
		name = written.name
		refusal = if at_source {
			# A number's conversion wraps the value a compound write writes;
			# a value of no known type is named as written.
			is_converted = match known {
				Declared(_) | Plain(_) => True
				_ => False
			}
			converted = match written.written_as {
				Writes(value) if is_converted => Writes(value)
				_ => Itself
			}
			fit_text = match converted {
				Writes(value) => value
				Itself => written.text
			}
			fitting = {
				text: fit_text,
				is_division: written.is_division,
				place: "`${name}`",
				scalar,
			}
			match (KavaTypingReasons.fit_why(known, fitting), converted) {
				(Err(why), Writes(value)) => {
					writes = "`${written.text}` writes `${value}` to `${name}`"
					Err("${writes}: ${why}")
				}
				(fitted, _) => fitted
			}
		} else {
			typed = "is ${KavaTypingShapes.name_of(scalar)}"
			owned = {
				name,
				variable: written.variable,
				typed,
				known,
				text: written.text,
			}
			Err(KavaTypingLocals.own_local_why(walk, owned))
		}
		match refusal {
			Ok({}) => walk
			Err(why) => KavaTypingSweep.with_refusal(walk, { at: written.at, why })
		}
	}

	## Why a value can't be written to a local whose declaration gave it
	## another type, `typed` saying which: the fix that always passes is a
	## local of the value's own.
	own_local_why : KavaTypingSweep.Sweep,
	{
		name : Str,
		variable : KavaTypingTypes.Variable,
		typed : Str,
		known : KavaTypingTypes.Known,
		text : Str,
	} -> Str
	own_local_why = |walk, { name, variable, typed, known, text }| {
		declared = match walk.declared_places.get(variable) {
			Ok(place) => "its declaration at line ${place.line.to_str()}"
			Err(KeyNotFound) => "its declaration"
		}
		what = match known {
			Plain(given) if KavaTypingShapes.is_changeable(given) => {
				"an array written with no type, which untyped code may change"
			}
			_ => KavaTypingReasons.description(known)
		}
		local = "`${name}` ${typed}, the type ${declared} gave it"
		"`${text}` is ${what}, and ${local}: write the value to a local of its own"
	}

	## A write of a value to an inferred array, which takes only another
	## inferred array of its type (a typed one `kept_in_local` refuses).
	inferred_written : KavaTypingSweep.Sweep,
	{
		name : Str,
		variable : KavaTypingTypes.Variable,
		shape : KavaTypes.Shape,
		known : KavaTypingTypes.Known,
		text : Str,
		at : Ast.Where,
	} -> KavaTypingSweep.Sweep
	inferred_written = |walk, written| match written.known {
		Plain(given) if given == written.shape => walk
		Declared(given) if KavaTypingShapes.is_changeable(given) => walk
		_ => {
			typed = "is an array written with no type (${KavaTypingShapes.name_of(written.shape)})"
			why = KavaTypingLocals.own_local_why(
				walk,
				{
					name: written.name,
					variable: written.variable,
					typed,
					known: written.known,
					text: written.text,
				},
			)
			KavaTypingSweep.with_refusal(walk, { at: written.at, why })
		}
	}

	## The type two values of one local agree on.
	join : KavaTypingTypes.Known, KavaTypingTypes.Known -> KavaTypingTypes.Known
	join = |one, other| match (one, other) {
		(Unassigned, _) => other
		(_, Unassigned) => one
		(Unknown(_), _) => one
		(_, Unknown(_)) => other
		(Literal, Literal) => Literal
		(Literal, Declared(scalar)) if KavaTypingShapes.is_numeric(scalar) => other
		(Declared(scalar), Literal) if KavaTypingShapes.is_numeric(scalar) => one
		(Literal, Plain(scalar)) if KavaTypingShapes.is_numeric(scalar) => other
		(Plain(scalar), Literal) if KavaTypingShapes.is_numeric(scalar) => one
		(Declared(mine), Declared(theirs)) if mine == theirs => one
		# An inferred array (a changeable `Plain`) may have reached untyped code,
		# so it never joins a typed one: the two disagree.
		(Declared(mine), Plain(theirs)) if KavaTypingShapes.is_same_scalar(mine, theirs) => one
		(Plain(mine), Declared(theirs)) if KavaTypingShapes.is_same_scalar(mine, theirs) => other
		(Plain(mine), Plain(theirs)) if mine == theirs => one
		_ => Unknown({
			subject: "",
			why: GivenBoth(
				KavaTypingReasons.description_of(one),
				KavaTypingReasons.description_of(other),
			),
		})
	}

	## A typed array or record written to a local whose declaration gave it
	## no such type is refused: the local would hide it from the rules.
	kept_in_local : KavaTypingSweep.Sweep,
	{
		variable : KavaTypingTypes.Variable,
		name : Str,
		known : KavaTypingTypes.Known,
		at : Ast.Where,
	} -> KavaTypingSweep.Sweep
	kept_in_local = |walk, { variable, name, known, at }| match known {
		Declared(shape) if KavaTypingShapes.is_changeable(shape) =>
			match KavaTypingSweep.binding_of(walk, variable) {
				Local(Declared(agreed)) if agreed == shape => walk
				binding => {
					untyped = match binding {
						Local(Plain(_)) => "is an array written with no type"
						Local(Literal) => "starts as an integer literal, which gives it no type"
						Local(Unassigned) => "is declared with no value"
						_ => "has no type of its own"
					}
					named = KavaTypingShapes.name_of(shape)
					typed_value = KavaTypingShapes.articled_name(shape)
					hidden = "would hide a typed value from the rules"
					hides = "so ${typed_value} written to it ${hidden}"
					annotated = "`let ${name}: ${named} = ...`"
					typed = "type `${name}` where it is declared"
					every = "if every value it holds is ${typed_value}"
					own = "write the value to a typed local of its own"
					fix = "${typed}, ${every} (${annotated}), or ${own}"
					why = "`${name}` ${untyped}, ${hides}: ${fix}"
					KavaTypingSweep.with_refusal(walk, { at, why })
				}
			}
		_ => walk
	}

	## A typed array or record reaching an untyped place is refused: untyped
	## code could change it in place, behind the rules' back.
	kept_typed : KavaTypingSweep.Sweep,
	{
		known : KavaTypingTypes.Known,
		text : Str,
		place : KavaTypingTypes.UntypedPlace,
		at : Ast.Where,
	} -> KavaTypingSweep.Sweep
	kept_typed = |walk, { known, text, place, at }| match known {
		Declared(shape) if KavaTypingShapes.is_changeable(shape) => {
			named = KavaTypingShapes.name_of(shape)
			fix = match place {
				ResultOf(_) => "give it the result type `${named}`"
				MethodOfLocal(_, receiver) => Str.concat(
					"type `${receiver}` where it is declared, as what it holds: ",
					"`const ${receiver}: <its type> = ...`",
				)
				FunctionValue(_) => Str.concat(
					"call the function by its own name, or keep a closure's ",
					"state in a record and pass it to named functions",
				)
				ParameterOf(_, _) | ParametersOf(_) | NoParameterThere(_) | DefaultOf(_, _) =>
					"type that parameter as `${named}`"
				ArrayLiteral | ObjectLiteral => Str.concat(
					"write it with a type: ",
					"`const written: <its type> = ...`",
				)
				JoinedWith({ other, operator: _, fix: TypeThePlace }) => Str.concat(
					"give the place the value goes to the type `${named}`, so `${other}` ",
					"takes it: `const <its name>: ${named} = ...`",
				)
				JoinedWith(
					{
						other: _,
						operator: _,
						fix: TypeTheName(name),
					},
				) =>
					"type `${name}` where it is declared: `let ${name}: ${named} = ...`"
				JoinedWith(
					{
						other: _,
						operator: _,
						fix: TypeTheParameter(name),
					},
				) =>
					"type the parameter `${name}`: `${name}: ${named}`"
				JoinedWith(
					{
						other,
						operator: _,
						fix: OtherType(theirs),
					},
				) => Str.concat(
					"`${other}` is ${theirs}, another type: keep the two apart, ",
					"each in a local of its own type",
				)
				JoinedWith({ other, operator: _, fix: TypeTheSource }) =>
					"annotate where `${other}` comes from as `${named}`"
				_ => "type that value as the type it holds, or keep `${text}` from it"
			}
			said = KavaTypingReasons.untyped_place_text(place)
			why = "`${text}` is ${named}, and ${said}, so untyped code could change it: ${fix}"
			KavaTypingSweep.with_refusal(walk, { at, why })
		}
		_ => walk
	}

	## A side of `&&`, `||`, `??` or `?:` that is a typed array, record,
	## instance, Map or Set, held where the two sides agree on no type of
	## its own: the value the operator gives would have no type, and code
	## the rules don't hold could change it through that value.
	joined_kept : KavaTypingSweep.Sweep,
	{
		side : Ast.Expression,
		known : KavaTypingTypes.Known,
		other : Ast.Expression,
		other_known : KavaTypingTypes.Known,
		joined : KavaTypingTypes.Known,
		operator : Str,
	} -> KavaTypingSweep.Sweep
	joined_kept = |
		walk,
		{
			side,
			known,
			other,
			other_known,
			joined,
			operator,
		},
	| match (known, joined) {
		(Declared(shape), Declared(agreed)) if agreed == shape => walk
		_ => {
			fix = match (other, other_known) {
				(_, Declared(theirs)) => OtherType(KavaTypingShapes.name_of(theirs))
				(_, Plain(theirs)) if !KavaTypingShapes.is_changeable(theirs) =>
					OtherType(KavaTypingShapes.name_of(theirs))
				(Name(name, slot, _), _) =>
					match KavaTypingSweep.variable_of(walk, slot) {
						Ok(variable) if KavaTypingSweep.binding_of(
							walk,
							variable,
						) == Parameter => TypeTheParameter(name)
						_ => TypeTheName(name)
					}
				(ArrayLit(_, _), _) | (ObjectLit(_), _) | (_, Literal) => TypeThePlace
				_ => TypeTheSource
			}
			KavaTypingLocals.kept_typed(
				walk,
				{
					known,
					text: KavaTypingSyntax.text_of(side),
					place: JoinedWith({ other: KavaTypingSyntax.text_of(other), operator, fix }),
					at: KavaTypingSyntax.place_of(side, walk.here),
				},
			)
		}
	}
}
