app [main!] { pf: platform "../platform/main.roc" }

## The parity app: one program, built twice, on Roc's default platform and on
## the native platform, whose every mode must behave the same on both, byte
## for byte (stdout, stderr and exit status). tools/native_parity.shale builds it
## both ways (the default platform's copy is this file with the header and
## the import taken out and `Echo.line!` written `echo!`) and holds each
## mode; built on the counting host, the seam modes also hold the host's
## allocations to its frees (native/README.md, "The seam").
##
##   Parity <mode> [n]

import pf.Echo

## A recursion with no tail call, to overflow the stack.
deep : U64 -> U64
deep = |n| if n == 0 {
	0
} else {
	1 + deep(n - 1)
}

## `n` x's.
xs : U64 -> Str
xs = |n| Str.from_utf8(List.repeat(120, n)) ?? ""

main! = |arguments| {
	mode = arguments.get(0) ?? ""
	n = U64.from_str(arguments.get(1) ?? "0") ?? 0
	if mode == "args" {
		Echo.line!("count ${arguments.len().to_str()}\n")
		for a in arguments {
			Echo.line!("[${a}] ${a.count_utf8_bytes().to_str()}\n")
		}
		Ok({})
	} else if mode == "crash" {
		crash "boom here"
	} else if mode == "expect" {
		expect n == 7
		Echo.line!("after expect\n")
		Ok({})
	} else if mode == "expect_exit" {
		expect n == 7
		Err(Exit(2))
	} else if mode == "dbg" {
		dbg n
		dbg "two\nlines"
		Echo.line!("after dbg\n")
		Ok({})
	} else if mode == "overflow" {
		x = U8.from_str(arguments.get(1) ?? "0") ?? 0
		y = x + 200
		Echo.line!("sum ${y.to_str()}\n")
		Ok({})
	} else if mode == "div" {
		x = I64.from_str(arguments.get(1) ?? "0") ?? 0
		y = 10 // x
		Echo.line!("div ${y.to_str()}\n")
		Ok({})
	} else if mode == "deep" {
		Echo.line!("deep ${deep(n).to_str()}\n")
		Ok({})
	} else if mode == "spin" {
		# Runs until a signal stops it (parity.shale's timeout sends one).
		var $i = 0
		var $sum = 0
		while $i < n {
			$sum = ($sum + $i) % 1000003
			$i = $i + 1
		}
		Echo.line!("spun ${$sum.to_str()}\n")
		Ok({})
	} else if mode == "big" {
		line = xs(1000)
		var $i = 0
		while $i < n {
			Echo.line!(line)
			Echo.line!("\n")
			$i = $i + 1
		}
		Ok({})
	} else if mode == "alloc_huge" {
		# One allocation of n bytes: roc_alloc's failure.
		Echo.line!("${List.repeat(1, n).len().to_str()}\n")
		Ok({})
	} else if mode == "grow_huge" {
		# A list grown by appends to n bytes: roc_realloc's failure.
		var $l = []
		var $k = 0
		while $k < n {
			$l = $l.append(1)
			$k = $k + 1
		}
		Echo.line!("${$l.len().to_str()}\n")
		Ok({})
	} else if mode == "exit" {
		Err(Exit(I8.from_str(arguments.get(1) ?? "0") ?? 0))
	} else {
		seam!(mode, n)
	}
}

## The seam's modes: each Str kind echoed `n` times, so the counting host can
## hold its allocations to its frees.
seam! : Str, U64 => Try({}, [Exit(I8)])
seam! = |mode, n| {
	shared = xs(200)
	var $i = 0
	while $i < n {
		if mode == "literal" {
			Echo.line!("a literal that is well over twenty-three bytes long\n")
		} else if mode == "small" {
			Echo.line!("hi${$i.to_str()}\n")
		} else if mode == "big" {
			Echo.line!(xs(100 + $i))
		} else if mode == "shared" {
			Echo.line!(shared)
		} else if mode == "slice" {
			Echo.line!(xs(100 + $i).drop_prefix("xx"))
		} else if mode == "split" {
			s = Str.concat(xs(100 + $i), ",yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy")
			for piece in s.split_on(",") {
				Echo.line!(piece)
			}
		} else if mode == "unique" {
			# A Str of refcount one that is no slice: echo frees it.
			Echo.line!(Str.concat(xs(100 + $i), "z"))
		} else if mode == "empty" {
			Echo.line!("")
		} else if mode == "grow" {
			var $l = []
			var $k = 0
			while $k < 5000 {
				$l = $l.append($k)
				$k = $k + 1
			}
			Echo.line!("${$l.len().to_str()}\n")
		} else if mode == "lossy" {
			Echo.line!(Str.from_utf8_lossy([255, 104, 105]))
		} else {
			Echo.line!("unknown mode ${mode}\n")
		}
		$i = $i + 1
	}
	Echo.line!("\n")
	Ok({})
}
