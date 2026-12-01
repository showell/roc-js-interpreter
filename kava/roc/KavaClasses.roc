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

	## The program's classes, by their names, and the names of every typed
	## class's fields and methods: each lookup a program's walks make is one
	## search, never a scan of the classes, so a program of many classes
	## costs its walks no more a class than a program of few.
	Classes : { by_name : Dict(Str, KavaClasses.Class), typed_members : Set(Str) }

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
	} -> KavaClasses.Classes
	classes_of = |tree, { fields, mentioned, signed }| {
		var $parts = Dict.empty()
		for statement in tree.statements {
			match statement {
				Declare(_, declarators) => {
					for declarator in declarators {
						$parts = KavaClasses.with_declarator($parts, declarator)
					}
				}
				_ => {}
			}
		}
		# Each class's own fields, in the order they are declared: the map lets
		# go of the list before it grows, so it grows in place.
		var $own = Dict.empty()
		for field in fields {
			before = $own.get(field.class_name) ?? []
			$own = $own.insert(field.class_name, [])
			$own = $own.insert(field.class_name, before.append((field.name, field.shape)))
		}
		owned = $own
		named = Set.from_list(mentioned)
		signs = Set.from_list(signed)
		var $read = []
		for (_, class) in $parts.to_list() {
			own = owned.get(class.name) ?? []
			constructor_signed = match class.constructor {
				Written(at) => signs.contains(at)
				Unwritten => False
			}
			is_named = named.contains(class.name)
			is_method_signed = class.methods.any(|method| signs.contains(method.at))
			is_signed_anywhere = is_method_signed or constructor_signed
			typed = !own.is_empty() or is_named or is_signed_anywhere
			$read = $read.append({ ..class, fields: own, typed })
		}
		KavaClasses.classes_by_name(KavaClasses.typed_along($read))
	}

	## The classes by their names, with their typed members' names.
	classes_by_name : List(KavaClasses.Class) -> KavaClasses.Classes
	classes_by_name = |classes| {
		var $by_name = Dict.empty()
		var $members = Set.empty()
		for class in classes {
			$by_name = $by_name.insert(class.name, class)
			if class.typed {
				for (field_name, _) in class.fields {
					$members = $members.insert(field_name)
				}
				for method in class.methods {
					$members = $members.insert(method.name)
				}
			}
		}
		{ by_name: $by_name, typed_members: $members }
	}

	## The classes with a typed class's parents and children typed too.
	typed_along : List(KavaClasses.Class) -> List(KavaClasses.Class)
	typed_along = |classes| {
		var $classes = classes
		var $changed = True
		while $changed {
			$changed = False
			current = $classes
			var $typed_names = Set.empty()
			var $typed_parents = Set.empty()
			for class in current {
				if class.typed {
					$typed_names = $typed_names.insert(class.name)
					$typed_parents = $typed_parents.insert(class.parent)
				}
			}
			typed_names = $typed_names
			typed_parents = $typed_parents
			var $next = []
			for class in current {
				parent_typed = typed_names.contains(class.parent)
				child_typed = typed_parents.contains(class.name)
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
	with_declarator : Dict(Str, KavaClasses.Class), Ast.Declarator -> Dict(Str, KavaClasses.Class)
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
	with_class_changed : Dict(Str, KavaClasses.Class),
	{
		class_name : Str,
		change : KavaClasses.Class -> KavaClasses.Class,
	} -> Dict(Str, KavaClasses.Class)
	with_class_changed = |classes, { class_name, change }| {
		found = classes.get(class_name) ?? {
			name: class_name,
			parent: "",
			fields: [],
			methods: [],
			constructor: Unwritten,
			typed: False,
		}
		classes.insert(class_name, change(found))
	}

	## The class of that name, if the program declares it.
	class_named : KavaClasses.Classes, Str -> Try(KavaClasses.Class, [NotFound])
	class_named = |classes, class_name| match classes.by_name.get(class_name) {
		Ok(class) => Ok(class)
		Err(KeyNotFound) => Err(NotFound)
	}

	## A field's type, the class's own or its parents', nearest first.
	field_of : KavaClasses.Classes,
	{
		class_name : Str,
		name : Str,
	} -> Try(KavaTypes.Shape, [NotFound])
	field_of = |classes, { class_name, name }| {
		var $at = class_name
		var $steps = 0
		while $at != "" and $steps <= classes.by_name.len() {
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
	method_of : KavaClasses.Classes, { class_name : Str, name : Str } -> Try(Ast.Where, [NotFound])
	method_of = |classes, { class_name, name }| {
		var $at = class_name
		var $steps = 0
		while $at != "" and $steps <= classes.by_name.len() {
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
	descends : KavaClasses.Classes, { child : Str, ancestor : Str } -> Bool
	descends = |classes, { child, ancestor }| {
		var $at = child
		var $steps = 0
		while $at != "" and $steps <= classes.by_name.len() {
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
		classes = KavaClasses.classes_by_name([
			class("A", ""),
			class("B", "A"),
			class("C", "B"),
			class("D", ""),
		])
		is_c_an_a = KavaClasses.descends(classes, { child: "C", ancestor: "A" })
		is_d_an_a = KavaClasses.descends(classes, { child: "D", ancestor: "A" })
		is_c_an_a and !is_d_an_a
	}

	## Whether any typed class declares a field of the name, or has a method
	## of the name: what a write or a call on an unknown value could reach.
	has_typed_member : KavaClasses.Classes, Str -> Bool
	has_typed_member = |classes, name| classes.typed_members.contains(name)
}
