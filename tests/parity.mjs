import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import {
  GenMapping, addMapping, addSegment, maybeAddMapping, maybeAddSegment,
  setIgnore, setSourceContent, toEncodedMap,
} from "@jridgewell/gen-mapping";

function reference({ options, steps }) {
  const map = new GenMapping({ file: options.file, sourceRoot: options.source_root });
  for (const { add, content, ignore } of steps) {
    if (content) setSourceContent(map, content.source, content.value);
    if (ignore) setIgnore(map, ignore.source, ignore.value);
    if (!add) continue;
    const { generated, original, segment, maybe } = add;
    const { source, name, content: text } = original ?? {};
    if (segment) {
      const insert = maybe ? maybeAddSegment : addSegment;
      insert(map, generated.line, generated.column, source, original?.line, original?.column, name, text);
    } else {
      const insert = maybe ? maybeAddMapping : addMapping;
      insert(map, { generated, source, original, name, content: text });
    }
  }
  return JSON.stringify(toEncodedMap(map));
}

const sources = ["", "x", "x", "y", "file:///a.ts", "数/🦊", "__proto__", "constructor", "a/b"];
const names = [null, "", "render", "render", "α", "constructor", "__proto__"];
const texts = [null, "", "αβ\n", "a\\b", "\"\t\r", "a();", "\u0000"];
let seed = 0x12ab34cd;
function int(n) {
  seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
  return Math.floor(seed * n / 2 ** 32);
}
const pick = (items) => items[int(items.length)];
const cases = [{ options: {}, steps: [] }];
for (let i = 0; i < 200; ++i) {
  const options = {
    file: pick([null, "", "out.js", "💡.js"]),
    source_root: pick([null, "", "../src", "webpack:///"]),
  };
  const steps = [];
  for (let j = 0; j < 80; ++j) {
    const source = pick(sources);
    const kind = int(10);
    if (kind === 0) {
      steps.push({ content: { source, value: pick(texts) } });
    } else if (kind === 1) {
      steps.push({ ignore: { source, value: int(2) === 1 } });
    } else {
      const segment = kind % 2 === 0;
      const maybe = int(2) === 1;
      const base = segment ? 0 : 1;
      const generated = { line: int(6) + base, column: int(8) };
      const original = int(5) === 0 ? null : {
        source, line: int(6) + base, column: int(128), name: pick(names), content: pick(texts),
      };
      steps.push({ add: { generated, original, segment, maybe } });
      if (j % 8 === 0) steps.push(steps.at(-1));
    }
  }
  cases.push({ options, steps });
}
const results = JSON.parse(execFileSync(process.argv[2], [], {
  input: JSON.stringify(cases), encoding: "utf8", maxBuffer: 32 << 20,
}));
assert.equal(results.length, cases.length);
for (const [i, data] of cases.entries()) {
  const expected = reference(data);
  assert.equal(results[i], expected, "encoded map " + i);
}
const total = cases.reduce((sum, c) => sum + c.steps.length, 0);
console.log("Matched " + cases.length + " encoded maps byte for byte after " + total + " operations");
