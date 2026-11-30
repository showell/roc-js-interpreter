// refused: unsupported: setTimeout's arguments after the delay (line 2)
setTimeout((word) => console.log(word), 10, "hello");
