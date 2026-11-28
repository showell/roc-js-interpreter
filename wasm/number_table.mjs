// The generator of wasm/roc/NumberTable.roc, Schubfach's table of powers of
// ten (wasm/roc/NumberText.roc's header). Run from the repository's root,
//
//   node wasm/number_table.mjs > wasm/roc/NumberTable.roc
//
// and the file it writes is the one checked in: NumberText's expects hold a
// few of its entries to values worked out apart, and wasm/programs.shale's
// sweep holds every printed number to node's.
//
// For each k from -324 to 292, g is floor(10^-k * 2^(125 - r)) + 1, where r
// is floor(log2(10^-k)), so 2^125 < g < 2^126: the 126 leading bits of 10^-k,
// rounded up. It is split as Giulietti's g1 (g's bits above the low 63) and
// g0 (its low 63 bits). BigInt makes each exactly.
const K_MIN = -324;
const K_MAX = 292;

function bit_length(x) {
  return x.toString(2).length;
}

function g_of(k) {
  const e = -k;
  if (e >= 0) {
    const p = 10n ** BigInt(e);
    const shift = 125 - (bit_length(p) - 1);
    return (shift >= 0 ? p << BigInt(shift) : p >> BigInt(-shift)) + 1n;
  }
  // 10^e is 1 / p, and p is no power of two, so floor(log2(1 / p)) is
  // -bit_length(p).
  const p = 10n ** BigInt(-e);
  return (1n << BigInt(125 + bit_length(p))) / p + 1n;
}

const hex = (x) => `0x${x.toString(16).toUpperCase().padStart(16, "0")}`;
const low_63 = (1n << 63n) - 1n;
const rows = [];
for (let k = K_MIN; k <= K_MAX; k++) {
  const g = g_of(k);
  if (g <= 1n << 125n || g >= 1n << 126n) throw new Error(`g of ${k} is out of its range`);
  rows.push(`\t\t(${hex(g >> 63n)}, ${hex(g & low_63)}),`);
}

process.stdout.write(`## This module is Schubfach's table of powers of ten, written by
## wasm/number_table.mjs (its header says how each entry is made): for each
## k from -324 to 292, in order, the pair (g1, g0) of the 126 leading bits of
## 10^-k, rounded up, as wasm/roc/NumberText.roc reads them. Don't edit it by
## hand: run the generator.
NumberTable :: [].{

	## The decimal exponent of the first entry.
	first_exponent : I64
	first_exponent = ${K_MIN}

	## The entries, from k = ${K_MIN} to ${K_MAX}.
	entries : List((U64, U64))
	entries = [
${rows.join("\n")}
	]
}
`);
