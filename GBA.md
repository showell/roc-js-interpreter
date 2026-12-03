# A future backend: KavaScript on the Game Boy Advance

Not built yet. A third backend, after the typed IR lands, would compile KavaScript to ARM/Thumb inside a GBA ROM and run it in [birbGBA](https://github.com/zhenweigc/birbGBA), zhen's GBA emulator written in Roc. The whole pipeline would then be Roc, from KavaScript source to pixels on an emulated GBA. birbGBA is GPL-licensed, so it runs as a separate program and none of its code comes into this repository.

This page records what a Roc Zulip thread taught us before any of the backend exists: #ideas, "Support for instrucmentation-based PGO for LLVM backend?" (the thread's own spelling), December 2026.

## Stay on the emulator's fast path

zhen asked for profile-guided optimization because some ROMs push birbGBA off its fast path, so it runs below full speed. The ROMs that do this use hardware tricks:

- reloading a timer so it overflows and interrupts every cycle;
- using undefined opcodes for their side effects;
- polling the LCD's VBLANK flag in a loop.

Each trick forces the emulator onto a slow path to keep its cycle accuracy.

That gives the backend a design rule: emit well-behaved ROMs. A frame waits with the BIOS's VBlankIntrWait call (SWI 0x05), never by polling DISPSTAT or VCOUNT. There are no timer-reload tricks and no undefined opcodes. Plain generated Thumb then keeps the emulator on its fast path.

## A frame's budget is a cost claim

A GBA frame has a fixed budget of about 280,896 cycles (16.78 MHz at about 59.7 frames a second). "This scene's frame fits the budget" is the kind of claim KavaScript's cost check is growing toward (kava/LANGUAGE.md), and an emulator that counts cycles can measure it. The canvas scenes (canvas/) are already drawn on a fixed-size bitmap, as the GBA's 240x160 mode is.

## Emulators as Roc's benchmarks

In the same thread, Jack reported benchmarking his branch of the Roc compiler's native code generation on a Game Boy emulator written in Roc: runs 1.2x faster, code generation 13x faster, a whole compile 64x faster (with other fixes included), and peak memory 10x smaller. Richard and Jack treat emulators as benchmark programs. A KavaScript-to-GBA backend would add one more: ROMs that behave well, and a real program to race.

Two other points from the thread don't touch this repository. Richard would rather Roc lean on LLVM less. Luke's advice for full control over the build is to have Roc produce a library and do the final link yourself. Our backends write their own machine code and don't use LLVM.
