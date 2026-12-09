// stops: x86: out of memory: a block of more than the heap's 2 GiB was asked for
// A length of 2^28 - 1, whose record asks 16 bytes past the heap's 2 GiB:
// the allocator's own bound stops it, before the pages are sought.
console.log("before");
const xs = Array.from({ length: 268435455 });
console.log(xs.length);
