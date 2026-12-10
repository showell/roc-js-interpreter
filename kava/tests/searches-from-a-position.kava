// Searches from a position, kava's own `indexOfFrom(s, t, start)`, which
// every build writes as JavaScript's `s.indexOf(t, start)` and js-x86
// compiles as that call. Moved here from x86/tests/methods.kava and
// places-made-numbers.kava, whose programs strip byte for byte and so hold
// no `indexOfFrom`; an `includes` from a position is `indexOfFrom(...) >= 0`.

// A position inside, past the end, and an empty search there.
const s = "Hello, World";
console.log(indexOfFrom(s, "l", 4), indexOfFrom(s, "", 99), indexOfFrom(s, "lo, ", 5) >= 0, indexOfFrom("aaa", "aa", 1));

// Places that are not numbers, each made a number as node makes it
// (ToNumber: a string by its digits, null 0, a boolean 0 or 1, undefined
// NaN, so 0 as a place).
for (const p of ["1", "-1", null, true, false, undefined, " 2 ", ""]) {
  console.log("[" + p + "]", indexOfFrom("abab", "a", p), indexOfFrom("abab", "a", p) >= 0);
}

// Text that is no number at all is NaN, so a place of 0 (x86 once kept a
// stale register for it in the search from a position).
console.log(indexOfFrom("abc", "a", "q"), indexOfFrom("abc", "a", "q") >= 0, indexOfFrom("abc", "c", "q"));
