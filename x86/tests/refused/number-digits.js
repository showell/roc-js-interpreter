// stops: x86: `Number` of this text is not compiled yet: only whole numbers of up to 15 digits are
// Sixteen digits may pass what a double holds exactly, so js-x86 stops
// rather than round as node does; fifteen are read.
const texts = ["123456789012345", "1234567890123456"];
for (const t of texts) console.log(Number(t));
