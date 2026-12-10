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

	# The lines so far, and how many nodes they hold: the last node's number.
	Lines : { out : Str, count : U64 }

	# What a line gives, and where it goes: under which node (0 for the
	# root), as which field.
	At(a) : {
		under : U64,
		field : Str,
		printed : a,
	}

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
			AstLines.add_block(
				start,
				{
					under: 0,
					field: "program",
					printed: program,
				},
			).out
		}
		Err(fault) => Str.concat("${AstLines.header}\n", TokenLines.fault_line(fault))
	}

	# ---- the line writers ----------------------------------------------------

	## A node's line: the next node, of kind `printed`.
	add_node : AstLines.Lines, AstLines.At(Str) -> AstLines.Lines
	add_node = |{ out, count }, { under, field, printed: kind }| {
		line = Str.join_with(["n", under.to_str(), field, kind], "\t")
		{ out: Str.concat(out, "${line}\n"), count: count + 1 }
	}

	## An attribute's line: of node `under`, its value's parts.
	add_attribute : AstLines.Lines, AstLines.At(List(Str)) -> AstLines.Lines
	add_attribute = |{ out, count }, { under, field, printed: parts }| {
		line = Str.join_with(List.concat(["a", under.to_str(), field], parts), "\t")
		{ out: Str.concat(out, "${line}\n"), count }
	}

	add_text : AstLines.Lines, AstLines.At(Str) -> AstLines.Lines
	add_text = |lines, { under, field, printed: text }| AstLines.add_attribute(
		lines,
		{ under, field, printed: [TokenLines.escaped_text(text)] },
	)

	add_texts : AstLines.Lines, AstLines.At(List(Str)) -> AstLines.Lines
	add_texts = |lines, { under, field, printed: texts }| {
		var $lines = lines
		for text in texts {
			$lines = AstLines.add_text($lines, { under, field, printed: text })
		}
		$lines
	}

	add_place : AstLines.Lines, AstLines.At(Ast.Where) -> AstLines.Lines
	add_place = |lines, { under, field, printed: { line, column } }| AstLines.add_attribute(
		lines,
		{ under, field, printed: [line.to_str(), column.to_str()] },
	)

	add_numbers : AstLines.Lines, AstLines.At(List(U64)) -> AstLines.Lines
	add_numbers = |lines, { under, field, printed: numbers }| {
		var $lines = lines
		for number in numbers {
			$lines = AstLines.add_attribute($lines, { under, field, printed: [number.to_str()] })
		}
		$lines
	}

	# ---- scalars -------------------------------------------------------------

	slot_parts : Ast.Slot -> List(Str)
	slot_parts = |slot| match slot {
		Unresolved => ["Unresolved"]
		Local({ hops, index }) => ["Local", hops.to_str(), index.to_str()]
		Global(index) => ["Global", index.to_str()]
		Undeclared => ["Undeclared"]
	}

	label_parts : Ast.Label -> List(Str)
	label_parts = |label| match label {
		Unlabelled => ["Unlabelled"]
		Named(number) => ["Named", number.to_str()]
	}

	capture_text : Ast.Capture -> Str
	capture_text = |capture| match capture {
		Captures => "Captures"
		CapturesNothing => "CapturesNothing"
	}

	binding_text : Ast.Binding -> Str
	binding_text = |binding| match binding {
		Let => "Let"
		Const => "Const"
		SelfName => "SelfName"
	}

	unary_text : Ast.UnaryOperator -> Str
	unary_text = |operator| match operator {
		Not => "Not"
		Negate => "Negate"
		Plus => "Plus"
		TypeOf => "TypeOf"
		BitNot => "BitNot"
	}

	binary_text : Ast.BinaryOperator -> Str
	binary_text = |operator| match operator {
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
	logical_text = |operator| match operator {
		And => "And"
		Or => "Or"
		Nullish => "Nullish"
	}

	assignment_parts : Ast.AssignmentOperator -> List(Str)
	assignment_parts = |operator| match operator {
		Set => ["Set"]
		Combine(combined) => ["Combine", AstLines.binary_text(combined)]
		Logically(logical) => ["Logically", AstLines.logical_text(logical)]
	}

	# ---- records and the small unions ----------------------------------------

	add_block : AstLines.Lines, AstLines.At(Ast.Block) -> AstLines.Lines
	add_block = |
		lines,
		{
			under,
			field,
			printed: { statements, scoping, capture },
		},
	| {
		var $lines = AstLines.add_node(lines, { under, field, printed: "Block" })
		id = $lines.count
		$lines = AstLines.add_statements(
			$lines,
			{
				under: id,
				field: "statements",
				printed: statements,
			},
		)
		$lines = AstLines.add_scoping(
			$lines,
			{
				under: id,
				field: "scoping",
				printed: scoping,
			},
		)
		AstLines.add_attribute(
			$lines,
			{
				under: id,
				field: "capture",
				printed: [AstLines.capture_text(capture)],
			},
		)
	}

	add_scoping : AstLines.Lines, AstLines.At(Ast.Scoping) -> AstLines.Lines
	add_scoping = |lines, { under, field, printed: scoping }| match scoping {
		Scoped(names) => {
			opened = AstLines.add_node(lines, { under, field, printed: "Scoped" })
			AstLines.add_texts(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: names,
				},
			)
		}
		Unscoped => AstLines.add_node(lines, { under, field, printed: "Unscoped" })
	}

	add_statements : AstLines.Lines, AstLines.At(List(Ast.Statement)) -> AstLines.Lines
	add_statements = |lines, { under, field, printed: statements }| {
		var $lines = lines
		for statement in statements {
			$lines = AstLines.add_statement($lines, { under, field, printed: statement })
		}
		$lines
	}

	add_expressions : AstLines.Lines, AstLines.At(List(Ast.Expression)) -> AstLines.Lines
	add_expressions = |lines, { under, field, printed: expressions }| {
		var $lines = lines
		for expression in expressions {
			$lines = AstLines.add_expression($lines, { under, field, printed: expression })
		}
		$lines
	}

	add_elements : AstLines.Lines, AstLines.At(List(Ast.Element)) -> AstLines.Lines
	add_elements = |lines, { under, field, printed: elements }| {
		var $lines = lines
		for element in elements {
			$lines = match element {
				Single(expression) => {
					opened = AstLines.add_node($lines, { under, field, printed: "Single" })
					AstLines.add_expression(
						opened,
						{
							under: opened.count,
							field: "1",
							printed: expression,
						},
					)
				}
				Spread(expression, at) => AstLines.add_spread(
					$lines,
					{ under, field, printed: { expression, at } },
				)
			}
		}
		$lines
	}

	# An element's or an object part's `Spread`: its expression and its place.
	add_spread : AstLines.Lines,
	AstLines.At(
		{ expression : Ast.Expression, at : Ast.Where },
	) -> AstLines.Lines
	add_spread = |lines, { under, field, printed: { expression, at } }| {
		var $lines = AstLines.add_node(lines, { under, field, printed: "Spread" })
		id = $lines.count
		$lines = AstLines.add_expression(
			$lines,
			{
				under: id,
				field: "1",
				printed: expression,
			},
		)
		AstLines.add_place(
			$lines,
			{
				under: id,
				field: "2",
				printed: at,
			},
		)
	}

	add_object_parts : AstLines.Lines, AstLines.At(List(Ast.ObjectPart)) -> AstLines.Lines
	add_object_parts = |lines, { under, field, printed: parts }| {
		var $lines = lines
		for part in parts {
			$lines = match part {
				Field({ key, value }) => {
					var $field = AstLines.add_node($lines, { under, field, printed: "Field" })
					$field = AstLines.add_node(
						$field,
						{
							under: $field.count,
							field: "1",
							printed: "Property",
						},
					)
					id = $field.count
					$field = AstLines.add_text(
						$field,
						{
							under: id,
							field: "key",
							printed: key,
						},
					)
					AstLines.add_expression(
						$field,
						{
							under: id,
							field: "value",
							printed: value,
						},
					)
				}
				Spread(expression, at) => AstLines.add_spread(
					$lines,
					{ under, field, printed: { expression, at } },
				)
			}
		}
		$lines
	}

	add_function : AstLines.Lines, AstLines.At(Ast.FunctionDefinition) -> AstLines.Lines
	add_function = |
		lines,
		{
			under,
			field,
			printed: {
				name,
				parameters,
				binding,
				names,
				statements,
				capture,
				form,
				at,
			},
		},
	| {
		var $lines = AstLines.add_node(lines, { under, field, printed: "FunctionDefinition" })
		id = $lines.count
		$lines = AstLines.add_text(
			$lines,
			{
				under: id,
				field: "name",
				printed: name,
			},
		)
		$lines = AstLines.add_texts(
			$lines,
			{
				under: id,
				field: "parameters",
				printed: parameters,
			},
		)
		$lines = AstLines.add_parameter_binding(
			$lines,
			{
				under: id,
				field: "binding",
				printed: binding,
			},
		)
		$lines = AstLines.add_texts(
			$lines,
			{
				under: id,
				field: "names",
				printed: names,
			},
		)
		$lines = AstLines.add_statements(
			$lines,
			{
				under: id,
				field: "statements",
				printed: statements,
			},
		)
		$lines = AstLines.add_attribute(
			$lines,
			{
				under: id,
				field: "capture",
				printed: [AstLines.capture_text(capture)],
			},
		)
		form_text = match form {
			Ordinary => "Ordinary"
			MakesInstances => "MakesInstances"
			Method => "Method"
		}
		$lines = AstLines.add_attribute(
			$lines,
			{
				under: id,
				field: "form",
				printed: [form_text],
			},
		)
		AstLines.add_place(
			$lines,
			{
				under: id,
				field: "at",
				printed: at,
			},
		)
	}

	add_parameter_binding : AstLines.Lines, AstLines.At(Ast.ParameterBinding) -> AstLines.Lines
	add_parameter_binding = |lines, { under, field, printed: binding }| match binding {
		Plain => AstLines.add_node(lines, { under, field, printed: "Plain" })
		Patterned({ items, rest }) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Patterned" })
			id = $lines.count
			for { pattern, default } in items {
				$lines = AstLines.add_node(
					$lines,
					{
						under: id,
						field: "items",
						printed: "Parameter",
					},
				)
				item_id = $lines.count
				$lines = AstLines.add_pattern(
					$lines,
					{
						under: item_id,
						field: "pattern",
						printed: pattern,
					},
				)
				$lines = AstLines.add_default(
					$lines,
					{
						under: item_id,
						field: "default",
						printed: default,
					},
				)
			}
			AstLines.add_rest(
				$lines,
				{
					under: id,
					field: "rest",
					printed: rest,
				},
			)
		}
	}

	add_declarator : AstLines.Lines, AstLines.At(Ast.Declarator) -> AstLines.Lines
	add_declarator = |
		lines,
		{
			under,
			field,
			printed: { pattern, init, at },
		},
	| {
		var $lines = AstLines.add_node(lines, { under, field, printed: "Declarator" })
		id = $lines.count
		$lines = AstLines.add_pattern(
			$lines,
			{
				under: id,
				field: "pattern",
				printed: pattern,
			},
		)
		$lines = match init {
			Initialized(expression) => {
				opened = AstLines.add_node(
					$lines,
					{
						under: id,
						field: "init",
						printed: "Initialized",
					},
				)
				AstLines.add_expression(
					opened,
					{
						under: opened.count,
						field: "1",
						printed: expression,
					},
				)
			}
			Uninitialized => AstLines.add_node(
				$lines,
				{
					under: id,
					field: "init",
					printed: "Uninitialized",
				},
			)
		}
		AstLines.add_place(
			$lines,
			{
				under: id,
				field: "at",
				printed: at,
			},
		)
	}

	add_default : AstLines.Lines, AstLines.At(Ast.Default) -> AstLines.Lines
	add_default = |lines, { under, field, printed: default }| match default {
		Defaulted(expression) => {
			opened = AstLines.add_node(lines, { under, field, printed: "Defaulted" })
			AstLines.add_expression(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: expression,
				},
			)
		}
		NoDefault => AstLines.add_node(lines, { under, field, printed: "NoDefault" })
	}

	add_rest : AstLines.Lines, AstLines.At(Ast.Rest) -> AstLines.Lines
	add_rest = |lines, { under, field, printed: rest }| match rest {
		RestOf(inner) => {
			opened = AstLines.add_node(lines, { under, field, printed: "RestOf" })
			AstLines.add_pattern(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: inner,
				},
			)
		}
		NoRest => AstLines.add_node(lines, { under, field, printed: "NoRest" })
	}

	add_pattern : AstLines.Lines, AstLines.At(Ast.Pattern) -> AstLines.Lines
	add_pattern = |lines, { under, field, printed: pattern }| match pattern {
		Leaf(target) => {
			opened = AstLines.add_node(lines, { under, field, printed: "Leaf" })
			AstLines.add_target(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: target,
				},
			)
		}
		ArrayPattern(items, rest) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "ArrayPattern" })
			id = $lines.count
			for item in items {
				$lines = match item {
					Hole => AstLines.add_node(
						$lines,
						{
							under: id,
							field: "1",
							printed: "Hole",
						},
					)
					Item(inner, default) => {
						var $item = AstLines.add_node(
							$lines,
							{
								under: id,
								field: "1",
								printed: "Item",
							},
						)
						item_id = $item.count
						$item = AstLines.add_pattern(
							$item,
							{
								under: item_id,
								field: "1",
								printed: inner,
							},
						)
						AstLines.add_default(
							$item,
							{
								under: item_id,
								field: "2",
								printed: default,
							},
						)
					}
				}
			}
			AstLines.add_rest(
				$lines,
				{
					under: id,
					field: "2",
					printed: rest,
				},
			)
		}
		ObjectPattern(properties, rest) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "ObjectPattern" })
			id = $lines.count
			for { key, pattern: inner, default } in properties {
				$lines = AstLines.add_node(
					$lines,
					{
						under: id,
						field: "1",
						printed: "PropertyPattern",
					},
				)
				property_id = $lines.count
				$lines = AstLines.add_text(
					$lines,
					{
						under: property_id,
						field: "key",
						printed: key,
					},
				)
				$lines = AstLines.add_pattern(
					$lines,
					{
						under: property_id,
						field: "pattern",
						printed: inner,
					},
				)
				$lines = AstLines.add_default(
					$lines,
					{
						under: property_id,
						field: "default",
						printed: default,
					},
				)
			}
			AstLines.add_rest(
				$lines,
				{
					under: id,
					field: "2",
					printed: rest,
				},
			)
		}
	}

	add_target : AstLines.Lines, AstLines.At(Ast.Target) -> AstLines.Lines
	add_target = |lines, { under, field, printed: target }| match target {
		ToName(name, slot, at) => AstLines.add_name(
			lines,
			{
				under,
				field,
				printed: { kind: "ToName", name, slot, at },
			},
		)
		ToMember(object, name) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "ToMember" })
			id = $lines.count
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "1",
					printed: object,
				},
			)
			AstLines.add_text(
				$lines,
				{
					under: id,
					field: "2",
					printed: name,
				},
			)
		}
		ToIndex(object, index) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "ToIndex" })
			id = $lines.count
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "1",
					printed: object,
				},
			)
			AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "2",
					printed: index,
				},
			)
		}
	}

	# `Name` and `ToName`, by `kind`: a name, its slot and its place.
	add_name : AstLines.Lines,
	AstLines.At(
		{
			kind : Str,
			name : Str,
			slot : Ast.Slot,
			at : Ast.Where,
		},
	) -> AstLines.Lines
	add_name = |
		lines,
		{
			under,
			field,
			printed: { kind, name, slot, at },
		},
	| {
		var $lines = AstLines.add_node(lines, { under, field, printed: kind })
		id = $lines.count
		$lines = AstLines.add_text(
			$lines,
			{
				under: id,
				field: "1",
				printed: name,
			},
		)
		$lines = AstLines.add_attribute(
			$lines,
			{
				under: id,
				field: "2",
				printed: AstLines.slot_parts(slot),
			},
		)
		AstLines.add_place(
			$lines,
			{
				under: id,
				field: "3",
				printed: at,
			},
		)
	}

	# ---- expressions -----------------------------------------------------------

	add_expression : AstLines.Lines, AstLines.At(Ast.Expression) -> AstLines.Lines
	add_expression = |lines, { under, field, printed: expression }| match expression {
		Number(number, spelling) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Number" })
			id = $lines.count
			$lines = AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "1",
					printed: [TokenLines.f64_bits(number)],
				},
			)
			AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "2",
					printed: [TokenLines.spelling_text(spelling)],
				},
			)
		}
		Text(text) => {
			opened = AstLines.add_node(lines, { under, field, printed: "Text" })
			AstLines.add_text(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: text,
				},
			)
		}
		Template(pieces, substitutions, places) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Template" })
			id = $lines.count
			$lines = AstLines.add_texts(
				$lines,
				{
					under: id,
					field: "1",
					printed: pieces,
				},
			)
			$lines = AstLines.add_expressions(
				$lines,
				{
					under: id,
					field: "2",
					printed: substitutions,
				},
			)
			for place in places {
				$lines = AstLines.add_place(
					$lines,
					{
						under: id,
						field: "3",
						printed: place,
					},
				)
			}
			$lines
		}
		Boolean(truth) => {
			opened = AstLines.add_node(lines, { under, field, printed: "Boolean" })
			truth_text = if truth {
				"True"
			} else {
				"False"
			}
			AstLines.add_attribute(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: [truth_text],
				},
			)
		}
		Null => AstLines.add_node(lines, { under, field, printed: "Null" })
		Undefined => AstLines.add_node(lines, { under, field, printed: "Undefined" })
		Name(name, slot, at) => AstLines.add_name(
			lines,
			{
				under,
				field,
				printed: { kind: "Name", name, slot, at },
			},
		)
		ArrayLit(items, at) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "ArrayLit" })
			id = $lines.count
			$lines = AstLines.add_elements(
				$lines,
				{
					under: id,
					field: "1",
					printed: items,
				},
			)
			AstLines.add_place(
				$lines,
				{
					under: id,
					field: "2",
					printed: at,
				},
			)
		}
		ObjectLit(parts) => {
			opened = AstLines.add_node(lines, { under, field, printed: "ObjectLit" })
			AstLines.add_object_parts(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: parts,
				},
			)
		}
		Unary(operator, operand, at) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Unary" })
			id = $lines.count
			$lines = AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "1",
					printed: [AstLines.unary_text(operator)],
				},
			)
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "2",
					printed: operand,
				},
			)
			AstLines.add_place(
				$lines,
				{
					under: id,
					field: "3",
					printed: at,
				},
			)
		}
		Binary(operator, left, right, at) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Binary" })
			id = $lines.count
			$lines = AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "1",
					printed: [AstLines.binary_text(operator)],
				},
			)
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "2",
					printed: left,
				},
			)
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "3",
					printed: right,
				},
			)
			AstLines.add_place(
				$lines,
				{
					under: id,
					field: "4",
					printed: at,
				},
			)
		}
		Logical(operator, left, right) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Logical" })
			id = $lines.count
			$lines = AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "1",
					printed: [AstLines.logical_text(operator)],
				},
			)
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "2",
					printed: left,
				},
			)
			AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "3",
					printed: right,
				},
			)
		}
		Conditional(test, consequent, alternate) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Conditional" })
			id = $lines.count
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "1",
					printed: test,
				},
			)
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "2",
					printed: consequent,
				},
			)
			AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "3",
					printed: alternate,
				},
			)
		}
		Assign(written, operator, assigned, at) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Assign" })
			id = $lines.count
			$lines = AstLines.add_target(
				$lines,
				{
					under: id,
					field: "1",
					printed: written,
				},
			)
			$lines = AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "2",
					printed: AstLines.assignment_parts(operator),
				},
			)
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "3",
					printed: assigned,
				},
			)
			AstLines.add_place(
				$lines,
				{
					under: id,
					field: "4",
					printed: at,
				},
			)
		}
		Update(written, step, fixity, at) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Update" })
			id = $lines.count
			$lines = AstLines.add_target(
				$lines,
				{
					under: id,
					field: "1",
					printed: written,
				},
			)
			step_text = match step {
				Increment => "Increment"
				Decrement => "Decrement"
			}
			$lines = AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "2",
					printed: [step_text],
				},
			)
			fixity_text = match fixity {
				Prefix => "Prefix"
				Postfix => "Postfix"
			}
			$lines = AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "3",
					printed: [fixity_text],
				},
			)
			AstLines.add_place(
				$lines,
				{
					under: id,
					field: "4",
					printed: at,
				},
			)
		}
		Member(object, name, at) => AstLines.add_member(
			lines,
			{
				under,
				field,
				printed: { kind: "Member", object, name, at },
			},
		)
		Index(object, index, at) => AstLines.add_index(
			lines,
			{
				under,
				field,
				printed: { kind: "Index", object, index, at },
			},
		)
		Call(callee, arguments, at) => AstLines.add_call(
			lines,
			{
				under,
				field,
				printed: { kind: "Call", callee, arguments, at },
			},
		)
		OptionalMember(object, name, at) => AstLines.add_member(
			lines,
			{
				under,
				field,
				printed: { kind: "OptionalMember", object, name, at },
			},
		)
		OptionalIndex(object, index, at) => AstLines.add_index(
			lines,
			{
				under,
				field,
				printed: { kind: "OptionalIndex", object, index, at },
			},
		)
		OptionalCall(callee, arguments, at) => AstLines.add_call(
			lines,
			{
				under,
				field,
				printed: { kind: "OptionalCall", callee, arguments, at },
			},
		)
		Chain(inner) => {
			opened = AstLines.add_node(lines, { under, field, printed: "Chain" })
			AstLines.add_expression(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: inner,
				},
			)
		}
		Function(boxed) => {
			opened = AstLines.add_node(lines, { under, field, printed: "Function" })
			AstLines.add_function(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: Box.unbox(boxed),
				},
			)
		}
		Destructure(written, assigned, at) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Destructure" })
			id = $lines.count
			$lines = AstLines.add_pattern(
				$lines,
				{
					under: id,
					field: "1",
					printed: written,
				},
			)
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "2",
					printed: assigned,
				},
			)
			AstLines.add_place(
				$lines,
				{
					under: id,
					field: "3",
					printed: at,
				},
			)
		}
		New(callee, arguments, at) => AstLines.add_call(
			lines,
			{
				under,
				field,
				printed: { kind: "New", callee, arguments, at },
			},
		)
		Instance(classes, methods) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Instance" })
			id = $lines.count
			$lines = AstLines.add_texts(
				$lines,
				{
					under: id,
					field: "1",
					printed: classes,
				},
			)
			AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "2",
					printed: methods,
				},
			)
		}
		InstanceOf(tested, class, name, at) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "InstanceOf" })
			id = $lines.count
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "1",
					printed: tested,
				},
			)
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "2",
					printed: class,
				},
			)
			$lines = AstLines.add_text(
				$lines,
				{
					under: id,
					field: "3",
					printed: name,
				},
			)
			AstLines.add_place(
				$lines,
				{
					under: id,
					field: "4",
					printed: at,
				},
			)
		}
	}

	# `Member` and `OptionalMember`, by `kind`.
	add_member : AstLines.Lines,
	AstLines.At(
		{
			kind : Str,
			object : Ast.Expression,
			name : Str,
			at : Ast.Where,
		},
	) -> AstLines.Lines
	add_member = |
		lines,
		{
			under,
			field,
			printed: { kind, object, name, at },
		},
	| {
		var $lines = AstLines.add_node(lines, { under, field, printed: kind })
		id = $lines.count
		$lines = AstLines.add_expression(
			$lines,
			{
				under: id,
				field: "1",
				printed: object,
			},
		)
		$lines = AstLines.add_text(
			$lines,
			{
				under: id,
				field: "2",
				printed: name,
			},
		)
		AstLines.add_place(
			$lines,
			{
				under: id,
				field: "3",
				printed: at,
			},
		)
	}

	# `Index` and `OptionalIndex`, by `kind`.
	add_index : AstLines.Lines,
	AstLines.At(
		{
			kind : Str,
			object : Ast.Expression,
			index : Ast.Expression,
			at : Ast.Where,
		},
	) -> AstLines.Lines
	add_index = |
		lines,
		{
			under,
			field,
			printed: { kind, object, index, at },
		},
	| {
		var $lines = AstLines.add_node(lines, { under, field, printed: kind })
		id = $lines.count
		$lines = AstLines.add_expression(
			$lines,
			{
				under: id,
				field: "1",
				printed: object,
			},
		)
		$lines = AstLines.add_expression(
			$lines,
			{
				under: id,
				field: "2",
				printed: index,
			},
		)
		AstLines.add_place(
			$lines,
			{
				under: id,
				field: "3",
				printed: at,
			},
		)
	}

	# `Call`, `OptionalCall` and `New`, by `kind`.
	add_call : AstLines.Lines,
	AstLines.At(
		{
			kind : Str,
			callee : Ast.Expression,
			arguments : List(Ast.Element),
			at : Ast.Where,
		},
	) -> AstLines.Lines
	add_call = |
		lines,
		{
			under,
			field,
			printed: { kind, callee, arguments, at },
		},
	| {
		var $lines = AstLines.add_node(lines, { under, field, printed: kind })
		id = $lines.count
		$lines = AstLines.add_expression(
			$lines,
			{
				under: id,
				field: "1",
				printed: callee,
			},
		)
		$lines = AstLines.add_elements(
			$lines,
			{
				under: id,
				field: "2",
				printed: arguments,
			},
		)
		AstLines.add_place(
			$lines,
			{
				under: id,
				field: "3",
				printed: at,
			},
		)
	}

	# ---- statements ------------------------------------------------------------

	add_statement : AstLines.Lines, AstLines.At(Ast.Statement) -> AstLines.Lines
	add_statement = |lines, { under, field, printed: statement }| match statement {
		Expression(expression) => {
			opened = AstLines.add_node(lines, { under, field, printed: "Expression" })
			AstLines.add_expression(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: expression,
				},
			)
		}
		Declare(binding, declarators) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Declare" })
			id = $lines.count
			$lines = AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "1",
					printed: [AstLines.binding_text(binding)],
				},
			)
			for declarator in declarators {
				$lines = AstLines.add_declarator(
					$lines,
					{
						under: id,
						field: "2",
						printed: declarator,
					},
				)
			}
			$lines
		}
		FunctionDeclaration(boxed, slot) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "FunctionDeclaration" })
			id = $lines.count
			$lines = AstLines.add_function(
				$lines,
				{
					under: id,
					field: "1",
					printed: Box.unbox(boxed),
				},
			)
			AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "2",
					printed: AstLines.slot_parts(slot),
				},
			)
		}
		If(test, consequent, alternate) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "If" })
			id = $lines.count
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "1",
					printed: test,
				},
			)
			$lines = AstLines.add_statement(
				$lines,
				{
					under: id,
					field: "2",
					printed: consequent,
				},
			)
			AstLines.add_statement(
				$lines,
				{
					under: id,
					field: "3",
					printed: alternate,
				},
			)
		}
		While({ test, body, order, labels }) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "While" })
			$lines = AstLines.add_node(
				$lines,
				{
					under: $lines.count,
					field: "1",
					printed: "WhileLoop",
				},
			)
			id = $lines.count
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "test",
					printed: test,
				},
			)
			$lines = AstLines.add_statement(
				$lines,
				{
					under: id,
					field: "body",
					printed: body,
				},
			)
			order_text = match order {
				TestFirst => "TestFirst"
				TestAfter => "TestAfter"
			}
			$lines = AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "order",
					printed: [order_text],
				},
			)
			AstLines.add_numbers(
				$lines,
				{
					under: id,
					field: "labels",
					printed: labels,
				},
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
			var $lines = AstLines.add_node(lines, { under, field, printed: "For" })
			$lines = AstLines.add_node(
				$lines,
				{
					under: $lines.count,
					field: "1",
					printed: "ForLoop",
				},
			)
			id = $lines.count
			$lines = AstLines.add_numbers(
				$lines,
				{
					under: id,
					field: "labels",
					printed: labels,
				},
			)
			$lines = AstLines.add_texts(
				$lines,
				{
					under: id,
					field: "names",
					printed: names,
				},
			)
			$lines = AstLines.add_statement(
				$lines,
				{
					under: id,
					field: "init",
					printed: init,
				},
			)
			$lines = match test {
				Tested(expression) => {
					opened = AstLines.add_node(
						$lines,
						{
							under: id,
							field: "test",
							printed: "Tested",
						},
					)
					AstLines.add_expression(
						opened,
						{
							under: opened.count,
							field: "1",
							printed: expression,
						},
					)
				}
				Always => AstLines.add_node(
					$lines,
					{
						under: id,
						field: "test",
						printed: "Always",
					},
				)
			}
			$lines = match update {
				Updated(expression) => {
					opened = AstLines.add_node(
						$lines,
						{
							under: id,
							field: "update",
							printed: "Updated",
						},
					)
					AstLines.add_expression(
						opened,
						{
							under: opened.count,
							field: "1",
							printed: expression,
						},
					)
				}
				NoUpdate => AstLines.add_node(
					$lines,
					{
						under: id,
						field: "update",
						printed: "NoUpdate",
					},
				)
			}
			$lines = AstLines.add_statement(
				$lines,
				{
					under: id,
					field: "body",
					printed: body,
				},
			)
			AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "capture",
					printed: [AstLines.capture_text(capture)],
				},
			)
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
			var $lines = AstLines.add_node(lines, { under, field, printed: "ForOf" })
			$lines = AstLines.add_node(
				$lines,
				{
					under: $lines.count,
					field: "1",
					printed: "ForOfLoop",
				},
			)
			id = $lines.count
			$lines = AstLines.add_numbers(
				$lines,
				{
					under: id,
					field: "labels",
					printed: labels,
				},
			)
			$lines = AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "binding",
					printed: [AstLines.binding_text(binding)],
				},
			)
			$lines = AstLines.add_pattern(
				$lines,
				{
					under: id,
					field: "pattern",
					printed: pattern,
				},
			)
			$lines = AstLines.add_texts(
				$lines,
				{
					under: id,
					field: "names",
					printed: names,
				},
			)
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "iterable",
					printed: iterable,
				},
			)
			$lines = AstLines.add_statement(
				$lines,
				{
					under: id,
					field: "body",
					printed: body,
				},
			)
			$lines = AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "capture",
					printed: [AstLines.capture_text(capture)],
				},
			)
			AstLines.add_place(
				$lines,
				{
					under: id,
					field: "at",
					printed: at,
				},
			)
		}
		BlockStatement(inner) => {
			opened = AstLines.add_node(lines, { under, field, printed: "BlockStatement" })
			AstLines.add_block(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: inner,
				},
			)
		}
		Return(expression) => {
			opened = AstLines.add_node(lines, { under, field, printed: "Return" })
			AstLines.add_expression(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: expression,
				},
			)
		}
		Throw(expression, at) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Throw" })
			id = $lines.count
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "1",
					printed: expression,
				},
			)
			AstLines.add_place(
				$lines,
				{
					under: id,
					field: "2",
					printed: at,
				},
			)
		}
		Try({ block, handler, finalizer }) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Try" })
			$lines = AstLines.add_node(
				$lines,
				{
					under: $lines.count,
					field: "1",
					printed: "TryStatement",
				},
			)
			id = $lines.count
			$lines = AstLines.add_block(
				$lines,
				{
					under: id,
					field: "block",
					printed: block,
				},
			)
			$lines = match handler {
				Caught(clause) => {
					opened = AstLines.add_node(
						$lines,
						{
							under: id,
							field: "handler",
							printed: "Caught",
						},
					)
					AstLines.add_catch_clause(
						opened,
						{
							under: opened.count,
							field: "1",
							printed: clause,
						},
					)
				}
				Uncaught => AstLines.add_node(
					$lines,
					{
						under: id,
						field: "handler",
						printed: "Uncaught",
					},
				)
			}
			match finalizer {
				Finally(finally_block) => {
					opened = AstLines.add_node(
						$lines,
						{
							under: id,
							field: "finalizer",
							printed: "Finally",
						},
					)
					AstLines.add_block(
						opened,
						{
							under: opened.count,
							field: "1",
							printed: finally_block,
						},
					)
				}
				NoFinally => AstLines.add_node(
					$lines,
					{
						under: id,
						field: "finalizer",
						printed: "NoFinally",
					},
				)
			}
		}
		Switch({ discriminant, cases, scoping, capture }) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Switch" })
			$lines = AstLines.add_node(
				$lines,
				{
					under: $lines.count,
					field: "1",
					printed: "SwitchStatement",
				},
			)
			id = $lines.count
			$lines = AstLines.add_expression(
				$lines,
				{
					under: id,
					field: "discriminant",
					printed: discriminant,
				},
			)
			for { test, statements } in cases {
				$lines = AstLines.add_node(
					$lines,
					{
						under: id,
						field: "cases",
						printed: "Case",
					},
				)
				case_id = $lines.count
				$lines = match test {
					Matches(expression) => {
						opened = AstLines.add_node(
							$lines,
							{
								under: case_id,
								field: "test",
								printed: "Matches",
							},
						)
						AstLines.add_expression(
							opened,
							{
								under: opened.count,
								field: "1",
								printed: expression,
							},
						)
					}
					Otherwise => AstLines.add_node(
						$lines,
						{
							under: case_id,
							field: "test",
							printed: "Otherwise",
						},
					)
				}
				$lines = AstLines.add_statements(
					$lines,
					{
						under: case_id,
						field: "statements",
						printed: statements,
					},
				)
			}
			$lines = AstLines.add_scoping(
				$lines,
				{
					under: id,
					field: "scoping",
					printed: scoping,
				},
			)
			AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "capture",
					printed: [AstLines.capture_text(capture)],
				},
			)
		}
		Break(label) => {
			opened = AstLines.add_node(lines, { under, field, printed: "Break" })
			AstLines.add_attribute(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: AstLines.label_parts(label),
				},
			)
		}
		Continue(label) => {
			opened = AstLines.add_node(lines, { under, field, printed: "Continue" })
			AstLines.add_attribute(
				opened,
				{
					under: opened.count,
					field: "1",
					printed: AstLines.label_parts(label),
				},
			)
		}
		Labelled(number, inner) => {
			var $lines = AstLines.add_node(lines, { under, field, printed: "Labelled" })
			id = $lines.count
			$lines = AstLines.add_attribute(
				$lines,
				{
					under: id,
					field: "1",
					printed: [number.to_str()],
				},
			)
			AstLines.add_statement(
				$lines,
				{
					under: id,
					field: "2",
					printed: inner,
				},
			)
		}
		Empty => AstLines.add_node(lines, { under, field, printed: "Empty" })
	}

	add_catch_clause : AstLines.Lines, AstLines.At(Ast.CatchClause) -> AstLines.Lines
	add_catch_clause = |
		lines,
		{
			under,
			field,
			printed: { parameter, names, body, capture, at },
		},
	| {
		var $lines = AstLines.add_node(lines, { under, field, printed: "CatchClause" })
		id = $lines.count
		$lines = match parameter {
			Bound(bound) => {
				opened = AstLines.add_node(
					$lines,
					{
						under: id,
						field: "parameter",
						printed: "Bound",
					},
				)
				AstLines.add_pattern(
					opened,
					{
						under: opened.count,
						field: "1",
						printed: bound,
					},
				)
			}
			Unbound => AstLines.add_node(
				$lines,
				{
					under: id,
					field: "parameter",
					printed: "Unbound",
				},
			)
		}
		$lines = AstLines.add_texts(
			$lines,
			{
				under: id,
				field: "names",
				printed: names,
			},
		)
		$lines = AstLines.add_block(
			$lines,
			{
				under: id,
				field: "body",
				printed: body,
			},
		)
		$lines = AstLines.add_attribute(
			$lines,
			{
				under: id,
				field: "capture",
				printed: [AstLines.capture_text(capture)],
			},
		)
		AstLines.add_place(
			$lines,
			{
				under: id,
				field: "at",
				printed: at,
			},
		)
	}
}

## A small program's tree, resolved and not: a `let` and its read, the read's
## slot placed only by Resolve.
expect {
	text = "let a = 1;\na;"
	resolved = AstLines.resolved_lines_of(text)
	unresolved = AstLines.unresolved_lines_of(text)
	resolved.contains("a\t9\t2\tLocal\t0\t0\n") and unresolved.contains("a\t9\t2\tUnresolved\n")
}
