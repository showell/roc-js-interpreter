// refused: unsupported: `instanceof` of anything but a class's name (line 4, column 17)
try {
} catch (e) {
  console.log(e instanceof Error);
}
