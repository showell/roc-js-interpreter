// Classes: instances of a known shape, a constructor setting fields from
// its parameters and literals, methods called directly, `this` read and
// written, a method's boolean and number results, instances through
// functions and in variables, and more fields than an object's first
// entries hold.

class Account {
  constructor(name, balance) {
    this.name = name;
    this.balance = balance;
    this.deposits = 0;
    this.withdrawals = 0;
    this.declined = 0;
    this.open = true;
  }

  deposit(amount) {
    this.balance += amount;
    this.deposits += 1;
  }

  withdraw(amount) {
    if (amount > this.balance) {
      this.declined += 1;
      return false;
    }
    this.balance -= amount;
    this.withdrawals += 1;
    return true;
  }

  label() {
    return this.name + ": " + this.balance;
  }
}

class Counter {
  constructor(start) {
    this.count = start;
  }

  next() {
    this.count = (this.count * 48271) % 2147483647;
    return this.count;
  }
}

function moved(from, to, amount) {
  if (from !== to && from.withdraw(amount)) {
    to.deposit(amount);
    return true;
  }
  return false;
}

function main() {
  const a = new Account("alice", 100);
  const b = new Account("bob", 5);
  console.log(a.label(), b.label());
  console.log(moved(a, b, 30), moved(b, a, 500), moved(a, a, 1));
  console.log(a.label(), b.label());
  console.log(a.deposits, a.withdrawals, a.declined, b.deposits, b.declined, a.open);
  const c = new Counter(7);
  let total = 0;
  for (let i = 0; i < 5; i++) total = (total + c.next()) % 1000003;
  console.log(c.count, total);
  console.log(a === b, a === a);
}

main();
