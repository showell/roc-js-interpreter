// A named function expression binds its name inside itself alone, as
// JavaScript does: the parser makes it an arrow called at once that
// declares it `const` and returns it (Parser's `function_expression`).
const f = function named(n) { return n <= 0 ? "done" : named(n - 1); };
console.log(f(3), f(0));
console.log(f, [f]);
const g = function inner() { return typeof inner; };
console.log(g(), typeof inner);
console.log([1, 2, 3, 4, 5].map(function fact(n) { return n <= 1 ? 1 : n * fact(n - 1); }));
let total = 0;
const counters = [];
for (let i = 0; i < 3; i++) {
  counters.push(function count(k) { total += i; return k > 0 ? count(k - 1) : i; });
}
console.log(counters.map((c) => c(2)), total, counters[0] === counters[1]);
const pair = { left: function walk(n) { return n === 0 ? [] : [n, ...walk(n - 1)]; } };
console.log(pair.left(4));
const anonymous = function () { return 1; };
console.log(anonymous, anonymous());
// Near misses: a variable of the same name in a nested scope is another
// binding, written freely.
const shadow = function twin(n) {
  const inner = () => { let twin = n; twin += 1; [twin] = [twin * 2]; return twin; };
  return [inner(), typeof twin];
};
console.log(shadow(3));
const param = function same(same) { same = same + 1; return same; };
console.log(param(1));
