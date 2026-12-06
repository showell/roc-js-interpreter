// stops: x86: `String.fromCharCode` of a code past ASCII is not compiled yet
// Codes past 2^63 among many, each modulo 2^16 (2^64 + 4096 is 4096, past
// ASCII), so it stops; x86 once read them as 0.
console.log(String.fromCharCode(65, 66).length);
console.log(String.fromCharCode(65, 18446744073709555712, -9223372036854777856).charCodeAt(1));
