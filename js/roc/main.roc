# The JavaScript subset's front end as a package: the lexer, the parser (with
# the resolver it runs) and the compiler to bytecode, with the shapes they
# make, and the VM (its value rules, its machine and its loop, Vm), which
# kava-compiler's port transpiles, typed through this package. x86/ imports
# it to compile a program as js-vm compiles it, then lowers the bytecode to
# x86-64; kava/ imports the lexer and the parser to read KavaScript, whose
# additions are spelled in the subset's own tokens.
package
	[
		ArrayRules,
		Ast,
		AstLines,
		BuiltinRules,
		Bytecode,
		Canvas,
		CollectionRules,
		Collector,
		Compile,
		Events,
		InstructionSamples,
		Lexer,
		Machine,
		Parser,
		StringRules,
		Successors,
		TokenLines,
		ValueRules,
		Vm,
	]
	{}
