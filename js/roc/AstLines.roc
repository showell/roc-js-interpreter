## This module prints a parsed program (Ast) as lines, an oracle that a port
## of the parser to another language is held to byte for byte. Its escapes,
## its F64 bits and its fault line are TokenLines'.
##
## THE FORMAT, `kava-tree 1`. Lines, each ended by one `\n`, fields separated
## by one TAB. The first line is `kava-tree 1`; then the tree, or, when the
## parse refuses the text, one line `fault <line> <column> <why>`, the why as
## the parser gives it.
##
##   n  <parent>  <field>  <kind>           a node
##   a  <node>  <field>  <value>...         an attribute of a node
##
## Nodes are numbered from 1 in the order their `n` lines come; the number is
## not written. The root, node 1, is the program's Block, parent 0, field
## `program`. A parent comes before its children. `<field>` names where the
## node or attribute sits in its parent: a record's field by its name, a
## tag's payload by its position from 1 (`1`, `2`, ...).
##
## A node is a record (its kind the record type's name: `Block`,
## `FunctionDefinition`, `Declarator`, `WhileLoop`, `ForLoop`, `ForOfLoop`,
## `TryStatement`, `CatchClause`, `SwitchStatement`, `Case`, `Property`,
## `PropertyPattern`, `Parameter`) or a tag of a union whose payload holds
## more than scalars (its kind the tag: `Binary`, `Return`, `NoDefault`,
## ...). A tag's payload that is an anonymous record (`Patterned`) gives
## its fields as the tag's own. A `Box` is printed as what it holds.
##
## Every field of every record and every payload is printed, in declaration
## order, each child node with everything under it before the next field.
## A list field gives one node or attribute per item, in order, each with
## the field's name; an empty list gives nothing. A scalar field is an
## attribute, its value one or more TAB-separated parts:
##
##   Str             escaped (TokenLines)
##   U64             decimal
##   Bool            `True` or `False`
##   F64             its 64 bits, 16 lowercase hex digits (TokenLines)
##   Where           <line>  <column>
##   Slot            `Unresolved`, `Local <hops> <index>`, `Global <n>`, `Undeclared`
##   Label           `Unlabelled`, `Named <n>`
##   AssignmentOperator  `Set`, `Combine <BinaryOperator>`, `Logically <LogicalOperator>`
##   a union of payload-free tags: the tag (Spelling, UnaryOperator,
##   BinaryOperator, LogicalOperator, Step, Fixity, Capture, Form, Binding,
##   a WhileLoop's order)
##
## THE TYPES COVERED (Ast.roc): Expression, Pattern, ArrayItem,
## PropertyPattern, Default, Rest, Element, Target, Property, ObjectPart,
## UnaryOperator, BinaryOperator, LogicalOperator, AssignmentOperator, Step,
## Fixity, Capture, Scoping, Slot, Form, FunctionDefinition,
## ParameterBinding, Parameter, Binding, Declarator, Init, Block, WhileLoop,
## Label, ForLoop, Test, Updater, ForOfLoop, Statement, TryStatement,
## CatchClause, SwitchStatement, Case, Program, Where, and Lexer.Spelling.
## Not printed, since no tree holds one: Library.
import Ast
import Lexer
import Parser
import TokenLines

AstLines :: [].{
	header : Str
	header = "kava-tree 1"

	# The lines so far, and how many nodes they hold.
	Lines : { out : Str, count : U64 }

	## The text's tree as `Parser.program_of` gives it, resolved, or its fault.
	resolved_lines_of : Str -> Str
	resolved_lines_of = |text| AstLines.lines_of(Parser.program_of(text, Core))

	## The text's tree before Resolve (`Parser.unresolved_program_of`).
	unresolved_lines_of : Str -> Str
	unresolved_lines_of = |text| AstLines.lines_of(Parser.unresolved_program_of(text))

	lines_of : Try(Ast.Program, Lexer.Fault) -> Str
	lines_of = |parsed| match parsed {
		Ok(program) => {
			start = { out: "${AstLines.header}\n", count: 0 }
			AstLines.add_block(start, 0, "program", program).out
		}
		Err(fault) => Str.concat("${AstLines.header}\n", TokenLines.fault_line(fault))
	}

	# ---- the line writers ----------------------------------------------------

	## A node's line: the next node, under `parent`.
	add_node : AstLines.Lines, U64, Str, Str -> AstLines.Lines
	add_node = |{ out, count }, parent, field, kind| {
		line = Str.join_with(["n", parent.to_str(), field, kind], "\t")
		{ out: Str.concat(out, "${line}\n"), count: count + 1 }
	}

	add_attribute : AstLines.Lines, U64, Str, List(Str) -> AstLines.Lines
	add_attribute = |{ out, count }, id, field, value| {
		line = Str.join_with(List.concat(["a", id.to_str(), field], value), "\t")
		{ out: Str.concat(out, "${line}\n"), count }
	}

	add_text : AstLines.Lines, U64, Str, Str -> AstLines.Lines
	add_text = |lines, id, field, value| AstLines.add_attribute(
		lines,
		id,
		field,
		[TokenLines.escaped(value)],
	)

	add_texts : AstLines.Lines, U64, Str, List(Str) -> AstLines.Lines
	add_texts = |lines, id, field, values| {
		var $lines = lines
		for value in values {
			$lines = AstLines.add_text($lines, id, field, value)
		}
		$lines
	}

	add_place : AstLines.Lines, U64, Str, Ast.Where -> AstLines.Lines
	add_place = |lines, id, field, { line, column }| AstLines.add_attribute(
		lines,
		id,
		field,
		[line.to_str(), column.to_str()],
	)

	add_numbers : AstLines.Lines, U64, Str, List(U64) -> AstLines.Lines
	add_numbers = |lines, id, field, values| {
		var $lines = lines
		for value in values {
			$lines = AstLines.add_attribute($lines, id, field, [value.to_str()])
		}
		$lines
	}

	# ---- scalars -------------------------------------------------------------

	slot_text : Ast.Slot -> List(Str)
	slot_text = |value| match value {
		Unresolved => ["Unresolved"]
		Local({ hops, index }) => ["Local", hops.to_str(), index.to_str()]
		Global(index) => ["Global", index.to_str()]
		Undeclared => ["Undeclared"]
	}

	label_text : Ast.Label -> List(Str)
	label_text = |value| match value {
		Unlabelled => ["Unlabelled"]
		Named(number) => ["Named", number.to_str()]
	}

	spelling_text : Lexer.Spelling -> Str
	spelling_text = |value| match value {
		Integer => "Integer"
		Decimal => "Decimal"
	}

	boolean_text : Bool -> Str
	boolean_text = |value| if value {
		"True"
	} else {
		"False"
	}

	capture_text : Ast.Capture -> Str
	capture_text = |value| match value {
		Captures => "Captures"
		CapturesNothing => "CapturesNothing"
	}

	form_text : Ast.Form -> Str
	form_text = |value| match value {
		Ordinary => "Ordinary"
		MakesInstances => "MakesInstances"
		Method => "Method"
	}

	binding_text : Ast.Binding -> Str
	binding_text = |value| match value {
		Let => "Let"
		Const => "Const"
		SelfName => "SelfName"
	}

	unary_text : Ast.UnaryOperator -> Str
	unary_text = |value| match value {
		Not => "Not"
		Negate => "Negate"
		Plus => "Plus"
		TypeOf => "TypeOf"
		BitNot => "BitNot"
	}

	binary_text : Ast.BinaryOperator -> Str
	binary_text = |value| match value {
		Add => "Add"
		Subtract => "Subtract"
		Multiply => "Multiply"
		Divide => "Divide"
		Remainder => "Remainder"
		Power => "Power"
		StrictEqual => "StrictEqual"
		StrictNotEqual => "StrictNotEqual"
		Less => "Less"
		LessOrEqual => "LessOrEqual"
		Greater => "Greater"
		GreaterOrEqual => "GreaterOrEqual"
		BitAnd => "BitAnd"
		BitOr => "BitOr"
		BitExclusiveOr => "BitExclusiveOr"
		ShiftLeft => "ShiftLeft"
		ShiftRight => "ShiftRight"
		ShiftRightUnsigned => "ShiftRightUnsigned"
	}

	logical_text : Ast.LogicalOperator -> Str
	logical_text = |value| match value {
		And => "And"
		Or => "Or"
		Nullish => "Nullish"
	}

	assignment_text : Ast.AssignmentOperator -> List(Str)
	assignment_text = |value| match value {
		Set => ["Set"]
		Combine(operator) => ["Combine", AstLines.binary_text(operator)]
		Logically(operator) => ["Logically", AstLines.logical_text(operator)]
	}

	step_text : Ast.Step -> Str
	step_text = |value| match value {
		Increment => "Increment"
		Decrement => "Decrement"
	}

	fixity_text : Ast.Fixity -> Str
	fixity_text = |value| match value {
		Prefix => "Prefix"
		Postfix => "Postfix"
	}

	order_text : [TestFirst, TestAfter] -> Str
	order_text = |value| match value {
		TestFirst => "TestFirst"
		TestAfter => "TestAfter"
	}

	# ---- records and the small unions ----------------------------------------

	add_block : AstLines.Lines, U64, Str, Ast.Block -> AstLines.Lines
	add_block = |
		lines,
		parent,
		field,
		{ statements, scoping, capture },
	| {
		opened = AstLines.add_node(lines, parent, field, "Block")
		id = opened.count
		with_statements = AstLines.add_statements(opened, id, "statements", statements)
		with_scoping = AstLines.add_scoping(with_statements, id, "scoping", scoping)
		AstLines.add_attribute(with_scoping, id, "capture", [AstLines.capture_text(capture)])
	}

	add_scoping : AstLines.Lines, U64, Str, Ast.Scoping -> AstLines.Lines
	add_scoping = |lines, parent, field, value| match value {
		Scoped(names) => {
			opened = AstLines.add_node(lines, parent, field, "Scoped")
			AstLines.add_texts(opened, opened.count, "1", names)
		}
		Unscoped => AstLines.add_node(lines, parent, field, "Unscoped")
	}

	add_statements : AstLines.Lines, U64, Str, List(Ast.Statement) -> AstLines.Lines
	add_statements = |lines, parent, field, values| {
		var $lines = lines
		for value in values {
			$lines = AstLines.add_statement($lines, parent, field, value)
		}
		$lines
	}

	add_expressions : AstLines.Lines, U64, Str, List(Ast.Expression) -> AstLines.Lines
	add_expressions = |lines, parent, field, values| {
		var $lines = lines
		for value in values {
			$lines = AstLines.add_expression($lines, parent, field, value)
		}
		$lines
	}

	add_elements : AstLines.Lines, U64, Str, List(Ast.Element) -> AstLines.Lines
	add_elements = |lines, parent, field, values| {
		var $lines = lines
		for value in values {
			$lines = match value {
				Single(expression) => {
					opened = AstLines.add_node($lines, parent, field, "Single")
					AstLines.add_expression(opened, opened.count, "1", expression)
				}
				Spread(expression, at) => {
					opened = AstLines.add_node($lines, parent, field, "Spread")
					id = opened.count
					AstLines.add_place(
						AstLines.add_expression(opened, id, "1", expression),
						id,
						"2",
						at,
					)
				}
			}
		}
		$lines
	}

	add_object_parts : AstLines.Lines, U64, Str, List(Ast.ObjectPart) -> AstLines.Lines
	add_object_parts = |lines, parent, field, values| {
		var $lines = lines
		for value in values {
			$lines = match value {
				Field({ key, value: property_value }) => {
					opened = AstLines.add_node($lines, parent, field, "Field")
					property = AstLines.add_node(opened, opened.count, "1", "Property")
					id = property.count
					AstLines.add_expression(
						AstLines.add_text(property, id, "key", key),
						id,
						"value",
						property_value,
					)
				}
				Spread(expression, at) => {
					opened = AstLines.add_node($lines, parent, field, "Spread")
					id = opened.count
					AstLines.add_place(
						AstLines.add_expression(opened, id, "1", expression),
						id,
						"2",
						at,
					)
				}
			}
		}
		$lines
	}

	add_function_definition : AstLines.Lines, U64, Str, Ast.FunctionDefinition -> AstLines.Lines
	add_function_definition = |
		lines,
		parent,
		field,
		{
			name,
			parameters,
			binding,
			names,
			statements,
			capture,
			form,
			at,
		},
	| {
		opened = AstLines.add_node(lines, parent, field, "FunctionDefinition")
		id = opened.count
		with_name = AstLines.add_text(opened, id, "name", name)
		with_parameters = AstLines.add_texts(with_name, id, "parameters", parameters)
		with_binding = AstLines.add_parameter_binding(with_parameters, id, "binding", binding)
		with_names = AstLines.add_texts(with_binding, id, "names", names)
		with_statements = AstLines.add_statements(with_names, id, "statements", statements)
		with_capture = AstLines.add_attribute(
			with_statements,
			id,
			"capture",
			[AstLines.capture_text(capture)],
		)
		with_form = AstLines.add_attribute(with_capture, id, "form", [AstLines.form_text(form)])
		AstLines.add_place(with_form, id, "at", at)
	}

	add_parameter_binding : AstLines.Lines, U64, Str, Ast.ParameterBinding -> AstLines.Lines
	add_parameter_binding = |lines, parent, field, value| match value {
		Plain => AstLines.add_node(lines, parent, field, "Plain")
		Patterned({ items, rest }) => {
			opened = AstLines.add_node(lines, parent, field, "Patterned")
			id = opened.count
			var $lines = opened
			for { pattern, default } in items {
				item = AstLines.add_node($lines, id, "items", "Parameter")
				item_id = item.count
				$lines = AstLines.add_default(
					AstLines.add_pattern(item, item_id, "pattern", pattern),
					item_id,
					"default",
					default,
				)
			}
			AstLines.add_rest($lines, id, "rest", rest)
		}
	}

	add_declarator : AstLines.Lines, U64, Str, Ast.Declarator -> AstLines.Lines
	add_declarator = |
		lines,
		parent,
		field,
		{ pattern, init, at },
	| {
		opened = AstLines.add_node(lines, parent, field, "Declarator")
		id = opened.count
		with_pattern = AstLines.add_pattern(opened, id, "pattern", pattern)
		with_init = match init {
			Initialized(expression) => {
				init_node = AstLines.add_node(with_pattern, id, "init", "Initialized")
				AstLines.add_expression(init_node, init_node.count, "1", expression)
			}
			Uninitialized => AstLines.add_node(with_pattern, id, "init", "Uninitialized")
		}
		AstLines.add_place(with_init, id, "at", at)
	}

	add_default : AstLines.Lines, U64, Str, Ast.Default -> AstLines.Lines
	add_default = |lines, parent, field, value| match value {
		Defaulted(expression) => {
			opened = AstLines.add_node(lines, parent, field, "Defaulted")
			AstLines.add_expression(opened, opened.count, "1", expression)
		}
		NoDefault => AstLines.add_node(lines, parent, field, "NoDefault")
	}

	add_rest : AstLines.Lines, U64, Str, Ast.Rest -> AstLines.Lines
	add_rest = |lines, parent, field, value| match value {
		RestOf(inner) => {
			opened = AstLines.add_node(lines, parent, field, "RestOf")
			AstLines.add_pattern(opened, opened.count, "1", inner)
		}
		NoRest => AstLines.add_node(lines, parent, field, "NoRest")
	}

	add_pattern : AstLines.Lines, U64, Str, Ast.Pattern -> AstLines.Lines
	add_pattern = |lines, parent, field, value| match value {
		Leaf(target) => {
			opened = AstLines.add_node(lines, parent, field, "Leaf")
			AstLines.add_target(opened, opened.count, "1", target)
		}
		ArrayPattern(items, rest) => {
			opened = AstLines.add_node(lines, parent, field, "ArrayPattern")
			id = opened.count
			var $lines = opened
			for item in items {
				$lines = match item {
					Hole => AstLines.add_node($lines, id, "1", "Hole")
					Item(inner, default) => {
						item_node = AstLines.add_node($lines, id, "1", "Item")
						item_id = item_node.count
						AstLines.add_default(
							AstLines.add_pattern(item_node, item_id, "1", inner),
							item_id,
							"2",
							default,
						)
					}
				}
			}
			AstLines.add_rest($lines, id, "2", rest)
		}
		ObjectPattern(properties, rest) => {
			opened = AstLines.add_node(lines, parent, field, "ObjectPattern")
			id = opened.count
			var $lines = opened
			for { key, pattern: inner, default } in properties {
				property = AstLines.add_node($lines, id, "1", "PropertyPattern")
				property_id = property.count
				with_key = AstLines.add_text(property, property_id, "key", key)
				with_pattern = AstLines.add_pattern(with_key, property_id, "pattern", inner)
				$lines = AstLines.add_default(with_pattern, property_id, "default", default)
			}
			AstLines.add_rest($lines, id, "2", rest)
		}
	}

	add_target : AstLines.Lines, U64, Str, Ast.Target -> AstLines.Lines
	add_target = |lines, parent, field, value| match value {
		ToName(name, slot, at) => {
			opened = AstLines.add_node(lines, parent, field, "ToName")
			id = opened.count
			with_name = AstLines.add_text(opened, id, "1", name)
			AstLines.add_place(
				AstLines.add_attribute(with_name, id, "2", AstLines.slot_text(slot)),
				id,
				"3",
				at,
			)
		}
		ToMember(object, name) => {
			opened = AstLines.add_node(lines, parent, field, "ToMember")
			id = opened.count
			AstLines.add_text(
				AstLines.add_expression(opened, id, "1", object),
				id,
				"2",
				name,
			)
		}
		ToIndex(object, index) => {
			opened = AstLines.add_node(lines, parent, field, "ToIndex")
			id = opened.count
			AstLines.add_expression(
				AstLines.add_expression(opened, id, "1", object),
				id,
				"2",
				index,
			)
		}
	}

	# ---- expressions -----------------------------------------------------------

	add_expression : AstLines.Lines, U64, Str, Ast.Expression -> AstLines.Lines
	add_expression = |lines, parent, field, value| match value {
		Number(number, spelling) => {
			opened = AstLines.add_node(lines, parent, field, "Number")
			id = opened.count
			with_bits = AstLines.add_attribute(opened, id, "1", [TokenLines.f64_bits(number)])
			AstLines.add_attribute(with_bits, id, "2", [AstLines.spelling_text(spelling)])
		}
		Text(string) => {
			opened = AstLines.add_node(lines, parent, field, "Text")
			AstLines.add_text(opened, opened.count, "1", string)
		}
		Template(pieces, substitutions, places) => {
			opened = AstLines.add_node(lines, parent, field, "Template")
			id = opened.count
			with_pieces = AstLines.add_texts(opened, id, "1", pieces)
			var $lines = AstLines.add_expressions(with_pieces, id, "2", substitutions)
			for place in places {
				$lines = AstLines.add_place($lines, id, "3", place)
			}
			$lines
		}
		Boolean(truth) => {
			opened = AstLines.add_node(lines, parent, field, "Boolean")
			AstLines.add_attribute(opened, opened.count, "1", [AstLines.boolean_text(truth)])
		}
		Null => AstLines.add_node(lines, parent, field, "Null")
		Undefined => AstLines.add_node(lines, parent, field, "Undefined")
		Name(name, slot, at) => {
			opened = AstLines.add_node(lines, parent, field, "Name")
			id = opened.count
			with_name = AstLines.add_text(opened, id, "1", name)
			AstLines.add_place(
				AstLines.add_attribute(with_name, id, "2", AstLines.slot_text(slot)),
				id,
				"3",
				at,
			)
		}
		ArrayLit(items, at) => {
			opened = AstLines.add_node(lines, parent, field, "ArrayLit")
			id = opened.count
			AstLines.add_place(
				AstLines.add_elements(opened, id, "1", items),
				id,
				"2",
				at,
			)
		}
		ObjectLit(parts) => {
			opened = AstLines.add_node(lines, parent, field, "ObjectLit")
			AstLines.add_object_parts(opened, opened.count, "1", parts)
		}
		Unary(operator, operand, at) => {
			opened = AstLines.add_node(lines, parent, field, "Unary")
			id = opened.count
			with_operator = AstLines.add_attribute(opened, id, "1", [AstLines.unary_text(operator)])
			AstLines.add_place(
				AstLines.add_expression(with_operator, id, "2", operand),
				id,
				"3",
				at,
			)
		}
		Binary(operator, left, right, at) => {
			opened = AstLines.add_node(lines, parent, field, "Binary")
			id = opened.count
			with_operator = AstLines.add_attribute(
				opened,
				id,
				"1",
				[AstLines.binary_text(operator)],
			)
			with_left = AstLines.add_expression(with_operator, id, "2", left)
			AstLines.add_place(
				AstLines.add_expression(with_left, id, "3", right),
				id,
				"4",
				at,
			)
		}
		Logical(operator, left, right) => {
			opened = AstLines.add_node(lines, parent, field, "Logical")
			id = opened.count
			with_operator = AstLines.add_attribute(
				opened,
				id,
				"1",
				[AstLines.logical_text(operator)],
			)
			AstLines.add_expression(
				AstLines.add_expression(with_operator, id, "2", left),
				id,
				"3",
				right,
			)
		}
		Conditional(test, consequent, alternate) => {
			opened = AstLines.add_node(lines, parent, field, "Conditional")
			id = opened.count
			with_test = AstLines.add_expression(opened, id, "1", test)
			AstLines.add_expression(
				AstLines.add_expression(with_test, id, "2", consequent),
				id,
				"3",
				alternate,
			)
		}
		Assign(written, operator, assigned, at) => {
			opened = AstLines.add_node(lines, parent, field, "Assign")
			id = opened.count
			with_target = AstLines.add_target(opened, id, "1", written)
			with_operator = AstLines.add_attribute(
				with_target,
				id,
				"2",
				AstLines.assignment_text(operator),
			)
			AstLines.add_place(
				AstLines.add_expression(with_operator, id, "3", assigned),
				id,
				"4",
				at,
			)
		}
		Update(written, direction, fixed, at) => {
			opened = AstLines.add_node(lines, parent, field, "Update")
			id = opened.count
			with_target = AstLines.add_target(opened, id, "1", written)
			with_step = AstLines.add_attribute(
				with_target,
				id,
				"2",
				[AstLines.step_text(direction)],
			)
			AstLines.add_place(
				AstLines.add_attribute(with_step, id, "3", [AstLines.fixity_text(fixed)]),
				id,
				"4",
				at,
			)
		}
		Member(object, name, at) => AstLines.add_member(
			lines,
			parent,
			field,
			"Member",
			{ object, name, at },
		)
		Index(object, index, at) => AstLines.add_index(
			lines,
			parent,
			field,
			"Index",
			{ object, index, at },
		)
		Call(callee, arguments, at) => AstLines.add_call(
			lines,
			parent,
			field,
			"Call",
			{ callee, arguments, at },
		)
		OptionalMember(object, name, at) => AstLines.add_member(
			lines,
			parent,
			field,
			"OptionalMember",
			{ object, name, at },
		)
		OptionalIndex(object, index, at) => AstLines.add_index(
			lines,
			parent,
			field,
			"OptionalIndex",
			{ object, index, at },
		)
		OptionalCall(callee, arguments, at) => AstLines.add_call(
			lines,
			parent,
			field,
			"OptionalCall",
			{ callee, arguments, at },
		)
		Chain(inner) => {
			opened = AstLines.add_node(lines, parent, field, "Chain")
			AstLines.add_expression(opened, opened.count, "1", inner)
		}
		Function(boxed) => {
			opened = AstLines.add_node(lines, parent, field, "Function")
			AstLines.add_function_definition(opened, opened.count, "1", Box.unbox(boxed))
		}
		Destructure(written, assigned, at) => {
			opened = AstLines.add_node(lines, parent, field, "Destructure")
			id = opened.count
			with_pattern = AstLines.add_pattern(opened, id, "1", written)
			AstLines.add_place(
				AstLines.add_expression(with_pattern, id, "2", assigned),
				id,
				"3",
				at,
			)
		}
		New(callee, arguments, at) => AstLines.add_call(
			lines,
			parent,
			field,
			"New",
			{ callee, arguments, at },
		)
		Instance(classes, methods) => {
			opened = AstLines.add_node(lines, parent, field, "Instance")
			id = opened.count
			AstLines.add_expression(
				AstLines.add_texts(opened, id, "1", classes),
				id,
				"2",
				methods,
			)
		}
		InstanceOf(tested, class, name, at) => {
			opened = AstLines.add_node(lines, parent, field, "InstanceOf")
			id = opened.count
			with_tested = AstLines.add_expression(opened, id, "1", tested)
			with_class = AstLines.add_expression(with_tested, id, "2", class)
			AstLines.add_place(
				AstLines.add_text(with_class, id, "3", name),
				id,
				"4",
				at,
			)
		}
	}

	# `Member` and `OptionalMember`, by `kind`.
	add_member : AstLines.Lines,
	U64,
	Str,
	Str,
	{
		object : Ast.Expression,
		name : Str,
		at : Ast.Where,
	} -> AstLines.Lines
	add_member = |
		lines,
		parent,
		field,
		kind,
		{ object, name, at },
	| {
		opened = AstLines.add_node(lines, parent, field, kind)
		id = opened.count
		with_object = AstLines.add_expression(opened, id, "1", object)
		AstLines.add_place(
			AstLines.add_text(with_object, id, "2", name),
			id,
			"3",
			at,
		)
	}

	# `Index` and `OptionalIndex`, by `kind`.
	add_index : AstLines.Lines,
	U64,
	Str,
	Str,
	{
		object : Ast.Expression,
		index : Ast.Expression,
		at : Ast.Where,
	} -> AstLines.Lines
	add_index = |
		lines,
		parent,
		field,
		kind,
		{ object, index, at },
	| {
		opened = AstLines.add_node(lines, parent, field, kind)
		id = opened.count
		with_object = AstLines.add_expression(opened, id, "1", object)
		AstLines.add_place(
			AstLines.add_expression(with_object, id, "2", index),
			id,
			"3",
			at,
		)
	}

	# `Call`, `OptionalCall` and `New`, by `kind`.
	add_call : AstLines.Lines,
	U64,
	Str,
	Str,
	{
		callee : Ast.Expression,
		arguments : List(Ast.Element),
		at : Ast.Where,
	} -> AstLines.Lines
	add_call = |
		lines,
		parent,
		field,
		kind,
		{ callee, arguments, at },
	| {
		opened = AstLines.add_node(lines, parent, field, kind)
		id = opened.count
		with_callee = AstLines.add_expression(opened, id, "1", callee)
		AstLines.add_place(
			AstLines.add_elements(with_callee, id, "2", arguments),
			id,
			"3",
			at,
		)
	}

	# ---- statements ------------------------------------------------------------

	add_statement : AstLines.Lines, U64, Str, Ast.Statement -> AstLines.Lines
	add_statement = |lines, parent, field, value| match value {
		Expression(expression) => {
			opened = AstLines.add_node(lines, parent, field, "Expression")
			AstLines.add_expression(opened, opened.count, "1", expression)
		}
		Declare(binding, declarators) => {
			opened = AstLines.add_node(lines, parent, field, "Declare")
			id = opened.count
			var $lines = AstLines.add_attribute(opened, id, "1", [AstLines.binding_text(binding)])
			for declarator in declarators {
				$lines = AstLines.add_declarator($lines, id, "2", declarator)
			}
			$lines
		}
		FunctionDeclaration(boxed, slot) => {
			opened = AstLines.add_node(lines, parent, field, "FunctionDeclaration")
			id = opened.count
			with_function = AstLines.add_function_definition(opened, id, "1", Box.unbox(boxed))
			AstLines.add_attribute(with_function, id, "2", AstLines.slot_text(slot))
		}
		If(test, consequent, alternate) => {
			opened = AstLines.add_node(lines, parent, field, "If")
			id = opened.count
			with_test = AstLines.add_expression(opened, id, "1", test)
			AstLines.add_statement(
				AstLines.add_statement(with_test, id, "2", consequent),
				id,
				"3",
				alternate,
			)
		}
		While({ test, body, order, labels }) => {
			opened = AstLines.add_node(lines, parent, field, "While")
			loop = AstLines.add_node(opened, opened.count, "1", "WhileLoop")
			id = loop.count
			with_body = AstLines.add_statement(
				AstLines.add_expression(loop, id, "test", test),
				id,
				"body",
				body,
			)
			AstLines.add_numbers(
				AstLines.add_attribute(with_body, id, "order", [AstLines.order_text(order)]),
				id,
				"labels",
				labels,
			)
		}
		For(
			{
				labels,
				names,
				init,
				test,
				update,
				body,
				capture,
			},
		) => {
			opened = AstLines.add_node(lines, parent, field, "For")
			loop = AstLines.add_node(opened, opened.count, "1", "ForLoop")
			id = loop.count
			with_names = AstLines.add_texts(
				AstLines.add_numbers(loop, id, "labels", labels),
				id,
				"names",
				names,
			)
			with_init = AstLines.add_statement(with_names, id, "init", init)
			with_test = match test {
				Tested(expression) => {
					tested = AstLines.add_node(with_init, id, "test", "Tested")
					AstLines.add_expression(tested, tested.count, "1", expression)
				}
				Always => AstLines.add_node(with_init, id, "test", "Always")
			}
			with_update = match update {
				Updated(expression) => {
					updated = AstLines.add_node(with_test, id, "update", "Updated")
					AstLines.add_expression(updated, updated.count, "1", expression)
				}
				NoUpdate => AstLines.add_node(with_test, id, "update", "NoUpdate")
			}
			with_body = AstLines.add_statement(with_update, id, "body", body)
			AstLines.add_attribute(with_body, id, "capture", [AstLines.capture_text(capture)])
		}
		ForOf(
			{
				labels,
				binding,
				pattern,
				names,
				iterable,
				body,
				capture,
				at,
			},
		) => {
			opened = AstLines.add_node(lines, parent, field, "ForOf")
			loop = AstLines.add_node(opened, opened.count, "1", "ForOfLoop")
			id = loop.count
			with_binding = AstLines.add_attribute(
				AstLines.add_numbers(loop, id, "labels", labels),
				id,
				"binding",
				[AstLines.binding_text(binding)],
			)
			with_names = AstLines.add_texts(
				AstLines.add_pattern(with_binding, id, "pattern", pattern),
				id,
				"names",
				names,
			)
			with_body = AstLines.add_statement(
				AstLines.add_expression(with_names, id, "iterable", iterable),
				id,
				"body",
				body,
			)
			AstLines.add_place(
				AstLines.add_attribute(with_body, id, "capture", [AstLines.capture_text(capture)]),
				id,
				"at",
				at,
			)
		}
		BlockStatement(inner) => {
			opened = AstLines.add_node(lines, parent, field, "BlockStatement")
			AstLines.add_block(opened, opened.count, "1", inner)
		}
		Return(expression) => {
			opened = AstLines.add_node(lines, parent, field, "Return")
			AstLines.add_expression(opened, opened.count, "1", expression)
		}
		Throw(expression, at) => {
			opened = AstLines.add_node(lines, parent, field, "Throw")
			id = opened.count
			AstLines.add_place(
				AstLines.add_expression(opened, id, "1", expression),
				id,
				"2",
				at,
			)
		}
		Try({ block, handler, finalizer }) => {
			opened = AstLines.add_node(lines, parent, field, "Try")
			statement_node = AstLines.add_node(opened, opened.count, "1", "TryStatement")
			id = statement_node.count
			with_block = AstLines.add_block(statement_node, id, "block", block)
			with_handler = match handler {
				Caught(clause) => {
					caught = AstLines.add_node(with_block, id, "handler", "Caught")
					AstLines.add_catch_clause(caught, caught.count, "1", clause)
				}
				Uncaught => AstLines.add_node(with_block, id, "handler", "Uncaught")
			}
			match finalizer {
				Finally(finally_block) => {
					finally_node = AstLines.add_node(with_handler, id, "finalizer", "Finally")
					AstLines.add_block(finally_node, finally_node.count, "1", finally_block)
				}
				NoFinally => AstLines.add_node(with_handler, id, "finalizer", "NoFinally")
			}
		}
		Switch({ discriminant, cases, scoping, capture }) => {
			opened = AstLines.add_node(lines, parent, field, "Switch")
			switch_node = AstLines.add_node(opened, opened.count, "1", "SwitchStatement")
			id = switch_node.count
			var $lines = AstLines.add_expression(switch_node, id, "discriminant", discriminant)
			for { test, statements } in cases {
				case_node = AstLines.add_node($lines, id, "cases", "Case")
				case_id = case_node.count
				with_test = match test {
					Matches(expression) => {
						matches = AstLines.add_node(case_node, case_id, "test", "Matches")
						AstLines.add_expression(matches, matches.count, "1", expression)
					}
					Otherwise => AstLines.add_node(case_node, case_id, "test", "Otherwise")
				}
				$lines = AstLines.add_statements(with_test, case_id, "statements", statements)
			}
			with_scoping = AstLines.add_scoping($lines, id, "scoping", scoping)
			AstLines.add_attribute(with_scoping, id, "capture", [AstLines.capture_text(capture)])
		}
		Break(label) => {
			opened = AstLines.add_node(lines, parent, field, "Break")
			AstLines.add_attribute(opened, opened.count, "1", AstLines.label_text(label))
		}
		Continue(label) => {
			opened = AstLines.add_node(lines, parent, field, "Continue")
			AstLines.add_attribute(opened, opened.count, "1", AstLines.label_text(label))
		}
		Labelled(number, inner) => {
			opened = AstLines.add_node(lines, parent, field, "Labelled")
			id = opened.count
			AstLines.add_statement(
				AstLines.add_attribute(opened, id, "1", [number.to_str()]),
				id,
				"2",
				inner,
			)
		}
		Empty => AstLines.add_node(lines, parent, field, "Empty")
	}

	add_catch_clause : AstLines.Lines, U64, Str, Ast.CatchClause -> AstLines.Lines
	add_catch_clause = |
		lines,
		parent,
		field,
		{ parameter, names, body, capture, at },
	| {
		opened = AstLines.add_node(lines, parent, field, "CatchClause")
		id = opened.count
		with_parameter = match parameter {
			Bound(bound) => {
				bound_node = AstLines.add_node(opened, id, "parameter", "Bound")
				AstLines.add_pattern(bound_node, bound_node.count, "1", bound)
			}
			Unbound => AstLines.add_node(opened, id, "parameter", "Unbound")
		}
		with_body = AstLines.add_block(
			AstLines.add_texts(with_parameter, id, "names", names),
			id,
			"body",
			body,
		)
		AstLines.add_place(
			AstLines.add_attribute(with_body, id, "capture", [AstLines.capture_text(capture)]),
			id,
			"at",
			at,
		)
	}
}
