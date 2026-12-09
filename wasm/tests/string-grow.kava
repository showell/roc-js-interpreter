// A string grown in a loop until the bump allocator's blocks, never freed,
// pass many of the memory's 64 KiB pages, so memory.grow runs again and
// again: about 16 MB made in all.
let big = "";
for (let i = 0; i < 2000; i++) {
  big += "abcdefgh";
}
console.log(big.length, big === big + "" ? "same" : "differs");
