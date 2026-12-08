# The Fibonacci race, x86/race/fib_race.js, in Roc, as an executable:
# compute F(N), the Nth Fibonacci number, and print it (FibonacciRace.roc,
# which fibonacci_race_wasm.roc shares, holds the race). It prints the same
# lines as the JS, so x86/race.shale's checks hold it the same way. Built
# with --opt=speed for the race.
import FibonacciRace

# N comes from the command line, so that nothing of the race is known when
# the program is compiled: Roc runs at compile time any call whose arguments
# are all known then.
main! = |arguments| {
	count = match arguments.get(0) {
		Ok(word) =>
			match U64.from_str(word) {
				Ok(given) if given >= 1000 => given
				_ => crash "usage: fib_race N, N at least 1000"
			}
		Err(_) => crash "usage: fib_race N, N at least 1000"
	}
	done = FibonacciRace.race(count)
	digits100 = FibonacciRace.text(done.digits100)
	digits = FibonacciRace.digits_of(done.larger_limbs)
	length = digits.len()
	f100 = FibonacciRace.f100
	if digits100 == f100 {
		echo!("F(100) is ${f100}, as expected\n")
	} else {
		echo!("F(100) is ${digits100}, not ${f100}\n")
	}
	ends1000 = FibonacciRace.text(
		done.digits1000.sublist({ start: done.digits1000.len() - 12, len: 12 }),
	)
	echo!("F(1000) ends ${ends1000}\n")
	echo!("F(${count.to_str()}): ${length.to_str()} digits\n")
	first = FibonacciRace.text(digits.sublist({ start: 0, len: 20 }))
	last = FibonacciRace.text(digits.sublist({ start: length - 20, len: 20 }))
	echo!("first digits ${first}, last digits ${last}\n")
	echo!("${FibonacciRace.text(digits)}\n")
	Ok({})
}
