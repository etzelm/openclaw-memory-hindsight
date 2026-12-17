# Changelog

## 0.12.0 (2026-12-16)

### Upgrade notes

- Nothing changes until you opt in. The new key `recallSkipNonUserTurns` defaults to `false`, so
  auto-recall runs on every turn exactly as in 0.11.x. No key was removed or deprecated, and the
  host floor stays at 2026.10.10.
- With `recallSkipNonUserTurns: true` the plugin skips auto-recall on cron and heartbeat turns and on
  turns whose `inputProvenance.kind` is `internal_system` or `inter_session` (cron payloads, exec
  wakes, goal resumes, subagent completion relays, `sessions_send`). A spawned session's opening
  brief and turns without provenance still recall, and the `hindsight_*` tools stay available.
- With `recallEarlyStart` also on, the plugin can still send the early recall request on
  `message_received` for a turn that `before_prompt_build` then skips as `non_user`. That request
  still reaches Hindsight, and its result is dropped unused.
- Skipped turns count as `recall_skipped_total{reason="non_user"}`, a new label value. Dashboards
  or alerts that sum `recall_skipped_total` without a `reason` filter will include it.
- The skip reads only the typed fields the host passes to plugin hooks: `trigger` (OpenClaw
  2026.4.23 and later) and `inputProvenance` (2026.9.4 and later, openclaw/openclaw#143903). Every
  supported host (2026.10.10 and later) passes both. A host path that leaves `inputProvenance`
  unset never skips those turns; they recall as before.
- `recallTrace` defaults to `off`, so injected blocks are byte-identical to 0.11.x and nothing new
  is written to disk. `record` writes `<state dir>/hindsight-native/recall-trace.jsonl` (session
  keys, run ids, agent ids, unit ids and scores, never memory text; at most 16 MiB with its `.1`
  file). The file is created with mode 600 in a directory set to mode 700.
  `visible` also changes what the model sees: each memory line gains about 14 characters. Delete
  the file to drop the trace; setting `off` stops new lines but keeps the old ones.

### Added

- `recallSkipNonUserTurns` (default `false`) skips auto-recall on turns the host marks as not typed
  by a person: trigger `cron` or `heartbeat`, or `inputProvenance.kind` `internal_system` or
  `inter_session` (subagent completion relays, `sessions_send`). A spawned session's opening brief
  (`sourceTool` `sessions_spawn` or `sessions_create`) and turns without provenance still recall.
  Skips count as `recall_skipped_total{reason="non_user"}`, a new reason that is zero-seeded like
  the others (docs/configuration.md). On a 40-turn audit sample it skips 21 turns (cron,
  reseeded cron wakes, subagent and `sessions_send` relays) that carried 179 of 351 injected
  memories, 2 of them used; the 15 typed turns and 4 subagent first tasks still recall.
  With the seventh skip reason, `recall_skipped_total` holds at most 127 label sets on the
  `api.metrics` path (120 plus one folded `other` per reason), still under the host cap of 128.
- `recallTrace` (default `off`) traces each auto-recall injection to Hindsight memory units.
  `record` appends one JSON line per injected block to
  `<state dir>/hindsight-native/recall-trace.jsonl` (session key, run id, agent id, the block's
  time and SHA-256, bank, source, and per memory its rank, unit id, type and score; never memory text),
  rotated at 8 MiB to one `.1` file. `visible` also ends each memory line in the block with
  `[id:<first 8 characters>]`, about 14 characters per memory. With `off` the block is unchanged
  and nothing is written. No new metric. Choices and evidence: docs/configuration.md.
- `recallTrace` checks server values before writing them: a `type` outside `world`,
  `experience` and `observation` is written as `other`, and an `id` longer than 64 characters or
  with characters other than letters, digits, `-`, `_` and `:` is written as `null`, counted in
  the record's `droppedIds` and not shown as `[id:...]` in `visible` mode. The trace directory is
  set to mode 700 even when it already existed (one warning if that fails).

### Changed

- Runtime dependency `typebox` 1.4.3 to 1.4.7. Dev tooling bumps: vitest and
  `@vitest/coverage-v8` 5.1.2, oxlint 1.95.0, oxfmt 0.80.0, `@types/node` 26.6.11 (!112).

### Fixed

- Tests and tooling (not in the package): compat check G1 reads the metric families the plugin
  declares and the ones `docs/metrics.md` documents instead of a fixed count of 10, A1 and B1
  accept an audience already released at `agent_end`, the throwaway proof Gateway denies
  `group:automation`, the CI dev-host job polls the scrape instead of one fixed sleep, and the
  compat nightly reports unexpected cells, pending results and script drift and retries its
  results copy with `scripts/results-put.sh` (!116 to !123).

## 0.11.1 (2026-12-01)

### Changed

- The recall latency histogram gains 7.5, 12, 15 and 20 second buckets, so p95 is readable around
  `recallTimeoutMs`. Metric names and labels are unchanged, so existing dashboards and alerts keep
  working (!105).

## 0.11.0 (2026-11-27)

### Upgrade notes

- `allowMetrics` needs a newer OpenClaw than the plugin floor. The `api.metrics` path works only on
  OpenClaw builds that contain openclaw/openclaw#198455 (merge commit `bd1c54cf`). As of
  2026-11-22 no OpenClaw release contains it (not 2026.11.6, not 2026.11.10-beta.1). On a released
  host leave `allowMetrics` unset: the plugin serves `/plugins/hindsight-native/metrics` exactly
  as 0.10.0 does, and nothing changes for you.
- Released hosts reject the key. On 2026.10.10 and 2026.11.6,
  `plugins.entries.hindsight-native.allowMetrics` fails config validation with
  `Unrecognized key: "allowMetrics"`, so the Gateway will not take that config. Add the key only
  after you upgrade OpenClaw to a release that contains #198455.
- `allowMetrics: true` with the `diagnostics-prometheus` exporter off exports nothing. The host
  still grants `api.metrics`, so the plugin stops serving its route, and the samples have no
  exporter to go to. Enable `diagnostics-prometheus` in the same change and scrape
  `/api/diagnostics/prometheus`, where the series are named `openclaw_plugin_hindsight_native_*`
  (docs/metrics.md). To go back, set `allowMetrics: false` and restart the Gateway
  (docs/metrics-runbook.md).
- Both memory backend roles need an OpenClaw host with memory backends: 2026.11.7 or later
  (openclaw/openclaw#201340 and #202838). As of 2026-11-22 no npm release has them (2026.11.6
  does not). On older hosts nothing changes, and their config schema rejects
  `plugins.entries.<id>.memoryBackend`. Guide: docs/memory-backends.md.
- In the backend role the host drops hooks, tools and services, so auto-recall, auto-retain, the
  `hindsight_*` tools and the metrics route are off. Hindsight then learns only what the model
  saves with the owner's store tool, and is read only when the model searches. For automatic
  memory, let hindsight-native own the slot instead. Hosts without memory backends never use this
  role; replace and sidecar behave exactly as in 0.10.0.
- The plugin does not set the manifest `memoryBackends` flag, because with it every enabled memory
  plugin, memory-core included, would become a backend on every replace install as soon as the
  host supports backends. Opt in per backend with `memoryBackend: true`. memory-core running as
  the dreaming sidecar never becomes a backend (host rule), so turn dreaming off if you want its
  MEMORY.md hits fused.

### Security

- Bound every Hindsight success body (ClawHub CWE-400): `retain` and bank setup read at most 64 KiB
  of acknowledgement, and `request()` now requires an explicit body limit, so no response is read
  unbounded.

### Added

- Metrics through `api.metrics` (openclaw#198455): with
  `plugins.entries.hindsight-native.allowMetrics: true` on a host that has the API, the eleven
  metric families go out on the Gateway's Prometheus scrape as
  `openclaw_plugin_hindsight_native_*` and the `/plugins/hindsight-native/metrics` route is not
  served. Without the API, or when registration fails, the route works as in 0.10.0. The peer
  floor stays `>=2026.10.10`.
- The queue depth gauge (`retain_queue_depth`) always has a series for the owner bank from start (0
  when empty), on both the `api.metrics` path and the route, so a metrics-down alert can tell an
  idle plugin from gone metrics.
- Every counter family starts at 0 for the owner agent and bank (each outcome and reason) on the
  route, and the plugin sends the same zero increments through `api.metrics` (the host exporter
  currently ignores an increment of 0, so there a counter appears with its first event).
- `metrics_series_folded_total{family}`: samples folded into `other` at the label-set bound (120
  with `api.metrics`, 200 on the route), plus one warning per family on the first fold, so a fold
  is never silent. Every family stays at or under 126 label sets, below the host cap of 128.
- Memory backend role (openclaw/openclaw#201340, #202838; needs an OpenClaw host with memory
  backends, 2026.11.7 or later). When another plugin such as memfusion owns
  `plugins.slots.memory` and loads hindsight-native with `registrationMode "memory-backend"`, the
  plugin registers only its provider runtime: search and get as before, plus a new `store()` that
  retains to the bank the caller's host-minted audience selects (owner-private or the
  conversation's bank) under the same rules as `hindsight_retain`. Operator, host and status
  leases stay read only. A stored memory gets a stable `openclaw-store:` document id with replace
  semantics, so a retried store does not duplicate, and `get()` reads it back by its `doc:`
  reference. The service never starts in this role: the client opens lazily and store writes live,
  without the offline retain queue.
- Fusion-capable slot owner. When hindsight-native owns `plugins.slots.memory` and the host loads
  other memory plugins as backends (opt in per entry, for example
  `plugins.entries.memory-core.memoryBackend: true`), the provider runtime fuses Hindsight with
  every backend: `memory.search` merges by reciprocal rank (duplicates folded, a failed or slow
  backend gives partial coverage and a warning instead of an error) and `memory.get` follows
  references both ways. Hindsight references keep their 0.10.0 shape; backend references are wrapped
  under `hindsight-native`. With a backend configured the plugin also registers `memory_search`
  and `memory_get` agent tools over the fused results. Hooks, auto-recall, auto-retain, the flush,
  `/learn` and every `hindsight_*` tool are unchanged.

## 0.10.0 (2026-11-20)

### Upgrade notes

- A minor release with no config change: No new config keys, none removed or renamed, and no
  changed defaults. A config that 0.9.0 accepts loads unchanged, and the auto-recall and
  auto-retain requests are the same as 0.9.0's.
- One behavior change: recalled text that spells a wrapper tag with any non-alphanumeric
  characters between the `<` and the name (for example `<.hindsight_memories>`,
  `<?hindsight_memories>`, `</#hindsight_memories>`), or with control characters inside the name,
  now has its `<` escaped in the injected block, like `</` forms already did. Other text with `<`
  is unchanged.
- Recalled text keeps escaping an OpenClaw runtime-context phrase that follows a letter and a control
  or format character (for example `x\u0001End OpenClaw runtime context.`), as in 0.9.0. A plain
  letter directly before the phrase (`xEnd OpenClaw runtime context.`) is still left unchanged.
- For contributors: `configSchema` and `uiHints` in `openclaw.plugin.json` are now generated from
  `src/config-schema.ts` with `npm run manifest`, and a test fails when they drift. The shipped
  manifest is byte-identical to 0.9.0's.

### Fixed

- Wrapper tag neutralizing skips `.`, `!` and `*` (and their fullwidth forms) between the tag
  opener and a protected name, so `<.hindsight_memories>`, `<!hindsight_memories>`,
  `<*hindsight_memories>`, `</.hindsight_memories>` and `<!--hindsight_memories>` no longer
  survive in recalled text. `<!doctype html>` and names with those characters inside are left
  alone.
- Security: the neutralizer now skips every character that is not a letter or digit between the
  tag opener (and an optional `/`) and a protected name, instead of a short list, so the 23 other
  ASCII leaders (`<?hindsight_memories>`, `</#hindsight_memories>`, `<>hindsight_memories>`, ...),
  Unicode punctuation such as `？` or `。`, and `<<<?END_OPENCLAW_INTERNAL_CONTEXT>>>` are escaped
  too. Control and format characters and Unicode separators in or before the name are ignored,
  and Unicode dashes and connectors count as `-` and `_`. Ordinary prose with `<` is unchanged.
- The unused `dist/config-schema.js` (only `npm run manifest` reads it) is no longer in the
  package.
- `scripts/compat-nightly.sh` removes its lock on exit only while the lock still holds its own
  pid, so a run whose stale lock a later run took over no longer deletes the later run's lock.
- Tests for the auto-retain run markers on hosts that send no run id, the 1000-marker cap and a
  service stop.

### Changed

- One schema source: `src/config-schema.ts` holds the config schema and UI hints, with bounds,
  enums and defaults taken from the parser's constants. `npm run manifest` writes them into
  `openclaw.plugin.json`; `src/config-schema.test.ts` fails on drift, and a key missing from the
  schema or unknown to the parser is a type error.

### Documentation

- Plugin-side recall latency levers, measured with the recall release gate on live banks and not
  shipped: `recallBudget: low` (more junk, lower MRR on one set, mixed latency), a recall
  `max_tokens` of 512 (lower hit@5, no time saved), and turning the follow-up skip and recall cache
  on by default (7.6% of recalls skipped over 7 days, median unchanged, not scorable by the gate).
  The recall API has no candidate-count field. See `docs/configuration.md`.
- Shaping long user messages beyond the internal-context strip (cap at 300 characters, or the first
  and last 200) raised the junk rate and saved no time, so it was not shipped. See
  docs/recall-query-shaping.md.

## 0.9.0 (2026-11-13)

### Upgrade notes

- A minor release: it adds fourteen config keys, one agent tool (opt-in), four tool parameters,
  seven CLI subcommands, two retain metadata keys and a new status value, changes the default
  auto-recall request (below), and a config 0.8.0 accepted can be refused (below). No 0.8.1 was
  published; this replaces it. Every new key defaults to the 0.8.0 behavior.
- New config keys, none removed or renamed:
  - `memoryPromptSection` (default `false`): a static memory section in the system prompt.
  - `agents` (default `{}`): per-agent `autoRecall`, `recallTimeoutMs`, `recallTopK`,
    `recallMinScore`, `recallQueryShaping`, `recallTypes`. An empty map, and an agent without an
    entry, behave exactly as 0.8.0. Other keys in an entry, bank selection included, fail the load.
  - `recallEarlyStart` (default `false`, experimental): starts auto-recall at `message_received`.
    Turning it on needs a Gateway restart. Experimental because it has not yet run on a live
    Gateway; its behavior may still change.
  - `recallStaleOnTimeout` (default `0`, off): milliseconds; on a timeout, or while the recall
    breaker is open, inject the session's last block if it is younger.
  - `recallSkipEntities` (default `true`): see the next note.
  - `promptDirectives` (default `false`): lists the owner bank's active untagged directives in the
    system prompt. Needs a Gateway restart. Shown in every session of the agent, group chats
    included, so keep private data out of directives.
  - `slotMode` (default `auto`): `replace`, `sidecar` or `auto`. `auto` is `replace` when
    `plugins.slots.memory` names `hindsight-native`, which is every working 0.8.0 setup, so
    nothing changes on upgrade. See the sidecar note below.
  - `activeMemoryYield` (default `false`, sidecar only), `corpusSupplement` (default `false`,
    sidecar only) and `corpusSupplementSessionPatterns` (default `["agent:*:main"]`).
  - `memoryFileSync` (default `false`), `memoryFileSyncAgents` (default `[]`, the default agent)
    and `memoryFileSyncIntervalMs` (default `600000`, 60000 to 86400000).
  - `privateTranscriptRecall` (default `false`): see the note below.
- Sidecar mode (`slotMode: sidecar`) runs the plugin beside memory-core without the memory slot.
  It needs an OpenClaw host with the memory sidecar setting proposed in
  [openclaw#198445](https://github.com/openclaw/openclaw/issues/198445). Released hosts (checked on
  2026.11.3 and on `main` of 2026-11-13) disable every `kind: "memory"` plugin that does not own
  `plugins.slots.memory` before it registers anything, so on them use replace mode (the 0.8.0
  setup). `activeMemoryYield`, `corpusSupplement` and its patterns do nothing in replace mode. New
  error: when the host refuses the memory capability while the slot names this plugin or
  `slotMode` is `replace`, the Gateway logs `host refused the memory capability ... serves no
  memory runtime` and `openclaw hindsight doctor` fails the slot check. See
  `docs/sidecar-mode.md`.
- `memoryFileSync` replaces the MEMORY.md, USER.md and `memory/` part of the external
  `hindsight-memory-sync.sh` with the same document ids, tag, metadata and replace mode. Turn it on,
  run `openclaw hindsight sync-memory-files --import-legacy-state <script state tsv>` once, then
  remove that part from the script's schedule. Sub-agent folders the script covers are not
  covered by the plugin unless they are listed in `memoryFileSyncAgents` (see
  `docs/sidecar-mode.md`).
- `privateTranscriptRecall` defaults to `false`. When `true` the plugin declares protected private
  transcript recall to Active Memory and registers `hindsight_conversation_recall`, which returns
  raw transcript chunks of earlier private runs of the same agent. It is off by default because
  sessions removed with `openclaw memory forget` are not visible to it: those forget records are
  internal to Memory Core
  ([openclaw#197150](https://github.com/openclaw/openclaw/issues/197150)). Turning it on means
  removing a session from Hindsight with `openclaw hindsight forget --session <key>` instead.
  Read at startup. See `docs/private-transcript-recall.md`.
- Auto-retained run documents now carry two metadata keys when the host reports them:
  `session_id` (the run's session transcript id) and `sandboxed` (`"true"` or `"false"`). Private
  transcript recall admits only runs with a `session_id` that is still the session's current
  transcript, so runs retained before 0.9.0 are never returned by it. Document ids, tags and the
  retain queue format are unchanged.
- Knowledge page tools now read Hindsight's `/pages/*` routes, which Hindsight 1.2.1 introduced in
  place of the deprecated `/knowledge-base/*`. Against an older server the first request gets a
  route 404 and the client uses `/knowledge-base/*` for the rest of the process (one extra
  request). Nothing to configure.
- New CLI subcommands, all with `--agent <id>` or `--bank <id>`: `openclaw hindsight directives
  list | add | rm`, `memory show | curate | invalidate`, `consolidate [--wait] [--timeout <s>]`,
  `export --out <dir>` and `sync-memory-files [--dry-run]`. `directives add|rm` and `memory
  curate|invalidate` show the target first and ask; outside a terminal they need `--yes`.
  `consolidate` starts a server job, `sync-memory-files` retains and deletes memory file
  documents, and `export`, `directives list` and `memory show` are read only.
- Auto-recall requests (and `openclaw hindsight recall`) now carry `include: {entities: null}`,
  so Hindsight skips the entity observations the plugin never reads. A recall A/B on 139 queries
  against Hindsight 1.2.1 returned the same results in the same order either way; responses were
  about 23% smaller and latency did not change measurably. `recallSkipEntities: false` sends the
  0.8.0 request. `hindsight_recall` is unchanged.
- `hindsight_reflect` has a new optional `types` parameter (Hindsight's `fact_types`); a call
  without it, or with `null` or an empty string, sends the same request as 0.8.0.
- `openclaw hindsight queue --drop` appends a tombstone line to the retain queue file (the same
  line the Gateway already writes), and a running Gateway now re-reads the file when its size
  changed under it, to forget a dropped item before replay.
- The README now covers install, minimal config and operations. Queue edge cases, host API
  evidence, per-key details and design notes moved to `docs/` (see Documentation).
- 0.9.0 narrows `recallHistoryPattern` to a grammar that cannot backtrack: literal text, escaped
  punctuation, `\b` `\s` `\d` `\w`, `^`, `$`, `|` and one unquantified `(?:a|b)` group per `|`
  alternative (see `docs/configuration.md`). A 0.8.0 config whose pattern uses a quantifier (`*`, `+`, `?`,
  `{n}`), a character class `[...]`, `.`, a capture group like `(a|b)`, a backreference, a
  lookaround or a nested group now fails to load, with an error naming the first bad token and its
  position, and the plugin does not start until it is fixed. Write `(a|b)` as `(?:a|b)` and
  `colou?r` as `colour|color`; the example in `docs/configuration.md` fits. An empty pattern is refused too, and so
  is one that matches the empty string, like `history|timeline|` with a trailing `|`, since it
  would match every query. The pattern is now tested on the first 800 characters of a query only.
  This removes accepted values without the usual deprecation notice, for a security reason: a
  pattern with nested or overlapping quantifiers can cause catastrophic backtracking, and since
  the pattern runs on the Gateway's event loop on every auto-recall, one such query could hang
  every reply. SUPPORT.md (Deprecations) allows a shorter notice when keeping the old behavior is
  the risk, and asks the upgrade note to say so and why; this is that note.
- `memory.status` can now be `degraded` (before: `ready` or `unavailable`). A check that treats
  anything but `ready` as a problem reports one while retains are queued, the recall breaker is
  open or an auto-recall failed in the past 5 minutes with none answering since (not reported
  while `autoRecall` is off globally and in every `agents` entry). Health `details` gain `retainQueueDepth`, `recallBreaker` and
  `lastRecallError`.
- Retain queue: while Hindsight answers a 5xx with `Retry-After`, the bank gets no request until
  that time passes (at most 15 minutes), also on turns. With one bank under a `Retry-After` hold,
  the other banks are retried after the normal backoff instead of waiting for it, also a bank
  whose first item is queued after the hold began.
- Retain queue: after a failed rewrite, appends stop one tombstone line earlier, and a tombstone
  that does not fit the size bound is not written (the existing warning is logged). The Gateway's
  own writes now keep the file within the bound; a `queue --drop` tombstone from the CLI is always
  written, so it can take a full file past the bound by one line until the Gateway's next rewrite.
- `openclaw hindsight forget` refuses when it cannot read the retain queue, and refuses an empty
  `--bank`, `.` or `..`. `--token-file` with an empty file is an error.
- `hindsight_recall` has three new optional parameters; calls without them, or with `null` or an
  empty string for them, send the same request as 0.8.0.
- Document ids, the retain queue file format and bank routing are unchanged.

### Added

- `promptDirectives`: the owner bank's active global directives (highest priority first, at most
  20, each cut at 500 characters) in the system prompt, after the memory section when both are on.
  Fetched at service start and refreshed in the background every 10 minutes; a turn never waits
  for the request, and a failed refresh keeps the last list.
- `openclaw hindsight directives list [--all] [--json] | add --name <n> --content <text>
  [--priority <n>] [--tags <list>] | rm <id>`, with `--dry-run` and `--yes` for the writes.
- `openclaw hindsight memory show <id> [--json]`, `memory curate <id> --text <text> | --restore |
  --clear-observations` and `memory invalidate <id> [--reason <text>]`: inspect, rewrite, restore
  or retire one memory unit (observations cannot be curated).
- `openclaw hindsight consolidate [--wait] [--timeout <s>]`: starts consolidation now; `--wait`
  polls every 2 s and exits 0 on completion, 1 on failure, cancellation or timeout (default 600 s,
  at most 3600; the server job is not cancelled).
- `slotMode` (`replace`, `sidecar`, `auto`): in sidecar mode the plugin registers auto-recall,
  auto-retain and the `hindsight_*` tools beside the slot owner, and never the memory runtime, so
  it never shadows `memory_search` or `memory_get`.
- `activeMemoryYield` (sidecar only): skips the auto-recall block on a turn where Active Memory
  will visibly recall from Hindsight (enabled, mode `always`, agent targeted, `hindsight_recall` in
  its `toolsAllow`, chat type and chat id allowed). Every other turn gets the block.
- `corpusSupplement` (sidecar only): owner-bank Hindsight hits in `memory_search` with
  `corpus=wiki` or `corpus=all`, readable with `memory_get` by their `hindsight/<id>` path, only
  for sessions matching `corpusSupplementSessionPatterns` and never for sandboxed, incognito or
  excluded sessions.
- `memoryFileSync`, `memoryFileSyncAgents`, `memoryFileSyncIntervalMs`: the Gateway retains
  MEMORY.md, USER.md and `memory/**/*.md` into the owner bank, one document per file, sends only
  changed files and deletes the document of a deleted file. `openclaw hindsight sync-memory-files
  [--agent <id>] [--dry-run] [--import-legacy-state <tsv>]` runs one pass.
- `openclaw hindsight export --out <dir> [--types ...] [--mental-models] [--max-items <n>]
  [--overwrite]`: a bank's memories as markdown (INDEX.md, facts, experiences, observations, and
  optionally mental models). Read only.
- `privateTranscriptRecall` and the `hindsight_conversation_recall` tool for Active Memory's
  "Remember across conversations", following memory-core's same-agent private rules, with the
  host grant `ctx.conversationRecall`. Runs whose facts Hindsight deduplicated are found through
  document text search.
- `session_id` and `sandboxed` metadata on auto-retained run documents.
- `agents`: per-agent auto-recall settings (`autoRecall`, `recallTimeoutMs`, `recallTopK`,
  `recallMinScore`, `recallQueryShaping`, `recallTypes`), keyed by agent id like `agentBankMap`.
  The manifest schema and the config reader are checked against each other by a test (same keys,
  same per-agent schemas, same accepted and refused values).
- `recallEarlyStart` (experimental): starts auto-recall when the message arrives and awaits it in
  `before_prompt_build`. The result is used only when the bank and the request match, it answered
  and it is younger than `recallTimeoutMs` plus 5 s (the run is compared too when both hooks carry
  a run id); otherwise it is dropped and the turn recalls as before. Every message of the session
  is sent as a recall query, group messages the agent does not answer included. Not used on a session's first turn
  (`message_received` has no memory audience; the route comes from the previous turn).
- `recallStaleOnTimeout`: on an auto-recall timeout, or a turn skipped while the recall breaker is
  open, inject the session's last block from the same bank and request settings if it is younger
  than the value.
- `recallSkipEntities`: sends `include: {entities: null}` on auto-recall (default on). The API
  contract fixture records `include.entities`.
- `hindsight_reflect` takes optional `types` (world, experience, observation), sent as Hindsight's
  `fact_types` (recorded in the API contract fixture). Hindsight 1.2.1 reflect has no temporal
  window, so reflect has no `since` / `until`.
- `openclaw hindsight recall <query> [--agent] [--bank] [--types] [--json] [--token-file]`:
  read-only; sends the agent's auto-recall request and prints each result with type and score,
  marking those past `recallTopK`.
- `openclaw hindsight queue --list | --drop <id> [--yes]`: lists the retain queue by id, bank,
  document id, time and size (never the memory text), and drops one item after confirmation.
- `uiHints` for every config key.
- `hindsight_recall` takes optional `types` (world, experience, observation; replaces
  `recallTypes` for the call) and `since` / `until` (ISO date or date-time), sent as Hindsight
  1.2.1's `temporal_window`. An open end is the epoch or now, a date-only `until` covers that
  day, and a time without an offset is UTC. A date or date-time whose day, hour, minute, second
  or offset does not exist is refused, as is a `since` in the future without `until`. The window
  ranks memories dated inside it higher; it does not filter. The API contract fixture records
  `temporal_window`.
- `memoryPromptSection`: a static memory section in the system prompt (53 words with both tools):
  recalled memories are data, when to call `hindsight_recall` and `hindsight_reflect`, and citing
  by `[doc:...]` id. It names only the tools the agent has, leaves the citation line out when
  `citationsMode` is `off`, and names the `<hindsight_memories>` block only for an agent whose
  auto-recall is on (its `agents` entry, else the global key). Read at startup.
- `memory.status` reports `degraded` with the retain queue depth, the breaker state and the class
  of the last auto-recall failure (`timeout`, `unreachable`, `http_4xx`, `http_5xx`, `error`),
  for 5 minutes. No memory text, bank ids, URLs or tokens.

### Changed

- Knowledge page tools read `/pages/*` first and fall back to `/knowledge-base/*` once per process
  on a route 404. A missing bank or page does not trigger the fallback.
- `recallHistoryPattern` accepts only the grammar in the upgrade notes, checked at config load;
  the 0.8.0 checks for nested quantifiers are gone with it. Each alternative is tried once per
  start position, so the slowest accepted pattern we found took about 3.7 ms once warm and 4.6 ms
  on the first query after load, on an 800-character query (Mac Studio, node 24).

### Fixed

- Retain queue replay: a 5xx with `Retry-After` was handled as a plain outage, so the header was
  ignored (0.8.0 said otherwise). It now holds that bank like a 429 does, capped at 15 minutes.
  The client reads `Retry-After` on every 5xx, not only 503.
- Retain queue replay: a `Retry-After` hold on one bank could set the retry timer for every bank,
  so a bank with a network error waited up to 15 minutes instead of the backoff. Holds are per
  bank again, also for a bank queued after the timer was set for a hold.
- `recallHistoryPattern` could freeze the Gateway with a catastrophic pattern, and `""` silently
  turned the tag filter off. `""` and any pattern that matches the empty string are refused, and
  the pattern must fit the grammar under Changed.
- `openclaw hindsight forget` went ahead when the retain queue could not be read, so a queued copy
  could bring the text back after the delete. It now exits 1.
- `--token-file` with an empty file made doctor print PASS and send no token.
- `forget --bank .` or `..` collapsed the request path; it is refused, as in `agentBankMap`.
  `forget` now says when it stops listing at 10000 documents.
- Retain queue: a tombstone written after a failed rewrite could take the file past
  `retainQueueMaxBytes`.
- Removed a duplicated plain-http check in the config reader (dead code).
- `recallEarlyStart` (new in this release, fixed before the tag): an early result had no age
  bound, so a message queued behind a long run got a recall from long before its turn, and it
  survived a `hindsight_retain` in the session. It is now used only while younger than
  `recallTimeoutMs` plus 5 s, and a retain drops it. An early request that failed fast now falls
  back to a fresh recall instead of leaving the turn without one (a timed-out one: see below).
- `recallEarlyStart`: early requests for messages that never got a turn (group messages the agent
  does not answer) counted toward the recall breaker, so three of them could pause auto-recall for
  every turn. An early request now counts only when a turn takes it, and none is started while the
  breaker is open, so the probe after a cool-down goes to a real turn.
- `recallStaleOnTimeout`: the stale block ignored the request settings of the turn it was injected
  into, so a block recalled without the tag filter (a `recallHistoryPattern` query, or before a
  live change of `recallTagGroups`, `recallMinScore` or `recallTypes`) could be injected into a
  filtered turn. It is now used only under the same settings. `session_end` and a service stop
  now forget it, and the early recall and route of `recallEarlyStart` too, so a reset session no
  longer gets the old session's block.
- `recallStaleOnTimeout` stopped working once the recall breaker opened: a turn the breaker
  skipped injected nothing. It now gets the young stale block as well.
- One agent's `recallTimeoutMs` (in `agents`) shorter than the global one could open the recall
  breaker and pause auto-recall for every agent. The breaker stays one per server, and a timeout
  now counts toward it only when the turn's timeout is at least the global `recallTimeoutMs`
  (network errors and 5xx answers still count for every agent).
- `recallEarlyStart`: with Hindsight hung, a turn waited for the timed-out early request and then
  sent a second one with a full `recallTimeoutMs`, so each turn could wait two timeouts before the
  breaker opened. A timed-out early request is no longer sent again: the turn counts the timeout
  and gets the young stale block or nothing.
- `recallEarlyStart`: an early answer that arrived before an outage closed the open breaker (or
  reset its failure count) when its turn took it. It now counts only when no outage was recorded
  after it arrived.
- An agent with a tighter `recallTimeoutMs` that carried the probe after a cool-down and timed out
  reopened the breaker for every agent for another 60 s. That probe now frees the probe slot
  without a new cool-down, so the next turn probes. The global `recallTimeoutMs` the rule compares
  against is now read when the request is sent, not when it fails.
- The auto-recall cache was keyed on the query, tag filter and score floor only, so a live change
  of `recallTypes`, `recallBudget` or `recallSkipEntities` was served from the cache. It is now
  keyed on the whole request.
- `memory.status` did not report the last auto-recall error when `autoRecall` was off globally and
  on for an agent in `agents`. `memoryPromptSection` named the `<hindsight_memories>` block from
  the global `autoRecall` only; it now follows each agent's own setting.
- Retain queue: a queue file with bytes that are not valid UTF-8 was re-read on every queue step,
  because its size was taken from the decoded text. It is now taken from the bytes on disk.

### Documentation

- `docs/sidecar-mode.md`: choosing replace or sidecar, what each mode has and loses, measured token
  and latency cost, setup, corpus supplement, memory file sync migration and export.
- `docs/private-transcript-recall.md`: what the tool returns, its rules and its limits.
- Tests and tooling (not in the package): a sidecar lane in `scripts/live-proof.sh` and
  `scripts/compat-matrix.sh`, built with `scripts/sidecar-variant.mjs` (a test-only package without
  the manifest `kind`, never published), and the API contract fixture extended with the
  directives, memory unit, consolidation, pages and document routes.
- README split: quick start, a troubleshooting table (log line, cause, fix), install,
  configuration table and operations. Moved to `docs/`: `docs/offline-retain-queue.md`,
  `docs/host-api-evidence.md`, `docs/configuration.md` (per-key details, knowledge-base tools,
  vendor key mapping) and `docs/design.md` (feature details, comparison with the vendor plugin).
- README: which conversation bank `forget` searches (the memory audience's session key, which can
  be the root session for a child session's run), the `recallHistoryPattern` grammar, the
  `degraded` status and the new tool parameters.
- CHANGELOG 0.8.0: three statements corrected (`Retry-After` on a 503, the root command listing,
  the fsync cost).

## 0.8.0 (2026-11-11)

### Upgrade notes

- Six config keys are added: `recallTimeoutMs`, `recallTagGroups`, `recallHistoryPattern`,
  `recallTopK`, `recallMinScore` and `recallQueryShaping`. Their defaults keep requests as they
  were: the timeout stays 10 s, no tag filter is sent, every result is injected, no score floor
  is sent and the query is built as before. No key is
  removed or renamed.
- New default behavior: a recall circuit breaker. After 3 auto-recalls in a row end in a timeout,
  a network error or an HTTP 5xx, auto-recall skips for 60 s without a request (one warning in the
  log), then sends one probe; any answer closes it. A 4xx, a missing bank or an empty result never
  counts. Before, every turn waited up to 10 s while Hindsight was slow or down. The
  `hindsight_*` tools are not affected.
- New metrics: `openclaw_hindsight_recall_skipped_total{agent, reason}` and the
  `openclaw_hindsight_recall_injected_memories` and `_chars` histograms. A skipped auto-recall
  turn now records a skip sample (it recorded nothing before); `recall_total` and the latency
  histogram are unchanged.
- The manifest declares `cliCommands`, so `openclaw hindsight` is available as a root command once
  the plugin owns the memory slot (some hosts do not list it in the root `--help`).
- Document ids, the retain queue file format and bank routing are unchanged.

### Added

- `recallTimeoutMs` (250 to 30000 ms, default 10000) bounds the auto-recall request, and the
  circuit breaker described above protects the reply path.
- `recallTagGroups` is passed through as Hindsight's recall `tag_groups` on auto-recall and
  `hindsight_recall`, validated against the Hindsight 1.2.1 shape (leaf `{tags, match, resolve}`,
  `and`, `or`, `not`; 32 groups, 32 tags per leaf, 8 levels). `recallHistoryPattern` (a
  case-insensitive regex) lifts the filter for a matching query. Example in the README: keep
  `kind:status` units out of recall unless the question asks about history.
- `recallTopK` (1 to 50) caps the memories auto-recall injects, best first; `recallMinScore`
  (0 to 1) is sent as Hindsight's `min_scores.final`. Both are off by default and do not apply to
  `hindsight_recall`. `docs/recall-ab.md` has the A/B plan, and `scripts/recall-ab.sh` (not in the
  package) runs an eval harness once per arm.
- `recallQueryShaping` (`off`, the default, or `strip`). `strip` removes OpenClaw's
  internal-context envelope (run notes, spawning rules, session keys) from a message before the
  800-character query cap, for the current message and the previous one a follow-up adds. Text
  without the envelope is unchanged, and an envelope-only message gives no query. On 40 real
  subagent tasks against a restored copy of the maintainer's bank, the junk rate of injected
  memories went from 0.546 to 0.315; the curated eval set has no envelope and is unchanged. See
  `docs/recall-query-shaping.md`.
- Metrics for skipped auto-recalls by reason (`filter`, `no_audience`, `empty_query`, `followup`,
  `cache_hit`, `breaker_open`) and for the count and size of every injected block.
- `openclaw hindsight status`, `doctor` and `forget`. `forget --session <key>` deletes a session's
  auto-retained documents and their memory units after listing them; `--dry-run` deletes nothing,
  it asks before deleting (outside a terminal it needs `--yes`), and it refuses while the retain
  queue still holds a copy of the session. `--token-file` covers a SecretRef token, which the CLI
  process does not resolve.
- Documentation (not in the package): SUPPORT.md, the release and support policy (release
  cadence, which versions get fixes, deprecation notice, the supported OpenClaw window, the road
  to 1.0); RELEASING.md "Before a release" (CI, the compat matrix, the recall release gate and 48
  hours on the maintainer's Gateway for a minor); SECURITY.md points to SUPPORT.md.
- Tests and tooling (not in the package): seeded model tests of the retain queue with disk-full,
  failed-rename and torn-write faults and concurrent replays; `scripts/host-types.sh`, which
  type-checks and unit-tests the plugin against the floor host, the latest release or a built
  `main` (CI runs the latest release); `scripts/api-contract.mjs` with a contract recorded from
  Hindsight 1.2.1, a client test against it, and an optional live check in the compat nightly
  (`HS_COMPAT_API_URL`, exit 5 on drift).

### Changed

- The auto-recall cache key includes the tag filter and the score floor, so a live change to
  either recalls fresh. A live `recallTopK` change applies to a cached result.

### Fixed

- Retain queue replay: a bank that refuses (auth, rate limit, bank setup) is held for the
  current backoff, and the passes a turn starts (a retain queued behind its bank, a live retain
  delivered while items wait) skip it. Before, every such turn sent one request to each
  refusing bank with queued items. The startup pass and the backoff timer still try it. A 429
  with `Retry-After` holds the bank for that long in every pass, at most 15 minutes (a 5xx with
  `Retry-After` does so from 0.9.0).
- Retain queue replay: after a pass that delivered every item, a failing save was retried every
  30 s. The wait now grows while the save keeps failing, as 0.7.1 described, and goes back to the
  base after a pass and its save both succeed.
- Retain queue: parking in-flight live writes at a stop no longer evicts queued items when the
  queue is at `retainQueueMaxItems` or its size bound. What does not fit is not parked, and one
  warning says how many.
- Retain queue: appended items are fsynced, so a retain survives a power loss right after it was
  queued (a few ms per queued item, only while Hindsight is unreachable). Every queue write
  loops until all bytes are written and fails on a write that makes no progress.
- Tests (not in the package): the short-write test now exercises the write loop it guards; before,
  it mocked a call the queue no longer made.

## 0.7.1 (2026-11-11)

### Upgrade notes

- No config key is added or removed.
- Config validation is stricter. A config that loaded on 0.7.0 fails to load when:
  `hindsightApiToken` holds a control character (usually a secret file with a second line), a
  space or a non-ASCII character; an `agentBankMap` bank id is `.` or `..`; two `agentBankMap`
  keys name the same agent after normalization; or a key has no usable characters. Most of these
  were already broken: every request failed, or went to the wrong path or an arbitrary bank. A
  token with an inner space or a Latin-1 character (U+00A0 to U+00FF) was sent as is and could
  work on 0.7.0; it is refused now too.
- `agentBankMap` keys are normalized like agent ids. A key such as `WB Dev` was ignored before
  (the agent kept its own bank); it now applies to agent `wb-dev`, so that agent reads and writes
  the mapped bank from now on.
- A live auto-retain that gets HTTP 401, 403, 408 or 429 is now queued and replayed instead of
  dropped. A rotated token or a rate limit no longer loses turns. Replay keeps 408 too (it
  dropped it before).
- Replay no longer stops for every bank at one bank that refuses (auth, rate limit, bank setup,
  ambiguous 404): that bank is skipped for the pass and the others go out. A network error,
  timeout or 5xx still ends the pass.
- `hindsight_recall` output prints each memory on one line, and `hindsight_reflect` output starts
  with an untrusted-data line. Both neutralize memory wrapper tags.

### Security

- A token with a line break or another control character was passed to fetch, whose error
  quotes the header value; the plugin logged that error and returned it from `hindsight_*`
  tools. The token is now validated when the config loads, and the error never contains it.

### Fixed

- Retain queue: when replay had delivered a bank's only queued copy of a document but not saved
  yet, a newer copy went out live with no tombstone, and a crash or a failed save replayed the
  old copy over it. A live write that succeeds now tombstones that copy.
- Retain queue: rewrites fsync the file before the rename (and the directory after it), so a
  power loss cannot leave an empty or missing queue file. A rewrite writes every byte before the
  rename, so a short write on a nearly full disk cannot replace the file with a truncated copy.
  Appends of a new item are not fsynced yet.
- Retain queue: an auto-retain whose live write is still in flight when the plugin stops is
  queued at the stop, so a Gateway exit does not lose it. A write that then succeeds removes it.
- Retain queue: a replay pass that a write error ended is retried after the backoff, with the
  wait growing while the error lasts, instead of waiting for the next retain or a restart. That
  includes a pass that delivered every item and then could not save, though for that case the
  wait stayed at the 30 s base until 0.8.0.
- Retain queue: repeated too-large or unwritable retains of the same document write one
  tombstone instead of one each. A tombstone that could not be written is tried again on the next
  attempt.
- `agentBankMap`: agent ids `constructor` and `__proto__` no longer resolve to `Object.prototype`
  members (the bank id was a function or an object).
- `hindsight_recall` has its own 10 s timeout, as documented; it waited only for the host signal.
  Recall, reflect and memory-lookup bodies are read with a 4 MiB bound.
- README: the source install no longer names a 0.3.0 tarball; the claude-cli text in the runtime
  note, under the fixed values and in Limitations now agrees with `docs/compat-matrix.md`; the
  provider-runtime limitation lists every session filter it skips; a note on the recall cache
  and Hindsight's background processing.
- Compatibility matrix (not in the package): B1 counts as the expected claude-cli failure only
  when the chat.send session itself shows no audience, not another session in the same window.
- Compatibility nightly (not in the package): a failed tag listing with `latest-release` logs
  "could not list tags" instead of "no vX.Y.Z tag found". The docs name the tag-push trust
  boundary of `latest-release` and say when the status file is written.
- CI (not in the package): GitLab uses the shared pack guard and runs its tests, both CIs run the
  compat script tests, and the release workflow enforces the coverage floor.

## 0.7.0 (2026-11-11)

### Upgrade notes

- No config change is needed, and no key is added or removed.
- A 404 whose body cannot be read (request aborted, connection lost) is now an error, not "no
  bank yet". Auto-recall logs it at warn and injects nothing, as before. Replay is unchanged: it
  drops a queued retain only on an explicit `Bank '<id>' not found` body, so such a retain stayed
  queued before and still does. A live auto-retain whose 404 body read timed out or was aborted
  is now queued for replay; before, it was dropped as a 404.
- With `recallCacheTtlMs` set, a `hindsight_retain` call now drops that session's cached recall,
  so the next turn of the session recalls fresh. Other sessions keep their cache. The new memory
  appears once Hindsight has processed it; a recall before that misses it and is cached as usual.

### Fixed

- Retain queue: a copy that replay delivered but whose batched save failed stays in the file until
  the next save. When a newer copy of the same document then could not be queued (too large, or
  the file could not be written) and went out live, a restart replayed the old copy over it. The
  queue now writes a tombstone for that copy.
- Auto-retain: the host does not await `agent_end`, so run N's handler can run after run N+1
  started. It used and deleted run N+1's start marker, so run N retained the wrong slice and run
  N+1 lost its start. A marker of another run is now left alone.
- A 404 whose body read failed counted as a missing bank, so recall reported "no memories"
  instead of an error. The read error is now thrown. Bodies of non-404 errors are cancelled
  instead of left unread.
- Auto-recall cache (`recallCacheTtlMs`): a `hindsight_retain` call drops the session's cached
  recall. Auto-retain leaves the cache alone; that turn is already in the transcript.
- Compatibility proof (not in the package): the owner fact is a boat name instead of a "launch
  code word", which Hindsight's retain model sometimes stored without its value. B1 and B2 judge
  the chat.send session, so a host heartbeat turn in the same window no longer fails them, and
  B2 still fails on a code hit from any session. The probe imports the memory host SDK while it
  registers, because upstream main now closes a plugin's invocation scope after the run.
- Compatibility matrix (not in the package): G2 counts with the audience checks for the
  expected `claude-cli` failure. With `CLI_AUDIENCE_FIXED_IN` set, a host built from source must
  pass, and `CLI_AUDIENCE_FIXED_IN=main` covers a fix that is only on upstream main.
- Compatibility nightly (not in the package): an unwritable `WORK_ROOT` exits 4 with "cannot
  write WORK_ROOT" instead of "another nightly run took the lock". The example plist starts bash
  through a node binary with Full Disk Access, because a LaunchAgent bootstrapped from cron after
  a macOS reboot gets no access to an external disk.

### Added

- Compatibility nightly (not in the package): `HS_COMPAT_REF=latest-release` tests the highest
  `vX.Y.Z` tag, and `HS_COMPAT_STATUS_FILE` writes a Prometheus textfile (last attempt, last run,
  last success, exit code) for a missed-nightly alert.

## 0.6.0 (2026-11-11)

### Upgrade notes

- Needs an OpenClaw build with openclaw/openclaw#197274 (merged 2026-11-11) for `hindsight_*`
  tools on claude-cli sessions. That host change passes the turn's memory audience when it lists
  claude-cli MCP tools, so the tools list through the normal audience route. On a host without
  it, claude-cli sessions lose the `hindsight_*` tools; stay on 0.5.0 there. (Corrected in 0.7.1:
  only a main build from 2026-11-09 to 2026-11-11 keeps auto-recall on those sessions; released
  builds through 2026.11.5-beta.2 give CLI turns no memory at all, see README.)
- `listToolsWithoutAudience` is deprecated and ignored. The key still validates, so an existing
  config keeps loading; remove it. A later major release rejects it.

### Removed

- The `listToolsWithoutAudience` workaround from 0.5.0: a tool context without a memory audience
  gets no `hindsight_*` tools again, whatever the config says.

## 0.5.0 (2026-11-10)

### Upgrade notes

- No config change is needed. All new keys default off.
- The auto-recall query strip is always on. Recall queries change slightly, because host
  boilerplate is no longer sent.
- The config schema rejects unknown keys. A config that uses `listToolsWithoutAudience`,
  `ignoreSessionPatterns`, `recallOnlySessionPatterns`, `recallCacheTtlMs` or
  `recallFollowupMaxWords` fails validation on 0.3.0 and 0.4.0. Remove those keys before a
  downgrade.

### Added

- `listToolsWithoutAudience` (default off): list the `hindsight_*` tools for agent sessions whose
  tool list the host builds without a memory audience. OpenClaw 2026.11.x does this for claude-cli
  turns (MCP tool projection), so those sessions had no Hindsight tools. A call still resolves its
  bank only from the host-minted audience and fails without one.
- `ignoreSessionPatterns` and `recallOnlySessionPatterns` (session-key globs, both default `[]`).
  An ignored session gets no auto-recall, no auto-retain and no `hindsight_*` tools. A
  recall-only session gets auto-recall and the read tools (`hindsight_recall`,
  `hindsight_reflect`, and the knowledge-base read tools when `knowledgeReadTools` is on) even if
  `skipOperationalSessions` would skip it, but never retains. Ignore wins over recall-only;
  `excludeProviders`, `temp:` and incognito sessions still win over both. Patterns never select
  a bank. See README, Configuration.
- Auto-recall drops host boilerplate from the query (inter-session header, routed-by line,
  messages-recorded banner, subagent context lines, cron tag, CLI-resumed and automation-repair
  notices); a message that is only boilerplate no longer triggers a recall.
- `recallCacheTtlMs` (default `0`, off): per-session cache of auto-recall results, keyed by
  session, bank and query. Never shared across sessions or banks.
- `recallFollowupMaxWords` (default `0`, off): short follow-ups skip auto-recall while the session
  has a recent recall that returned memories, and otherwise recall with the previous user message
  added to the query. An empty recall never enables the skip. Debug log tags each auto-recall
  `fresh`, `cached`, `followup-skip` or `followup-expanded`.

## 0.4.0 (2026-11-09)

### Upgrade notes

- No config change is needed. The plugin now serves Prometheus metrics at
  `GET /plugins/hindsight-native/metrics` on the Gateway port. To collect them, add a scrape job
  for that path that sends a Gateway token with `operator.read`. Without a scrape job nothing
  changes.

### Added

- Gateway metrics: Prometheus text at `GET /plugins/hindsight-native/metrics` on the Gateway
  port (Gateway auth, `operator.read`). Auto-recall and auto-retain counts by outcome with
  latency histograms, and retain queue depth, replays and drops. Labels are `agent` and `bank`
  plus fixed outcome and reason values; conversation banks share one label per owner bank.
  See README, Gateway metrics.

## 0.3.0 (2026-11-08)

### Upgrade notes

- No config change is needed. The new `knowledgeReadTools` key is off by default, so the
  registered tools are the same as in 0.2.0 unless you turn it on.
- The retain queue file format is unchanged. See Downgrade notes before going back to 0.2.0.
- Recalled memories that contain text shaped like the `<hindsight_memories>` wrapper or
  OpenClaw's internal-context delimiters are now escaped before they reach the model.

### Security

- Recall wrapper: `<hindsight_memories>` and `</hindsight_memories>` tags inside recalled text
  are neutralized in more forms than the exact literal: any case, whitespace inside the tag,
  attributes, self-closing, a missing `>`, `-` for `_`, invisible characters, accents, common
  Cyrillic/Greek lookalike letters, fullwidth letters and `<` lookalikes (everything Unicode
  confusables.txt maps to `<`, plus angle brackets).
- OpenClaw prompt delimiters in recalled text are escaped: `<<<BEGIN_OPENCLAW_INTERNAL_CONTEXT>>>`
  and `<<<END_OPENCLAW_INTERNAL_CONTEXT>>>` (variants in case, spacing or invisible characters
  too), `OpenClaw runtime context:`, `End OpenClaw runtime context.`,
  `OpenClaw runtime context (internal):`, the runtime-context notice line and the legacy
  carrier prefaces that precede it. Prose that mentions OpenClaw runtime context is unchanged.

### Added

- `scripts/compat-matrix.sh`: host keyword `beta` (npm dist-tag `beta`), comma-separated
  `--hosts` and `--runtimes`, and matrix rows in the requested host order.
- `knowledgeReadTools` (default off): opt-in read-only knowledge-base tools
  `hindsight_get_knowledge_base_tree`, `hindsight_search_knowledge_base` and
  `hindsight_get_knowledge_page`, with the vendor plugin's names. They read the same
  audience-routed bank as `hindsight_recall`; a missing bank reads as empty. Off, the
  registered tool set is unchanged; the manifest's static `contracts.tools` still lists the
  three names. Output is capped (page 32000 characters, tree 500 entries, search 50 hits)
  and a knowledge-base response body over 1 MiB fails.

### Changed

- CI enforces a vitest coverage floor (`npm run test:coverage`, `@vitest/coverage-v8`) at
  lines 94%, branches 86%, functions 95%, statements 93% (develop's measured coverage minus a
  margin). GitLab shows the percentage on MRs and keeps the report as an artifact. Both pack
  checks also reject `coverage/` (the `files` allowlist already kept it out of the pack).
- `scripts/launchd/hs-compat-nightly.plist.example`: `LimitLoadToSessionType` Aqua and
  Background, so it also loads in the `user/<uid>` domain; the docs cover installing it for an
  account without a GUI session.

### Fixes

- `scripts/live-proof.sh`: X2 now searches every Claude Code project dir that appeared during
  the run, and every file under the projects dir modified during it, for the code word, not
  only names with `hs-live-proof`. Dirs it did not predict are counted and never deleted;
  symlinks there are not followed.
- `scripts/compat-matrix.sh`: an empty `--hosts` or `--runtimes` list is refused (exit 2).
- `scripts/compat-nightly.sh`: one run at a time per `WORK_ROOT`; a lock is stale when its pid
  does not run the same script path or it is older than 12 h.
- Config: `hindsightApiUrl` with a bare trailing `?` or `#` is rejected like a non-empty query
  string or fragment.
- Retain queue: a retain is no longer lost when the file cannot be rewritten but can still be
  appended to. The new copy is appended instead (load keeps the newest copy per document), and the
  32 MiB bound still applies to appends, so the file cannot grow without bound. A failed replay
  save is retried by the next one.
- Retain queue: after a crash between replay's batched writes, load keeps only the newest copy
  per bank and document id, and replay always sends `update_mode: replace` with the item's
  document id.
- Auto-retain no longer loses a turn when the host continues a run after a transient model
  retry. The second `agent_end` for the same run id now re-sends the whole run from its first
  start instead of only the continuation, so the run's document is replaced with complete
  content. The run start is kept per session and run id; a new run id, `session_end` or a stop
  drops it. Host maintenance turns no longer touch it.

### Downgrade notes

- The queue file format is unchanged. 0.2.0 keeps duplicate copies and replays them oldest first
  (same document id, replace), so a re-retain of that document before replay finishes can leave
  older text. A build that ignores tombstone lines (unreleased queue builds before 0.2.0) may
  replay an out-of-date copy over a newer one that was sent live. Let the queue drain, or delete
  `retain-queue.jsonl`, before downgrading.

## 0.2.0 (2026-11-07)

### Upgrade notes

- OpenClaw `>=2026.10.10` is now required (was `>=2026.10.1`). Upgrade OpenClaw first; older
  hosts refuse the install. See Fixes below for why.
- The offline retain queue is on by default (`retainQueueEnabled`). Auto-retains that fail
  because Hindsight is unreachable are written to
  `<state dir>/hindsight-native/retain-queue.jsonl` and sent later. The file holds conversation
  text (mode 600). Set `retainQueueEnabled: false` to drop them as before.

### Added

- `retainTags`: tags added to every retained memory, with the same key and meaning as
  `@vectorize-io/hindsight-openclaw`. They apply to auto-retain, `hindsight_retain` and the
  pre-compaction flush, merged before inline `<retain_tags>` and per-call tags without
  duplicates. A vendor config that sets it no longer fails with "unknown keys: retainTags".
- `scripts/live-proof.sh` is now a reusable harness: `--openclaw` (npm version, git ref or
  path), `--runtime embedded|claude-cli`, `--plugin` (checkout, tarball or install spec) and
  `--phase`, with a PASS/FAIL/SKIP table and `results.json`. It replaces the earlier
  single-host script.
- `scripts/compat-matrix.sh` runs the harness for the minimum host version, the latest release
  and `main` on both runtimes and writes `MATRIX.md`. A nightly launchd example is documented,
  not installed.
- Offline retain queue, on by default (`retainQueueEnabled`). An auto-retain that fails because
  Hindsight is unreachable (network error, timeout, HTTP 5xx) is saved to
  `<state dir>/hindsight-native/retain-queue.jsonl` (mode 600) and sent later, instead of being
  dropped. A 4xx answer is still logged and dropped.
- Each queued item keeps its bank and document id. Replay never routes it to another bank, and a
  second retain of the same document replaces the queued copy. No URL or token is stored.
- Replay runs at service start, on a backoff timer (30 s doubling to 15 min) and after the next
  successful retain, oldest first, so each bank sees its writes in order.
- `retainQueueMaxItems` (default 500), `retainQueueMaxAgeMs` (default 7 days) and a fixed 32 MiB
  total (UTF-8 bytes) bound the queue. A single retain over the bound is not queued. Dropped
  items log one warning until the queue drains.
- Queued items keep the tags resolved when the run ended (`retainTags` plus inline
  `<retain_tags>`). A queued retain whose bank no longer exists (Hindsight 404 `Bank not found`)
  is dropped with a warning on replay, like other 4xx answers.
- Replay drops an item only on a Hindsight HTTP 4xx about that item. A refused redirect, an
  ambiguous 404, auth and rate-limit answers, a 4xx from bank setup and unexpected errors keep it
  and back off. If a bank already has queued items and the queue file cannot be written, the
  retain is sent live instead.

### Fixes

- A first recall on a bank nothing was retained to yet no longer logs a warning
  (`auto-recall skipped: Hindsight recall failed: HTTP 404`). Hindsight's
  `Bank '<id>' not found` 404 now reads as "no memories" in auto-recall, memory search and the
  `hindsight_recall` / `hindsight_reflect` tools, with a debug line at most. A 404 from a route
  that does not exist (wrong `hindsightApiUrl` path) and other HTTP errors stay loud.
- No auto-recall and no auto-retain on host maintenance turns: the pre-compaction flush turn
  (trigger `memory`) and Active Memory's recall child (`<session>:active-memory:<id>`). Before,
  the flush turn recalled with the host's flush prompt as the query, and the recall child could
  be retained as if it were a conversation. The `hindsight_*` tools stay available to both.
- `openclaw.install.minHostVersion` and the `openclaw` peer dependency are now `>=2026.10.10`
  (was `>=2026.10.1`). OpenClaw 2026.10.1 through 2026.10.9 give turns in a dashboard session
  created by `sessions.create` no memory audience, so the plugin could not recall or retain
  there. 2026.10.10 records those sessions as direct chats (openclaw#181359).

## 0.1.2 (2026-11-06)

### Security

- Refuse plain http to a non-loopback `hindsightApiUrl` unless the new `allowInsecureHttp` option
  is `true` (CWE-319, cleartext transmission). Before, 0.1.1 sent the bearer token and
  conversation text unencrypted and only warned when a token was set. Config resolution now
  throws an error naming `allowInsecureHttp`; loopback http and https are unchanged.
- With the opt-in set, the service start warning says both the bearer token (if any) and
  conversation text go unencrypted, even when no token is configured.
- Every request to Hindsight is sent with `redirect: "error"`, so an https endpoint cannot answer
  307/308 and move the body (conversation text) to plain http.
- Upgrade note: a config that used a remote `http://` URL must switch to https, a loopback
  tunnel, or set `allowInsecureHttp: true`.

## 0.1.1 (2026-11-06)

First version published to npm and ClawHub (0.1.0 was never published). Pre-publish hardening
from the review of 0.1.0, plus release metadata.

- Package metadata: `repository`, `homepage` and `bugs` point at
  github.com/etzelm/openclaw-memory-hindsight.
- README: install from npm, ClawHub or GitHub source, and a comparison with
  `@vectorize-io/hindsight-openclaw`.
- README: memory needs the embedded agent runtime; CLI-backed runtimes such as `claude-cli` get
  no memory audience from the host (Limitations).
- `scripts/live-proof.sh --ref <ref>` builds a fresh clone of a branch, tag or commit instead of
  the current checkout.

- Bounded I/O: auto-retain, `hindsight_retain` and `hindsight_reflect` abort after 30 s and
  `memory.get` after 10 s, combined with the host signal when present. Auto-retain failures are
  logged at warn and never thrown.
- Bank ids are encoded once: routing returns the raw id and `HindsightClient` encodes it for the
  URL. Ids made of `a-z0-9_-` (main, dev, openclaw, wb, researcher) are unchanged.
- Recall wrapper: literal `<hindsight_memories>` and `</hindsight_memories>` inside recalled text
  are neutralized, and the default preamble says memories are untrusted historical data.
- Config: `hindsightApiUrl` with userinfo, a query string or a fragment is rejected. One warning
  at service start for an unresolved token, and one for a token over plain http to a non-loopback
  host.
- Auto-retain document ids now include a 12-hex sha256 of the raw session key
  (`openclaw:<sanitized key>-<hash>:run:<run>`), so sanitized keys cannot collide. Documents
  retained by 0.1.0 under the old id are not replaced.
- README: `memory.search` through the provider runtime does not apply the incognito,
  `excludeProviders` or `memoryMode` filters because it is gated by audience.

## 0.1.0 (unreleased)

First standalone release, ported from the staged bundled extension
(openclaw branch `memory-hindsight`, commit e67c0103551; the bundled-only config budget commit is
not carried over).

- Plugin id `hindsight-native`, `kind: memory`, package `@etzelm/openclaw-memory-hindsight`.
- Provider runtime for `memory.status`, `memory.search` v2 and `memory.get`; auto-recall and
  auto-retain hooks; `hindsight_retain`, `hindsight_recall`, `hindsight_reflect` tools;
  `recallToolNames`; tools-arm pre-compaction flush plan; audience-based owner and conversation
  banks.
- Capability types come from `OpenClawPluginApi["registerMemoryCapability"]` instead of the
  removal-pending `plugin-sdk/memory-host-core`.
- Live config is read from `api.runtime.config.current()` with `api.pluginConfig` as the fallback,
  instead of the deprecated `plugin-sdk/plugin-config-runtime` helper.
- `/learn`: uses `api.registerLearnContribution` when the host has it (openclaw#191665) and the
  older `learnToolNames` / `learnGuidanceBuilder` capability fields otherwise.
- New `agentBankMap` key (same shape as the vendor plugin) so several agents can share one owner
  bank.
- Auto-retain no longer asserts audience currency at `agent_end`, because the host releases the
  run's audience before fire-and-forget `agent_end` handlers start.
- Tests use a local fake plugin API; the host's test helpers are not exported.
