// stops: x86: out of memory: a block of more than the heap's 2 GiB was asked for
// A length of 2^62, whose 8-byte items' bytes wrap 64 bits to a 24-byte ask:
// the count's own bound stops it. Node throws `RangeError: Invalid array
// length` here, uncaught, and exits 1.
console.log("before");
const xs = Array.from({ length: 4611686018427387904 });
console.log(xs.length);
