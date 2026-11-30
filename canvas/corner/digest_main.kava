// canvas/corner/digest_main.kava: the corner kick's digest, for the checks
// alone (canvas/corner/digest.program and digest_wasm.program put it last):
// each t's frame(t), its polygon count and checksums, as
// canvas/corner/digest.mjs prints the same of corner.js. No page's module
// holds it.

function main(): void {
	const times: number[] = [0, 0.9, 2.55, 4.2, 5.6, 6.4, 7.1, 9.5, 14, 20, 26.3, 28.6, 31.22, 31.5, 36, 44];
	for (const t of times) print_digest(t, frame(t));
}

main();
