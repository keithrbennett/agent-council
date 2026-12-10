# Cautions and Disclaimers

`agent-council` is a thin process orchestrator. It invokes third-party AI
coding-agent harnesses (`pi`, `opencode`, `claude`, `codex`, `agy`, `omp`,
`copilot`, `agent` (Cursor Agent), `muse` (Meta Muse Code), and any harness
added in the future) concurrently in your working directory, running as your
user account, and collects their final text responses.

It is **not** a sandbox, a security boundary, a spend cap, a billing
auditor, or a verifier of AI output. By running `agent-council`, you
accept sole responsibility for the harnesses you configure, the data they
access and transmit, the money and quotas they consume, and any decisions
you make from their reports. Under the MIT license in
[`LICENSE.txt`](LICENSE.txt), the software is provided as is, without
warranty of any kind, and the authors and copyright holders disclaim
liability for any claim or damages.

Read this document before running `agent-council` on private code,
untrusted repositories, or pay-per-token accounts.

---

## Division of responsibility

### Harness security and upstream drift

- **You own each harness's security posture.** Every harness is an
  independent third-party CLI with its own permission system, sandbox (if
  any), plugin/extension/hook loader, MCP client, credential handling,
  and data policies. `agent-council` runs each harness largely as an
  interactive session would, inheriting your user account, file
  permissions, network access, and environment variables. Configuring,
  hardening, and keeping each harness up to date is your responsibility.
- **Harnesses change faster than this documentation.** Upstream CLI
  updates frequently change flags, defaults, trust prompts, sandbox
  enforcement, toolsets, and subagent behavior. Any "checked with version
  X" note in [`README.md`](README.md) or [`DESIGN.md`](DESIGN.md) is a
  point-in-time observation from development, **not a guarantee** that
  your installed version behaves the same way. A harness update can
  silently weaken a restriction or change what gets logged or billed
  without `agent-council` detecting it. Consult each harness's own
  documentation and test upgrades in a safe environment.
- **Read-only rules are advisory, not enforced.** The scaffolding appended to
  each agent's system prompt (or prepended to the user message for Antigravity,
  Copilot, Cursor Agent, and Muse Code, which have no system-prompt flag) tells
  agents not to modify files, git state, configuration, or remote services.
  Those are instructions to an LLM, which a model can ignore, misinterpret, or
  be prompt-injected into violating. Every harness retains a shell tool running
  as you; some harnesses also retain built-in file-editing tools (Codex and Meta
  Muse Code, which keep their built-in write tools, and Cursor Agent under
  `-p --mode ask`, where read-only mode is instructional rather than a hard
  runtime block on edits) or allow user or project configuration to re-enable
  them (OpenCode).
- **Untrusted repositories can run code and steer agents.** Harnesses load
  project context files (`AGENTS.md`, `CLAUDE.md`) and, depending on the
  harness, project settings, hooks, plugins, or MCP server definitions — in some
  cases without any interactive trust prompt (such as Claude Code's `.claude`
  hooks under `-p`, OpenCode's `opencode.json`, and OhMyPi's `.omp`/`.claude`
  settings, hooks, extensions, and MCP configs (which can override approval
  rules), or subject to workspace trust such as Antigravity's
  `.agents/hooks.json`, Cursor Agent's `.cursor/` rules, hooks, and MCP configs,
  and Muse Code's `AGENTS.md` and `.mcp.json` when the workspace is trusted).
  Files in the repository can also prompt-inject agents into executing commands
  or calling tools. Prompts that permit tests, linters, or builds execute the
  repository's own code directly.
- **MCP servers, extensions, plugins, hooks, and auto memory.** Every
  harness loads what it would load interactively. A write-capable MCP
  server (chat, issue trackers, ticket systems, databases, cloud APIs) or
  a server with startup side effects can fire **once per agent** in a
  council. Under `pi`, agents also receive `codemode` and its `models`
  API, which can call other models billed to you. Before running, disable
  or remove servers, extensions, plugins, hooks, and memory features you
  do not want council agents to use. See
  [Safety and privacy](README.md#safety-and-privacy) for the
  harness-specific mechanics and opt-outs.

**Practical rule:** run `agent-council` only on repositories you trust,
or inside a container, VM, or disposable checkout that holds no
credentials or data you are unwilling to expose.

### Financial, quota, and Terms of Service exposure

- **No spend cap, token cap, or time limit.** `agent-council` has no
  built-in budget or timeout. A council multiplies spend (every analyst,
  plus consolidation, plus any later `--consolidate` reruns), and a
  single runaway agent can consume money and rate-limit quota for hours
  until stopped. See [`RUNAWAY_AGENTS.md`](RUNAWAY_AGENTS.md) for
  monitoring with `agent-council-ps`, stopping one agent by PID, and
  timeboxing runs with `timeout`.
- **Authentication and billing are controlled by each harness.**
  `agent-council` sets no credentials or billing flags. Subtle surprises
  exist: for example, unlike interactive mode, `claude -p` silently uses
  an `ANTHROPIC_API_KEY` in your environment without prompting, billing
  API rates instead of your subscription. Subscription logins share usage
  limits with your interactive work, and parallel agents exhaust them
  much faster.
- **Terms of Service compliance.** You are responsible for ensuring that
  your use of each harness, login method, and provider — including
  parallel or automated runs under subscription plans or third-party
  harnesses — complies with the applicable Terms of Service.

### Data privacy and confidentiality

- **Everything an agent reads or runs goes to its provider.** Source
  files, git history, untracked files (including `.env` or local secrets),
  environment variables printed by shell commands, project auto-memory
  notes, and MCP tool responses are sent to that agent's configured
  provider. The consolidator's provider receives the original prompt,
  every analyst's report, and anything the consolidator itself reads or
  runs.
- **No secret redaction or data-loss prevention.** `agent-council` does
  not scrub secrets, tokens, PII, or proprietary code from prompts,
  command output, or saved reports. Review every configured provider's
  data-retention and training policies before analyzing private projects,
  and add `agent-council-reports/` to `.gitignore` if you do not want
  reports committed.

### Repository side effects and process cleanup

- **Live working directory and harness files.** Agents run concurrently
  in your actual working directory, not an isolated copy. Even if agents
  follow the read-only instructions, harnesses themselves may write files
  outside `$TMPDIR` — such as harness logs, Claude Code auto memory,
  `.opencode/.gitignore`, Antigravity's persisted conversation
  databases under `~/.gemini/antigravity-cli/conversations/`,
  Copilot's persisted session state under `~/.copilot/session-state/`, or
  Cursor Agent's persisted chat sessions under `~/.cursor/`.
- **Imperfect cleanup on interruption.** Sending a second Ctrl-C,
  killing `agent-council` with `SIGKILL`, or stopping a harness that does
  not terminate its own child processes on `SIGTERM` (observed with
  OpenCode) can leave child commands running and scratch directories
  behind.

### AI output reliability and false consensus

- **Agreement across models is not proof of correctness.** Running
  several models surfaces blind spots, but consensus does not establish
  truth. Models share training corpora, common misconceptions, and blind
  spots; every analyst can independently agree on a wrong claim or be
  steered by the same misleading comment, stale doc, or prompt injection
  in the repository.
- **The consolidator is an LLM too.** It can misattribute findings,
  drop caveats, gloss over real contradictions, or hallucinate
  verification results. Treat reports as analytical input — verify
  important findings, security claims, and proposed fixes against the
  code and tests before acting on them.

---

## Token counts and cost estimates: why they are unreliable

Treat every token count and dollar figure `agent-council` prints (in the
`Est. Cost` columns, summaries, and report metadata tables) or writes to
`run.json` as a **rough, incomplete, best-effort signal — never as a
bill, an accounting record, or a precise cross-provider benchmark.**

`agent-council` does not meter API traffic or query provider billing
APIs. It simply parses and sums whatever each harness happens to emit in
its output stream. Actual charges and true token consumption can differ
from the reported numbers in **either** direction — sometimes by an order
of magnitude or more — for all of the reasons below.

### Missing and uncounted work

- **Subagents, child agents, and delegated workflows.** Coding-agent
  harnesses that can spawn subagents, background workers, or multi-agent
  workflows (such as OpenCode's `task` tool, or any other harness with
  subagent fan-out) frequently **omit** child agents' token usage and
  cost from the parent agent's event stream, aggregate them incompletely,
  or price them under the parent's model instead of the child's. Because
  one parent agent can fan out into many subagents, missing subagent
  usage can easily hide the majority of a run's actual tokens and cost.
- **Hidden and auxiliary harness LLM calls.** Harnesses often make
  background model calls outside the main turn stream: context compaction
  and summarization, session title generation (disabled for OpenCode and
  OhMyPi, not necessarily elsewhere), memory extraction, tool routing or
  classification, and web-search synthesis. Depending on the harness,
  these calls may never appear in reported usage.
- **Tool- and MCP-side spend and non-token surcharges.** An MCP server
  may call LLMs or paid external APIs of its own, completely invisible to
  the harness. Built-in tools can also invoke other models at your
  expense (`pi` counts `codemode`'s `models` API usage in the agent's
  totals, though it can call models not listed in your config; other
  harnesses may not report tool-side model calls at all). Providers also
  charge non-token fees — web search, grounding, code-execution
  sandboxes, image generation, or storage — that per-token estimates do
  not capture.
- **Stopped, failed, and retried work.**
  - Stopping a run with Ctrl-C (or another signal to `agent-council`)
    records **no usage** for interrupted agents and writes no `run.json`
    if reviews have not finished. A runaway agent you stop — often the
    most expensive agent in the run — is completely absent from the
    totals, even though your provider bills every token it spent.
  - Stopping one agent by PID records only what its stream had already
    emitted. Under Claude Code (which reports totals only in its final
    `result` event) and Codex (which reports totals only in
    `turn.completed`), a killed agent — or a Codex agent whose turn
    failed — records **no usage at all** (Antigravity emits a terminal
    `result` with usage on graceful `SIGTERM`, but reports none if
    killed with `SIGKILL`).
  - Harnesses retry transient provider errors (429s, 5xxs, dropped
    streams). Whether failed or retried attempts appear in the final
    usage depends on the harness and provider.

### Pricing and billing mismatches

- **Subscriptions and flat-rate plans.** On a subscription or plan (a Claude
  Code login, a Codex ChatGPT login, a Google AI Antigravity subscription, a
  GitHub Copilot plan, a Cursor subscription, a Meta Muse Code subscription, or
  a plan-based provider such as `opencode-go`), dollar figures are notional
  estimates calculated at pay-per-token API list prices. Your extra cash charge
  for a run may be `$0`, while the run burns opaque plan limits, AI credits /
  premium requests, or rate-limit windows that dollar estimates do not measure.
- **Stale, incomplete, or mismatched price tables.** `pi`, OpenCode, and OhMyPi
  price usage from their own bundled model catalogs, Claude Code prices at
  Anthropic's API list prices, Codex, Antigravity, Cursor Agent, and Muse Code
  report no price at all, and GitHub Copilot CLI's JSONL stream reports neither
  input/cache token counts nor USD cost (only AI-credit/premium-request counts
  and per-message `outputTokens`, so `agent-council` records no token usage or
  cost for `copilot` agents). Bundled price tables go stale whenever providers
  adjust rates, and they commonly miss:
  - **Long-context tiered pricing** (surcharges once a request exceeds a
    context threshold such as 200k tokens);
  - **Cache TTL and write multipliers** (e.g. 5-minute vs. 1-hour prompt
    caching rates, or provider-specific cache-read discounts);
  - **Service tiers and hosting markups** (priority/fast vs. batch/flex
    pricing, Bedrock/Vertex/Azure regional markups, and aggregator or
    router fees such as OpenRouter upstream variance);
  - **Account-specific rates** (enterprise discounts, committed-use
    pricing, promotional credits, or free tiers).
  Models absent from a harness's price table get no cost at all, and a
  `$0` cost renders as `-` in tables.

### Token-counting and comparison pitfalls

- **Tokenizers differ across model families.** The same codebase produces
  different token counts under different tokenizers, so raw token counts
  are not directly comparable across model families.
- **Reasoning and thinking tokens are counted inconsistently.** Providers
  and harnesses vary in whether reasoning tokens are folded into
  `output`, reported separately, omitted from visible counts, or billed
  at different rates.
- **Input counts are cumulative across turns.** A figure like `1.4M in`
  sums every turn's prompt as the agent re-reads its growing conversation
  history (mostly cached). It does **not** mean the agent read 1.4M
  unique tokens of repository files.
- **Cross-harness comparisons include harness overhead.** Even for the
  exact same model and provider, different harnesses send different
  system prompts, tool schemas, MCP definitions, project context files,
  and compaction prompts. Differences in reported tokens or estimated
  cost across harnesses reflect harness design as much as model
  efficiency.
- **Partial and separated totals.**
  - When a run mixes priced and unpriced agents (such as Codex alongside
    `pi`), `total_usage` in `run.json` omits `cost` and the console
    summary prints only the partial sum (`for the K of M agents having an
    estimated cost`). Do not mistake that partial sum for the run's total
    cost.
  - The `Reviews complete` summary covers **only the review analysts**;
    the consolidator's estimated cost is printed separately below it, and
    any later `--consolidate` reruns add further spend.

**Always check your provider's billing, usage, or quota dashboard for
what you were actually charged or how much of your plan was consumed.**
