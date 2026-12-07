app [race_bytes] { pf: platform "../roc_wasm_race_platform/main.roc" }

# The Fibonacci race in Roc as a WebAssembly module (FibonacciRace.roc,
# which fibonacci_race.roc shares), on the Roc wasm races' platform. Its host
# reads N from the module's WASI arguments, so nothing of the race is known
# when Roc compiles it, and writes the bytes this answers to stdout: the
# lines fibonacci_race.roc prints, the same, as x86/race.shale checks.
import FibonacciRace

## The race's lines, each ending in a newline, as the bytes the host writes.
race_bytes : List(U64) -> List(U8)
race_bytes = |numbers| {
	count = match numbers {
		[given] if given >= 1000 => given
		_ => crash "usage: fib_race N, N at least 1000"
	}
	done = FibonacciRace.race(count)
	digits100 = FibonacciRace.text(done.digits100)
	digits = FibonacciRace.digits_of(done.larger_limbs)
	length = digits.len()
	f100 = FibonacciRace.f100
	f100_line = if digits100 == f100 {
		"F(100) is ${f100}, as expected\n"
	} else {
		"F(100) is ${digits100}, not ${f100}\n"
	}
	ends1000 = FibonacciRace.text(
		done.digits1000.sublist({ start: done.digits1000.len() - 12, len: 12 }),
	)
	first = FibonacciRace.text(digits.sublist({ start: 0, len: 20 }))
	last = FibonacciRace.text(digits.sublist({ start: length - 20, len: 20 }))
	race_lines = [
		f100_line,
		"F(1000) ends ${ends1000}\n",
		"F(${count.to_str()}): ${length.to_str()} digits\n",
		"first digits ${first}, last digits ${last}\n",
		"${FibonacciRace.text(digits)}\n",
	]
	Str.join_with(race_lines, "").to_utf8()
}
