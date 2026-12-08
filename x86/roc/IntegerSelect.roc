## This module is the one home of an integer select's shape, for js-x86 and
## js-to-wasm alike: the conditional of two short arms that follows a
## comparison (`conditional_after`), which each backend makes with no jump
## when its arms are integers. js-x86 makes it a `setcc` or a `cmov`
## (Lowering.roc's `integer_select`), js-to-wasm an `i64` `select`
## (wasm/roc/LowerSelects.roc). Which arms each takes, and where no other
## way may reach, stay each one's, since each reads them from its own state.
## It is pure, and imports no backend's module, so each reads one copy.
import js.Bytecode

IntegerSelect :: [].{

	## A conditional after its comparison: the instructions of the arm taken
	## when the comparison holds (`held_instructions`) and of the other
	## (`otherwise_instructions`), each one or a negated literal's two, and
	## `through`, the count of instructions after the comparison up to the
	## second arm's last.
	Conditional : {
		held_instructions : List(Bytecode.Op),
		otherwise_instructions : List(Bytecode.Op),
		through : U64,
	}

	## The conditional after the comparison at `at`: a `JumpIfFalse(n)`, one
	## arm, a `Jump(m)`, the other, each arm one instruction or a negated
	## literal's two. `NoShape` for any other instructions (an `if`, or an arm
	## that calls or computes).
	conditional_after : List(Bytecode.Op), U64 -> Try(IntegerSelect.Conditional, [NoShape])
	conditional_after = |instructions, at| {
		skip = match instructions.get(at + 1) {
			Ok(JumpIfFalse(distance)) if distance == 2 or distance == 3 => distance
			_ => return Err(NoShape)
		}
		# The arm before the `Jump`, the `Jump`'s length, and the arm after it.
		chosen = instructions.sublist({ start: at + 2, len: skip - 1 })
		length = match instructions.get(at + 1 + skip) {
			Ok(Jump(distance)) if distance == 1 or distance == 2 => distance
			_ => return Err(NoShape)
		}
		other = instructions.sublist({ start: at + 2 + skip, len: length })
		short = |arm|
			match arm {
				[_] | [PushNumber(_), Unary(Negate, _)] => True
				_ => False
			}
		if other.len() != length or !short(chosen) or !short(other) {
			return Err(NoShape)
		}
		Ok({
			held_instructions: chosen,
			otherwise_instructions: other,
			through: skip + 1 + length,
		})
	}
}

## `s >= 7 ? 1 : 0`'s conditional is a select's, through the second arm; an
## `if` whose arm computes is not, nor is an arm cut off by the code's end.
expect {
	place = { line: 1, column: 1 }
	compared = [
		LoadLocal(0),
		PushNumber(7.0),
		Binary(GreaterOrEqual, place),
	]
	select = compared.concat([
		JumpIfFalse(2),
		PushNumber(1.0),
		Jump(1),
		PushNumber(0.0),
		SetLocal(1),
	])
	computed = compared.concat([
		JumpIfFalse(3),
		LoadLocal(0),
		LoadLocal(0),
		Jump(1),
		PushNumber(0.0),
	])
	cut = compared.concat([
		JumpIfFalse(2),
		PushNumber(1.0),
		Jump(1),
	])
	found = IntegerSelect.conditional_after(select, 2)
	shaped = found == Ok({
		held_instructions: [PushNumber(1.0)],
		otherwise_instructions: [PushNumber(0.0)],
		through: 4,
	})
	refused = [computed, cut].all(
		|instructions| IntegerSelect.conditional_after(instructions, 2) == Err(NoShape),
	)
	shaped and refused
}
