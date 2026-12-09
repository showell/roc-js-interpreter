## The native platform: Roc's default platform (the one built into the
## compiler, which a header naming no platform gets) redone with a host of
## our own, host.c beside this file, whose memory comes from glibc's malloc
## instead of brk alone. kava, KavaDrafts, js-x86 and js-to-wasm are built
## on it; native/README.md says why and what is held the same.
##
## An app is one effectful function, `main!`, given the command line's
## arguments after the program's own name, as the default platform gives
## them; its one effect is `Echo.write!`, the default's `echo!`: text to
## stdout, as it is, with no newline added. `Err(Exit(code))` exits with
## that code.
##
## The host hands each argument over as its bytes, already valid UTF-8: it
## replaces each byte that starts no valid sequence with U+FFFD, as the
## default platform does (not `Str.from_utf8_lossy`, which replaces a bad
## sequence's maximal part once: quality_assurance/check_native_platform_parity.shale's `args` case
## tells the two apart), and this platform makes each a Str.
platform ""
	requires {
		main! : List(Str) => Try({}, [Exit(I8)])
	}
	exposes [Echo]
	packages {}
	provides { "roc_main": main_for_host! }
	hosted { "roc_echo_line": Echo.write! }
	targets: {
		x64musl: {
			inputs: [app],
			output: Archive,
		},
	}

import Echo

## The app's exit status for the host. An argument that isn't UTF-8 is the
## host's broken promise, so it crashes, named.
main_for_host! : List(List(U8)) => I8
main_for_host! = |arguments| {
	texts = arguments.map(
		|bytes|
			match Str.from_utf8(bytes) {
				Ok(text) => text
				Err(_) => crash "main_for_host!: the host handed over an argument that isn't UTF-8"
			},
	)
	match main!(texts) {
		Ok({}) => 0
		Err(Exit(code)) => code
	}
}
