/**
 * The one source of the plugin's config schema and UI hints. openclaw.plugin.json `configSchema`
 * and `uiHints` are generated from this file (`npm run manifest`), and src/config-schema.test.ts
 * fails when the manifest drifts. Bounds, enums and defaults come from the constants the parser in
 * config.ts uses, and `satisfies` makes a key missing here (or unknown to the parser) a type error.
 */
import {
  AGENT_OVERRIDE_KEYS,
  type CONFIG_KEYS,
  DEFAULT_MEMORY_FILE_SYNC_INTERVAL_MS,
  DEFAULT_RETAIN_QUEUE_MAX_AGE_MS,
  DEFAULT_RETAIN_QUEUE_MAX_ITEMS,
  DEFAULT_SUPPLEMENT_SESSION_PATTERNS,
  MAX_MEMORY_FILE_SYNC_INTERVAL_MS,
  MAX_RECALL_CACHE_TTL_MS,
  MAX_RECALL_FOLLOWUP_WORDS,
  MAX_RECALL_HISTORY_PATTERN_CHARS,
  MAX_RECALL_STALE_MS,
  MAX_RECALL_TIMEOUT_MS,
  MAX_RECALL_TOP_K,
  MAX_RETAIN_QUEUE_MAX_ITEMS,
  MAX_TAG_GROUPS,
  MEMORY_MODES,
  MIN_MEMORY_FILE_SYNC_INTERVAL_MS,
  MIN_RECALL_TIMEOUT_MS,
  RECALL_BUDGETS,
  RECALL_TIMEOUT_MS,
  RECALL_TRACE_MODES,
  RECALL_TYPES,
} from "./config.js";
import { RECALL_QUERY_SHAPING_MODES } from "./query-shaping.js";
import { SLOT_MODES } from "./slot-mode.js";

type ConfigKey = (typeof CONFIG_KEYS)[number];

/** The JSON Schema subset the manifest uses. */
export type JsonSchema = {
  type?: string | string[];
  description?: string;
  enum?: string[];
  items?: JsonSchema;
  default?: unknown;
  minimum?: number;
  maximum?: number;
  minItems?: number;
  maxItems?: number;
  minLength?: number;
  maxLength?: number;
  additionalProperties?: boolean | JsonSchema;
  properties?: Record<string, JsonSchema>;
  required?: string[];
};

export type UiHint = {
  label: string;
  help?: string;
  placeholder?: string;
  sensitive?: boolean;
  advanced?: boolean;
};

const properties = {
  hindsightApiUrl: {
    type: "string",
  },
  hindsightApiToken: {
    type: ["string", "object"],
  },
  memoryMode: {
    type: "string",
    enum: [...MEMORY_MODES],
  },
  allowInsecureHttp: {
    type: "boolean",
    default: false,
    description:
      "Allow plain http to a non-loopback hindsightApiUrl; the bearer token and conversation text then travel unencrypted",
  },
  autoRecall: {
    type: "boolean",
  },
  autoRetain: {
    type: "boolean",
  },
  recallBudget: {
    type: "string",
    enum: [...RECALL_BUDGETS],
  },
  recallTypes: {
    type: "array",
    items: { type: "string", enum: [...RECALL_TYPES] },
  },
  preferObservations: {
    type: "boolean",
  },
  recallPromptPreamble: {
    type: "string",
  },
  retainMission: {
    type: "string",
  },
  retainContext: {
    type: "string",
  },
  retainTags: {
    type: "array",
    items: { type: "string" },
  },
  excludeProviders: {
    type: "array",
    items: { type: "string" },
  },
  skipOperationalSessions: {
    type: "boolean",
  },
  ignoreSessionPatterns: {
    type: "array",
    items: { type: "string" },
    default: [],
    description:
      "Session-key globs that get no auto-recall, no auto-retain and no hindsight_* tools. `*` matches any run of characters except ':', `**` matches anything including ':'. Checked after excludeProviders, temp: and incognito, and before recallOnlySessionPatterns. Never selects a bank",
  },
  recallOnlySessionPatterns: {
    type: "array",
    items: { type: "string" },
    default: [],
    description:
      "Session-key globs that get auto-recall and the read tools (hindsight_recall, hindsight_reflect, knowledge-base read tools) even when skipOperationalSessions would skip them, but never auto-retain and no hindsight_retain tool. Same glob syntax as ignoreSessionPatterns. Never selects a bank",
  },
  retainQueueEnabled: {
    type: "boolean",
    default: true,
    description:
      "Queue auto-retains that fail because Hindsight is unreachable (network error, timeout, HTTP 5xx) in <state dir>/hindsight-native/retain-queue.jsonl (mode 600) and replay them to the same bank; 4xx answers are not queued",
  },
  retainQueueMaxItems: {
    type: "integer",
    minimum: 1,
    maximum: MAX_RETAIN_QUEUE_MAX_ITEMS,
    default: DEFAULT_RETAIN_QUEUE_MAX_ITEMS,
    description: "Most queued retains kept; the oldest are dropped beyond this",
  },
  retainQueueMaxAgeMs: {
    type: "integer",
    minimum: 1,
    default: DEFAULT_RETAIN_QUEUE_MAX_AGE_MS,
    description: "Queued retains older than this many milliseconds are dropped (default 7 days)",
  },
  recallCacheTtlMs: {
    type: "integer",
    minimum: 0,
    maximum: MAX_RECALL_CACHE_TTL_MS,
    default: 0,
    description:
      "Auto-recall cache lifetime in milliseconds, per session and bank (same query within this time is served without an API call); 0 = off. Also bounds how long a recall counts for recallFollowupMaxWords",
  },
  recallFollowupMaxWords: {
    type: "integer",
    minimum: 0,
    maximum: MAX_RECALL_FOLLOWUP_WORDS,
    default: 0,
    description:
      "A message with at most this many words and no URL or path is a short follow-up. Within recallCacheTtlMs of a recall that returned memories it skips auto-recall; otherwise the query is the previous user message plus the follow-up. Needs recallCacheTtlMs > 0 to skip; 0 = off",
  },
  recallQueryShaping: {
    type: "string",
    enum: [...RECALL_QUERY_SHAPING_MODES],
    default: "off",
    description:
      "How a host-wrapped message becomes the auto-recall query. off: the cleaned message capped at 800 characters. strip: removes OpenClaw internal-context blocks (the envelope around every subagent task) before the cap; text without such a block is unchanged",
  },
  recallTopK: {
    type: "integer",
    minimum: 1,
    maximum: MAX_RECALL_TOP_K,
    description:
      "Most memories auto-recall injects per turn, best first; unset = every result Hindsight returns. Does not apply to hindsight_recall",
  },
  recallMinScore: {
    type: "number",
    minimum: 0,
    maximum: 1,
    description:
      "Hindsight final-score floor (min_scores.final) for auto-recall; unset = no floor. Reranker scores are not calibrated across queries, so prefer recallTopK and pick a value with an eval run",
  },
  recallTagGroups: {
    type: "array",
    minItems: 1,
    maxItems: MAX_TAG_GROUPS,
    items: { type: "object" },
    description:
      'Hindsight tag_groups sent with auto-recall and hindsight_recall (groups are AND-ed; each is {tags, match, resolve} or {and}, {or}, {not}). Unset = no filter. Example: [{"not": {"tags": ["kind:status"], "match": "any_strict"}}] drops status units and keeps untagged memories',
  },
  recallHistoryPattern: {
    type: "string",
    maxLength: MAX_RECALL_HISTORY_PATTERN_CHARS,
    description:
      "Case-insensitive pattern; a recall query that matches it runs without recallTagGroups (for history or status questions). Needs recallTagGroups. Runs on the first 800 characters of every query. 0.9.0 narrows it to a grammar that cannot backtrack: literal text, escaped punctuation, \\b \\s \\d \\w, ^, $, | and one unquantified (?:a|b) group per | alternative. A 0.8.0 pattern with a quantifier (* + ? {n}), a character class, ., a capture group, a backreference, a lookaround or a nested group now fails to load with an error naming the first bad token",
  },
  recallTimeoutMs: {
    type: "integer",
    minimum: MIN_RECALL_TIMEOUT_MS,
    maximum: MAX_RECALL_TIMEOUT_MS,
    default: RECALL_TIMEOUT_MS,
    description:
      "Auto-recall request timeout in milliseconds. After 3 timeouts, network errors or HTTP 5xx in a row, auto-recall skips for 60 s, then probes once",
  },
  memoryPromptSection: {
    type: "boolean",
    default: false,
    description:
      "Add a short static memory section to the system prompt: recalled memories are data, when to call hindsight_recall and hindsight_reflect, and how to cite them. Read at startup",
  },
  promptDirectives: {
    type: "boolean",
    default: false,
    description:
      "List the owner bank's active global directives (hard rules, highest priority first, at most 20) in the system prompt, so the agent follows them outside reflect too. Fetched at startup and refreshed every 10 minutes in the background, never per turn. Shown in every session of the agent, group chats included. Needs a gateway restart",
  },
  privateTranscriptRecall: {
    type: "boolean",
    default: false,
    description:
      "Declare protected private transcript recall to Active Memory and offer hindsight_conversation_recall. It returns raw transcript chunks of earlier private runs of the same agent that pass OpenClaw's same-agent private rules. Sessions forgotten with openclaw memory forget are not seen; use openclaw hindsight forget. Read at startup",
  },
  knowledgeReadTools: {
    type: "boolean",
    default: false,
    description:
      "Offer the read-only knowledge-base tools (tree, search, page) on the session's own memory bank",
  },
  listToolsWithoutAudience: {
    type: "boolean",
    default: false,
    description:
      "Deprecated since 0.6.0 and ignored. The host now passes the memory audience when it lists claude-cli tools (openclaw/openclaw#197274). Remove this key; a later major release rejects it",
  },
  agentBankMap: {
    type: "object",
    additionalProperties: { type: "string", minLength: 1 },
  },
  agents: {
    type: "object",
    description:
      "Per-agent auto-recall settings, keyed by agent id (normalized like agentBankMap keys). An entry replaces these global keys on that agent's turns: autoRecall, recallTimeoutMs, recallTopK, recallMinScore, recallQueryShaping, recallTypes. An agent without an entry uses the global keys. Bank selection is not allowed here",
    additionalProperties: {
      type: "object",
      additionalProperties: false,
      // Filled in below from the global keys, so the two cannot differ.
      properties: {} as Record<string, JsonSchema>,
    },
  },
  recallEarlyStart: {
    type: "boolean",
    default: false,
    description:
      "Experimental. Start auto-recall when the message arrives (message_received) and await it in before_prompt_build, so part of the recall overlaps host work. Used only when the turn's bank and request match (and the run, when both hooks carry a run id), the early request answered and it is younger than recallTimeoutMs plus 5 s; otherwise recalled again. A timed-out early request is not sent again (the turn counts the timeout and gets the stale block or nothing); a fast failure is sent again once. An early request no turn takes never counts toward the recall breaker. The first turn of a session after a restart is not started early. Needs a gateway restart to turn on",
  },
  recallStaleOnTimeout: {
    type: "integer",
    minimum: 0,
    maximum: MAX_RECALL_STALE_MS,
    default: 0,
    description:
      "On an auto-recall timeout, or a turn skipped while the recall breaker is open, inject the session's last recalled block from the same bank and request settings if it is younger than this many milliseconds; forgotten at session_end; 0 = off",
  },
  recallSkipEntities: {
    type: "boolean",
    default: true,
    description:
      "Send include.entities = null on auto-recall, so Hindsight does not build entity observations the plugin never reads. On by default since a recall A/B on 139 queries returned the same results in the same order either way; set false to send no include",
  },
  recallSkipNonUserTurns: {
    type: "boolean",
    default: false,
    description:
      "Skip auto-recall on turns the host marks as not typed by a person, counted as recall_skipped_total reason non_user. Reads the host's typed fields, not the prompt text: trigger cron or heartbeat, or inputProvenance.kind internal_system (cron payloads, exec wakes) or inter_session (subagent completion relays, sessions_send). A spawned session's opening brief (inter_session from sessions_spawn or sessions_create) and a turn without provenance still recall. The hindsight_* tools stay available. Off by default",
  },
  recallTrace: {
    type: "string",
    enum: [...RECALL_TRACE_MODES],
    default: "off",
    description:
      "Trace each auto-recall injection to Hindsight memory units. off: nothing is written and the block is unchanged. record: append one JSON line per injected block to <state dir>/hindsight-native/recall-trace.jsonl (session key, run id, agent id, block time and hash, bank, source, and per memory its rank, unit id, type and score; never memory text), rotated at 8 MiB to one .1 file. visible: record, and also show the first 8 characters of each unit id in the block as [id:...]",
  },
  slotMode: {
    type: "string",
    enum: [...SLOT_MODES],
    default: "auto",
    description:
      "replace: own plugins.slots.memory and replace memory-core. sidecar: run beside the slot owner (memory-core) with hooks and hindsight_* tools only; never registers the memory runtime and never shadows memory_search. auto: replace when plugins.slots.memory names this plugin, else sidecar. Read at startup. On OpenClaw 2026.11.7+ two more roles need no plugin key: as the owner it fuses memory backends opted in with plugins.entries.<id>.memoryBackend true, and under another owner (memfusion) the host loads it as a backend that only searches, gets and stores",
  },
  activeMemoryYield: {
    type: "boolean",
    default: false,
    description:
      "Sidecar only: skip the auto-recall block on a turn where Active Memory will recall from Hindsight (enabled, mode always, agent targeted, hindsight_recall in its toolsAllow, chat type and chat id allowed). Active Memory's per-session toggle is not visible to this plugin, so a session toggled off with it gets no memory block; off by default",
  },
  corpusSupplement: {
    type: "boolean",
    default: false,
    description:
      "Sidecar only: add owner-bank Hindsight hits to memory_search with corpus=wiki or corpus=all, and let memory_get read them by their hindsight/<id> path. The host passes supplements no memory audience, so only sessions matching corpusSupplementSessionPatterns get results. Read at startup",
  },
  corpusSupplementSessionPatterns: {
    type: "array",
    items: { type: "string" },
    default: [...DEFAULT_SUPPLEMENT_SESSION_PATTERNS],
    description:
      "Session-key globs whose memory_search may read the owner bank through the corpus supplement. Default: each agent's main session. Sandboxed, incognito and excluded sessions never get results",
  },
  memoryFileSync: {
    type: "boolean",
    default: false,
    description:
      "Retain MEMORY.md, USER.md and memory/**/*.md of the synced agents' workspaces into their owner bank, one document per file (document id = workspace-relative path, update_mode replace), and delete the document when the file goes. Same ids as hindsight-memory-sync.sh. Runs in the gateway",
  },
  memoryFileSyncAgents: {
    type: "array",
    items: { type: "string" },
    default: [],
    description:
      "Agents whose workspace memory files memoryFileSync sends; empty = the default agent",
  },
  memoryFileSyncIntervalMs: {
    type: "integer",
    minimum: MIN_MEMORY_FILE_SYNC_INTERVAL_MS,
    maximum: MAX_MEMORY_FILE_SYNC_INTERVAL_MS,
    default: DEFAULT_MEMORY_FILE_SYNC_INTERVAL_MS,
    description: "How often memoryFileSync scans the workspaces for changed files, in milliseconds",
  },
} satisfies Record<ConfigKey, JsonSchema>;

// An `agents` entry: the global schema of each override key, without its description and default.
for (const key of AGENT_OVERRIDE_KEYS) {
  const { description: _description, default: _default, ...rest }: JsonSchema = properties[key];
  properties.agents.additionalProperties.properties[key] = rest;
}

/** openclaw.plugin.json `configSchema`. */
export const CONFIG_SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["hindsightApiUrl"],
  properties,
};

/** openclaw.plugin.json `uiHints`, in the order of the schema properties. */
export const CONFIG_UI_HINTS = {
  hindsightApiUrl: {
    label: "Hindsight API URL",
    placeholder: "http://localhost:8888",
    help: "Base URL of the Hindsight API server",
  },
  hindsightApiToken: {
    label: "Hindsight API Token",
    sensitive: true,
    help: "Bearer token for the Hindsight API; configure it as a SecretRef",
  },
  memoryMode: {
    label: "Memory Mode",
    help: "hybrid: auto-recall plus tools; context: auto-recall only; tools: tools only",
  },
  allowInsecureHttp: {
    label: "Allow Insecure HTTP",
    help: "Permit plain http to a non-loopback host. Token and conversation text are sent unencrypted; prefer https or a loopback tunnel",
    advanced: true,
  },
  autoRecall: {
    label: "Auto-Recall",
    help: "Recall memories before each prompt and inject them above the user message; per agent through agents",
  },
  autoRetain: { label: "Auto-Retain", help: "Retain each finished run as one Hindsight document" },
  recallBudget: {
    label: "Recall Budget",
    help: "Hindsight recall budget (low, mid, high) for auto-recall and the recall tools",
    advanced: true,
  },
  recallTypes: {
    label: "Recall Types",
    help: "Memory types auto-recall asks for (world, experience, observation); unset = all",
    advanced: true,
  },
  preferObservations: {
    label: "Prefer Observations",
    help: "Let an observation replace the raw facts it was built from; unset = the server's setting",
    advanced: true,
  },
  recallPromptPreamble: {
    label: "Recall Preamble",
    help: "Text above the injected memories block",
    advanced: true,
  },
  retainMission: {
    label: "Retain Mission",
    help: "Applied to each bank before its first write: what Hindsight should extract",
    advanced: true,
  },
  retainContext: {
    label: "Retain Context",
    help: "Context Hindsight gets with every retained transcript",
    advanced: true,
  },
  retainTags: {
    label: "Retain Tags",
    help: "Tags added to every retained memory (for example source:openclaw)",
    advanced: true,
  },
  excludeProviders: {
    label: "Excluded Providers",
    help: "Message providers that never recall or retain (for example heartbeat)",
    advanced: true,
  },
  skipOperationalSessions: {
    label: "Skip Operational Sessions",
    help: "No memory for cron, heartbeat and subagent sessions",
    advanced: true,
  },
  ignoreSessionPatterns: {
    label: "Ignored Sessions",
    help: "Session-key globs with no recall, no retain and no hindsight tools",
    advanced: true,
  },
  recallOnlySessionPatterns: {
    label: "Recall-Only Sessions",
    help: "Session-key globs that recall and read but never retain",
    advanced: true,
  },
  retainQueueEnabled: {
    label: "Offline Retain Queue",
    help: "Keep auto-retains that fail because Hindsight is unreachable (network error, timeout, 5xx) in a local file under the state dir and send them later to the same bank",
    advanced: true,
  },
  retainQueueMaxItems: {
    label: "Retain Queue Max Items",
    help: "Oldest queued retains are dropped beyond this count",
    advanced: true,
  },
  retainQueueMaxAgeMs: {
    label: "Retain Queue Max Age (ms)",
    help: "Queued retains older than this are dropped (default 7 days)",
    advanced: true,
  },
  recallCacheTtlMs: {
    label: "Recall Cache TTL (ms)",
    help: "Serve a repeated auto-recall query from a per-session cache for this long; 0 turns the cache off",
    advanced: true,
  },
  recallFollowupMaxWords: {
    label: "Recall Follow-up Max Words",
    help: "Messages this short (no URL or path) skip auto-recall while the session has a recent non-empty recall, else recall with the previous user message added; 0 turns it off",
    advanced: true,
  },
  recallQueryShaping: {
    label: "Recall Query Shaping",
    help: "off: the cleaned message, first 800 characters. strip: remove OpenClaw internal-context blocks (the subagent task envelope) before the cap",
    advanced: true,
  },
  recallTopK: {
    label: "Recall Top K",
    help: "Cap on memories injected per turn by auto-recall; unset injects every result",
    advanced: true,
  },
  recallMinScore: {
    label: "Recall Minimum Score",
    help: "Drop auto-recall results whose final score is below this (0 to 1)",
    advanced: true,
  },
  recallTagGroups: {
    label: "Recall Tag Filter",
    help: "Hindsight tag_groups applied to auto-recall and hindsight_recall",
    advanced: true,
  },
  recallHistoryPattern: {
    label: "Recall History Pattern",
    help: "Queries matching this pattern recall without the tag filter. Words, \\b \\s \\d \\w, ^ $, | and one (?:a|b) group per | alternative; no quantifiers",
    advanced: true,
  },
  recallTimeoutMs: {
    label: "Recall Timeout (ms)",
    help: "Longest a turn waits for auto-recall; lower it for interactive agents",
    advanced: true,
  },
  memoryPromptSection: {
    label: "Memory Prompt Section",
    help: "Add a short static section (under 80 words) on when to use hindsight_recall and hindsight_reflect and how to cite memories",
    advanced: true,
  },
  promptDirectives: {
    label: "Prompt Directives",
    help: "List the owner bank's active global Hindsight directives in the system prompt; read at startup and refreshed every 10 minutes in the background",
    advanced: true,
  },
  privateTranscriptRecall: {
    label: "Private Transcript Recall",
    help: "Let Active Memory's Remember across conversations read earlier private run transcripts of the same agent through hindsight_conversation_recall; needs a gateway restart",
    advanced: true,
  },
  knowledgeReadTools: {
    label: "Knowledge Base Read Tools",
    help: "Offer hindsight_get_knowledge_base_tree, hindsight_search_knowledge_base and hindsight_get_knowledge_page on the same bank as hindsight_recall",
    advanced: true,
  },
  listToolsWithoutAudience: {
    label: "List Tools Without Audience (deprecated)",
    help: "Ignored since 0.6.0; accepted so an old config still loads",
    advanced: true,
  },
  agentBankMap: {
    label: "Agent Bank Map",
    help: "Agent id to owner bank id, so several agents share one private bank (for example wb-dev and wb-dev2 to wb)",
    advanced: true,
  },
  agents: {
    label: "Per-agent recall overrides",
    help: "Agent id to auto-recall keys (autoRecall, recallTimeoutMs, recallTopK, recallMinScore, recallQueryShaping, recallTypes); unlisted agents use the global keys",
    advanced: true,
  },
  recallEarlyStart: {
    label: "Start Recall Early (Experimental)",
    help: "Experimental: start auto-recall at message arrival to hide part of its latency; needs a gateway restart",
    advanced: true,
  },
  recallStaleOnTimeout: {
    label: "Stale Block On Timeout (ms)",
    help: "On a recall timeout or while the breaker is open, reuse the session's last block if younger than this; 0 = off",
    advanced: true,
  },
  recallSkipEntities: {
    label: "Skip Entity Observations",
    help: "On by default: ask Hindsight not to build entity observations on auto-recall; false sends no include",
    advanced: true,
  },
  recallSkipNonUserTurns: {
    label: "Skip Recall On Non-User Turns",
    help: "Skip auto-recall on cron, heartbeat, relay and other host-generated turns; a spawned session's first task still recalls",
    advanced: true,
  },
  recallTrace: {
    label: "Recall Trace",
    help: "off; record: a per-turn JSONL of injected memory unit ids in the plugin state dir, no memory text; visible: record plus a short [id:...] per memory in the block",
    advanced: true,
  },
  slotMode: {
    label: "Slot Mode",
    help: "replace memory-core, run beside it (sidecar), or auto from plugins.slots.memory. Memory backends (OpenClaw 2026.11.7+) are set with plugins.entries.<id>.memoryBackend, not here",
  },
  activeMemoryYield: {
    label: "Yield to Active Memory",
    help: "Sidecar: skip auto-recall when Active Memory recalls from Hindsight on the turn",
    advanced: true,
  },
  corpusSupplement: {
    label: "Corpus Supplement",
    help: "Sidecar: Hindsight hits in memory_search corpus=wiki|all for matching sessions",
    advanced: true,
  },
  corpusSupplementSessionPatterns: {
    label: "Corpus Supplement Sessions",
    help: "Session-key globs allowed to read the owner bank through memory_search",
    advanced: true,
  },
  memoryFileSync: {
    label: "Memory File Sync",
    help: "Retain workspace MEMORY.md, USER.md and memory/*.md into Hindsight on change",
  },
  memoryFileSyncAgents: {
    label: "Memory File Sync Agents",
    help: "Agents whose memory files are synced; empty = default agent",
    advanced: true,
  },
  memoryFileSyncIntervalMs: {
    label: "Memory File Sync Interval",
    help: "Scan interval in milliseconds (1 minute to 1 day)",
    advanced: true,
  },
} satisfies Record<ConfigKey, UiHint>;
