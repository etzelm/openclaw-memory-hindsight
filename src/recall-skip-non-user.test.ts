import { mkdtempSync, rmSync } from "node:fs";
import type { IncomingMessage, ServerResponse } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk/plugin-entry";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { hindsightConfigSchema } from "./config.js";
import memoryPlugin, { PLUGIN_ID } from "./index.js";
import { isNonUserTurn } from "./routing.js";
import { createFakeHindsight } from "./test-helpers.js";

// The metrics route checks the caller's scopes through the host's request scope.
vi.mock("openclaw/plugin-sdk/plugin-runtime", async (importOriginal) => {
  const real = await importOriginal<typeof import("openclaw/plugin-sdk/plugin-runtime")>();
  return {
    ...real,
    getPluginRuntimeGatewayRequestScope: () => ({
      client: { connect: { scopes: ["operator.read"] } },
    }),
  };
});

// oxlint-disable-next-line typescript/no-explicit-any -- test doubles accept any host call shape
type AnyFn = (...args: any[]) => any;

describe("isNonUserTurn", () => {
  const cases: Array<[string, Parameters<typeof isNonUserTurn>[0], boolean]> = [
    ["cron trigger", { trigger: "cron" }, true],
    ["heartbeat trigger", { trigger: "heartbeat" }, true],
    [
      "internal_system from cron",
      { inputProvenance: { kind: "internal_system", sourceTool: "cron" } },
      true,
    ],
    [
      "internal_system from exec",
      { inputProvenance: { kind: "internal_system", sourceTool: "exec" } },
      true,
    ],
    [
      "internal_system from session_goal_resume",
      { inputProvenance: { kind: "internal_system", sourceTool: "session_goal_resume" } },
      true,
    ],
    [
      "inter_session from subagent_announce",
      { inputProvenance: { kind: "inter_session", sourceTool: "subagent_announce" } },
      true,
    ],
    [
      "inter_session from subagent_settle",
      { inputProvenance: { kind: "inter_session", sourceTool: "subagent_settle" } },
      true,
    ],
    [
      "inter_session from sessions_send",
      { inputProvenance: { kind: "inter_session", sourceTool: "sessions_send" } },
      true,
    ],
    [
      "inter_session from sessions_spawn (opening brief)",
      { inputProvenance: { kind: "inter_session", sourceTool: "sessions_spawn" } },
      false,
    ],
    [
      "inter_session from sessions_create (opening brief)",
      { inputProvenance: { kind: "inter_session", sourceTool: "sessions_create" } },
      false,
    ],
    ["external_user provenance", { inputProvenance: { kind: "external_user" } }, false],
    ["no provenance with user trigger", { trigger: "user" }, false],
    ["empty object", {}, false],
  ];
  it.each(cases)("%s -> %s", (_name, params, expected) => {
    expect(isNonUserTurn(params)).toBe(expected);
  });
});

describe("recallSkipNonUserTurns config", () => {
  const base = { hindsightApiUrl: "http://hindsight.test", allowInsecureHttp: true };
  it("defaults to false", () => {
    expect(hindsightConfigSchema.parse(base).recallSkipNonUserTurns).toBe(false);
  });
  it("is true when set", () => {
    expect(
      hindsightConfigSchema.parse({ ...base, recallSkipNonUserTurns: true }).recallSkipNonUserTurns,
    ).toBe(true);
  });
  it("rejects a non-boolean like other boolean keys", () => {
    expect(() => hindsightConfigSchema.parse({ ...base, recallSkipNonUserTurns: "yes" })).toThrow(
      /recallSkipNonUserTurns must be a boolean/,
    );
  });
});

describe("before_prompt_build with recallSkipNonUserTurns", () => {
  const OWNER = { kind: "owner-private" as const, agentId: "dev" };
  const CTX = { agentId: "dev", sessionKey: "agent:dev:main", memoryAudience: OWNER, runId: "r1" };
  const PROMPT = {
    prompt: "where does hindsight run?",
    currentUserMessage: "where does hindsight run?",
    messages: [],
  };
  const recallUrl = "POST /v1/default/banks/dev/memories/recall";
  const SKIP_LINE = 'openclaw_hindsight_recall_skipped_total{agent="dev",reason="non_user"} 1';
  let stateDir: string;

  beforeEach(() => {
    stateDir = mkdtempSync(join(tmpdir(), "hs-non-user-"));
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    rmSync(stateDir, { recursive: true, force: true });
  });

  function boot(extra: Record<string, unknown>) {
    const fake = createFakeHindsight({
      [recallUrl]: () => ({
        json: { results: [{ id: "m1", text: "Studio runs it", type: "world" }] },
      }),
    });
    vi.stubGlobal("fetch", fake.fetch);
    const pluginConfig = {
      hindsightApiUrl: "http://hindsight.test",
      allowInsecureHttp: true,
      hindsightApiToken: "secret-test-token",
      ...extra,
    };
    const on = vi.fn<AnyFn>();
    const registerService = vi.fn<AnyFn>();
    const registerHttpRoute = vi.fn<AnyFn>();
    const api = {
      id: PLUGIN_ID,
      pluginConfig,
      config: {},
      logger: {
        info: vi.fn<AnyFn>(),
        warn: vi.fn<AnyFn>(),
        error: vi.fn<AnyFn>(),
        debug: vi.fn<AnyFn>(),
      },
      runtime: {
        config: {
          current: () => ({ plugins: { entries: { [PLUGIN_ID]: { config: pluginConfig } } } }),
        },
      },
      on,
      registerMemoryCapability: vi.fn<AnyFn>(),
      registerTool: vi.fn<AnyFn>(),
      registerService,
      registerHttpRoute,
    };
    // SAFETY: register() only uses the members above; the rest of the host API is never reached.
    memoryPlugin.register(api as unknown as OpenClawPluginApi);
    registerService.mock.calls[0]?.[0].start({ stateDir });
    const hook = on.mock.calls.find(([name]) => name === "before_prompt_build")?.[1];
    const route = registerHttpRoute.mock.calls[0]?.[0];
    const samples = () => {
      const res = {
        body: undefined as string | undefined,
        statusCode: 0,
        setHeader: vi.fn<AnyFn>(),
        end(body?: string) {
          res.body = body;
        },
      };
      route.handler({ method: "GET" } as IncomingMessage, res as unknown as ServerResponse);
      return (res.body ?? "").split("\n");
    };
    return { fake, hook, samples };
  }

  const announce = { kind: "inter_session", sourceTool: "subagent_announce" };

  it("skips a subagent completion relay with no request and a non_user skip", async () => {
    const { fake, hook, samples } = boot({ recallSkipNonUserTurns: true });
    const result = await hook(PROMPT, { ...CTX, inputProvenance: announce });
    expect(result).toBeUndefined();
    expect(fake.requests).toEqual([]);
    expect(samples()).toContain(SKIP_LINE);
  });

  it("skips a cron trigger turn", async () => {
    const { fake, hook, samples } = boot({ recallSkipNonUserTurns: true });
    const result = await hook(PROMPT, { ...CTX, trigger: "cron" });
    expect(result).toBeUndefined();
    expect(fake.requests).toEqual([]);
    expect(samples()).toContain(SKIP_LINE);
  });

  it("still recalls a spawned session's first task (sessions_spawn)", async () => {
    const { fake, hook, samples } = boot({ recallSkipNonUserTurns: true });
    const result = await hook(PROMPT, {
      ...CTX,
      inputProvenance: { kind: "inter_session", sourceTool: "sessions_spawn" },
    });
    expect(fake.requests.filter((r) => r.url.endsWith("/memories/recall"))).toHaveLength(1);
    expect(result?.prependContext).toContain("Studio runs it");
    expect(samples()).not.toContain(SKIP_LINE);
  });

  it("still recalls a plain user turn without provenance", async () => {
    const { fake, hook } = boot({ recallSkipNonUserTurns: true });
    const result = await hook(PROMPT, { ...CTX, trigger: "user" });
    expect(fake.requests.filter((r) => r.url.endsWith("/memories/recall"))).toHaveLength(1);
    expect(result?.prependContext).toContain("Studio runs it");
  });

  it("recalls on a relay turn when the option is off (default)", async () => {
    const { fake, hook, samples } = boot({});
    const result = await hook(PROMPT, { ...CTX, inputProvenance: announce });
    expect(fake.requests.filter((r) => r.url.endsWith("/memories/recall"))).toHaveLength(1);
    expect(result?.prependContext).toContain("Studio runs it");
    expect(samples().join("\n")).not.toContain('reason="non_user"} 1');
  });
});
