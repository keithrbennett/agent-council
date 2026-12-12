# Review Notes

Findings raised by code review, including multi-agent review via this
tool itself, that were considered and don't need to be raised again.
Two kinds of entry live here:

- **Accepted risk**: a real issue, deliberately left unaddressed. Not a
  TODO list — if the decision changes, remove the entry and fix it
  instead of leaving both.
- **Non-issue**: something that looks like a bug or gap on a quick read
  but isn't, for reasons a reviewer wouldn't have context for. Explains
  why it's fine so it stops getting re-flagged.

## Accepted risk: the analyzed repository's Claude Code settings apply untrusted

`claude -p` shows no workspace-trust prompt, so the analyzed repository's
`.claude` settings apply to every Claude Code agent, even in a repository never
opened interactively. Their hooks, for one, run commands as the user (checked
with Claude Code 2.1.325); whether other settings that run commands are also
honored there is untested. This is deliberate: agents load `CLAUDE.md`,
settings, hooks, and plugins as an interactive session would, so they see the
project as its own developers do. The README's "Safety and privacy" section
states the risk and the opt-out, `CLAUDE_CODE_SAFE_MODE=1`, which turns off
customizations such as hooks, plugins, and `CLAUDE.md` while permission rules
still apply. Leaving out project settings instead, with `--setting-sources` or
`--restricted` (which ignores user, project, and local settings files), was not
adopted: unlike safe mode, either would also drop the project's own permission
rules, and neither is tested.

## Accepted risk: Codex agents keep Codex's whole toolset

pi, OhMyPi, and Claude Code agents get an allowlist of built-in read and shell
tools (plus MCP tools: for pi, the tools that reach them; for OhMyPi, MCP
servers stay available according to user MCP and approval config; for Claude
Code, those permission rules allow), OpenCode agents have their
file-editing tools withheld by a denied edit permission, and Antigravity
agents deny `write_file(*)`, `execute_url(*)`, and `download_url(*)` via
`--settings`, but Codex agents keep all
of Codex's built-in tools, `apply_patch` (file editing) and the subagent
tools (`spawn_agent` and others) included.
codex-cli 0.167.0 has no option that withholds them:
`--disable multi_agent`, `-c features.multi_agent=false`, and
`-c include_apply_patch_tool=false` each left them in the rendered
prompt (`codex debug prompt-input`). The subagent tools don't work,
though: under `--ephemeral`, which agent-council passes, `spawn_agent`
fails ("collab spawn failed ... no rollout found for thread id"), so a
Codex agent can't fan out, and its usage misses no subagent's (a
subagent's tokens aren't in its parent's `turn.completed`, so if
spawning ever works under `--ephemeral`, usage will undercount). What
Codex agents can write is
whatever the user's `sandbox_mode` allows, which agent-council doesn't
override, as an interactive session wouldn't (`read-only`, Codex's
default, allows nothing; `workspace-write` allows the analyzed
repository). The README's "Choosing a harness" and "Safety and privacy"
sections state it. If Codex gains a way to withhold tools, use it and
remove this entry.

## Accepted risk: agents get the user's MCP servers

Every harness loads the MCP servers it would load interactively, so an
agent can reach a server that writes (posts, comments, changes tickets
or records), Codex's apps connectors (GitHub and others) included.
For pi agents only the scaffolding's rule against acting outside the
machine holds them back, and likewise for OpenCode agents,
whose MCP tools need no permission by default, and OhMyPi agents under
`omp`'s default `tools.approvalMode: yolo`; Claude Code, Codex, and
Antigravity agents run an MCP tool only if the user's settings or config
(or, for Claude Code, the analyzed project's settings) already allow it.
Withholding MCP made agents worse at the user's own work and, for
Codex, failed every agent when a plugin's server was listed (DESIGN.md
§11). Every pi agent also gets `codemode`, and with it pi's `models`
API, which can send what a script passes it to other models at the
user's expense. The README's Safety section states these risks and
where to turn each kind of server off.

## Accepted risk: OpenCode's edit denial is a default, not a guarantee

OpenCode agents run with `permission.edit: deny` (globally and for
`build`), which withholds the file-editing tools, but the user's or the
analyzed project's OpenCode config can allow editing again, for `build`
or for a subagent it defines, and `bash` can write files regardless.
agent-council doesn't try to close every way a config can override the
denial, which would mean tracking how OpenCode resolves permissions; it
is the same position as Codex, whose editing tool can't be withheld at
all. The project's config, `AGENTS.md`, and plugins apply with no trust
step, as Claude Code's project settings do. The README states this.

## Accepted risk: OpenCode agents' subagent usage and Ctrl-C

- A subagent's usage isn't in its parent's event stream, so an agent
  that starts subagents under-reports usage.
- On SIGTERM, `opencode` doesn't stop the commands it started, so
  after Ctrl-C those may keep running (DESIGN.md §7).

## Accepted risk: Antigravity session persistence, scaffolding, toolset, and project context

- **Sessions persist on disk.** `agy` 1.5.22 has no `--no-session` or
  `--ephemeral` flag, so each agent saves a conversation database under
  `~/.gemini/antigravity-cli/conversations/` (containing the prompt and
  report). Redirecting the app-data directory would lose the user's
  OAuth/keyring credentials; users can clean up old runs with
  `agy conversations clean`.
- **Scaffolding goes in the user message, not the system prompt.** `agy`
  has no system-prompt flag or settings key, so `AntigravityHarness.stdin_data`
  prepends `Harnesses.scaffold_text` to the NDJSON user message (for both
  analysts and consolidators). That carries a weaker instruction hierarchy
  than a system prompt, but avoids modifying user/project rules or relying
  on undocumented `--add-dir` rule discovery.
- **Write denial is a default, not a guarantee, and subagents remain
  available.** `--settings` merges `permissions.deny` for `write_file(*)`,
  `execute_url(*)`, and `download_url(*)` over the user's settings (checked with
  `agy` 1.5.22: blocked `write_file` and `edit_file` while keeping user
  `permissions.allow` rules such as MCP servers; whether user `permissions.deny`
  rules also merge and whether every write-ish or browser tool maps to those
  actions are not exhaustively verified). Shell commands stay governed by the
  user's `agy` settings (`agent-council` passes neither `--sandbox` nor
  `--mode`). As with OpenCode, subagents cannot be disabled via CLI flags and
  their token usage may not appear in the parent's `result.usage`.
- **Project context applies as in an interactive session.** Workspace
  rules (`AGENTS.md`, `GEMINI.md`, `.agents/rules/`), hooks
  (`.agents/hooks.json`), skills, and plugins load subject to `agy`'s
  workspace trust rules.

## Accepted risk: OhMyPi (`omp`) tool surface, approval mode, and project context

- **`--tools` restricts requested built-in tools only.** Passing
  `--tools read,grep,glob,bash` withholds all other `omp` built-ins
  unless auto-added by enabled `omp` settings (such as write-capable
  memory or `autolearn` skill tools, `astGrep`, or experimental context
  management — all off by default), while leaving extension, custom, and
  MCP tools to `omp` config. `--no-tools` is deliberately not used
  because it would also drop MCP. (`--no-lsp`, `--no-pty`, and
  `--no-title` are passed separately for parallel stability and
  non-interactive execution.)
- **Approval mode and shell permissions follow `omp`'s effective config.**
  `OmpHarness` passes neither `--approval-mode` nor `--auto-approve`.
  Under `omp`'s default `tools.approvalMode: yolo`, `bash` and MCP calls
  run without prompting; calls that require approval (under stricter
  modes such as `always-ask`, per-tool `tools.approval` or
  `bash.patterns` `prompt` rules, `tools.restrictedFolders`, or provider
  safety checks) fail closed in `-p` mode and `OmpHarness.warnings`
  reports the refusals (explicit `deny` rules are ordinary tool errors).
- **Project context and `APPEND_SYSTEM.md`.** Project rules, settings
  (`.omp/config.yml`, `.omp/settings.json`, `.claude/settings.json` —
  which merge over `~/.omp/agent/config.yml` and can override approval
  rules), skills, extensions, hooks, and MCP servers load with no trust
  prompt, as `omp` would load them at the user's terminal. Passing
  `--append-system-prompt` for the shared scaffolding replaces any
  discovered user/project `APPEND_SYSTEM.md` file.

## Accepted risk: GitHub Copilot (`copilot`) scaffolding, permissions, sessions, and usage

- **Scaffolding is prepended to the user prompt**, as for Antigravity:
  `copilot` has no system-prompt flag, and
  `COPILOT_CUSTOM_INSTRUCTIONS_DIRS` didn't load a scratch `AGENTS.md`
  (checked with 1.0.67).
- **`--allow-tool=shell` and `--deny-tool=write`; MCP and URLs stay
  governed by `copilot`.** `--allow-tool=shell` pre-approves shell
  commands for read-only investigation (matching `ClaudeCodeHarness`'s
  `Bash` allowlist; otherwise non-interactive `copilot` refuses most
  `bash` commands), while `--deny-tool=write` blocks built-in
  file-creating/editing tools (such as `apply_patch`, `create`, and
  `edit`) and takes precedence over allow rules (even
  `COPILOT_ALLOW_ALL=true`). `CopilotHarness` passes neither
  `--allow-all` nor `--allow-all-tools`, so MCP tools and URL fetches
  stay governed by `copilot`'s defaults and the user's config, and any
  refused tool call is surfaced by `CopilotHarness.warnings`. Built-in
  (`github-mcp-server`) and user-configured MCP servers remain available
  per the user's `copilot` config, as do other built-in tools (such as
  `task` subagents or `sql` / `session_store_sql` in newer Copilot CLI
  releases) unless restricted in the user's `copilot` config.
- **Sessions are persisted.** Like `agy`, `copilot` 1.0.67 has no
  ephemeral/no-session flag, so runs leave session state under
  `~/.copilot/session-state/`. `--no-remote-export` prevents exporting
  local analysis sessions to GitHub web/mobile.
- **No token usage or USD cost is recorded.** `copilot --output-format json`
  emits only `premiumRequests` and durations on `result.usage` and
  `outputTokens` on `assistant.message`, with no input or cache token
  counts and no USD cost. `CopilotHarness.usage` returns `nil` rather
  than reporting misleading `0 in` figures or skewing mixed-harness
  totals.

## Accepted risk: Cursor Agent (`cursor`) scaffolding, read-only mode, trust, and sessions

- **Scaffolding is prepended to the user prompt**, as for Antigravity:
  `agent` has no system-prompt flag.
- **`--mode ask` does not hard-block `editToolCall` in `-p` mode.**
  Checked with `agent` `2026.10.22-27dcf5f`: `--mode ask` injects Cursor's
  Ask-mode read-only instructions into the model's system prompt and
  rejects unapproved `shellToolCall`s in `-p` mode (which
  `CursorHarness.warnings` surfaces), but `editToolCall` can still succeed
  if the model ignores the instruction. Because `agent` has no CLI
  `--deny-tool` flag, this is the same accepted risk as Codex's
  `apply_patch`; users who want hard denial of Cursor's file-edit tools can
  add `"Write(*)"` to `permissions.deny` in `~/.cursor/cli-config.json` or
  `.cursor/cli.json` (shell writes are governed separately by `--mode ask`,
  `Shell(...)` rules, and the sandbox).
- **Workspace trust, permissions, and sandboxing follow the user's setup.**
  `CursorHarness` passes neither `--trust`, `--force`/`--yolo`,
  `--approve-mcps`, nor `--sandbox`. Untrusted directories fail closed
  immediately (`⚠ Workspace Trust Required`) until the user runs `agent`
  interactively once in the repository or a parent folder; once trusted,
  project `.cursor/` rules, hooks, and MCP configs load as they would
  interactively.
- **Sessions are persisted and no USD cost is reported.** Like `agy` and
  `copilot`, `agent` has no ephemeral/no-session flag and persists chat
  sessions under `~/.cursor/`. Token counts (`inputTokens`,
  `outputTokens`, `cacheReadTokens`, `cacheWriteTokens`) are read from the
  terminal `result` event, with no USD cost (`known_cost` treats Cursor
  runs as unknown cost, like Codex and Antigravity).

## Accepted risk: Meta Muse Code (`muse`) scaffolding, prompt file, trust, and permissions

- **Scaffolding is prepended to the user prompt**, as for Antigravity:
  `muse exec` has no system-prompt flag. It doesn't read prompts from
  stdin either, so the prompt goes in a file in the agent's scratch
  directory, passed with `--prompt-file` (DESIGN.md §11).
- **Built-in write tools are kept; writes follow Muse's sandbox and approvals.**
  `MuseHarness` passes `--disable-request-user-input`, `--disable-reminders`,
  and `--no-session-log` (ephemeral, no persisted session logs), but does not
  pass `--disable-write`: with `muse` `1.4.28`, `--disable-write` causes
  Meta's backend to reject the `muse-ember-1.0` and `muse-ember-1.1` models
  with `model \`muse-ember-1.1\` does not exist or you lack access`
  (repeatably; both run without it, and `muse-spark-1.2`, `muse-spark-1.3`,
  and `muse-wonder-1.0` run with it; checked 2026-12-09). Passing it for
  some models only would make a read-only posture depend on the model name
  and on Meta's backend, so it is passed for none. It passes neither
  `--trust-workspace`, `--disable-approval`, `--disable-sandbox`, nor
  `--yolo`, so workspace trust
  (untrusted repositories skip `AGENTS.md` and project `.mcp.json` unless
  trusted), approval policy, approval judge, and OS sandboxing stay governed
  by the user's Muse Code configuration and defaults. Refused tool calls
  (`task.lifecycle.rejected` for `tool.*` tasks) are surfaced by
  `MuseHarness.warnings`, with `muse`'s reason but not the command, which
  the stream doesn't include for a refused call (checked with `1.4.28`).
- **Web tools and contributor mode follow the user's Muse settings.**
  Neither `--disable-web-tools` nor `--contributor-mode` is passed, so a
  Muse agent has the web tools (`web_search`, `web_fetch`) and the
  contributor-mode setting the user's `muse` has at their terminal, as an
  interactive session would.
- **No USD cost is reported and child-agent tokens are excluded.** `run.usage`
  reports `input_tokens` (including `cached_tokens`, as live council runs
  bear out: their uncached remainder stays positive alongside millions of
  cached tokens), `cached_tokens`,
  `output_tokens` (including `reasoning_tokens`), and `reasoning_tokens` per
  model, with no USD cost (`known_cost` treats Muse runs as unknown cost, like
  Codex, Antigravity, and Cursor Agent). `--disable-reminders` avoids
  spawning reminder child agents whose tokens would be omitted
  (`children_included: false`); any other delegated subagents' tokens
  would likewise be omitted from `run.usage`.
- **A truncated answer is saved as the report.** When the answer stops at
  the model's output-token limit, `muse` 1.4.28 says so on stderr
  (`muse: the answer stopped at the model's output-token limit; it is
  incomplete. Retry and ask for a shorter answer`), but agent-council reads
  stderr only to explain a nonzero exit, and no equivalent marker in the
  `--json` stream has been observed. So unlike pi, OpenCode, OhMyPi,
  Antigravity, and Claude Code agents, a Muse agent whose answer was cut
  off succeeds with the partial answer.
- **A final turn without text fails the agent.** If the model's last turn
  after a tool call gives no text, the agent fails with "the agent gave no
  final message" rather than salvaging `run.terminal.completed`'s
  `payload.text`, which would be earlier turns' narration glued together.
  The same would happen if a tool boundary followed the final text in the
  stream, which has not been observed.
- **`TMPDIR` inside the Muse workspace.** With `--no-session-log`,
  `muse` 1.4.28 refuses to start if `TMPDIR` is inside its working
  directory or the repository containing it, which includes running
  agent-council from `/`, or from `/tmp` where `TMPDIR` is unset (checked
  2026-12-10 on Linux with the echo backend; without the flag, the same
  setups start). The flag stays, so that agents don't leave session
  logs. The README gives the workarounds, and the agent's failure shows
  Muse's error.

## Non-issue: OpenCode replaces a user's OPENCODE_CONFIG_CONTENT

The harness sets `OPENCODE_CONFIG_CONTENT` for its own settings rather
than merging an inherited value, as the Codex harness's
`developer_instructions` replaces the user's. A user can put the same
settings in an OpenCode config file, which is merged.
