// arguments: alpha 12 -3 x 4096
// process.argv with arguments: the runtime's path and the script's, then
// the program's own, each a string; one array, the same at every read.
const args = process.argv;
console.log(args.length);
console.log(typeof args[0], typeof args[1]);
console.log(args.slice(2, args.length));
console.log(Number(args[3]) + Number(args[4]), args[5] + "!");
console.log(Number(args[6]) | 0);
console.log(process.argv === args);
args.push("more");
console.log(process.argv.length, process.argv[7]);
