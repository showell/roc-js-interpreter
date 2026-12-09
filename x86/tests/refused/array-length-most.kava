// stops: x86: out of memory: a block of more than the heap's 2 GiB was asked for
// A length of 2^32 - 1, node's last, throws no RangeError (node runs out
// of memory filling it): the heap's 2 GiB bound stops it here, as before.
console.log("before");
const xs = Array.from({ length: 4294967295 });
console.log(xs.length);
