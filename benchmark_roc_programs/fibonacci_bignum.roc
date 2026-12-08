# The Fibonacci race, benchmark_races/fib/fib_race.js, in Roc, as an executable:
# compute F(N), the Nth Fibonacci number, and print it (FibonacciBignum.roc,
# which fibonacci_bignum_wasm.roc shares, holds the race). It prints the same
# lines as the JS, so benchmark_races/run_fib_race.shale's checks hold it the same way. Built
# with --opt=speed for the race.
import FibonacciBignum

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
	done = FibonacciBignum.race(count)
	digits100 = FibonacciBignum.text(done.digits100)
	digits = FibonacciBignum.digits_of(done.larger_limbs)
	length = digits.len()
	f100 = FibonacciBignum.f100
	if digits100 == f100 {
		echo!("F(100) is ${f100}, as expected\n")
	} else {
		echo!("F(100) is ${digits100}, not ${f100}\n")
	}
	ends1000 = FibonacciBignum.text(
		done.digits1000.sublist({ start: done.digits1000.len() - 12, len: 12 }),
	)
	echo!("F(1000) ends ${ends1000}\n")
	echo!("F(${count.to_str()}): ${length.to_str()} digits\n")
	first = FibonacciBignum.text(digits.sublist({ start: 0, len: 20 }))
	last = FibonacciBignum.text(digits.sublist({ start: length - 20, len: 20 }))
	echo!("first digits ${first}, last digits ${last}\n")
	echo!("${FibonacciBignum.text(digits)}\n")
	Ok({})
}
