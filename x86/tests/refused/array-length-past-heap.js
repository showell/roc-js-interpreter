// stops: x86: out of memory: a block of more than the heap's 2 GiB was asked for
// A length of 2^45, whose 8-byte items would reach the header's kind bits:
// the count's bound stops it, or the shared path's without it. Node throws
// `RangeError: Invalid array length` here, uncaught, and exits 1.
console.log("before");
const xs = Array.from({ length: 35184372088832 });
console.log(xs.length);
