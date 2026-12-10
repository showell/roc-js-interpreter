// Every token kind, for the lexer's oracle (js/port_oracles.shale).
const sizes = [1, 2.5, .5, 2e3, 0xff];
let name = "tab\there, quote \" and \\";
const line = `total ${sizes[0] + 1} of ${name}!`;
const plain = `no substitution`;
let i = 0
i++
/* a block
   comment */ console.log(line, plain, i >>> 1, i ?? 2);
