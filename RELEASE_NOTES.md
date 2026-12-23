# Release Notes

## Unreleased

- **Consolidated reports can summarize finding severity, recommend follow-up
  reviews, and extract a ready-to-run next prompt.**
  - For code, commit, PR, and documentation reviews, `## Overall assessment`
    now ends with a `- **Substantive findings by severity:**` breakdown
    (excluding false alarms and minor nits), and `*_findings.md` ends with a
    standalone `## Recommended further review: <VERDICT>` section (`NONE`,
    `SINGLE-AGENT REVIEW`, or `FULL AGENT COUNCIL REVIEW`).
  - When a focused custom follow-up prompt is warranted, the consolidator adds
    an optional `=== NEXT PROMPT ===` section after `## Agent performance`.
    The splitter strips it from `*_meta.md`, writes it to
    `recommended-next-prompt.md` in the run dir (falling back to `-2.md`,
    `-3.md`, ... if a protected run file — such as a reused prompt — already
    has that name), prints its path on the console, and records it as
    `recommended_next_prompt` in `run.json`.
  - When the closing verdict is `SINGLE-AGENT REVIEW` or
    `FULL AGENT COUNCIL REVIEW`, a copy-pasteable `Proposed command:` block is
    appended to the end of `*_findings.md` and printed on the console, using
    the extracted `recommended-next-prompt.md` path (or falling back to the
    original prompt path) with `"$AGENT_COUNCIL_SINGLE_CONFIG"` for
    single-agent reviews and the default or explicit config for full council
    reviews.
  - Every split `*_findings.md` header now includes a
    `- Recommended next prompt:` line naming the file or `[none]`. A later
    split `--consolidate` overwrites `recommended-next-prompt.md` or removes
    a stale one when no marker is present (leaving an existing file intact on
    a malformed marker or unsplit report, while `run.json` preserves earlier
    entries). A malformed `=== NEXT PROMPT ===` marker warns and leaves the
    section in place without aborting the findings/meta split.
- **Runs record harness launch commands in `commands.json`.**
  - Each run directory now includes a machine-readable `commands.json`
    capturing the constructed `argv` and the `env` overrides agent-council
    sets (`TMPDIR` plus any harness-specific variables, never ambient `ENV`
    secrets) for every analyst (`analysts`, ordered by `agent_index`) and
    consolidation (`consolidations`, aligned 1-to-1 with `run.json`, carrying
    `consolidated_at`, or `argv: null`, `env: null`, and `error` on pre-spawn
    failures).
  - Entries are written as agents launch (with a Ctrl-C drain so already-built
    commands flush before shutdown) and appended on `--consolidate` when valid
    (warning up front without creating or modifying missing, unreadable, or
    invalid files).
  - Recorded paths are verbatim (so `scaffold.md` can include your home
    directory, and ephemeral scratch paths are deleted when each agent exits).
- **Shared read-only scaffolding moved to `scaffold.md` and passed by path
  where supported.** To keep launch commands compact, the read-only
  scaffolding was extracted to `lib/agent_council/templates/scaffold.md`
  (shipped in the gem) and passed by file path to Claude Code
  (`--append-system-prompt-file`, verified with `2.1.354`; earlier versions
  lacking that flag won't work), pi (`--append-system-prompt`, verified with
  `1.8.0`), OhMyPi (`--append-system-prompt`, verified with `19.4.4`), and
  OpenCode (`OPENCODE_CONFIG_CONTENT` `instructions`, replacing its per-agent
  scratch copy; verified with `1.19.6`). Other harnesses still receive the
  scaffolding inline or prepended as before.
- **Reports record the project root directory.** Analyst and consolidated
  reports now include `project_root` (the working directory being analyzed,
  with `~` for the home directory) in their YAML front matter and metadata
  tables, and split `*_findings.md` consolidated reports include a
  `- Project Root:` line at the top. `--consolidate` carries `project_root`
  forward from the run's analyst reports, omitting it for older runs that
  lack the field.
- **Reserved run-dir filenames are rejected case-insensitively at startup.**
  Prompt and config files whose basename matches `reviews`, `run.json`, or
  `commands.json` (matched case-insensitively) are now rejected before a run
  starts, preventing copied inputs from colliding with run-dir outputs
  (`reviews` was previously rejected case-sensitively).
- **New pre-release readiness sample prompt
  (`examples/prompts/release-review-prompt.md`).** Reviews a repository's
  release state before or after a version bump — comparing changes since the
  previous tag against release notes, version numbering, docs, CLI help,
  packaging manifests, and working-tree files — and outputs a prioritized
  checklist plus the remaining release steps.
- **Sample prompts hardened for concurrency, portability, and consistent
  report formatting.** Aligned `examples/prompts/` with `analyst_format.md`
  (`##` opening headings), `scaffold.md` (light targeted tests, check-only
  linters, `$TMPDIR`), and shared guardrails (`REVIEW_NOTES.md`, gitignored /
  `agent-council-reports/` exclusions, `pwd -P` repo-root checks, and
  `high`/`medium`/`low` severity labels); added default scoring weights to
  `state-of-the-code-base-prompt.md`, a `Project-Specific Instructions`
  section and runnable `gh` steps to `review-pull-request-prompt.md`,
  cov-loupe unavailability and preamble fixes to
  `test-coverage-analysis-prompt.md`, placeholder/fallback/`pi`-scope
  clarifications to `recommend-model-ensemble-prompt.md`, narrowed read-only
  verification to `review-docs-prompt.md`, reflog-based amend diffs to
  `review-latest-commit-prompt.md`, and portable
  `$AC_HOME`/`agent-council --gem-dir` path, PR-verification, URL, and README
  listing fixes for `dnsruby-pull-221-prompt.md`.
- **The review-latest-commit sample prompt focuses on substantive issues.**
  `examples/prompts/review-latest-commit-prompt.md` now instructs reviewers to
  focus on substantive issues (skipping contrived internal-API edge cases,
  language/stdlib pedantry, and micro-style nits) and not to flag helpers
  explicitly noted as preparation for an upcoming step in a staged series as
  dead code.
- **Running `agent-council` with no prompt file prints the logo too.** The
  help text it prints is now the same as `--help`'s. Other usage errors
  still print the help text without the logo.

## 0.11.0 (2026-12-13)

- **`--help` opens with an ASCII art logo.** It shows the name and a
  diagram of how agent-council works: the analysts' reports go to the
  consolidator, which reports to you. Usage errors print the help text
  without it.
- **The README opens with a banner.** It shows the new logo, in which
  robot analysts report to a robot consolidator, which hands you one
  report. The logo, a small icon, and a social preview image are in the
  repository's `images/` directory, not in the gem.
- **The warning about a Muse agent's refused tool calls says why.** It
  gives the reason `muse` reported, if any, after the names of the tools
  refused for it
  (`Muse refused 1 tool call: bash (this action needs approval, ...)`).
  It can't name the command, which `muse` leaves out of its output for a
  refused call.

## 0.10.0 (2026-12-12)

- **Review agents' labels line up on the console.** The configured
  agents list, the `Started Agents:` and `Finished Agents:` lines, and
  the review table pad each label's agent number, harness, and provider
  to a common width, so harnesses, providers, and models start in the
  same columns (`#1 muse / meta     / muse-ember-1.1`). Reports,
  `run.json`, and the consolidator still get the labels unpadded.
- **A Muse agent whose tools couldn't run now gets a warning.** When
  `muse` can't set up a tool call's environment, the call fails before
  running, and the agent carries on without that tool. With `1.4.28`
  on Ubuntu 24.04 and later, while Ubuntu's default AppArmor
  restriction of unprivileged user namespaces is on, this happens on
  every shell call: the bubblewrap shell sandbox can't start.
  `MuseHarness.warnings` now reports such calls
  (`Muse could not run N tool calls: bash (environment failure: ...)`)
  alongside refused ones, on the console, in the byline, and in
  `run.json`. Before, only the model's own report might mention it.
- **A new README section, "Muse Code's sandbox".** It explains why
  every Muse shell call fails on Ubuntu 24.04 and later while its
  default user-namespace restriction is on (`muse` uses a
  bubblewrap built into its binary, whose user namespaces Ubuntu's
  AppArmor strips of root powers), and gives an AppArmor profile that
  fixes it, how to remove it, and what it loosens.
- **The README says what `run.json` keeps when a consolidation is
  redone.** After you rename or delete a consolidated report and run
  `--consolidate` again with the same model configuration, `run.json`
  keeps both consolidations' entries, which name the same report file.

## 0.9.0 (2026-12-10)

- **A ninth harness: Meta Muse Code (`harness: muse`).** Agents (and the
  consolidator) can now run under
  [Meta Muse Code](https://developer.meta.com/ai/lp/muse-code/)'s `muse`
  CLI (tested with `1.4.28`), using whatever credentials (`muse login`,
  `META_API_KEY`, or `~/.config/muse/auth.json`) `muse` would at your
  terminal. `provider` is label-only and `model` is passed to `--model`
  (list models with `muse exec --list-models`). Runs invoke
  `muse exec --json --no-session-log --disable-request-user-input
  --disable-reminders --model MODEL --prompt-file <path>`, writing the
  shared read-only scaffolding plus prompt to a temporary file in the
  agent's scratch directory (`Harness.prompt_argv`, since `muse exec`
  reserves stdin for `--api-key-stdin`), with `MUSE_NO_AUTO_UPDATE=1` so
  `muse` doesn't update itself mid-council. `--disable-write` is not
  passed, so Muse agents keep their built-in write tools: with `muse`
  `1.4.28`, Meta's backend rejects the `muse-ember-1.0` and
  `muse-ember-1.1` models when it is given. Neither `--trust-workspace`,
  `--disable-approval`/`--disable-sandbox`/`--yolo`,
  `--disable-web-tools`, nor `--contributor-mode` is passed, so workspace
  trust, approval policy, approval judge, OS sandboxing, web tools, and
  contributor mode stay governed by your Muse Code configuration and
  defaults; refused tool calls (`task.lifecycle.rejected` for `tool.*`
  tasks) surface as warnings. Only the top-level run's records are read
  for the report and usage, not child runs'. `final_response` joins
  `run.output.delta` events after the last tool boundary rather than
  reading `run.terminal.completed`'s `payload.text` (which concatenates
  pre-tool narration without a separator), and `usage` reads `run.usage`'s
  `models` array (subtracting `cached_tokens` from `input_tokens`, keeping
  `output_tokens`, with no USD cost), which leaves out child agents'
  tokens. `muse` catches SIGTERM and exits 143, so a stopped Muse agent's
  failure reads `muse exited 143: stopped by SIGTERM`. With
  `--no-session-log`, `muse` refuses to start if `TMPDIR` is inside the
  directory agent-council runs from or the repository containing it, as
  when running from `/`; the README gives the workarounds. Added
  `Harness.process_name?` (defaulting to a match on `executable`, and
  replacing the internal `Harnesses::BY_EXECUTABLE`) so
  `agent-council-ps` also recognizes the `muse-bin-<version>` binary the
  `muse` launcher runs.

- **The example review prompt looks hardest at the latest amendment.** For
  an amended commit, `examples/prompts/review-latest-commit-prompt.md` now
  asks agents to review the changes since the latest earlier version with
  different content first and most closely, while keeping the whole commit
  in scope.

## 0.8.0 (2026-12-07)

- **An eighth harness: Cursor Agent CLI (`harness: cursor`).** Agents (and
  the consolidator) can now run under the
  [Cursor Agent CLI](https://cursor.com/docs/cli/overview) `agent` command
  (tested with `2026.10.22-27dcf5f`), using whatever Cursor account
  (`agent login` or `CURSOR_API_KEY`) your `agent` setup uses. `provider` is
  label-only and `model` is passed to `--model` (including `auto` and
  parameterized models; list them with `agent --list-models`). Runs invoke
  `agent -p --output-format stream-json --mode ask --model MODEL` with the
  shared read-only scaffolding prepended to the prompt piped on stdin
  (`Harness.stdin_data`). Neither `--trust` nor `--force`/`--yolo` is passed,
  so workspace trust (run `agent` interactively once in the repo or a parent
  folder) and shell/MCP/sandbox permissions stay governed by Cursor's config,
  and refused tool calls (`tool_call` `completed` events with truthy
  `result.rejected` or `result.permissionDenied`) surface as warnings with
  their target command or path. `final_response` joins all `assistant`
  messages after the last `tool_call` (or non-resumed `retry`) event rather
  than reading `result['result']` (which concatenates pre-tool narration
  without a separator), and `usage` reads `inputTokens`, `outputTokens`,
  `cacheReadTokens`, and `cacheWriteTokens` from the terminal `result` event
  (no USD cost). Added `Harness.executable` (defaulting to `NAME`) so
  `CursorHarness` can use `NAME = 'cursor'` while checking `PATH`, invoking,
  and matching `agent` in `agent-council-ps`.

## 0.7.0 (2026-12-06)

- **A seventh harness: GitHub Copilot CLI (`harness: copilot`).** Agents
  (and the consolidator) can now run under the
  [GitHub Copilot CLI](https://docs.github.com/copilot/how-tos/copilot-cli)
  `copilot` command (tested with 1.0.67), using whatever GitHub Copilot
  subscription, enterprise host, or BYOK provider your `copilot` setup
  uses. `provider` is label-only and `model` is passed to `--model`
  (including `auto`). Runs invoke `copilot --output-format json
  --no-auto-update --no-color --no-ask-user --no-remote-export
  --allow-tool=shell --deny-tool=write --model MODEL` with the shared
  read-only scaffolding prepended to the prompt piped on stdin
  (`Harness.stdin_data`). `--allow-tool=shell` pre-approves shell
  commands for read-only investigation (matching Claude Code's `Bash`
  allowlist), while `--deny-tool=write` blocks built-in file-editing
  tools (even if `COPILOT_ALLOW_ALL=true` is set); MCP and URL
  permissions stay governed by `copilot`'s config, and refused tool
  calls (`tool.execution_complete` with `error.code == "denied"`)
  surface as warnings with their target command or path.
  Because `copilot`'s JSONL stream omits input/cache token
  counts and USD cost, `CopilotHarness.usage` returns `nil`; like `agy`,
  `copilot` has no ephemeral flag and saves session state under
  `~/.copilot/session-state/`.
- **Clarified partial cost summary wording.** The `Reviews complete`
  summary now prints `for the K of M agents having an estimated cost`
  (instead of `with a known cost`) when only some analysts report a
  cost estimate, matching the `Est. Cost` table header.

## 0.6.0 (2026-12-05)

- **A sixth harness: OhMyPi (`harness: omp`).** Agents (and the consolidator)
  can now run under the [OhMyPi](https://github.com/can1357/oh-my-pi) `omp` CLI
  (tested with 19.1.1), using whatever provider credentials, MCP servers, and
  approval settings your `omp` setup has. Entries pass `--model provider/model`
  (from `omp models`), run non-interactively with
  `-p --mode json --allow-home --no-session --no-title --no-lsp --no-pty`,
  request only `read,grep,glob,bash` from `omp`'s built-ins (withholding all
  other built-ins unless auto-added by enabled `omp` settings; extension,
  custom, and MCP tools remain governed by `omp` config), and append the shared
  read-only scaffolding via `--append-system-prompt`. Token usage and cost are
  summed across `message_end` events (as for `pi`), error-level `notice` events
  serve as a nonzero-exit fallback, and headless approval or provider
  safety-check refusals surface as warnings.
- **New minimal sanity-check sample prompt
  (`examples/prompts/two-plus-two.md`).** A trivial `2 + 2 =` prompt for
  verifying that a configured harness, provider, and model can be reached with
  minimal token usage; it instructs agents not to use tools or inspect files and
  asks for any self-known model or runtime details (name, version, thinking
  level, etc.).
- **Standardized `harness / provider / model` agent labels everywhere.**
  Agent labels in `Started Agents:`, `Finished Agents:`, result tables,
  error lines, consolidation prompts (including `Agents without a report`,
  replacing the parenthesized `(harness: ...)` suffix), consolidated report
  `sources` front matter, and `### Sources` tables now all include the
  harness in the uniform `#<index> <harness> / <provider> / <model>`
  format (and `<harness> / <provider> / <model>` for the consolidator),
  disambiguating runs that use the same provider and model across different
  harnesses.

## 0.5.0 (2026-12-03)

- **A fifth harness: Google Antigravity (`harness: agy`).** Agents (and
  the consolidator) can now run under Google's `agy` CLI (tested with
  1.5.22), billed however your `agy` login is (Google AI subscription,
  Gemini API key, or Vertex AI). `provider` is label-only and `model` is
  a slug from `agy models`. Prompts are piped as one NDJSON `user`
  message via `--input-format stream-json --output-format stream-json
  --disable-slash-commands` with the shared read-only scaffolding
  prepended (`Harness.stdin_data`). Session-only `--settings` merges
  `permissions.deny` rules for `write_file(*)`, `execute_url(*)`, and
  `download_url(*)` while leaving user allow rules, MCP servers, and the
  terminal sandbox intact. Token usage is read from the terminal `result`
  event without cost (`known_cost` treats Antigravity runs as unknown
  cost, like Codex), and headless soft-denials (`result.denied_actions`)
  surface as warnings. Unlike the other harnesses, `agy` has no ephemeral
  flag and persists conversations under
  `~/.gemini/antigravity-cli/conversations/` (`agy conversations clean`).
- **A new `CAUTIONS.md` document spells out the division of responsibility
  and token/cost estimation pitfalls.** It states plainly that
  agent-council is a process orchestrator, not a sandbox, security
  boundary, spend cap, billing auditor, or verifier of AI output: harness
  security, upstream CLI drift, billing/quota/ToS compliance, data
  privacy, and verifying AI output (including false consensus) remain the
  user's responsibility. It also expands on why token counts and cost
  estimates are unreliable (missing subagent and delegated-workflow usage,
  hidden harness calls, MCP/tool-side spend, killed Claude Code and Codex
  agents reporting no usage, tiered/cache/host pricing, tokenizer and
  reasoning-token differences, and cross-harness overhead). `CAUTIONS.md`
  is packaged in the gem, listed in `agent-council -h` as `Cautions
  (Local)`, and linked from the README and other docs.
- **Cost columns in console and consolidated reports are now labeled
  `Est. Cost`.** The console result table and consolidated reports'
  `### Sources` table now head the column `Est. Cost` rather than `Cost`
  (`run.json` keys are unchanged).

## 0.4.0 (2026-12-02)

- **A new command, `agent-council-ps`, shows what a run's agents are
  doing.** Run it in another terminal when an agent is taking longer
  than expected. It lists each running agent-council, then its agents,
  identified by the process IDs it printed, with each agent's harness
  (and model, except for pi), how long it has run, its CPU use, its
  memory, and the commands it is running. `-w` refreshes it until
  Ctrl-C. Runs started directly (including under RVM), from a checkout,
  or with `bundle exec`, under MRI or JRuby, are listed. Each run (and
  `--consolidate`) prints the command, with its process ID, before its
  agents start. See "Seeing what an agent is doing" in
  `RUNAWAY_AGENTS.md`, which also says which runs aren't listed and
  shows a coding assistant diagnosing a slow agent from its output.
- **Agents' process IDs are printed as they start, and several headings
  are renamed.** Each process ID goes on a `- pid` line under a new
  `Started Agents:` heading (or, for the consolidator, under its
  `Consolidation Report` heading), so a running agent can be found, or
  stopped while the others go on: see "Stopping one agent" in
  `RUNAWAY_AGENTS.md`. The lines printed as agents finish, once under
  `Review Progress:`, now come under `Finished Agents:`, and the
  configured agents are listed under `Configured Review Agents (N):`
  and `Configured Consolidator Agent:`, not `Review Agents (N):` and
  `Consolidator Agent:`.
- **A clearer message when a signal stops an agent.** It now reads,
  e.g., `pi was stopped by SIGTERM`, not `pi exited : …`.
- **The lines printed while agents run now show at once when output
  goes to a file or a pipe.** And if the pipe closes (e.g. `| head`),
  the run goes on, discarding the rest of its output, rather than
  ending and leaving its agents running.
- **A fourth harness: OpenCode.** An entry with `harness: opencode` runs
  under the OpenCode CLI (`opencode run`, tested with 1.19.6), with the
  provider and model the entry names and the credentials
  `opencode auth login` saved. Like pi, it reaches many providers, so a
  council can compare a model under both. See "Choosing a harness" in
  the README.
  - OpenCode agents run as an interactive session would: your OpenCode
    config, plugins, and MCP servers apply, and so do the project's
    `AGENTS.md` files and `opencode.json`. Through
    `OPENCODE_CONFIG_CONTENT`, agent-council adds the read-only rules as
    an `instructions` file, denies the edit permission (a default your
    config or the project's can override), lets agents go on after a
    refused tool call, and turns off snapshots; `OPENCODE_DB` keeps each
    agent's session out of your history.
  - Token usage and cost (OpenCode's estimate) are recorded, but
    subagents' usage is missing from them.
  - On Ctrl-C, OpenCode agents don't stop the commands they started
    within the grace period, so those may keep running.
- **The review-latest-commit and review-pull-request sample prompts ask
  agents to keep their test runs light**: the tests relevant to the
  change rather than the whole suite, under one language version or
  interpreter, not several, since several agents run at once on one
  machine.
- **The review-latest-commit sample prompt respects `REVIEW_NOTES.md`.**
  It tells agents not to report what that file, if the repository has
  one, records as an accepted risk or non-issue, unless the
  changes make it worse or its reasoning no longer holds.
- **The test-coverage-analysis sample prompt prefers the cov-loupe MCP
  server**, now that agents get your MCP servers, and falls back to the
  CLI when the server is unavailable or its calls are refused. It no
  longer depends on a cov-loupe version: it describes each check by what
  it shows and has the agent take cov-loupe's option and field names from
  its help, tool schemas, and output. It's now based on cov-loupe's own
  copy of the prompt; agents still give the report as their final
  message.

## 0.3.0 (2026-11-20)

- **Check before upgrading: agents now get your MCP servers.** Agents in
  every harness get the MCP servers you've configured for it, as an
  interactive session would, instead of none: pi is no longer run with
  `--no-mcp`, and Claude Code no longer with `--strict-mcp-config`. A
  server that writes (posting, commenting, changing tickets) is
  available to every pi agent, held back only by the read-only
  instructions, which now forbid acting outside the machine; Claude
  Code agents run only the MCP tools your settings or the analyzed
  project's allow, and Codex agents only those your config approves,
  since neither can ask. Every agent starts every server it loads, so
  one that acts on startup acts once per agent. Before a run, remove or
  disable servers you don't want agents to have. See "Agents get your
  MCP servers" in the README's Safety section, which also lists which
  servers load (including pi extensions', Claude Code and Codex
  plugins', and Codex's apps connectors) and where to turn each off.
  - pi's tool allowlist gains `codemode` (how pi exposes MCP tools by
    default), `mcp__*` (for servers with direct exposure), `tool_search`
    (for servers with deferred exposure), and pi's MCP resource tools.
    `pi-models` still passes `--no-mcp`.
  - Claude Code agents' refused MCP calls are warnings, as other
    refused calls already were.
- **A third harness: Codex.** An entry with `harness: codex` runs under
  the OpenAI Codex CLI (`codex exec`, tested with 0.167.0), billed
  however your `codex` login is (a ChatGPT plan or an API key). See
  "Choosing a harness" in the README.
  - Codex agents run as an interactive session would: your Codex config
    applies, its `sandbox_mode` included, and so do the project's
    `AGENTS.md` files. `codex exec` never asks for approval, whatever
    your `approval_policy`, so a command that would need it is refused.
    Under Codex's default `read-only` sandbox they get no scratch
    space; under `workspace-write` they can also write the analyzed
    repository (see "Codex's sandbox" in the README).
  - Unlike pi and Claude Code agents, whose built-in tools are limited,
    Codex agents keep Codex's whole built-in toolset, file editing
    included, since Codex can't withhold tools. Its subagent tools fail
    under the `--ephemeral` agent-council passes, so agents can't fan
    out.
  - Codex agents get your MCP servers (see above), but `codex exec` never
    asks for approval, so an MCP tool call is refused unless your config
    approves the tool in advance (e.g. `default_tools_approval_mode =
    "approve"` on the server).
  - Errors Codex reports without failing an agent (such as missing
    metadata for a model name), and failed MCP calls (such as those
    refused for want of approval), are printed as warnings and recorded
    in `run.json`.
  - Codex reports no cost, so a Codex agent's cost is blank, and a run's
    total cost (`total_usage`'s `cost` in `run.json`) is left out when a
    Codex agent reported usage; see the known-cost item below.
  - `mixed-harness.yml` gains a Codex analyst.
- **pi agents can call other models, and those calls are counted.**
  `codemode`, which every pi agent now gets, MCP servers or not, gives
  scripts pi's `models` API (`models.classify`,
  `models.generateImages`), which can send what a script passes it to
  any model pi has credentials for, billed to you. pi agents' usage now
  includes what their tools report. See "pi agents can call other
  models" in the README's Safety section.
- **Runs that mix agents with and without a known cost now show a
  partial cost.** The console summary gives the cost of the analysts
  whose cost is known, leaving out those, such as Codex agents, that
  report none ("$1.00 for the 2 of 3 agents with a known cost"), and
  `run.json` records the same for every entry, consolidations included,
  as `known_cost` and `known_cost_runs`.
- **The scaffolding now tells agents not to act outside the machine**:
  not to post, comment, send messages, or change remote data with any
  tool, MCP tools included. Reading remote
  information is still allowed.

## 0.2.0 (2026-11-19)

- **A new option, `--gem-dir`, prints the root directory of the
  agent-council application and exits.** That directory holds its
  documentation and examples.
- **A new option, `--project-url`, prints the project's GitHub URL and
  exits.**
- **The sample code-review ensemble is removed.** Model offerings change
  too often to keep `code-review-agents.md` current. To get a current
  recommendation, run `examples/prompts/recommend-model-ensemble-prompt.md`.
- **A new catalog of use cases.** `USE_CASES.md` lists what
  agent-council can be used for, and the README gains a "What makes a
  good fit" section.
- **Costs are now described as estimates, not what you're billed.** For
  pi agents, they come from pi's price table. A new README section, "How
  far to trust the cost", says why they can be far off: subscription
  pricing, price tables, stopped agents recording no usage, and token
  counting.
- **A new README section, "Claude Code's sandbox".** It covers
  Claude Code's own Bash sandbox, which Claude Code's settings turn on,
  and which the analyzed repository's settings can turn on or off: it
  leaves the repository writable, commands in
  `sandbox.excludedCommands` run outside it, an agent's request to run
  a command outside it was refused in a check, and agent-council
  doesn't notice other sandbox trouble. On Linux, a `bwrap` blocked by
  AppArmor makes every command fail (an alias can't fix it for agents),
  and a `TMPDIR` too long for the sandbox to start leaves commands
  unsandboxed by default.
- **Agents are told to use `$TMPDIR` for scratch space, not the scratch
  directory's path, which Claude Code's sandbox makes read-only.**
  Under that sandbox, `$TMPDIR` is a writable directory inside the
  scratch directory; elsewhere, it is the scratch directory itself. The
  scaffolding is now identical for every agent. agent-council also sets
  each agent's `CLAUDE_CODE_TMPDIR` to its scratch directory, so the
  sandbox's `$TMPDIR` stays inside it, whatever your own setting.
- **Two sample prompts no longer tell agents to write a report file
  into the project, and one no longer compares with earlier reports.**
  Like the other samples, the state-of-the-codebase and
  test-coverage-analysis prompts now have agents deliver their report
  as the final message, which agent-council saves. The comparison with
  earlier reports is dropped from the state-of-the-codebase prompt.
- **pi is now run with `--no-mcp`, both for agents and by
  `pi-models`.** The MCP servers configured for pi's built-in MCP
  support therefore no longer start. Their tools were already
  unavailable to agents; a server that did something merely by starting
  no longer does it. An extension that provides its own MCP support
  isn't affected. This requires pi 1.0.4 or later.
- **The test-coverage-analysis sample prompt uses only the cov-loupe
  CLI**, since agents have no MCP tools.
- **A second harness: Claude Code.** Agents and the consolidator can run
  under Claude Code, alongside pi agents in the same config: each
  entry's `harness` value names its harness, `pi` or `claude`, and an
  unknown name is rejected at startup (with `--consolidate`, only the
  consolidator's, since no analysts run). A Claude Code entry's
  `provider` only labels the agent. Claude Code agents bill however
  `claude` does at your terminal, to a subscription login or an API key;
  agent-council sets nothing for billing. Of Claude Code's built-in
  tools, agents get only `Read`, `Grep`, `Glob`, and `Bash`; they get no
  MCP servers, and they load `CLAUDE.md`, settings, hooks, plugins, and
  auto memory as an interactive session would, including the analyzed
  repository's own hooks. A tool call Claude Code refuses (e.g. under a
  `permissions.deny` rule) is reported as a warning, also shown in the
  report's metadata table (where the consolidator sees it) and recorded
  in `run.json`; the report is kept, and an agent that fails anyway
  still gets the warning. Only configs that use Claude Code need the
  `claude` CLI.
- **Breaking: a 0.1.0 config needs `harness: pi` added to each
  entry.** Every agent and consolidator entry must give `harness`,
  `provider`, and `model`; there are no defaults. To `--consolidate` a
  run made by 0.1.0, add `harness: pi` to the consolidator in the run's
  config copy; its reports and `run.json` are still read as pi's.
- **Config errors are all reported at once.** They list every bad entry,
  each named by its key (e.g. `'agents' entry #2` or `'consolidator'`)
  with every problem it has (missing or blank keys, values that aren't
  strings, an unknown harness), and say what a misshapen `agents` list
  or entry is instead (e.g. a consolidator given as a list).
- **The startup header shows the working directory.** The header of a
  run and of `--consolidate` now begins with a `Working Dir:` line, and
  the relative paths after it are shown against that directory. The
  labels after it are realigned to match.
- **A new guide to runaway agents.** agent-council has no time limit,
  and `RUNAWAY_AGENTS.md` explains why there isn't a built-in one yet
  and how to limit a whole run with the `timeout` command (with a shell
  function that wraps it), including its pitfalls: Ctrl-C needs
  `--foreground`, a limit that runs out too soon throws away work, and
  whether time asleep counts depends on the `timeout` you have.
- **The README shows what a run prints.** A new section, "What a run
  prints", gives a sample run's console output.
- **The review-latest-commit sample prompt has agents begin their
  report with the full hash and subject of the commit reviewed.**
- **"Run" now means only a whole agent-council run.** The docs and
  messages use "agent" for one agent's part in it; e.g. a failure now
  reads "… exited 0 but the agent failed". `run.json` is unchanged.

## 0.1.0 (2026-11-09)

Initial release. agent-council runs one prompt through several AI coding
agents on your project, using the pi harness with any mix of providers and
models, and gives you a consolidated report of what they found plus a
head-to-head comparison of the agents.

### What a run produces

- **A consolidated findings report** (`*_findings.md`): consensus findings,
  unique findings, and contradictions across the agents, ready to paste
  into an AI chat.
- **A companion meta report** (`*_meta.md`): the run's metadata and an
  assessment of each agent's work, with its duration, token usage, and
  cost.
- **Each agent's own report**, as a separate Markdown file showing its
  duration and usage.
- **`run.json`**, recording every agent run's outcome, duration, token
  usage, and, where the harness can price it, cost.

The console shows token usage per agent and in total.

### Usage

- **Runs go under `./agent-council-reports`**, or under the directory
  given with `-o` / `--output-dir`.
- **`--consolidate RUN_DIR`** runs just the consolidation of a finished
  run, writing into that run directory.
- **`AGENT_COUNCIL_OPTS`** holds arguments inserted before the
  command-line ones.
- **Sample prompts and configs** are included under `examples/`.
- **The `pi-models` helper** lists the provider/model pairs available to
  pi.

### Safety

agent-council does not sandbox the agents: they get pi's `bash` tool,
running as you. See [Safety and privacy](README.md#safety-and-privacy) in
the README before running it.

### Requirements

- **Ruby 3.3 or later, or JRuby 10 or later** (where SIGQUIT is left to
  the JVM, so it doesn't stop a run).
- **The [pi](https://github.com/earendil-works/pi) CLI.**
- **Native Windows is not supported**; on Windows, run agent-council
  inside WSL.

Install with `gem install agent-council`. New to Ruby? See
[Install agent-council from scratch](INSTALL.md).
