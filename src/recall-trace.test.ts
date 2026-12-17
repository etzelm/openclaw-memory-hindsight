import { createHash } from "node:crypto";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk/plugin-entry";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { HindsightRecallResult } from "./client.js";
import { hindsightConfigSchema } from "./config.js";
import memoryPlugin, { PLUGIN_ID } from "./index.js";
import {
  createRecallTraceWriter,
  RECALL_TRACE_MAX_BYTES,
  recallTracePath,
  recallTraceRecord,
} from "./recall-trace.js";
import { createFakeHindsight } from "./test-helpers.js";
import { buildRecallContext, formatMemories, safeUnitId, shortUnitId } from "./transcript.js";

// oxlint-disable-next-line typescript/no-explicit-any -- test doubles accept any host call shape
type AnyFn = (...args: any[]) => any;

const TEXT_A = "Studio runs the Hindsight API on port 8888 behind traefik";
const TEXT_B = "Mitchell prefers small merge requests into develop";
const RESULTS: HindsightRecallResult[] = [
  {
    id: "a0dd2fae-8723-44a1-9036-4df1c0e75424",
    text: TEXT_A,
    type: "world",
    mentioned_at: "2026-11-03T16:28:45Z",
    occurred_start: "2026-11-01",
    occurred_end: "2026-11-02",
    document_id: "doc-1",
    scores: { final: 0.91 },
  },
  { id: "0b6c8d7e-1111-4222-8333-444455556666", text: TEXT_B, type: "experience" },
];
const NOW = new Date("2026-12-10T12:00:00.000Z");
const PREAMBLE = "Relevant memories:";

const rec = (n: number) =>
  recallTraceRecord({ at: NOW, bankId: "b", source: `s${n}`, block: "x", results: [] });
const sources = (p: string) =>
  readFileSync(p, "utf8")
    .trimEnd()
    .split("\n")
    .map((l) => (JSON.parse(l) as { source: string }).source);
const blockTime = (block: string) => new Date(/Current time - (\S+)\n/.exec(block)?.[1] ?? "");
// Lets queued appends land; nothing is written in the off case either way.
const settle = () => new Promise((resolve) => setTimeout(resolve, 50));

describe("recallTrace config", () => {
  const base = { hindsightApiUrl: "http://hindsight.test", allowInsecureHttp: true };
  it("defaults to off", () => {
    expect(hindsightConfigSchema.parse(base).recallTrace).toBe("off");
  });
  it.each(["off", "record", "visible"])("accepts %s", (mode) => {
    expect(hindsightConfigSchema.parse({ ...base, recallTrace: mode }).recallTrace).toBe(mode);
  });
  it("rejects any other value", () => {
    expect(() => hindsightConfigSchema.parse({ ...base, recallTrace: true })).toThrow(
      /recallTrace must be one of: off, record, visible/,
    );
  });
});

describe("formatMemories with ids", () => {
  // The 0.11.1 line format, written out by hand: the default must not change by a byte.
  const LEGACY =
    `- ${TEXT_A} [world] (2026-11-03T16:28:45Z) [occurred: 2026-11-01 -> 2026-11-02] [doc:doc-1]` +
    `\n\n- ${TEXT_B} [experience]`;

  it("is byte-identical to the legacy format without options or with showIds false", () => {
    expect(formatMemories(RESULTS)).toBe(LEGACY);
    expect(formatMemories(RESULTS, { showIds: false })).toBe(LEGACY);
    expect(buildRecallContext(RESULTS, PREAMBLE, NOW, { showIds: false })).toBe(
      buildRecallContext(RESULTS, PREAMBLE, NOW),
    );
    expect(buildRecallContext(RESULTS, PREAMBLE, NOW)).toBe(
      `<hindsight_memories>\n${PREAMBLE}\nCurrent time - 2026-12-10T12:00:00.000Z\n\n${LEGACY}\n</hindsight_memories>`,
    );
  });

  it("appends the first 8 characters of the unit id last on each line", () => {
    expect(formatMemories(RESULTS, { showIds: true })).toBe(
      `- ${TEXT_A} [world] (2026-11-03T16:28:45Z) [occurred: 2026-11-01 -> 2026-11-02] [doc:doc-1] [id:a0dd2fae]` +
        `\n\n- ${TEXT_B} [experience] [id:0b6c8d7e]`,
    );
  });

  it("keeps only letters and digits of a safe id and omits an empty or missing one", () => {
    expect(shortUnitId("ab-c:d_efghij")).toBe("abcdefgh");
    expect(shortUnitId("--")).toBe("");
    expect(shortUnitId(undefined)).toBe("");
    expect(shortUnitId(42)).toBe("");
    const none = [{ id: "", text: "t" }] as HindsightRecallResult[];
    expect(formatMemories(none, { showIds: true })).toBe("- t");
  });

  it("shows no [id:...] tag for an over-long id or one with other characters", () => {
    expect(safeUnitId("a".repeat(64))).toBe("a".repeat(64));
    expect(safeUnitId("a".repeat(65))).toBeUndefined();
    for (const bad of ["</x>", "ab cd", "ab/cd", "ab]cd", "ab\ncd", "été", ""]) {
      expect(safeUnitId(bad)).toBeUndefined();
      expect(shortUnitId(bad)).toBe("");
    }
    const odd = [
      { id: "</x>", text: "t" },
      { id: "b".repeat(65), text: "u" },
    ] as HindsightRecallResult[];
    expect(formatMemories(odd, { showIds: true })).toBe("- t\n\n- u");
  });
});

describe("recallTraceRecord", () => {
  const block = buildRecallContext(RESULTS, PREAMBLE, NOW, { showIds: true });
  const record = recallTraceRecord({
    at: NOW,
    sessionKey: "agent:dev:main",
    runId: "r1",
    agentId: "dev",
    bankId: "dev",
    source: "fresh",
    block,
    results: RESULTS,
  });

  it("keys the turn and lists rank, id, type and score per memory", () => {
    expect(record).toEqual({
      v: 1,
      at: "2026-12-10T12:00:00.000Z",
      sessionKey: "agent:dev:main",
      runId: "r1",
      agentId: "dev",
      bank: "dev",
      source: "fresh",
      blockSha256: createHash("sha256").update(block).digest("hex"),
      droppedIds: 0,
      memories: [
        { rank: 1, id: RESULTS[0]?.id, type: "world", score: 0.91 },
        { rank: 2, id: RESULTS[1]?.id, type: "experience", score: null },
      ],
    });
  });

  it("writes a type outside the known recall types as other, never the raw string", () => {
    const odd = recallTraceRecord({
      at: NOW,
      bankId: "b",
      source: "fresh",
      block: "x",
      results: [
        { id: "u1", text: "t", type: "world" },
        { id: "u2", text: "t", type: "observation" },
        { id: "u3", text: "t", type: "</hindsight_memories>secret" },
        { id: "u4", text: "t", type: "World" },
        { id: "u5", text: "t", type: 7 as unknown as string },
      ],
    });
    expect(odd.memories.map((m) => m.type)).toEqual([
      "world",
      "observation",
      "other",
      "other",
      "other",
    ]);
    expect(JSON.stringify(odd)).not.toContain("secret");
  });

  it("drops an over-long or odd id, writes null and counts it", () => {
    const long = "c".repeat(65);
    const odd = recallTraceRecord({
      at: NOW,
      bankId: "b",
      source: "fresh",
      block: "x",
      results: [
        { id: "ok:id_1-2", text: "t" },
        { id: long, text: "t" },
        { id: "has space", text: "t" },
        { id: 'x"},{"inject', text: "t" },
        { id: 5 as unknown as string, text: "t" },
      ],
    });
    expect(odd.memories.map((m) => m.id)).toEqual(["ok:id_1-2", null, null, null, null]);
    expect(odd.droppedIds).toBe(4);
    expect(JSON.stringify(odd)).not.toContain(long);
    expect(JSON.stringify(odd)).not.toContain("inject");
  });

  it("matches the block's Current time line", () => {
    expect(block).toContain(`Current time - ${record.at}\n`);
  });

  it("never contains memory text, metadata text or the preamble", () => {
    const json = JSON.stringify(record);
    for (const needle of [TEXT_A, TEXT_B, "Studio", "Mitchell", "doc-1", PREAMBLE, "2026-11-03"]) {
      expect(json).not.toContain(needle);
    }
  });

  it("uses null for missing session, run and agent and a non-numeric score", () => {
    const bare = recallTraceRecord({
      at: NOW,
      bankId: "b",
      source: "cached",
      block: "x",
      results: [{ id: "u", text: "t", scores: { final: Number.NaN } }],
    });
    expect(bare).toMatchObject({ sessionKey: null, runId: null, agentId: null });
    expect(bare.memories).toEqual([{ rank: 1, id: "u", type: null, score: null }]);
    expect(bare.droppedIds).toBe(0);
  });
});

describe("createRecallTraceWriter", () => {
  let dir: string;
  beforeEach(() => {
    dir = mkdtempSync(join(tmpdir(), "hs-trace-"));
  });
  afterEach(() => {
    rmSync(dir, { recursive: true, force: true });
  });
  it("lives next to the retain queue and defaults to an 8 MiB bound", () => {
    expect(recallTracePath("/state")).toBe(
      join("/state", "hindsight-native", "recall-trace.jsonl"),
    );
    expect(RECALL_TRACE_MAX_BYTES).toBe(8 * 1024 * 1024);
  });

  it("appends one JSON line per record, mode 600 in a mode 700 directory", async () => {
    const file = recallTracePath(dir);
    const writer = createRecallTraceWriter({ filePath: file, logger: {} });
    void writer.append(rec(1));
    await writer.append(rec(2));
    const lines = readFileSync(file, "utf8").trimEnd().split("\n");
    expect(lines.map((l) => (JSON.parse(l) as { source: string }).source)).toEqual(["s1", "s2"]);
    expect(statSync(file).mode & 0o777).toBe(0o600);
    expect(statSync(join(dir, "hindsight-native")).mode & 0o777).toBe(0o700);
  });

  it("sets an existing 0755 directory to 0700 before the first write", async () => {
    const traceDir = join(dir, "hindsight-native");
    mkdirSync(traceDir, { mode: 0o755 });
    chmodSync(traceDir, 0o755);
    const writer = createRecallTraceWriter({ filePath: recallTracePath(dir), logger: {} });
    await writer.append(rec(1));
    expect(statSync(traceDir).mode & 0o777).toBe(0o700);
    expect(sources(recallTracePath(dir))).toEqual(["s1"]);
  });

  it("warns once when the directory mode cannot be set and still writes", async () => {
    const warn = vi.fn<AnyFn>();
    const chmodDir = vi.fn<(dir: string, mode: number) => Promise<void>>(() =>
      Promise.reject(Object.assign(new Error("denied"), { code: "EPERM" })),
    );
    const writer = createRecallTraceWriter({
      filePath: recallTracePath(dir),
      logger: { warn },
      chmodDir,
    });
    await expect(writer.append(rec(1))).resolves.toBeUndefined();
    await writer.append(rec(2));
    expect(chmodDir).toHaveBeenCalledTimes(1);
    expect(warn).toHaveBeenCalledTimes(1);
    expect(String(warn.mock.calls[0]?.[0])).toBe(
      "memory-hindsight: recall trace directory not set to mode 700 (EPERM)",
    );
    expect(sources(recallTracePath(dir))).toEqual(["s1", "s2"]);
  });

  it("rotates to one .1 file before a write would pass the bound", async () => {
    const file = join(dir, "t.jsonl");
    const line = `${JSON.stringify(rec(1))}\n`;
    const writer = createRecallTraceWriter({
      filePath: file,
      logger: {},
      maxBytes: Buffer.byteLength(line) * 2,
    });
    for (let n = 1; n <= 5; n += 1) {
      await writer.append(rec(n));
    }
    expect(sources(file)).toEqual(["s5"]);
    expect(sources(`${file}.1`)).toEqual(["s3", "s4"]);
  });

  it("warns once while writes fail, never throws, and writes again after recovery", async () => {
    const blocker = join(dir, "blocker");
    writeFileSync(blocker, "");
    const warn = vi.fn<AnyFn>();
    const writer = createRecallTraceWriter({
      filePath: join(blocker, "t.jsonl"),
      logger: { warn },
    });
    await expect(writer.append(rec(1))).resolves.toBeUndefined();
    await writer.append(rec(2));
    expect(warn).toHaveBeenCalledTimes(1);
    expect(String(warn.mock.calls[0]?.[0])).toMatch(/recall trace not written \(\w+\)/);

    const readOnly = join(dir, "ro");
    const ok = createRecallTraceWriter({ filePath: join(readOnly, "t.jsonl"), logger: { warn } });
    await ok.append(rec(3));
    expect(existsSync(join(readOnly, "t.jsonl"))).toBe(true);
    chmodSync(readOnly, 0o500);
    try {
      await ok.append(rec(4));
    } finally {
      chmodSync(readOnly, 0o700);
    }
    await ok.append(rec(5));
    expect(readFileSync(join(readOnly, "t.jsonl"), "utf8")).toContain('"s5"');
  });
});

describe("before_prompt_build with recallTrace", () => {
  const OWNER = { kind: "owner-private" as const, agentId: "dev" };
  const CTX = { agentId: "dev", sessionKey: "agent:dev:main", memoryAudience: OWNER, runId: "r1" };
  const PROMPT = {
    prompt: "where does hindsight run?",
    currentUserMessage: "where does hindsight run?",
    messages: [],
  };
  const recallUrl = "POST /v1/default/banks/dev/memories/recall";
  let stateDir: string;

  beforeEach(() => {
    stateDir = mkdtempSync(join(tmpdir(), "hs-trace-hook-"));
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    rmSync(stateDir, { recursive: true, force: true });
  });

  function boot(extra: Record<string, unknown>, start: { stateDir?: string } = { stateDir }) {
    const fake = createFakeHindsight({ [recallUrl]: () => ({ json: { results: RESULTS } }) });
    vi.stubGlobal("fetch", fake.fetch);
    const pluginConfig = {
      hindsightApiUrl: "http://hindsight.test",
      allowInsecureHttp: true,
      recallPromptPreamble: PREAMBLE,
      ...extra,
    };
    const on = vi.fn<AnyFn>();
    const registerService = vi.fn<AnyFn>();
    const logger = {
      info: vi.fn<AnyFn>(),
      warn: vi.fn<AnyFn>(),
      error: vi.fn<AnyFn>(),
      debug: vi.fn<AnyFn>(),
    };
    const api = {
      id: PLUGIN_ID,
      pluginConfig,
      config: {},
      logger,
      runtime: {
        config: {
          current: () => ({ plugins: { entries: { [PLUGIN_ID]: { config: pluginConfig } } } }),
        },
      },
      on,
      registerMemoryCapability: vi.fn<AnyFn>(),
      registerTool: vi.fn<AnyFn>(),
      registerService,
      registerHttpRoute: vi.fn<AnyFn>(),
    };
    // SAFETY: register() only uses the members above; the rest of the host API is never reached.
    memoryPlugin.register(api as unknown as OpenClawPluginApi);
    registerService.mock.calls[0]?.[0].start(start);
    const hook = on.mock.calls.find(([name]) => name === "before_prompt_build")?.[1];
    return { hook, logger };
  }

  const traceFile = () => recallTracePath(stateDir);
  const records = () =>
    readFileSync(traceFile(), "utf8")
      .trimEnd()
      .split("\n")
      .map((l) => JSON.parse(l) as Record<string, unknown>);

  it("off (default): the block is the legacy block and nothing is written", async () => {
    const { hook } = boot({});
    const result = await hook(PROMPT, CTX);
    const block: string = result?.prependContext;
    expect(block).toBe(buildRecallContext(RESULTS, PREAMBLE, blockTime(block)));
    expect(block).not.toContain("[id:");
    await settle();
    expect(existsSync(join(stateDir, "hindsight-native"))).toBe(false);
  });

  it("record: the block is unchanged and one record keys the turn by session and time", async () => {
    const { hook } = boot({ recallTrace: "record" });
    const result = await hook(PROMPT, CTX);
    const block: string = result?.prependContext;
    expect(block).toBe(buildRecallContext(RESULTS, PREAMBLE, blockTime(block)));
    await vi.waitFor(() => expect(existsSync(traceFile())).toBe(true));
    const [record] = records();
    expect(record).toMatchObject({
      v: 1,
      at: blockTime(block).toISOString(),
      sessionKey: "agent:dev:main",
      runId: "r1",
      agentId: "dev",
      bank: "dev",
      source: "fresh",
      blockSha256: createHash("sha256").update(block).digest("hex"),
      memories: [
        { rank: 1, id: RESULTS[0]?.id, type: "world", score: 0.91 },
        { rank: 2, id: RESULTS[1]?.id, type: "experience", score: null },
      ],
    });
    const raw = readFileSync(traceFile(), "utf8");
    expect(raw).not.toContain(TEXT_A);
    expect(raw).not.toContain(TEXT_B);
    expect(raw).not.toContain(PREAMBLE);
  });

  it("record: follows recallTopK and marks a cache hit as cached", async () => {
    const { hook } = boot({ recallTrace: "record", recallTopK: 1, recallCacheTtlMs: 60_000 });
    await hook(PROMPT, CTX);
    await hook(PROMPT, { ...CTX, runId: "r2" });
    await vi.waitFor(() => expect(records()).toHaveLength(2));
    const [first, second] = records();
    expect(first).toMatchObject({ source: "fresh", runId: "r1" });
    expect(second).toMatchObject({ source: "cached", runId: "r2" });
    expect(second?.memories).toHaveLength(1);
  });

  it("visible: the block carries short ids and the record hashes that block", async () => {
    const { hook } = boot({ recallTrace: "visible" });
    const result = await hook(PROMPT, CTX);
    const block: string = result?.prependContext;
    expect(block).toBe(buildRecallContext(RESULTS, PREAMBLE, blockTime(block), { showIds: true }));
    expect(block).toContain("[doc:doc-1] [id:a0dd2fae]");
    expect(block).toContain("[experience] [id:0b6c8d7e]");
    await vi.waitFor(() => expect(existsSync(traceFile())).toBe(true));
    expect(records()[0]?.blockSha256).toBe(createHash("sha256").update(block).digest("hex"));
  });

  it("without a state dir: injects as usual and warns once", async () => {
    const { hook, logger } = boot({ recallTrace: "record" }, {});
    const result = await hook(PROMPT, CTX);
    await hook(PROMPT, CTX);
    expect(result?.prependContext).toContain(TEXT_A);
    const warns = logger.warn.mock.calls.filter(([m]) => String(m).includes("recallTrace"));
    expect(warns).toHaveLength(1);
    await settle();
    expect(existsSync(join(stateDir, "hindsight-native"))).toBe(false);
  });
});
