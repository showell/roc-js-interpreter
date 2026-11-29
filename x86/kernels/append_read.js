// append_read.js: a string built by SIZE appends of "ab", then read: its
// length and a checksum of its bytes, so node's ropes pay their flattening
// cost, as Roc's buffer and ours pay theirs. append_read.kava is the same
// program with its string owned, which js-x86 is to append in place;
// append_read.roc is its Roc twin.
const SIZE = 20000;

function main() {
  let s = "";
  for (let i = 0; i < SIZE; i++) s = s + "ab";
  let sum = 0;
  for (let i = 0; i < s.length; i++) sum = (sum * 31 + s.charCodeAt(i)) % 1000003;
  console.log(s.length, sum);
}

main();
