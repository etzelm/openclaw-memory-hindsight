// Proof for recallTrace: round trip, off-mode byte identity, showIds cost, trace record leak check.
// Usage: node scripts/recall-trace-proof.mjs <sample.jsonl> [--n 20]
// Never prints memory text. Memory ids are synthetic (sha256 of the rendered string).
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { DEFAULT_RECALL_PROMPT_PREAMBLE as PREAMBLE } from "../dist/config.js";
import { recallTraceRecord } from "../dist/recall-trace.js";
import { buildRecallContext, formatMemories, neutralizeMemoryTags } from "../dist/transcript.js";

const args = process.argv.slice(2);
const nIndex = args.indexOf("--n");
const count = nIndex === -1 ? 20 : Number(args[nIndex + 1]);
const file = args.find((a, i) => !a.startsWith("--") && (nIndex === -1 || i !== nIndex + 1));
if (!file || !Number.isInteger(count) || count < 1) {
  console.error("usage: node scripts/recall-trace-proof.mjs <sample.jsonl> [--n 20]");
  process.exit(2);
}

function fail(message) {
  console.log(`FAIL: ${message}`);
  process.exit(1);
}

const memories = [];
for (const line of readFileSync(file, "utf8").split("\n")) {
  if (!line.trim()) continue;
  const row = JSON.parse(line);
  if (Array.isArray(row.memories)) {
    for (const m of row.memories) if (typeof m === "string") memories.push(m);
  }
}
const picked = memories.slice(0, count);
if (picked.length === 0) fail("no memories in input");

function syntheticId(m) {
  const h = createHash("sha256").update(m).digest("hex");
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20, 32)}`;
}

function parse(m) {
  let rest = m;
  const result = { id: syntheticId(m), text: "" };
  let match = /^(.*) \[doc:([^\]]*)\]$/s.exec(rest);
  if (match) {
    rest = match[1];
    result.document_id = match[2];
  }
  if ((match = /^(.*) \[occurred: ([^\]]*?) -> ([^\]]*)\]$/s.exec(rest))) {
    rest = match[1];
    result.occurred_start = match[2];
    result.occurred_end = match[3];
  } else if ((match = /^(.*) \[occurred from: ([^\]]*)\]$/s.exec(rest))) {
    rest = match[1];
    result.occurred_start = match[2];
  } else if ((match = /^(.*) \[occurred until: ([^\]]*)\]$/s.exec(rest))) {
    rest = match[1];
    result.occurred_end = match[2];
  } else if ((match = /^(.*) \[occurred: ([^\]]*)\]$/s.exec(rest))) {
    rest = match[1];
    result.occurred_start = match[2];
    result.occurred_end = match[2];
  }
  if ((match = /^(.*) \(([^()]*)\)$/s.exec(rest))) {
    rest = match[1];
    result.mentioned_at = match[2];
  }
  if ((match = /^(.*) \[(world|experience|observation)\]$/s.exec(rest))) {
    rest = match[1];
    result.type = match[2];
  }
  result.text = rest;
  return result;
}

const parsed = picked.map(parse);
console.log(
  `memories: ${picked.length} of ${memories.length} (ids are synthetic: sha256 of the rendered string)`,
);

// 3. Round trip.
const original = picked.map((m) => `- ${m}`).join("\n\n");
const rendered = formatMemories(parsed);
if (rendered !== original) {
  const lines = parsed.map((r) => formatMemories([r]));
  const bad = lines.findIndex((l, i) => l !== `- ${picked[i]}`);
  fail(`round trip mismatch at index ${bad}`);
}
console.log("round trip: OK");

// 4. Off check.
const now = new Date("2026-12-10T12:00:00.000Z");
const off = buildRecallContext(parsed, PREAMBLE, now);
const offExplicit = buildRecallContext(parsed, PREAMBLE, now, { showIds: false });
const reference = `<hindsight_memories>\n${PREAMBLE}\nCurrent time - ${now.toISOString()}\n\n${neutralizeMemoryTags(original)}\n</hindsight_memories>`;
if (off !== offExplicit) fail("off block differs from showIds:false block");
if (off !== reference) fail("off block differs from inline reference");
console.log("off identical (default, showIds:false, inline reference): OK");

// 5. On.
const on = buildRecallContext(parsed, PREAMBLE, now, { showIds: true });
const diff = on.length - off.length;
const meanLen = picked.reduce((s, m) => s + m.length, 0) / picked.length;
console.log(`chars off: ${off.length}`);
console.log(`chars on: ${on.length}`);
console.log(`difference: ${diff}`);
console.log(`difference per memory: ${(diff / picked.length).toFixed(2)}`);
console.log(`percent of off block: ${((diff / off.length) * 100).toFixed(2)}%`);
console.log(`mean original memory length: ${meanLen.toFixed(1)}`);
for (let i = 0; i < parsed.length; i++) {
  const prefix = parsed[i].id.replace(/[^0-9A-Za-z]/g, "").slice(0, 8);
  const line = formatMemories([parsed[i]], { showIds: true });
  if (!line.endsWith(` [id:${prefix}]`)) fail(`memory ${i} does not end with its id suffix`);
  if (!on.includes(neutralizeMemoryTags(line))) fail(`memory ${i} line missing from on block`);
}
if (diff !== parsed.length * " [id:xxxxxxxx]".length) fail("difference is not 14 chars per memory");
console.log("on lines end with [id:<8 chars>] matching synthetic id: OK");

// 6. Record.
const record = recallTraceRecord({
  at: now,
  sessionKey: "proof-session",
  runId: "proof-run",
  agentId: "proof-agent",
  bankId: "proof-bank",
  source: "proof",
  block: on,
  results: parsed,
});
const json = JSON.stringify(record);
const bytes = Buffer.byteLength(json);
console.log(`record JSON bytes: ${bytes}`);
console.log(`record bytes per memory: ${(bytes / picked.length).toFixed(1)}`);
for (let i = 0; i < picked.length; i++) {
  if (json.includes(picked[i])) fail(`record contains memory ${i}`);
  const text = parsed[i].text;
  if (text.length < 40) continue;
  const offsets = [0, Math.floor((text.length - 40) / 2), text.length - 40];
  for (const o of offsets) {
    if (json.includes(text.slice(o, o + 40)))
      fail(`record contains a 40 char substring of memory ${i}`);
  }
}
console.log("record leak check (full strings and 3 substrings of 40 chars each): OK");

console.log("PROOF OK");
