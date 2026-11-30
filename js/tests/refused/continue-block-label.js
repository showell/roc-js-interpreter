// refused: SyntaxError: Illegal continue statement: 'block' does not denote an iteration statement (line 4, column 5)
for (;;) {
  block: {
    continue block;
  }
}
