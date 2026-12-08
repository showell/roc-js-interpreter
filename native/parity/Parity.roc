app [main!] { pf: platform "../platform/main.roc" }

## The parity app: one program, built twice, on Roc's default platform and on
## the native platform, whose every mode must behave the same on both, byte
## for byte (stdout, stderr and exit status).
## quality_assurance/check_native_platform_parity.shale builds
## it both ways (the default platform's copy is this file with the header and
## the import taken out and `Echo.write!` written `echo!`) and holds each
## mode; built on the counting host, the seam modes also hold the host's
## allocations to its frees (native/README.md, "The seam").
##
##   Parity <mode> [<number>]

import pf.Echo

## A recursion with no tail call, to overflow the stack.
deep : U64 -> U64
deep = |depth| if depth == 0 {
	0
} else {
	1 + deep(depth - 1)
}

## `count` x's.
xs : U64 -> Str
xs = |count| Str.from_utf8(List.repeat(120, count)) ?? crash "xs: x is ASCII"

## The argument after the mode; a mode that needs one and lacks it crashes.
number_text : List(Str) -> Str
number_text = |arguments| arguments.get(1) ?? crash "parity: this mode takes a number after it"

## The number after the mode, as a count.
count_of : List(Str) -> U64
count_of = |arguments| U64.from_str(number_text(arguments)) ?? crash "parity: the count isn't a U64"

main! = |arguments| {
	match arguments.first() {
		Err(_) => {
			Echo.write!("no mode\n")
			Ok({})
		}
		Ok(mode) => run_mode!(mode, arguments)
	}
}

## One mode of the app, `mode` being the first argument.
run_mode! : Str, List(Str) => Try({}, [Exit(I8)])
run_mode! = |mode, arguments| {
	if mode == "args" {
		Echo.write!("count ${arguments.len().to_str()}\n")
		for argument in arguments {
			Echo.write!("[${argument}] ${argument.count_utf8_bytes().to_str()}\n")
		}
		Ok({})
	} else if mode == "crash" {
		crash "boom here"
	} else if mode == "expect" {
		count = count_of(arguments)
		expect count == 7
		Echo.write!("after expect\n")
		Ok({})
	} else if mode == "expect_exit" {
		count = count_of(arguments)
		expect count == 7
		Err(Exit(2))
	} else if mode == "dbg" {
		count = count_of(arguments)
		dbg count
		dbg "two\nlines"
		Echo.write!("after dbg\n")
		Ok({})
	} else if mode == "overflow" {
		small = U8.from_str(number_text(arguments)) ?? crash "parity: overflow takes a U8"
		sum = small + 200
		Echo.write!("sum ${sum.to_str()}\n")
		Ok({})
	} else if mode == "div" {
		divisor = I64.from_str(number_text(arguments)) ?? crash "parity: div takes an I64"
		quotient = 10 // divisor
		Echo.write!("div ${quotient.to_str()}\n")
		Ok({})
	} else if mode == "deep" {
		Echo.write!("deep ${deep(count_of(arguments)).to_str()}\n")
		Ok({})
	} else if mode == "spin" {
		# Runs until a signal stops it (check_native_platform_parity.shale's timeout sends one).
		limit = count_of(arguments)
		var $i = 0
		var $sum = 0
		while $i < limit {
			$sum = ($sum + $i) % 1000003
			$i = $i + 1
		}
		Echo.write!("spun ${$sum.to_str()}\n")
		Ok({})
	} else if mode == "big" {
		line = xs(1000)
		lines = count_of(arguments)
		var $i = 0
		while $i < lines {
			Echo.write!(line)
			Echo.write!("\n")
			$i = $i + 1
		}
		Ok({})
	} else if mode == "alloc_huge" {
		# One allocation of the count's bytes: roc_alloc's failure.
		Echo.write!("${List.repeat(1, count_of(arguments)).len().to_str()}\n")
		Ok({})
	} else if mode == "grow_huge" {
		# A list grown by appends to the count's bytes: roc_realloc's failure.
		limit = count_of(arguments)
		var $grown = []
		var $k = 0
		while $k < limit {
			$grown = $grown.append(1)
			$k = $k + 1
		}
		Echo.write!("${$grown.len().to_str()}\n")
		Ok({})
	} else if mode == "exit" {
		Err(Exit(I8.from_str(number_text(arguments)) ?? crash "parity: exit takes an I8"))
	} else {
		echo_kind!(mode, count_of(arguments))
	}
}

## The seam's modes: each Str kind echoed `times` times, so the counting host
## can hold its allocations to its frees.
echo_kind! : Str, U64 => Try({}, [Exit(I8)])
echo_kind! = |kind, times| {
	shared = xs(200)
	var $i = 0
	while $i < times {
		if kind == "literal" {
			Echo.write!("a literal that is well over twenty-three bytes long\n")
		} else if kind == "small" {
			Echo.write!("hi${$i.to_str()}\n")
		} else if kind == "big" {
			Echo.write!(xs(100 + $i))
		} else if kind == "shared" {
			Echo.write!(shared)
		} else if kind == "slice" {
			Echo.write!(xs(100 + $i).drop_prefix("xx"))
		} else if kind == "split" {
			joined = Str.concat(xs(100 + $i), ",yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy")
			for piece in joined.split_on(",") {
				Echo.write!(piece)
			}
		} else if kind == "unique" {
			# A Str of refcount one that is no slice: echo frees it.
			Echo.write!(Str.concat(xs(100 + $i), "z"))
		} else if kind == "empty" {
			Echo.write!("")
		} else if kind == "grow" {
			var $grown = []
			var $k = 0
			while $k < 5000 {
				$grown = $grown.append($k)
				$k = $k + 1
			}
			# The sum, so a realloc that drops or mangles bytes shows.
			var $checksum = 0
			for item in $grown {
				$checksum = $checksum + item
			}
			Echo.write!("${$grown.len().to_str()} ${$checksum.to_str()}\n")
		} else if kind == "lossy" {
			Echo.write!(Str.from_utf8_lossy([255, 104, 105]))
		} else {
			Echo.write!("unknown kind ${kind}\n")
		}
		$i = $i + 1
	}
	Echo.write!("\n")
	Ok({})
}
