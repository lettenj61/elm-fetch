// Perf test for the base64 conversion in fetch-runtime.js.
//
// Run with: node js/perf-test.mjs
//
// The conversion function is extracted from the runtime source, so this
// always measures the code that actually ships. For each size it checks
// the output against Node's reference base64 implementation, then reports
// the median time of the current implementation next to the pre-chunking
// baseline (per-byte string concatenation) kept below for comparison.
//
// Sizes model realistic binary responses: a small image, a photo
// thumbnail, a typical full-size image, and a large image.

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
const source = readFileSync(join(here, "fetch-runtime.js"), "utf8");

const match = source.match(/function bytesToBase64\(bytes\) \{[\s\S]*?\n\}/);
if (!match) {
  console.error("bytesToBase64 not found in fetch-runtime.js");
  process.exit(1);
}
const bytesToBase64 = new Function(`${match[0]}; return bytesToBase64;`)();

// Baseline: the implementation before chunking, for comparison only.
function bytesToBase64Naive(bytes) {
  let bin = "";
  for (const b of bytes) {
    bin += String.fromCharCode(b);
  }
  return btoa(bin);
}

const sizes = [
  ["64 KB", 64 * 1024],
  ["256 KB", 256 * 1024],
  ["1 MB", 1024 * 1024],
  ["4 MB", 4 * 1024 * 1024],
];

function medianTime(fn, bytes, reps) {
  const times = [];
  for (let i = 0; i < reps; i++) {
    const start = performance.now();
    fn(bytes);
    times.push(performance.now() - start);
  }
  times.sort((a, b) => a - b);
  return times[Math.floor(times.length / 2)];
}

let failed = false;
console.log("size      correct   current     baseline    speedup");
for (const [label, size] of sizes) {
  const bytes = new Uint8Array(size).map((_, i) => (i * 7 + 13) % 256);
  const expected = Buffer.from(bytes).toString("base64");
  const correct = bytesToBase64(bytes) === expected && bytesToBase64Naive(bytes) === expected;
  if (!correct) failed = true;

  const reps = size <= 256 * 1024 ? 9 : 5;
  bytesToBase64(bytes); // warm up
  bytesToBase64Naive(bytes);
  const current = medianTime(bytesToBase64, bytes, reps);
  const baseline = medianTime(bytesToBase64Naive, bytes, reps);
  console.log(
    `${label.padEnd(9)} ${String(correct).padEnd(9)} ${`${current.toFixed(1)} ms`.padEnd(11)} ${`${baseline.toFixed(1)} ms`.padEnd(11)} ${(baseline / current).toFixed(1)}x`
  );
}

if (failed) {
  console.error("correctness check failed");
  process.exit(1);
}
console.log("all outputs match the reference implementation");
