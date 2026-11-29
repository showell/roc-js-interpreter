## This module holds what the type rules (KavaTyping.roc) know of a
## program's classes: each class's parent, its declared fields, its methods
## and its constructor, read from the subset's tree, where a class is
## desugared into plain functions (js/roc/ClassDesugaring.roc): `#extends C`
## names its parent, `#methods C` is its table of methods, and `#construct
## C` its constructor. The fields come from the reader's facts, since the
## subset has no fields and the tree never holds them.
##
## **A CLASS IS TYPED** when a type names it, it declares a field, or one of
## its methods or its constructor has a typed parameter or result; and so is
## every class it extends or that extends it, since a parent's untyped
## method could change a child's typed field, and a child's instance fits
## its parent's places. Only a typed class's instances, and its methods'
## `this`, have its type: an untyped class's code compiles as it does
## today.
import js.Ast
import KavaTypes

KavaClasses :: [].{
	Class : {
		name : Str,
		parent : Str,
		fields : List((Str, KavaTypes.Shape)),
		methods : List({ name : Str, at : Ast.Where }),
		constructor : [Written(Ast.Where), Unwritten],
		typed : Bool,
	}

	## A declared field, by its class.
	Field : {
		class_name : Str,
		name : Str,
		shape : KavaTypes.Shape,
	}

	## The program's classes, from its top-level statements, and whether
	## each is typed: `mentioned` holds each class a type names, and `signed`
	## the place of each function with a typed parameter or result.
	classes_of : Ast.Program,
	{
		fields : List(KavaClasses.Field),
		mentioned : List(Str),
		signed : List(Ast.Where),
	} -> List(KavaClasses.Class)
	classes_of = |tree, { fields, mentioned, signed }| {
		var $classes = []
		for statement in tree.statements {
			match statement {
				Declare(_, declarators) => {
					for declarator in declarators {
						$classes = KavaClasses.with_declarator($classes, declarator)
					}
				}
				_ => {}
			}
		}
		read = $classes.map(
			|class| {
				own = fields.keep_if(|field| field.class_name == class.name)
				is_signed = |method| signed.contains(method.at)
				constructor_signed = match class.constructor {
					Written(at) => signed.contains(at)
					Unwritten => False
				}
				is_named = mentioned.contains(class.name)
				is_signed_anywhere = class.methods.any(is_signed) or constructor_signed
				typed = !own.is_empty() or is_named or is_signed_anywhere
				{
					..class,
					fields: own.map(|field| (field.name, field.shape)),
					typed,
				}
			},
		)
		KavaClasses.typed_along(read)
	}

	## The classes with a typed class's parents and children typed too.
	typed_along : List(KavaClasses.Class) -> List(KavaClasses.Class)
	typed_along = |classes| {
		var $classes = classes
		var $changed = True
		while $changed {
			$changed = False
			current = $classes
			var $next = []
			for class in current {
				parent_typed = current.any(|other| other.name == class.parent and other.typed)
				child_typed = current.any(|other| other.parent == class.name and other.typed)
				if !class.typed and (parent_typed or child_typed) {
					$changed = True
					$next = $next.append({ ..class, typed: True })
				} else {
					$next = $next.append(class)
				}
			}
			$classes = $next
		}
		$classes
	}

	## A class's parts, from one of the declarators its desugaring writes.
	with_declarator : List(KavaClasses.Class), Ast.Declarator -> List(KavaClasses.Class)
	with_declarator = |classes, declarator| match (declarator.pattern, declarator.init) {
		(Leaf(ToName(name, _, _)), Initialized(init)) =>
			if name.starts_with("#methods ") {
				class_name = name.drop_prefix("#methods ")
				# Each field of the table that holds a function: the parent's
				# methods, spread in, and each `super` key's value are reads.
				parts = match init {
					ObjectLit(written) => written
					_ => []
				}
				var $methods = []
				for part in parts {
					match part {
						Field({ key, value: Function(boxed) }) => {
							$methods = $methods.append({ name: key, at: boxed.unbox().at })
						}
						_ => {}
					}
				}
				methods = $methods
				KavaClasses.with_class_changed(
					classes,
					{ class_name, change: |class| { ..class, methods } },
				)
			} else if name.starts_with("#construct ") {
				class_name = name.drop_prefix("#construct ")
				constructor = match init {
					Function(boxed) => Written(boxed.unbox().at)
					_ => Unwritten
				}
				KavaClasses.with_class_changed(
					classes,
					{ class_name, change: |class| { ..class, constructor } },
				)
			} else if name.starts_with("#extends ") {
				class_name = name.drop_prefix("#extends ")
				parent = match init {
					Name(parent_name, _, _) => parent_name
					_ => ""
				}
				KavaClasses.with_class_changed(
					classes,
					{ class_name, change: |class| { ..class, parent } },
				)
			} else {
				classes
			}
		_ => classes
	}

	## The classes with the one named changed, made first when it is new.
	with_class_changed : List(KavaClasses.Class),
	{
		class_name : Str,
		change : KavaClasses.Class -> KavaClasses.Class,
	} -> List(KavaClasses.Class)
	with_class_changed = |classes, { class_name, change }| {
		found = classes.find_first(|class| class.name == class_name) ?? {
			name: class_name,
			parent: "",
			fields: [],
			methods: [],
			constructor: Unwritten,
			typed: False,
		}
		classes.drop_if(|class| class.name == class_name).append(change(found))
	}

	## The class of that name, if the program declares it.
	class_named : List(KavaClasses.Class), Str -> Try(KavaClasses.Class, [NotFound])
	class_named = |classes, class_name| classes.find_first(|class| class.name == class_name)

	## A field's type, the class's own or its parents', nearest first.
	field_of : List(KavaClasses.Class),
	{
		class_name : Str,
		name : Str,
	} -> Try(KavaTypes.Shape, [NotFound])
	field_of = |classes, { class_name, name }| {
		var $at = class_name
		var $steps = 0
		while $at != "" and $steps <= classes.len() {
			match KavaClasses.class_named(classes, $at) {
				Ok(class) => {
					match class.fields.find_first(|(field_name, _)| field_name == name) {
						Ok((_, shape)) => {
							return Ok(shape)
						}
						Err(NotFound) => {
							$at = class.parent
						}
					}
				}
				Err(NotFound) => {
					$at = ""
				}
			}
			$steps = $steps + 1
		}
		Err(NotFound)
	}

	## A method's place, the class's own or its parents', nearest first.
	method_of : List(KavaClasses.Class),
	{
		class_name : Str,
		name : Str,
	} -> Try(Ast.Where, [NotFound])
	method_of = |classes, { class_name, name }| {
		var $at = class_name
		var $steps = 0
		while $at != "" and $steps <= classes.len() {
			match KavaClasses.class_named(classes, $at) {
				Ok(class) => {
					match class.methods.find_first(|method| method.name == name) {
						Ok(method) => {
							return Ok(method.at)
						}
						Err(NotFound) => {
							$at = class.parent
						}
					}
				}
				Err(NotFound) => {
					$at = ""
				}
			}
			$steps = $steps + 1
		}
		Err(NotFound)
	}

	## Whether `child` is `ancestor` or extends it.
	descends : List(KavaClasses.Class), { child : Str, ancestor : Str } -> Bool
	descends = |classes, { child, ancestor }| {
		var $at = child
		var $steps = 0
		while $at != "" and $steps <= classes.len() {
			if $at == ancestor {
				return True
			}
			$at = match KavaClasses.class_named(classes, $at) {
				Ok(class) => class.parent
				Err(NotFound) => ""
			}
			$steps = $steps + 1
		}
		False
	}

	## A class extends its parent's parent too, and no class extends a
	## stranger.
	expect {
		class = |name, parent| {
			name,
			parent,
			fields: [],
			methods: [],
			constructor: Unwritten,
			typed: True,
		}
		classes = [
			class("A", ""),
			class("B", "A"),
			class("C", "B"),
			class("D", ""),
		]
		is_c_an_a = KavaClasses.descends(classes, { child: "C", ancestor: "A" })
		is_d_an_a = KavaClasses.descends(classes, { child: "D", ancestor: "A" })
		is_c_an_a and !is_d_an_a
	}

	## Whether any typed class declares a field of the name, or has a method
	## of the name: what a write or a call on an unknown value could reach.
	has_typed_member : List(KavaClasses.Class), Str -> Bool
	has_typed_member = |classes, name| classes.any(
		|class| class.typed and (
			class.fields.any(
				|
					(field_name, _),
				| field_name == name,
			) or class.methods.any(|method| method.name == name)
		),
	)
}
