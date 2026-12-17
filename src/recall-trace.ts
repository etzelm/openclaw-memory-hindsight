import { createHash } from "node:crypto";
import { appendFile, chmod, mkdir, rename, stat } from "node:fs/promises";
import { dirname, join } from "node:path";
import type { HindsightRecallResult } from "./client.js";
import { RECALL_TYPES } from "./config.js";
import { RETAIN_QUEUE_DIR } from "./retain-queue.js";
import { safeUnitId } from "./transcript.js";

/** Written for a memory type outside RECALL_TYPES; the raw server string is never written. */
export const OTHER_RECALL_TYPE = "other";

export const RECALL_TRACE_FILE = "recall-trace.jsonl";
/** The file is renamed to `<file>.1` (replacing it) before an append would take it past this. */
export const RECALL_TRACE_MAX_BYTES = 8 * 1024 * 1024;
export const RECALL_TRACE_VERSION = 1;

/** `<state dir>/hindsight-native/recall-trace.jsonl`, next to the retain queue. */
export function recallTracePath(stateDir: string): string {
  return join(stateDir, RETAIN_QUEUE_DIR, RECALL_TRACE_FILE);
}

/** One injected memory: where it ranked and which unit it is. Never its text. */
export type RecallTraceMemory = {
  rank: number;
  /** null when the server's id is not a safe id (see safeUnitId); counted in `droppedIds`. */
  id: string | null;
  /** A RECALL_TYPES value, OTHER_RECALL_TYPE for any other string, null when absent. */
  type: string | null;
  score: number | null;
};

/** One injected block. `at` is the block's `Current time` line; with `sessionKey` it keys the turn. */
export type RecallTraceRecord = {
  v: typeof RECALL_TRACE_VERSION;
  at: string;
  sessionKey: string | null;
  runId: string | null;
  agentId: string | null;
  bank: string;
  source: string;
  blockSha256: string;
  /** Memories whose id was not written because it failed the safe-id check. */
  droppedIds: number;
  memories: RecallTraceMemory[];
};

function knownType(type: unknown): string | null {
  if (type === undefined || type === null) {
    return null;
  }
  return RECALL_TYPES.find((known) => known === type) ?? OTHER_RECALL_TYPE;
}

/**
 * The trace record of one injected block, built from ids, types and scores only, so no memory
 * text can reach it. `block` is hashed, not stored.
 */
export function recallTraceRecord(params: {
  at: Date;
  sessionKey?: string;
  runId?: string;
  agentId?: string;
  bankId: string;
  source: string;
  block: string;
  results: readonly HindsightRecallResult[];
}): RecallTraceRecord {
  const memories = params.results.map((r, index): RecallTraceMemory => {
    const score = r.scores?.final;
    return {
      rank: index + 1,
      id: safeUnitId(r.id) ?? null,
      type: knownType(r.type),
      score: typeof score === "number" && Number.isFinite(score) ? score : null,
    };
  });
  return {
    v: RECALL_TRACE_VERSION,
    at: params.at.toISOString(),
    sessionKey: params.sessionKey ?? null,
    runId: params.runId ?? null,
    agentId: params.agentId ?? null,
    bank: params.bankId,
    source: params.source,
    blockSha256: createHash("sha256").update(params.block).digest("hex"),
    droppedIds: memories.filter((m) => m.id === null).length,
    memories,
  };
}

type TraceLogger = { warn?: (message: string) => void };

/**
 * Appends records one at a time, off the reply path. A failed write logs one warning until a
 * write succeeds again and never throws to the caller.
 */
export function createRecallTraceWriter(params: {
  filePath: string;
  logger: TraceLogger;
  maxBytes?: number;
  /** Replaces fs chmod for the directory check (tests). */
  chmodDir?: (dir: string, mode: number) => Promise<void>;
}) {
  const chmodDir = params.chmodDir ?? chmod;
  const maxBytes = params.maxBytes ?? RECALL_TRACE_MAX_BYTES;
  let chain: Promise<void> = Promise.resolve();
  let warned = false;
  let dirChecked = false;
  const write = async (line: string) => {
    const dir = dirname(params.filePath);
    await mkdir(dir, { recursive: true, mode: 0o700 });
    if (!dirChecked) {
      // mkdir sets the mode only on creation; tighten a directory that already existed too.
      dirChecked = true;
      await chmodDir(dir, 0o700).catch((error: unknown) => {
        const code = (error as { code?: unknown } | null)?.code;
        params.logger.warn?.(
          `memory-hindsight: recall trace directory not set to mode 700 (${typeof code === "string" ? code : "error"})`,
        );
      });
    }
    const size = await stat(params.filePath).then(
      (s) => s.size,
      () => 0,
    );
    if (size > 0 && size + Buffer.byteLength(line) > maxBytes) {
      await rename(params.filePath, `${params.filePath}.1`);
    }
    await appendFile(params.filePath, line, { mode: 0o600 });
  };
  return {
    append(record: RecallTraceRecord): Promise<void> {
      const line = `${JSON.stringify(record)}\n`;
      chain = chain.then(
        () =>
          write(line).then(
            () => {
              warned = false;
            },
            (error: unknown) => {
              if (!warned) {
                warned = true;
                const code = (error as { code?: unknown } | null)?.code;
                params.logger.warn?.(
                  `memory-hindsight: recall trace not written (${typeof code === "string" ? code : "error"})`,
                );
              }
            },
          ),
        () => undefined,
      );
      return chain;
    },
    /** Resolves when every queued append has finished (tests). */
    idle: (): Promise<void> => chain,
  };
}
