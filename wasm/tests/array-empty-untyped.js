// An empty array literal with no type: its items are what its pushes put
// in (city.kava's `eldest`).
const DISTRICTS = ["harbor", "market", "old town"];
const eldest = [];
for (const d of DISTRICTS) eldest.push(d + "!");
const counts = [];
for (let i = 0; i < 3; i++) counts.push(i * 1.5);
console.log(eldest.length, eldest[2], counts[2]);
