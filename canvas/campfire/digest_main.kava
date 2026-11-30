// canvas/campfire/digest_main.kava: the campfire's digest, for the checks
// alone (canvas/campfire/digest.program puts it last): each t's
// frame(t, 960, 600), its polygon count and checksums, as
// canvas/campfire/digest.mjs prints the same of campfire.js. No page's
// module holds it.

function main(): void {
	const times: number[] = [0, 0.75, 1.3, 8, 33.3, 61.7];
	for (const t of times) print_digest(t, frame(t, 960, 600));
}

main();
