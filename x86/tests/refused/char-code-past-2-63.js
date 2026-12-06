// stops: x86: `String.fromCharCode` of a code past ASCII is not compiled yet
// A code past 2^63 is taken modulo 2^16 (node's 2048 here), past ASCII, so
// it stops; x86 once read every code past 2^63 as 0 and printed it.
const odd = String.fromCharCode(Infinity, NaN, -Infinity, 1e300, 65.9, 65601, 9007199254740992);
for (let i = 0; i < odd.length; i++) console.log(i, odd.charCodeAt(i));
console.log(String.fromCharCode(9223372036854777856).charCodeAt(0));
