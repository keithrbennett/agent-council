# Design

## 1. Goal

The long-term goal is to collect genuinely different viewpoints on the same
question from multiple harness/model instances, and, because every instance gets
the identical task, to compare those instances against each other on speed,
token usage, cost, and quality.

This repository is the first step: it varies the models and, per agent, the
harness, which is Pi, OpenCode, or OhMyPi (for any provider's models), Claude
Code (for Anthropic's), Codex (for OpenAI's), Google Antigravity (for models
served through `agy`, including Gemini, Claude, and GPT models), GitHub Copilot
(for models served through `copilot`), Cursor Agent (for models served through
`agent`), or Meta Muse Code (for models served through `muse`). More harnesses
may follow (§18).

It is packaged as a gem for easy installation, but it is intentionally not a
general-purpose framework.

agent-council is a small Ruby CLI that runs the **same prompt** through several
AI harness/provider/model combinations, under the Pi, OpenCode, OhMyPi, Claude
Code, Codex, Antigravity, GitHub Copilot, Cursor Agent, or Meta Muse Code
coding-agent harness, and saves each final response to a deterministic Markdown
file.

The objective is utility, not completeness. Given a config (§5), one command:

```bash
agent-council prompt.md
```

quickly gets independent reports from several models.

---

## 2. Why

Different models often produce materially different analyses of the same
codebase or problem.

Typical prompts include:

- What is the best way to resolve this issue?
- Give me a comprehensive state-of-the-codebase analysis.
- Identify important codebase issues needing attention.
- What architectural or maintainability problems should we address?

We want each model to receive the same substantive prompt so that differences in
results come from the models themselves.

agent-council does not rank or debate the responses; synthesis is limited to the
optional consolidator (§12).

It simply obtains and preserves them.

---

## 3. Core Principle

Each ensemble member receives the same substantive prompt.

For example:

```text
                    prompt.md
                        |
          +-------------+-------------+
          |             |             |
          v             v             v
      Pi + Kimi      Pi + GLM     Claude Code
                                    + Opus
          |             |             |
          v             v             v
       report         report         report
```

---

## 4. Architecture

There are nine harnesses, pi, Claude Code, Codex, OpenCode, Antigravity, OhMyPi,
GitHub Copilot, Cursor Agent, and Meta Muse Code, and the orchestration is
harness-agnostic: it looks up each agent's harness class by its config entry's
`harness` key (§5) in `AgentCouncil::Harnesses::BY_NAME`
(`lib/agent_council/harnesses.rb`), so another harness is another such class,
added there. Every config entry names its harness (§5); reports and `run.json`
entries always record theirs, and one that gives none (hand-edited, or older
than 0.1.0, when every agent ran under pi) is read as pi's. Each is a subclass
of `AgentCouncil::Harnesses::Harness`
(`lib/agent_council/harnesses/harness.rb`), used through class methods, never
instantiated: it defines `NAME`, `argv`, `usage`, `error_message`,
`final_response`, and `assistant_messages`, and inherits defaults for
`executable` (`NAME`, overridden when the CLI binary differs from `NAME`, as in
`CursorHarness`: `NAME = 'cursor'`, `executable = 'agent'`), `process_name?`
(exact match on `executable`, overridden when a launcher execs a differently
named binary, as in `MuseHarness` matching `muse-bin-*`), `prompt_argv` (`[]`,
overridden when a CLI cannot read prompts from stdin and takes a prompt file
written into the scratch dir, as in `MuseHarness`), `env`, `stdin_data`,
`exit_detail`, and `warnings` unless it overrides them, and for `model_label`,
which reads an agent's provider and model back from its command line for
`agent-council-ps`; `NAME` is the config value and goes into filenames
unsanitized (so it must be filename-safe), while `executable` is what `argv`
runs and what the startup check looks for on `PATH`. In `Harness`, the methods a
harness must define raise `NoMethodError`, as calling a missing method would, so
a harness missing one fails only its agents, not the whole run. `env` gives the
variables an agent's process needs beyond its `TMPDIR` (Claude Code's
`CLAUDE_CODE_TMPDIR`, OpenCode's database and injected config, Muse Code's
`MUSE_NO_AUTO_UPDATE`, §11), each a String, and may write files into the scratch
dir. `stdin_data` transforms the prompt bytes piped to stdin (by default
unchanged; Antigravity wraps the prompt with the scaffolding as an NDJSON user
message, Copilot and Cursor Agent prepend the scaffolding to the prompt, and
Muse Code returns `""` while passing the scaffolded prompt via `prompt_argv` and
`--prompt-file`, §11). Claude Code, Codex, Antigravity, Copilot, Cursor Agent,
and Meta Muse Code take no provider argument, so their entries' provider only
labels the agent. The scaffolding text (§10) is shared.

**Labels.** Every orchestrator agent label uses one standard format:
`#<index> <harness> / <provider> / <model>` for analysts and
`<harness> / <provider> / <model>` for the consolidator. That format is used
everywhere `agent-council` lists an agent: the startup agent list, the lines
printed as agents start and finish, result tables, the consolidation prompt
(both report headings and agents without a report), a consolidated report's
`sources` front matter and `### Sources` table, and the findings file's legend.
Including the harness everywhere disambiguates runs that use the same provider
and model under different harnesses. On the console (the startup list, the
start and finish lines, and the review table), analysts' labels are padded so
that their parts line up (`#1 muse / meta     / muse-ember-1.1`); everything
that identifies an agent by its label (report sources, the findings legend,
consolidation prompts, `run.json`) keeps it unpadded. (`agent-council-ps` uses
its own process-line layout since it reads OS command lines rather than config
entries.)

The Ruby program owns orchestration and invokes the harness once per configured
agent.

```text
Ruby CLI
   |
   +-- Pi + model A
   +-- Pi + model B
   +-- Claude Code + model C
   +-- Codex + model D
   +-- OpenCode + model E
   +-- Antigravity + model F
   +-- OhMyPi + provider + model G
   +-- Copilot + model H
   +-- Cursor Agent + model I
   +-- Meta Muse Code + model J
```

---

## 5. Configuration

A simple YAML file defines the ensemble.

Example:

```yaml
agents:
  - harness: pi
    provider: anthropic
    model: MODEL_ID_HERE

  - harness: pi
    provider: openai
    model: MODEL_ID_HERE

  - harness: pi
    provider: opencode-go
    model: MODEL_ID_HERE

  - harness: pi
    provider: zai
    model: MODEL_ID_HERE

  - harness: claude        # Claude Code; the provider only labels the agent
    provider: anthropic
    model: MODEL_ID_HERE

consolidator:              # optional; synthesizes the agents' reports (§12)
  harness: pi
  provider: anthropic
  model: MODEL_ID_HERE
```

Every entry gives `harness`, `provider`, and `model`, each a nonblank string;
there are no defaults, and no `defaults:` section supplying them (one was
considered and rejected). A default harness or provider would go stale as
harnesses change (pi is the right default only as long as it is), and a
`defaults:` section's provider would apply across harnesses whose providers
differ. `harness` is `pi`, `claude`, `codex`, `opencode`, `agy`, `omp`,
`copilot`, `cursor`, or `muse`; an unknown one is rejected at startup (with
`--consolidate`, only the consolidator's, since no analysts run). A `claude`
entry's provider is not passed to Claude Code (§4) and only labels the agent
(e.g. `bedrock`, for a `claude` set up to use it); likewise a `codex` entry's
(since Codex uses the `model_provider` its config names), an `agy` entry's, a
`copilot` entry's, a `cursor` entry's, and a `muse` entry's. A config error
lists every bad entry, each named by its key (`'agents' entry #2`,
`'consolidator'`) with every problem it has, so one edit fixes them all; when an
entry gives no harness, a line saying what every entry needs follows, and, if no
entry gives one (as in a 0.1.0 config, which ran everything under pi), a hint to
add `harness: pi`. A run made by 0.1.0, when every entry ran under pi, has a
config copy without `harness`; `--consolidate` rejects its consolidator like any
other entry, with a hint to add `harness: pi`, while its reports and `run.json`
are still read as pi's.

Exact provider and model identifiers must be verified against the installed
harness: `pi --list-models` for pi, the names and aliases `claude --model`
accepts for Claude Code, the names `codex --model` accepts for Codex
(`codex debug models` lists those of its own catalog, not a custom
`model_provider`'s), `opencode models` for OpenCode (whose `provider/model`
names give an entry's `provider` before the first `/` and `model` after it; the
harness joins them again for `--model`), `agy models` for Antigravity (whose
slugs already encode reasoning effort), `omp models` for OhMyPi (provider and
model are joined as `provider/model` for `--model`), the model names
`copilot --model` accepts for GitHub Copilot (including `auto`, or check
`/model` in an interactive `copilot` session), `agent --list-models` (or
`agent models`, including `auto`) for Cursor Agent, and
`muse exec --list-models` for Meta Muse Code.

They belong in configuration because available models and names change
frequently.

---

## 6. CLI

Command:

```bash
agent-council [-o DIR] PROMPT_FILE [CONFIG_FILE]
agent-council --consolidate RUN_DIR
```

The README's [Running](README.md#running) section and `agent-council -h`
document the arguments, options, and `AGENT_COUNCIL_OPTS`. The command:

1. reads the prompt;
2. reads the configuration;
3. launches all configured analysts;
4. saves each successful result as its agent finishes;
5. waits for all of them, then prints a concise success/failure summary;
6. runs the consolidator, if one is configured, over the saved reports.

`agent-council --consolidate RUN_DIR` runs only the
consolidation of a finished run, using the run dir's own prompt and
config copies, found through its reports' front matter (§12).

`agent-council-ps` is a separate, read-only command for a run in
progress: it lists each running agent-council, its agents, and the
commands they are running, read from `ps` (and on Linux, `/proc`). It
runs outside agent-council and needs nothing from it beyond the process
tree (each agent is a child leading its own process group, §7), so it
can't see agents' event streams, and it doesn't try to find a run's run
dir. See
[RUNAWAY_AGENTS.md](RUNAWAY_AGENTS.md#seeing-what-an-agent-is-doing).

---

## 7. Parallel Execution

Agents run concurrently, one Ruby thread per agent, each driving one harness
process.

`AgentCouncil::WorkerPool` (`lib/agent_council/worker_pool.rb`) also handles
signals, keeping the main thread free to take them. The README's [Stopping a
run](README.md#stopping-a-run) section describes what Ctrl-C and the other
signals do; the reasons behind that behavior are:

- **Each agent leads its own process group**, so the terminal's signals reach
  only agent-council, which then stops the agents itself, in an orderly way, and
  Ctrl-Z suspends agent-council without suspending the agents under it. It also
  lets the user stop one agent, by the pid printed as it starts (its group's
  ID), while the others go on: an agent so stopped is an ordinary failure,
  reported with the signal that stopped it (`muse` catches SIGTERM and exits 143
  instead, so `MuseHarness.exit_detail` names the signal from its stderr:
  `muse exited 143: stopped by SIGTERM`; see
  [RUNAWAY_AGENTS.md](RUNAWAY_AGENTS.md#stopping-one-agent)).
- **Agents get SIGTERM and a shared grace period before being killed**, so the
  harness can stop the commands it started (pi, Claude Code, Codex, and
  Antigravity do; OhMyPi, Copilot, Cursor Agent, and Meta Muse Code are not yet
  observed; OpenCode doesn't: checked for 1.19.6, a running `sleep`, in a
  process group of its own, survived SIGTERM to the agent's group, and
  `opencode` was still running 5 seconds later, so it is killed and its command
  left running; checked for Codex 0.167.0: a running `sleep` was gone after
  `codex` got SIGTERM; checked for Claude Code 2.1.325: a command its Bash tool
  was running, in the foreground or with `run_in_background`, ran in a process
  group of its own, which agent-council's SIGTERM to the agent's group doesn't
  reach, and ended when `claude` got SIGTERM; checked for Antigravity 1.5.22: a
  running `sleep 60` ended when `agy` got SIGTERM, and `agy` emitted a terminal
  `result` event with `status: "ERROR"`, `error: "interrupted"`, and its token
  usage before exiting 1); a second signal skips the wait for a user who doesn't
  want to.
- **agent-council then dies by the signal** rather than exiting normally, so a
  shell (e.g. one running it in a loop) sees it was killed and stops too.
  SIGQUIT exits 131 instead, since a core dump is no use here.
- **Extra SIGHUPs are ignored**, since a closing terminal can send them in
  pairs, and **signals agent-council was started ignoring stay ignored**, so
  `nohup` works.
- **SIGQUIT isn't trapped under JRuby**, where the JVM reserves it for thread
  dumps.
- **A stdout that can't be written doesn't end the run.** `main` sets `$stdout`
  to a `SafeStdout`, which discards output from the first write or flush that
  fails (a pipe whose reader has gone, as with `| head`, or a hung-up terminal).
  Dying would lose `run.json` and the consolidation and leave the agents
  running. Every write goes through it: MRI buffers, so it fails on a later
  flush (including the one it makes before spawning each agent), while JRuby
  fails on the write itself.

There is no job system, daemon, async framework, or workflow engine.

---

## 8. Prompt Identity

agent-council does not:

- assign different roles to the analysts;
- customize analytical instructions per model;
- ask models to identify themselves;
- add model-specific output instructions.

Execution metadata stays outside the substantive prompt: the scratch dir is
referred to only as `$TMPDIR` in the shared scaffolding (appended to the system
prompt, or prepended to the user message for Antigravity, Copilot, Cursor Agent,
and Meta Muse Code, §11), which is identical for every agent, and model identity
is in the report's front matter.

---

## 9. Prompt Delivery

The prompt is piped to the harness on stdin (or, for Meta Muse Code, whose
`muse exec` reserves stdin for `--api-key-stdin`, written to a temporary file
inside the agent's scratch directory and passed via `--prompt-file`), never
interpolated into a command line, so it may be large and contain:

- Markdown;
- source code;
- quotes;
- shell characters;
- Unicode;
- long analytical instructions.

The harness is started with an argv array, not through a shell.

---

## 10. Repository and System Safety

Agents are analyzers, not modifiers.

The scaffolding appended to each agent's system prompt (or prepended to the user
message for Antigravity, Copilot, Cursor Agent, and Meta Muse Code, §11;
stored in `lib/agent_council/templates/scaffold.md` and exposed via
`Harnesses::SCAFFOLD_PATH` and `Harnesses.scaffold_text` in
`lib/agent_council/harnesses/scaffold.rb`, shared by every harness) states the
rules agents get, and the README's [How it
works](README.md#how-it-works-and-what-the-agents-are-told) section summarizes
them. They are instructions, not enforced restrictions: each harness's tool
limit (pi's `--tools` allowlist, which activates only the built-in, extension,
and custom tools it lists, and the MCP tools that `codemode`, `tool_search`, and
`mcp__*` reach, §11; OhMyPi's `--tools` built-in allowlist, which restricts
built-ins to `read`, `grep`, `glob`, and `bash` while leaving extension, custom,
MCP, and settings-gated optional tools to the user's `omp` config, §11; Claude
Code's `--tools`; OpenCode's denied edit permission; Antigravity's `--settings`
permission denials for `write_file(*)`, `execute_url(*)`, and `download_url(*)`;
Copilot's `--deny-tool=write`; Codex and Muse Code keep their built-in write
tools — `--disable-write` causes Meta's backend to reject the `muse-ember-1.0`
and `muse-ember-1.1` models in `muse` `1.4.28` — and Cursor Agent's `--mode ask`
is instructional rather than a hard runtime block on edits in `-p` mode, §11) is
the only restriction agent-council enforces (Claude Code's own sandbox can also
restrict Claude Code agents if Claude Code's settings enable it, and the
analyzed repository's settings can enable or disable it; Codex's sandbox
restricts Codex agents as the user's Codex config sets it; Antigravity's
terminal sandbox restricts Antigravity shell commands if enabled in the user's
`agy` config — `agent-council` does not pass `--sandbox`; Muse Code's OS sandbox
and approval policy stay active by default — `agent-council` passes neither
`--disable-sandbox` nor `--disable-approval`; §11), and the shell tool remains a
full shell running as the user (see [CAUTIONS.md](CAUTIONS.md) and the README's
[Safety and privacy](README.md#safety-and-privacy)). A shell is kept because
investigation (`git log`, dependency inspection, running a documented command)
is much of what makes an analysis useful.

The rules follow from agents running concurrently in the user's own working
tree:

- **No modifying project files, git state, software, or configuration, and no
  persistent services**, since the agents analyze the user's real repository and
  environment, not a copy. If testing a proposed change would need a modified
  file, the agent should describe the experiment instead (this follows from the
  rule; the scaffolding doesn't state it separately).
- **Each agent gets its own disposable scratch directory** (its `TMPDIR`, which
  the scaffolding names rather than giving a path: under Claude Code's sandbox
  the dir itself is read-only and `TMPDIR` is a writable dir inside it, §11;
  under Codex's `read-only` sandbox nothing is writable, `TMPDIR` included, so
  Codex agents then have no scratch space; OpenCode agents' database and
  scaffolding file go there too, §11), so agents that need temporary files don't
  collide with each other or leave files in the project.
- **No acting outside the machine** (posting, commenting, sending messages, or
  changing issues, tickets, or other remote data), with any tool, since agents
  get the user's MCP servers (§11), some of which write, and a council would do
  it once per agent. Reading remote information stays allowed.
- **No test suites, builds, coverage tools, application servers, or database
  tasks unless the prompt permits them**, since such commands can collide
  through shared resources a per-agent scratch directory doesn't isolate: shared
  databases, Redis, fixed ports, Docker resources, hard-coded temporary paths,
  or other process-global state. Running tests and reproducing defects can make
  an analysis much stronger, so a prompt may lift the rule (as
  `examples/prompts/review-latest-commit-prompt.md` does for tests and linters);
  agents then still skip commands needing shared services. Where a command is
  not permitted but would help, the agent describes what it would run and why.

---

## 11. Harness Context Behavior

Useful real-world analysis matters more than establishing a laboratory
benchmark, so each harness behaves as it normally would when analyzing a
repository, except as listed below. There is no configurable
controlled-comparison mode.

### Pi

Pi may automatically load project-specific context such as:

- `AGENTS.md`;
- project context files;
- skills;
- extensions;
- prompt templates.

The analyzed repository's own `.pi` resources load only if pi already trusts the
project, since agent-council passes no `--approve`.

Pi's exceptions to normal behavior:

- each agent is independent;
- no conversation/session state leaks between agents (`--no-session`);
- the tool list is restricted and the scaffolding appended to the system prompt
  (§10);
- the report-format addendum is appended to each analyst's prompt.

### Claude Code

**Invocation.** One `claude` process per agent, the prompt on stdin, started
from an argv array (§9):

```text
claude -p --output-format stream-json --verbose
       --no-session-persistence
       --tools Read,Grep,Glob,Bash --allowedTools Read,Grep,Glob,Bash
       --permission-mode manual
       --model MODEL
       --append-system-prompt-file SCAFFOLD_PATH
```

The flags were checked with Claude Code 2.1.325, 2.1.327, 2.1.329, and
2.1.354 (`--append-system-prompt-file`, verified with a canary file; pi's
file-path `--append-system-prompt` was verified with pi 1.8.0, and the
allowlist comparison with pi 1.5.2):

- `--tools` limits the built-in tools as pi's allowlist does: Edit and Write are
  absent, not merely refused.
- `--allowedTools` is required. Without it, Bash commands Claude Code doesn't
  consider read-only (`git log` and `ls` are; `ruby -e ...` isn't) are refused,
  since `-p` mode can't ask, and the agent still ends as a success, with the
  refusal recorded only in the `result` event's `permission_denials`. With it, a
  call can still be refused, by a `permissions.deny` rule in the user's or the
  analyzed project's settings (checked: a project rule denying `Bash(cat:*)` was
  recorded the same way). A nonempty `permission_denials` is reported as a
  warning naming the refused calls (`ClaudeCodeHarness.warnings`), printed under
  the agent's finish line, shown in the report's byline table (which the
  consolidator reads, and which its template asks it to take into account), and
  recorded in its `run.json` entry, not a failure: the report is kept, but may
  lack what the call would have found. An agent that fails anyway (say, by
  running out of turns after refusals) gets the warning too, since the refusals
  may be why; it follows the failure reason on the console, in `run.json`, and
  in the reason the consolidation prompt gives for the missing report.
- `--permission-mode manual` makes the outcome the same for every user; without
  it the user's own `defaultMode` (e.g. `auto`, or `plan`, which would run
  nothing) applies (checked: with `defaultMode` set to `plan`, the `init` event
  reports `plan` without the flag and `default` with it). `manual` is the name
  `claude --help` lists for the mode the stream reports as `default`; `default`
  is still accepted but no longer listed, so it isn't used.

**Context.** Claude Code behaves as in an interactive session started in the
analyzed repository, as pi does (above): it loads `CLAUDE.md` (and whatever it
imports, such as `@AGENTS.md`), user and project settings, hooks, and plugins,
and its auto memory for the project. Auto memory is kept deliberately (checked:
the system prompt names the project's memory directory, shows its `MEMORY.md`
index, and says to write memory files there; `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`
removes all of it): the notes are context an interactive session would have, and
leaving them out would make agents worse at the user's project. An agent may
still write a memory file with `Bash`, as an interactive session may (the
scaffolding's "strictly read-only" rules argue against it, but don't name
memory); that is accepted, and the README says so. `--bare` is not used: it
skips `CLAUDE.md` and permits only API-key authentication. Nor is `--safe-mode`,
which keeps subscription authentication but also skips `CLAUDE.md`, along with
skills, plugins, hooks, and other customizations (permission rules and
admin-managed settings still apply); nor is `--restricted`, which ignores the
user, project, and local settings files altogether, permission rules included,
and so would drop both the user's own setup and a project's deny rules
(untested); a user who wants that can set `CLAUDE_CODE_SAFE_MODE=1` (its
environment form) when running agent-council, and the README's Safety section
says so (checked: with it, a project's hooks didn't run and a subscription login
still worked). So the user's hooks and plugins run for every Claude Code agent,
and so do hooks in the analyzed repository's own `.claude` settings: `-p` mode
skips the trust prompt an interactive session shows first in a new folder
(checked: a never-trusted repository's `SessionStart` and `PreToolUse` hooks
ran). The README's Safety section says so.

**Sandbox.** agent-council neither enables nor disables Claude Code's Bash
sandbox; Claude Code's settings decide, including settings committed to the
analyzed repository, which can enable it or disable one the user enabled (only
`--settings` or managed settings take precedence). Commands matching
`sandbox.excludedCommands`, which the repository's settings can add to, run
outside it. The README's [Claude Code's sandbox](README.md#claude-codes-sandbox)
gives users the details.

- Checked with Claude Code 2.1.325 on Ubuntu with AppArmor restricting
  unprivileged user namespaces: the distribution's `/usr/bin/bwrap` makes every
  Bash call fail with a `setgroups` error; a copy of `bwrap` at another path
  with its own AppArmor profile granting `userns` works (a copy without one
  fails). Claude Code's docs give a profile for `/usr/bin/bwrap` or a sysctl as
  the fixes. Claude Code runs the first `bwrap` on the `PATH` it inherits, and
  `claude` is run directly, not through a shell (§9), so a shell alias doesn't
  reach agents.
- Checked: a `TMPDIR` long enough to push the sandbox's Unix socket paths past
  about 108 bytes makes the sandbox fail to start and commands run unsandboxed.
  `Dir.mktmpdir` adds about 36 bytes to the user's temporary directory.
- Checked: with the sandbox enabled and its other settings at their defaults,
  network access and writes to the home directory outside the working directory
  were blocked.
- From Claude Code's sandboxing docs, not checked: the working directory stays
  writable apart from protected files (the `.claude` settings files,
  `.git/hooks`, and others); `sandbox.failIfUnavailable` makes Claude Code
  refuse to run commands unsandboxed when the sandbox is unavailable.
- Checked with 2.1.327, with agent-council's argv and the sandbox enabled:
  inside the sandbox `TMPDIR` is `<scratch>/claude-<uid>`, which is writable,
  while a write to the scratch path itself fails with "read-only file system".
  So the scaffolding names the scratch dir as `$TMPDIR`, not by path; `$TMPDIR`
  is the scratch dir itself for pi and unsandboxed Claude Code, and a dir inside
  it under the sandbox, so cleanup covers both. The sandbox makes that dir under
  `CLAUDE_CODE_TMPDIR` if set, so agent-council sets it to the scratch dir too;
  otherwise a user's own setting would put the dir outside, shared between
  agents and never removed (checked: with both set, the sandboxed `TMPDIR` was
  `<scratch>/claude-<uid>`). (`--add-dir` with the scratch path was the
  alternative; it would widen what Claude Code allows, and wasn't tried.) An
  unsandboxed retry (`dangerouslyDisableSandbox: true`) of a blocked
  home-directory write was refused ("Run outside of the sandbox") and reported
  in `permission_denials`, so agent-council warns of it, although the docs say
  an allow rule matching a command approves such a retry. Why agent-council's
  `--allowedTools Read,Grep,Glob,Bash` didn't approve it isn't known.
- agent-council doesn't detect other sandbox trouble:
  `ClaudeCodeHarness.warnings` reads only `permission_denials`.

**Billing.** agent-council leaves authentication and billing entirely to Claude
Code: it passes no option and sets no environment variable for them (the only
variables it sets for a Claude Code agent are `TMPDIR` and `CLAUDE_CODE_TMPDIR`,
both to its scratch dir, §10). An agent bills however `claude` would at the
user's terminal: a subscription login, or an API key if one is configured. One
caveat, which the README gives: interactive Claude Code asks before using an
`ANTHROPIC_API_KEY` found in the environment, but `-p` mode doesn't ask, so a
key exported for another tool may bill council runs to the API. Subscription
runs also share the user's usage limits with their interactive work; a limit hit
while an agent is working is expected to end it as an ordinary agent failure,
but that hasn't been observed (§13). The reported cost is recorded unadjusted
(only rounded to six decimal places); like other subscription providers' figures
it is notional (the stream gives its `costBasis` as `list`). Telling billing
sources apart in `run.json` is not built (§18); the sources for it are the
`init` event's `apiKeySource` (`none` for a login), `claude auth status --json`
(`subscriptionType`, e.g. `pro`), and the stream's `rate_limit_event`s, which
give the plan's utilization of its 5-hour and weekly windows.

### Codex

**Invocation.** One `codex exec` process per agent, the prompt on stdin, started
from an argv array (§9):

```text
codex exec --json --ephemeral --skip-git-repo-check --color never
           --model MODEL
           -c developer_instructions=SCAFFOLDING
           -
```

Checked with codex-cli 0.167.0:

- `-c developer_instructions=...` adds the scaffolding to the system prompt
  (checked: an instruction given this way was followed). It replaces any
  `developer_instructions` the user's config sets; Codex has no option that
  appends.
- `--skip-git-repo-check` is needed outside a git repository Codex trusts:
  without it Codex refuses ("Not inside a trusted directory"), while pi, Claude
  Code, OpenCode, Antigravity, and OhMyPi agents run anywhere (OpenCode and
  Antigravity checked).
- Codex's `read-only` and `workspace-write` sandboxes also block network access
  unless the user's config allows it (checked with `codex sandbox`: `curl`
  couldn't resolve a host under either, and worked unsandboxed).
- No `--sandbox` or approval option is passed: the user's `sandbox_mode`
  applies, as in an interactive session (§11's premise). The user's
  `approval_policy` doesn't: `codex exec` never asks, so a command that needs
  approval is refused (checked: an agent told `approval_policy="on-request"`
  reported `never`, and `"untrusted"` made `codex exec` exit with "no longer
  supported"). Under `read-only`, Codex's default, commands can write nothing,
  `$TMPDIR` included (checked: "read-only file system"), so agents get no
  scratch space although the scaffolding offers it; under `workspace-write`,
  `$TMPDIR` is writable (checked), and so is the analyzed repository. Forcing
  `read-only` was tried and dropped: it overrode the user's setting, and the
  scaffolding would have needed a variant without scratch space.
- No tool is withheld: this Codex version has no option for it. Codex agents
  keep `apply_patch` (file editing) and the subagent tools (`spawn_agent` and
  others); `--disable multi_agent`, `-c features.multi_agent=false`, and
  `-c include_apply_patch_tool=false` each left them in the rendered prompt
  (`codex debug prompt-input`). The README says so. The subagent tools fail,
  though: under `--ephemeral`, `spawn_agent` fails with "collab spawn failed:
  ... no rollout found for thread id" (on stderr; the stream shows only the
  agent's `wait`), and the agent carries on alone (checked with codex-cli
  0.167.0). That also keeps usage whole: without `--ephemeral`, a subagent ran,
  and its tokens (31,708 input in its own session) were not in its parent's
  `turn.completed`, which matched the parent's session alone. If a Codex version
  lets `--ephemeral` agents spawn, usage will undercount them.
- MCP servers load; see below.

**Context.** Codex behaves as in an interactive session started in the analyzed
repository: it loads the user's `config.toml`, skills, plugins, and hooks it
trusts, and the project's `AGENTS.md` files (and its `.codex` config, if the
user trusts the project; checked: skill instructions appear in the rendered
prompt). `--ignore-user-config` is not used.

**Billing.** agent-council leaves authentication and billing to Codex: a ChatGPT
login or an API key, however `codex` would bill at the user's terminal. The
entry's provider only labels the agent; Codex uses the `model_provider` its
config names.

### OpenCode

**Invocation.** One `opencode run` process per agent, the prompt on stdin,
started from an argv array (§9), with variables set by `OpenCodeHarness.env`:

```text
opencode run --format json --agent build --model PROVIDER/MODEL
OPENCODE_DB=<scratch>/opencode.db
OPENCODE_CONFIG_CONTENT={"instructions":["<scaffold.md>"],
                         "permission":{"edit":"deny"},
                         "agent":{"build":{"permission":{"edit":"deny",
                                                         "external_directory":{"<scratch>/*":"allow"}}},
                                  "title":{"disable":true}},
                         "snapshot":false,"experimental":{"continue_loop_on_deny":true}}
```

`OPENCODE_CONFIG_CONTENT` is merged over the user's and the project's config (a
user's own value for it is replaced). What each setting is for (checked with
opencode 1.19.6):

- `instructions`: the shipped scaffolding template
  (`lib/agent_council/templates/scaffold.md`), since OpenCode has no option
  that appends to the system prompt (canary-verified with opencode 1.19.6).
- `permission.edit: deny`, globally and for `build`: withholds the file-editing
  tools by default, as the other harnesses withhold theirs (repeated for `build`
  because a per-agent permission comes after the global one). It is a default,
  not a guarantee: a user's or project's config can allow editing again, for
  `build` or a subagent it defines, and `bash` can write files anyway (checked:
  the model fell back to it). That is the same position as Codex, whose editing
  tool can't be withheld at all; see `REVIEW_NOTES.md`.
- `--agent build` pins the agent whatever `default_agent` a config names.
- `external_directory` allowed for the scratch dir, on `build`: OpenCode's
  default asks for files outside the project, which `opencode run` refuses, so
  `$TMPDIR` would be unusable with OpenCode's own tools. Per agent, since a
  global map would replace a user's scalar `external_directory` value.
- `experimental.continue_loop_on_deny`: `opencode run` refuses every `ask` (no
  `--auto` is passed, as `codex exec` refuses approvals), and by default a
  refusal ends the session, leaving the model's lead-in as the report. With
  this, the agent sees the refusal and goes on.
- `agent.title.disable`: the title agent's request isn't in the stream, so its
  usage wouldn't be counted.
- `snapshot: false`: snapshots (for undo) copy the project's files, untracked
  ones included, into OpenCode's data dir, kept after the run.
- `OPENCODE_DB` in the scratch dir: the session is deleted with the scratch dir
  when the agent finishes, so it isn't kept (pi, OhMyPi, Claude Code, Codex, and
  Muse Code save none either; Antigravity, Copilot, and Cursor Agent are the
  exceptions), and concurrent agents don't share one SQLite database. opencode
  1.2.4 ignored it.

**Context.** OpenCode behaves as in an interactive session started in the
analyzed repository: the user's config and plugins apply, and so do the
project's `AGENTS.md` files and `opencode.json`, with no trust step. If the
project has a `.opencode` directory, OpenCode writes a `.gitignore` there. An
inherited `OPENCODE_PERMISSION` is left alone.

**Billing.** agent-council leaves authentication and billing to OpenCode: an
agent uses the credentials `opencode auth login` saved. Unlike Claude Code's and
Codex's, the entry's provider is passed, as the `provider/` part of `--model`.

**Subagents.** The `task` tool's subagents run, but their usage isn't in the
parent's stream, so it isn't counted.

### Antigravity

**Invocation.** One `agy` process per agent, started from an argv array (§9),
with the prompt wrapped as one NDJSON user message on stdin
(`AntigravityHarness.stdin_data`):

```text
agy --input-format stream-json --output-format stream-json --disable-slash-commands \
    --model MODEL --settings '{"permissions":{"deny":["write_file(*)","execute_url(*)","download_url(*)"]}}'
```

- `--input-format stream-json` is used instead of `-p`: `agy -p` takes its
  prompt as a string argv value rather than reading stdin, whereas
  `--input-format stream-json` reads one NDJSON user message per line from stdin
  and exits cleanly on EOF (checked with `agy` 1.5.22).
- `--disable-slash-commands` disables slash command and prompt-level skill
  expansion in print mode.
- `agy` has no system-prompt flag or settings key, so
  `AntigravityHarness.stdin_data` prepends `Harnesses.scaffold_text` to the user
  message (as `CopilotHarness` and `CursorHarness` also do, rather than
  appending to the system prompt).
- `--settings` merges `permissions` over
  `~/.gemini/antigravity-cli/settings.json` for the session without saving it
  (checked with `agy` 1.5.22: `agy` started cleanly with all three deny rules,
  `write_file(*)` blocked `write_file` and `edit_file`, and user
  `permissions.allow` rules for MCP remained active; whether user
  `permissions.deny` rules also merge and whether every write-ish, browser, or
  download tool maps to these actions are not exhaustively verified).
  `agent-council` does not pass `--sandbox` or `--mode`, so shell commands stay
  governed by the user's `agy` settings (`$TMPDIR` is writable from the shell,
  while file tools are read-only because `write_file(*)` is denied).
- **Sessions persist on disk.** `agy` 1.5.22 has no `--no-session` or
  `--ephemeral` flag, so each agent saves a conversation database under
  `~/.gemini/antigravity-cli/conversations/` (`agy conversations clean` removes
  old ones).

**Context.** Antigravity behaves as in an interactive session started in the
analyzed repository: workspace rules (`AGENTS.md`, `GEMINI.md`,
`.agents/rules/`), hooks (`.agents/hooks.json`), skills (prompt-level skill
expansion is disabled by `--disable-slash-commands`), plugins, and MCP servers
load subject to `agy`'s workspace trust rules.

**Billing.** agent-council leaves authentication and billing to `agy`: an agent
uses whatever account or provider `agy` would at the user's terminal (Google AI
subscription, Gemini API key when `modelProvider: "gemini"`, or Vertex AI). The
entry's provider only labels the agent.

**Subagents.** Subagent tools cannot be disabled via CLI flags; as with
OpenCode, their token usage may not appear in the parent's `result.usage`.

### OhMyPi

**Invocation.** One `omp` process per agent, started from an argv array (§9),
with the prompt on stdin:

```text
omp -p --mode json --allow-home --no-session --no-title --no-lsp --no-pty \
    --tools read,grep,glob,bash --model PROVIDER/MODEL --append-system-prompt <scaffold.md>
```

- `--tools` requests only `read`, `grep`, `glob`, and `bash` from `omp`'s
  built-ins, withholding all other built-ins unless auto-added by enabled `omp`
  settings (such as write-capable memory or `autolearn` skill tools, `astGrep`,
  or experimental context management — all off by default). Extension, custom,
  and MCP tools also remain governed by `omp` config (`--no-tools` is not passed
  because it would drop MCP). If `omp` config disables `bash.enabled`,
  `grep.enabled`, or `glob.enabled`, `omp` exits 2.
- `--allow-home` keeps `omp` in the current directory if run from `$HOME`
  (otherwise `omp` auto-switches to a temp directory).
- `--no-session` keeps runs ephemeral; `--no-title` disables auto-title
  generation; `--no-lsp` avoids language-server contention across parallel
  agents; `--no-pty` runs `bash` non-interactively.
- `--model PROVIDER/MODEL` avoids both `omp`'s legacy `--provider` flag and
  bare-name fuzzy matching.
- `--append-system-prompt` appends the shared read-only scaffolding from
  `lib/agent_council/templates/scaffold.md` (canary-verified with `omp`
  19.4.4); in `omp`, passing this flag replaces any discovered user/project
  `APPEND_SYSTEM.md` file rather than concatenating with it.
- `agent-council` passes neither `--approval-mode` nor `--auto-approve`, so tool
  approvals and shell restrictions follow `omp`'s effective config
  (`~/.omp/agent/config.yml` merged with any project-layer `.omp/config.yml`,
  `.omp/settings.json`, or `.claude/settings.json`, with no trust prompt):
  `tools.approvalMode` defaults to `yolo`, where `bash` and MCP calls run
  without prompting; calls that require approval (`always-ask`, per-tool
  `tools.approval` `prompt` rules, `bash.patterns` `prompt` rules,
  `tools.restrictedFolders`, or provider safety checks) fail closed in `-p` mode
  and `omp` continues the turn (checked with `omp` 19.1.1; explicit `deny` rules
  are ordinary tool errors, not interactive-UI refusals).

**Context.** OhMyPi otherwise behaves as in an interactive session started in
the analyzed repository: the user's and project's config, rules, skills,
extensions, hooks, and MCP servers load as they would at the terminal (with no
trust prompt—so project settings can override approval rules—and with
`--append-system-prompt` replacing any discovered `APPEND_SYSTEM.md`).

**Billing.** agent-council leaves authentication and billing to `omp`: an agent
uses whatever credentials `omp` has (`omp login` or provider API key environment
variables).

### GitHub Copilot

**Invocation.** One `copilot` process per agent, started from an argv array
(§9), with the shared read-only scaffolding prepended to the prompt piped on
stdin (`CopilotHarness.stdin_data`):

```text
copilot --output-format json --no-auto-update --no-color --no-ask-user \
        --no-remote-export --allow-tool=shell --deny-tool=write --model MODEL
```

- `copilot` reads the prompt from piped stdin when `-p` is omitted (`-p`
  requires an inline text argument rather than reading stdin).
- `copilot` has no `--append-system-prompt` flag (and
  `COPILOT_CUSTOM_INSTRUCTIONS_DIRS` did not load a scratch `AGENTS.md` in live
  testing with 1.0.67), so `CopilotHarness.stdin_data` prepends
  `Harnesses.scaffold_text` to the user prompt, as `AntigravityHarness` does.
- `--allow-tool=shell` pre-approves shell commands for read-only investigation
  (matching `ClaudeCodeHarness`'s `Bash` allowlist), while `--deny-tool=write`
  withholds built-in file-creating and file-editing tools (such as
  `apply_patch`, `create`, and `edit`) and takes precedence over allow rules,
  even `COPILOT_ALLOW_ALL=true`. No `--allow-all` or `--allow-all-tools` is
  passed: MCP tools and URL fetches stay governed by `copilot`'s defaults and
  the user's config, and any refused tool call is surfaced in `warnings`.
- `--no-auto-update` avoids background self-updates across parallel agents;
  `--no-color` disables ANSI escapes; `--no-ask-user` disables the interactive
  `ask_user` tool; `--no-remote-export` prevents exporting local analysis
  sessions to GitHub web/mobile.
- **Sessions persist on disk.** Like `agy`, `copilot` 1.0.67 has no
  `--no-session` or `--ephemeral` flag, so runs save session state under
  `~/.copilot/session-state/`.

**Context.** Copilot otherwise behaves as in an interactive session started in
the analyzed repository: repository custom instructions, skills, plugins, hooks,
and built-in/user MCP servers load per `copilot`'s own config.

**Billing.** agent-council leaves authentication and billing to `copilot`: an
agent uses whatever GitHub Copilot subscription, enterprise host, or BYOK
provider (`COPILOT_PROVIDER_BASE_URL`) `copilot` would at the user's terminal.
The entry's provider only labels the agent.

### Cursor Agent

**Invocation.** One `agent` process per agent, the prompt on stdin, started from
an argv array (§9):

```text
agent -p --output-format stream-json --mode ask --model MODEL
```

- `agent` reads the prompt from piped stdin when no positional prompt argument
  is given.
- `agent` has no `--append-system-prompt` flag, so `CursorHarness.stdin_data`
  prepends `Harnesses.scaffold_text` to the user prompt, as `AntigravityHarness`
  and `CopilotHarness` do.
- `--mode ask` puts the model in Cursor's read-only Q&A mode (reinforcing the
  shared scaffolding) and rejects unapproved shell calls in `-p` mode unless
  allowed by the user's Cursor CLI config (`~/.cursor/cli-config.json` or
  `.cursor/cli.json`). Checked with `agent` `2026.10.22-27dcf5f`: `--mode ask`
  is instructional rather than a hard runtime block on `editToolCall` in `-p`
  mode (users who want hard write denial can add `"Write(*)"` to
  `permissions.deny` in their Cursor config).
- Neither `--trust`, `-f`/`--force`/`--yolo`, `--approve-mcps`, nor `--sandbox`
  is passed: untrusted directories fail closed immediately
  (`⚠ Workspace Trust Required`) until the user runs `agent` interactively once
  in the repository or a parent folder, and shell, MCP, and sandbox rules stay
  governed by Cursor's config. Any refused tool call is surfaced in `warnings`.
- **Sessions persist on disk.** Like `agy` and `copilot`, `agent` has no
  `--no-session` or `--ephemeral` flag, so runs persist chat sessions under
  `~/.cursor/`.

**Context.** Once the workspace is trusted, Cursor Agent behaves as in an
interactive session started in the analyzed repository: `.cursor/` rules, hooks,
plugins, and configured MCP servers load per Cursor's config.

**Billing.** agent-council leaves authentication and billing to `agent`: an
agent uses whatever Cursor account (`agent login` or `CURSOR_API_KEY`) `agent`
would at the user's terminal. The entry's provider only labels the agent.

### Meta Muse Code

**Invocation.** One `muse` process per agent, started from an argv array (§9),
with the scaffolded prompt written to a temporary file in the agent's scratch
directory and passed via `--prompt-file` (`MuseHarness.prompt_argv`):

```text
muse exec --json --no-session-log --disable-request-user-input \
          --disable-reminders --model MODEL --prompt-file <scratch>/agent-council-prompt.md
```

- `muse exec` does not read prompts from stdin (it reserves stdin for
  `--api-key-stdin` and exits 2 with `missing prompt` if neither a prompt
  argument nor `--prompt-file` is given), so `MuseHarness.prompt_argv` writes
  `Harnesses.scaffold_text` plus the prompt to a scratch file (removed with the
  scratch directory when the agent finishes) and `stdin_data` returns `""`.
- `--no-session-log` keeps runs ephemeral (no session event logs persisted to
  disk); `--disable-request-user-input` withholds interactive user-input
  prompts; `--disable-reminders` disables reminder child agents (whose tokens
  would be omitted from `run.usage`). `MuseHarness.env` sets
  `MUSE_NO_AUTO_UPDATE=1`, so the `muse` launcher doesn't update itself and its
  binary in the background mid-council. `--disable-write` is not passed because
  with `muse` `1.4.28` it causes Meta's backend to reject the `muse-ember-1.0`
  and `muse-ember-1.1` models (`does not exist or you lack access`); both run
  without it, and `muse-spark-1.2`, `muse-spark-1.3`, and `muse-wonder-1.0` run
  with it (checked December 2026).
- Neither `--trust-workspace` nor
  `--disable-approval`/`--disable-sandbox`/`--yolo` is passed: workspace trust,
  approval policy, approval judge, and OS sandboxing follow the user's Muse Code
  configuration and defaults, as do web tools and contributor mode (neither
  `--disable-web-tools` nor `--contributor-mode` is passed). Any refused tool
  call (`task.lifecycle.rejected` for `tool.*` tasks), and any tool call that
  never ran because its environment was broken, is surfaced in `warnings` (§13),
  with the tool's name and `muse`'s reason. A refused call's command can't be
  shown: the `--json` stream doesn't include it (checked with `muse` `1.4.28`).

**Context.** Untrusted workspaces skip project `AGENTS.md` and `.mcp.json`; once
trusted interactively via `muse`, project rules, skills, hooks, and `.mcp.json`
load per Muse Code's config.

**Billing.** agent-council leaves authentication and billing to `muse`: an agent
uses whatever credentials (`muse login`, `META_API_KEY`, or
`~/.config/muse/auth.json`) `muse` would at the user's terminal. The entry's
provider only labels the agent.

### MCP servers load, in every harness

Agents get the MCP servers the user has configured for their harness, as an
interactive session would: pi's (`~/.pi/agent/mcp.json`, a trusted project's,
and extensions'), Claude Code's (the user's, plugins', and the project's
approved ones), Codex's (`config.toml`, plugins, the apps connectors, and a
trusted project's), OpenCode's (the user's config, plugins', and the project's
`opencode.json`), Antigravity's (`~/.gemini/config/mcp_config.json` and
`<workspace>/.agents/mcp_config.json`), OhMyPi's (its configured `mcp.json`
files), Copilot's (built-in `github-mcp-server` and
`~/.copilot/mcp-config.json`), Cursor Agent's (user and trusted-workspace MCP
servers), and Meta Muse Code's (user and trusted-workspace `.mcp.json` servers).
agent-council passes no MCP option. Leaving them out would make agents worse at
the user's own work (a coverage server, an issue tracker, internal docs), which
matters more here than isolation (§11's premise).

The cost is risk, which [CAUTIONS.md](CAUTIONS.md) and the README's Safety
section state prominently. A server that writes (posting to chat, commenting on
an issue, changing a ticket) is available to every agent, held back only by the
scaffolding's read-only instructions, and a council would do it once per agent;
and each agent starts every server it loads, so a server that acts merely by
starting acts once per agent. The user's remedy is their own config (remove or
disable the server), or an environment without it.

How each harness exposes the tools (checked with pi 1.5.2, Claude Code 2.1.329,
codex-cli 0.167.0, opencode 1.19.6, and agy 1.5.22, calling a `version` tool on
a local stdio server; OhMyPi's MCP exposure is based on `omp` 19.1.1's
CLI/config model and not yet checked against a live stdio server):

- **pi** exposes MCP tools through its `codemode` tool by default, so `codemode`
  is in the `--tools` allowlist (checked: without it, agents had no MCP access).
  A server with direct exposure has its tools activated only if `--tools` names
  them, so `mcp__*` is listed too (checked: without it, a direct server's tool
  was unavailable). A server with deferred exposure has its tools loaded by
  `tool_search`, so that is listed as well; it loads only MCP tools (checked:
  `tool_search` for `write` and `edit` found nothing). Since naming an `mcp__`
  entry makes `--tools` filter MCP tools by name, pi's resource tools
  (`list_mcp_resources`, `list_mcp_resource_templates`, `read_mcp_resource`) are
  listed too. A `codemode` script can call only the allowlisted tools and MCP
  tools (checked: its `tools` object had them and the resource tools, and no
  `write`), plus pi's `models` API (`models.classify`, `models.generateImages`),
  which calls models itself; pi reports that usage on the `codemode` tool
  result, so `PiHarness.usage` counts tool results' usage along with assistant
  messages'. `tool_search` is listed for deferred exposure but also finds
  codemode-exposed tools, which `codemode` reaches anyway. Listing `codemode`
  activates it even when the user's pi settings set `autoEnableCodemode` to
  false; agents can't otherwise reach MCP tools with the default exposure. pi
  doesn't ask before a tool runs, so pi agents can call any MCP tool they get. A
  failed MCP call reaches a pi agent as a tool result marked `isError`, which
  the agent can read; agent-council doesn't warn of it (`PiHarness.warnings`
  returns none), unlike Claude Code's, Codex's, and OpenCode's refused calls,
  since a pi failure is an ordinary tool error, not a refusal, and pi reports a
  server that fails to start only in its interactive UI. Unlisted extension
  tools stay out of reach even with `codemode` and `tool_search`: pi drops tools
  the allowlist doesn't match before registering them, and both reach only
  registered tools (pi 1.5.2's `_refreshToolRegistry`, `_getCallableTools`).
- **Claude Code** loads the servers, but `-p` can't ask permission, so an MCP
  call goes through only if a permission rule allows it (e.g. `mcp__server` in
  `permissions.allow`); otherwise it is refused and lands in
  `permission_denials`, which `ClaudeCodeHarness.warnings` reports. MCP tools
  are not added to `--allowedTools`: that would give agents more than an
  interactive session has without the user's approval.
- **Codex** loads the servers, but `codex exec` never asks for approval, so an
  MCP call goes through only if the user's config approves the tool in advance
  (`default_tools_approval_mode = "approve"` on a server, or
  `approval_mode = "approve"` on one of its tools); otherwise the
  `mcp_tool_call` item fails with "MCP tool call requires approval, but approval
  policy is never", which `CodexHarness.warnings` reports.

- **OpenCode** loads the servers, and MCP tools need no permission by default,
  so an agent can call them unless the user's permissions set them to `ask`
  (then refused, with a warning) or `deny` (checked with opencode 1.19.6).
- **Antigravity** loads the servers, and MCP tools default to `ask`, so in
  headless mode an MCP call goes through only if a `permissions.allow` rule
  covers it (e.g. `mcp(server/*)`); otherwise it is soft-denied and reported in
  `result.denied_actions`, which `AntigravityHarness.warnings` surfaces (checked
  with `agy` 1.5.22).
- **OhMyPi** registers MCP servers on a separate axis from `--tools`, so
  `--tools read,grep,glob,bash` leaves configured MCP tools available according
  to the user's `tools.approvalMode` and `tools.approval` settings; calls
  refused for want of interactive approval in `-p` mode are reported by
  `OmpHarness.warnings`.
- **GitHub Copilot** loads built-in (`github-mcp-server`) and user-configured
  (`~/.copilot/mcp-config.json`) MCP servers according to `copilot`'s config;
  because `CopilotHarness` passes neither `--allow-all` nor `--allow-all-tools`,
  MCP calls requiring interactive approval are refused and surfaced by
  `CopilotHarness.warnings`.
- **Cursor Agent** loads user and trusted-workspace MCP servers according to
  Cursor's config; because `CursorHarness` does not pass `--approve-mcps` or
  `--force`, unapproved MCP servers are not auto-approved in `-p` mode (any
  refused MCP tool calls emitted as `rejected` or `permissionDenied` are
  surfaced by `CursorHarness.warnings`; live MCP refusal streams have not yet
  been observed).
- **Meta Muse Code** loads user MCP servers and, when the workspace is trusted,
  project `.mcp.json` servers according to Muse's config; because `MuseHarness`
  passes neither `--trust-workspace` nor `--disable-approval`/`--yolo`,
  untrusted workspaces skip `.mcp.json` and any refused tool calls
  (`task.lifecycle.rejected` for `tool.*` tasks) are surfaced by
  `MuseHarness.warnings`, as are tool calls whose environment was broken (§13).

0.2.0 and the Codex harness's first version turned MCP off instead (pi's
`--no-mcp`, Claude Code's `--strict-mcp-config`, and for Codex a per-server
`enabled=false` table built from `codex mcp list`, plus `--disable apps`). That
was reversed: it crippled agents relative to the user's setup, and Codex's
version was fragile (a plugin's server in the listing made the override fail
with "invalid transport", failing every agent). `pi-models` still passes
`--no-mcp`, since it only lists models and runs no agent.

---

## 12. Report Files

The models don't write their own report files.

The harness returns the final response to the Ruby process, which writes that
text (minus any leading top-level heading), under front matter and a metadata
table, to a deterministic, self-describing filename (see below).

Each run gets its own directory, a day bucket, and an `hh-mm-ss` time, created
atomically with a `-2`, `-3`, ... suffix if that name is already taken, and
printed when the run starts, so an in-progress or interrupted run is easy to
find. [The README's "What you get" section](README.md#what-you-get) specifies
the layout, filenames, query slug, and front matter; the decisions behind them
are:

- **Inputs are copied into the run dir** (the prompt, config, and
  `analyst_format.md`, each under its own file name), so an analyst's inputs are
  recoverable later. The prompt and config cannot use the reserved run-dir
  names `reviews`, `run.json`, or `commands.json` (matched case-insensitively).
  The orchestrator is versioned in git and deliberately not copied; the harness
  and agent-council versions, the scaffolding file contents, and the
  consolidation template are not copied into the run dir (though
  `commands.json` records `SCAFFOLD_PATH` in `argv`/`env` for the file-based
  harnesses, and Codex's inline `developer_instructions`).
- **Only analysts' reports go in `reviews/`.** The consolidator's reports
  (normally a findings and a meta file) and the input copies sit at the run dir
  root.
- **Filenames are self-describing.** They carry the full timestamp, query slug,
  agent index (`consolidated` for the consolidator), harness, provider, and
  model, so a report still says what it is when copied out of the tree. The
  agent index keeps names unique when a provider/model is configured more than
  once (e.g. to get several independent analyses from one model) and sits before
  the harness, so filenames sort in agent order with more than one harness.
  Provider and model are sanitized like the slug but keep their case.
- **Metadata is YAML front matter written by the orchestrator**, never by the
  model: it gives tools structured provenance, stays readable in the terminal,
  and is how reports are identified, so nothing parses filenames (a
  consolidation's findings file, meant to be pasted elsewhere, has identifying
  lines in place of front matter instead). Timestamps are unquoted ISO 8601, so
  they parse directly as `Time` objects. Beyond the `provider` and `model` every
  report needs to be recognized, `--consolidate` needs the analysts'
  `prompt_file`, `config_file`, `run_stamp`, and `query`, and their
  `agent_index` to tell which configured agents have no report.
- **Measurements go in `run.json`, not front matter.** Front matter identifies a
  document; an agent's duration and token usage are data about the agent, wanted
  for analysis across many runs, and most tools can't read front matter without
  tripping over the Markdown after it. So they go in one JSON file per run dir,
  readable by any language's standard library or `jq`; the byline table still
  shows a report's own duration and usage to its readers.
- **Constructed harness launch commands go in `commands.json`.** Each run dir
  gets a `commands.json` mirroring `run.json`'s `analysts` and `consolidations`
  arrays, recording each invocation's constructed `argv` (bare executable in
  `argv[0]`, not resolved `PATH`) and harness-added `env` overrides from
  `agent_env` (never inherited `ENV`, which holds API keys; `Harness.env` must
  never include secrets). Keeping it separate from `run.json` keeps `run.json`
  compact while letting scripts inspect flags (such as future thinking levels)
  and harness env settings across runs. `main` writes an initial empty file
  when creating `run_dir`, and workers push `[:command, entry]` events to
  `WorkerPool` right after building `argv` and `env` and before spawning, so
  the main thread updates `commands.json` atomically as agents launch (with
  `analysts` sorted by `agent_index`), drains queued command events on Ctrl-C,
  and cleans up temp files in `atomic_write`'s `ensure`. Consolidation entries
  share `run_consolidation`'s exact `consolidated_at` timestamp; pre-spawn
  consolidation failures record `argv: null`, `env: null`, and `error` so
  `consolidations` stays 1-to-1 aligned with `run.json`. On `--consolidate`,
  `read_commands_file` checks the file up front, appending (preserving unknown
  top-level keys) only when valid and warning without creating or touching a
  missing, unreadable, or malformed file; like `run.json`, concurrent
  `--consolidate` runs share a read-modify-write lost-update race. Recorded
  paths are verbatim (so `SCAFFOLD_PATH` can include `$HOME`, and ephemeral
  scratch paths are deleted when each agent exits), Codex still embeds its
  ~1.6 KB TOML-escaped scaffold inline, and stdin/prompt-file harnesses
  (`agy`, `copilot`, `cursor`, `muse`) cannot be replayed from `argv` alone.

The optional consolidator (a top-level `consolidator:` entry in the
config, with a harness, provider, and model like an agent's; §5) runs
after all agents finish, as one more agent, under its own entry's harness,
with the tools and scaffolding an analyst gets under that harness. Its
prompt is `lib/agent_council/templates/consolidate_prompt.md` followed
by the original prompt, every analyst report labeled with its source,
and the agents without a report, each with its source label, failure
reason, and warnings (with `--consolidate`, as `run.json` records them,
else a note that the reason wasn't recorded). A consolidation failure is
reported but does not change a normal run's exit status
(`--consolidate`'s exit status is the consolidation's).

**The consolidated report is split into two files.** The consolidator is asked
to write its findings, then a line containing only `=== META ===`, then the
sections that describe the consultation (`Agent Consultants`,
`Agent performance`), and the orchestrator splits the report at that line. The
findings file has no front matter or orchestration tables (the consolidator's
own findings may still contain tables), so it can be pasted into an AI chat
without spending tokens on the rest; it carries a legend of agent number,
harness, provider, and model, since the findings cite agents by number. The rest
goes to a meta file. A marker line was chosen over parsing headings, which
depended on the model's exact section names and on code fences, and over a JSON
or YAML wrapper, where one unescaped quote or bad indent in thousands of tokens
of Markdown would lose the whole report. If the marker is missing, repeated,
inside a code fence, or not followed by the `Agent Consultants` heading (which
makes a quoted one unlikely to be taken for the real one), or if the report no
longer starts with the header written to it, the report is left unsplit, with a
warning that says why, rather than guessed at, and so it is if a split file
can't be written; the original single file is not kept after a successful split,
to avoid duplicate text. The findings file has no front matter, so it opens with
a few lines identifying its run instead (including `- Recommended next prompt:`
with the extracted file's name or `[none]`), and `run.json` records the meta
file, which has the front matter, next to it. When a custom follow-up review
prompt is warranted, the consolidator appends an optional `=== NEXT PROMPT ===`
marker after `Agent performance`; the splitter strips it from the meta file,
stages it and renames it into place only after the meta file succeeds (so a
failed split never clobbers a pre-existing prompt file), writes it to
`recommended-next-prompt.md` in the run dir, prints its path on the console,
and records `recommended_next_prompt` in `run.json`. The prompt file reflects
the latest split consolidation (overwritten when a later split `--consolidate`
extracts a prompt, or removed when it has no `=== NEXT PROMPT ===` marker; a
malformed marker or unsplit report leaves any existing prompt file intact); if
the name matches a protected run file (the prompt or config copy,
`analyst_format.md`, or `run.json`, matched case-insensitively), the splitter
falls back to `recommended-next-prompt-2.md` (`-3.md`, ...). A malformed
`=== NEXT PROMPT ===` section (repeated, indented too far, fenced, before
`=== META ===`, not in the `Agent performance` section (e.g. another `#`/`##`
heading intervenes), or missing text) warns without aborting the
findings/meta split. When the closing
`## Recommended further review: <VERDICT>` heading is `SINGLE-AGENT REVIEW` or
`FULL AGENT COUNCIL REVIEW`, the splitter also appends a fenced
`Proposed command:` block to `*_findings.md` and prints the command on the
console, using the extracted prompt's path (or falling back to the original
prompt path) with `"$AGENT_COUNCIL_SINGLE_CONFIG"` for single-agent reviews or
the run's explicit config (omitted when using the default config) for full
council reviews. The consolidator's report is
first written under the meta file's name, which, being created exclusively,
keeps the configuration taken against a concurrent consolidation, and then
rewritten in place; a report that can't be split is renamed to the unsuffixed
name, which releases the meta name, so that guard covers split reports only.
Each report's source label in the consolidator's prompt includes its harness,
so findings can be attributed to harness, provider, and model.

The orchestrator already knows model identity, so analysts aren't asked to
report it; the consolidator gets each report's source label from the
orchestrator.

---

## 13. Harness Output Parsing

Each harness reads its own event stream and decides what counts as a failure;
the orchestrator reports a failure, and saves nothing for it, whichever harness
found it.

### Pi

agent-council reads pi's JSONL event stream (`--mode json`) rather than scraping
human-oriented terminal output. Pi documents `message_end` as the authoritative
final message of a turn, so the final response is the text of the last assistant
`message_end` event that has text (a trailing text-less message doesn't hide an
earlier report). Pi exits 0 even when the provider rejects the request, so a
non-blank `errorMessage`, or a `stopReason` of `length`, `aborted`, or `error`
(output cut off, cancelled, or failed without an `errorMessage`), counts as a
failure. Only the last assistant message and the one that would be saved are
checked, so an error in a turn that a later turn recovered from is not a
failure. Failures are reported, not saved as reports.

Parsing extracts only that; there is no generic Pi protocol library.

The parser and the pi CLI invocation for agents live in
`AgentCouncil::Harnesses::PiHarness`
(`lib/agent_council/harnesses/pi_harness.rb`), the single home of pi-specific
behavior for agents (the separate `pi-models` helper also talks to pi); see §4
for how the orchestration finds it.

### Claude Code

agent-council reads Claude Code's `stream-json` output. The stream's final
`result` event carries everything needed, so parsing is simpler than pi's:

- the report is its `result` text;
- the agent failed if there is no `result` event, `is_error` is true, or the
  text is blank. Every failure observed (not logged in, an unknown model, output
  over the token limit, the turn limit) exited 1 with `is_error` true, but
  `subtype` was `success` for all but the turn limit (`error_max_turns`), and a
  cut-off output reported no `max_tokens` stop reason, so neither is checked;
- the failure's reason is the `result` event's `errors`, if any (e.g. "Reached
  maximum number of turns (1)", with an empty `result`), otherwise its `result`
  text (e.g. "Not logged in · Please run /login"). Stderr was empty in all but
  one case, so unlike pi's, a nonzero exit is explained from the stream, with
  stderr only as a fallback;
- usage is read from the `result` event alone, which totals the agent's whole
  session; the per-message `assistant` events carry partial snapshots that
  undercount output (in one recorded case, 16 output tokens where the `result`
  event gave 184). So an agent that ends without a `result` event, as when its
  `claude` is killed, reports no usage rather than a misleading partial count,
  unlike a pi agent, whose completed messages each report their full usage. It
  maps `input_tokens`, `output_tokens`, `cache_read_input_tokens`, and
  `cache_creation_input_tokens` to `input`, `output`, `cache_read`, and
  `cache_write` (as with pi, `input` excludes cache reads and writes), and
  `total_cost_usd` to `cost`.

So `exit_detail`, which explains a nonzero exit, reads the stream first for
Claude Code (and Codex, OpenCode, Antigravity, OhMyPi, Copilot, Cursor Agent,
and Meta Muse Code, below) and stderr for pi. The parser and the invocation live
in `AgentCouncil::Harnesses::ClaudeCodeHarness`
(`lib/agent_council/harnesses/claude_code_harness.rb`). The specs read streams
recorded from real `claude` invocations (`spec/fixtures/claude_code/`), trimmed
to a few event types and fields, with local paths, tool call IDs, and commit
hashes replaced by placeholders; the spec's header says how each was recorded.

Not yet observed for Claude Code: an agent that hits a usage limit, and one
billed to an API key.

### Codex

agent-council reads `codex exec --json`'s event stream:

- the report is the text of the last `agent_message` item with text, in a turn
  that ended in `turn.completed` (earlier agent messages narrate tool use; a
  trailing blank one, not observed, would not hide the report, as for pi);
- the agent failed if there is no `turn.completed` or `turn.failed` event, the
  turn ended in `turn.failed`, or the completed turn has no message text. An
  unsupported model exited 1 with `turn.failed` whose `error.message` gave the
  reason, and an empty stderr; so, as for Claude Code, a nonzero exit is
  explained from the stream (`turn.failed`, else the last top-level `error`
  event), with stderr as a fallback;
- `error` items that don't fail the turn (e.g. "Model metadata for `x` not
  found") become one warning listing at most five distinct messages, each cut to
  200 characters, and failed `mcp_tool_call` items (e.g. a call refused for want
  of approval, §11) another, listing at most five distinct
  `server.tool (reason)` entries (just `tool` when the server is missing,
  `unknown tool` when the tool is), cut the same way;
- usage comes from `turn.completed`. Codex's `input_tokens` counts all input, as
  OpenAI's API does, so `cached_input_tokens` and `cache_write_input_tokens` are
  subtracted from it for `input` (as with pi, `input` excludes cache reads and
  writes); reasoning tokens are part of `output_tokens`. Codex prices nothing,
  so there is no `cost`, and a run's total cost (`total_usage`'s `cost`) is
  omitted when a Codex agent reported usage (an agent with no usage, e.g. one
  that failed, is left out of the total); the console summary then gives the
  other analysts' estimated cost, and `run.json`'s `known_cost` and
  `known_cost_runs` that of every entry with one. A ChatGPT login always
  reported 0 cache writes, so the subtraction of writes is untested against real
  output.

The parser and the invocation live in `AgentCouncil::Harnesses::CodexHarness`
(`lib/agent_council/harnesses/codex_harness.rb`). The specs read streams
recorded from real `codex` invocations (`spec/fixtures/codex/`), with the thread
ID zeroed and command items replaced by placeholders.

Not yet observed for Codex: an agent that hits a usage limit, and one billed to
an API key.

### OpenCode

agent-council reads `opencode run --format json`'s event stream, one event per
line (`step_start`, `tool_use`, `text`, `step_finish`, and `error`), each with a
`part` (or, for `error`, an `error`):

- the report is the text of the last assistant message with text: its nonblank
  `text` parts, grouped by `messageID` and joined, skipping those OpenCode marks
  `synthetic` or `ignored`;
- the agent failed if there is an `error` event (opencode 1.2.4 exited 0 after
  one, so the event decides, not the exit status); if the last `step_finish`, or
  the report message's, has a `reason` of `length`, `content-filter`, or `error`
  (cut off or failed; other reasons, `unknown` included, are accepted); if the
  last `step_finish` has reason `tool-calls`, meaning the session stopped after
  a tool call; or if there is no text. The reason given is the `error` event's
  `data.message`, else its `name`; a nonzero exit is explained from the stream,
  with stderr as a fallback;
- a tool call OpenCode refused for want of permission (its `tool_use` part's
  `state.error` begins "The user rejected permission") is a warning, one for all
  of them, with their count and tools;
- usage is summed over the `step_finish` parts: `tokens.input` (which excludes
  cached input), `output` plus `reasoning`, `cache.read`, `cache.write`, and
  `cost`, OpenCode's estimate from its model catalog.

The parser and the invocation live in `AgentCouncil::Harnesses::OpenCodeHarness`
(`lib/agent_council/harnesses/opencode_harness.rb`). The specs read streams
recorded from this harness's argv and env (`spec/fixtures/opencode/`), with the
session ID zeroed and tool output replaced by a placeholder.

Not yet observed for OpenCode: an agent that hits a usage limit or a context
overflow, and the stderr of a nonzero exit without an `error` event.

### Antigravity

agent-council reads `agy --output-format stream-json`'s event stream, one JSON
object per line, keyed by `event` (`init`, `step_update`, `result`), with each
payload under a key of the same name:

- the report is the terminal `result` event's `response` when
  `status == "SUCCESS"` and nonblank;
- `assistant_messages` groups `step_update` events with
  `step_type == "agent_response"` by `step_index` and joins their streamed
  `text_delta` fragments;
- the agent failed if there is no `result` event, if `status != "SUCCESS"` (the
  reason is `result.error`, else `finished_reason`), if `finished_reason` is
  `print_timeout`, `interrupted`, `error`, `length`, `content-filter`, or
  `max_tokens`, or if `response` is blank (noting any refused actions); a
  nonzero exit is explained from `result.error` first, then any `AGY_ERROR` line
  on stderr or stdout (extracting `short_error`/`message`/`error` from JSON when
  present), then stderr's first line;
- soft-denied tool calls (actions that required interactive approval in headless
  mode) appear in `result.denied_actions` (`display_name` / `action`), which
  `AntigravityHarness.warnings` reports;
- usage comes from the terminal `result.usage` only: `input_tokens` (which
  excludes cached input), `output_tokens` (which includes `thinking_tokens`),
  `cache_read_tokens`, `cache_write` as `0`, and no `cost` (so `known_cost`
  treats it as unknown, like Codex).

The parser and the invocation live in
`AgentCouncil::Harnesses::AntigravityHarness`
(`lib/agent_council/harnesses/antigravity_harness.rb`). The specs read streams
recorded from `agy` 1.5.22 (`spec/fixtures/antigravity/`), with local paths
replaced by `/repo` and conversation IDs renumbered.

Not yet observed in live `agy` runs: expired/missing auth, quota-exhaustion
responses, live `AGY_ERROR` stderr lines (parsed from the binary's `short_error`
JSON format), and whether user `permissions.deny` rules survive `--settings`
merging.

### OhMyPi

agent-council reads `omp -p --mode json`'s JSONL event stream, which shares
`pi`'s `message_end` schema:

- the report is the text of the last assistant `message_end` event with nonblank
  text (thinking blocks ignored; trailing text-less or whitespace-only messages
  do not hide an earlier report);
- the agent failed if the last assistant message or the saved message carries a
  nonblank `errorMessage` or an unusable `stopReason` (`length`, `aborted`, or
  `error`), or if there is no text; a nonzero exit is explained from a stream
  error first, then the last error-level `notice` event (e.g. a `--max-cost`
  stop), then stderr's first nonblank line (e.g.
  `Model "provider/model" not found`, observed with `omp` 19.1.1);
- a `toolResult` message with `isError: true` whose text starts with an `omp`
  headless approval or provider safety-check refusal (e.g.
  `Tool "bash" requires approval but no interactive UI available`, observed with
  `omp` 19.1.1 under `--approval-mode always-ask`) becomes one warning with the
  count and deduplicated tool names;
- usage is summed over `assistant` and `toolResult` `message_end` events:
  `input`, `output` (which already includes `reasoningTokens`), `cacheRead`,
  `cacheWrite`, and `cost.total`.

The parser and the invocation live in `AgentCouncil::Harnesses::OmpHarness`
(`lib/agent_council/harnesses/omp_harness.rb`). The specs read streams recorded
from `omp` 19.1.1 (`spec/fixtures/omp/`), with session IDs zeroed, local paths
replaced by `/repo`, and reasoning signatures removed.

Not yet observed in live `omp` runs: mid-stream provider/auth errors, quota
exhaustion, output truncation (`stopReason: length`), and whether `omp` stops
child commands on SIGTERM.

### GitHub Copilot

agent-council reads `copilot --output-format json`'s JSONL event stream:

- the report is the text (`data.content`) of the last usable (non-commentary,
  nonblank, without `toolRequests`) top-level `assistant.message` event,
  provided the stream ends with a `result` event whose `exitCode` is `0` (or
  absent) and no top-level `session.error` followed that message (earlier
  `assistant.message` events with `phase: "commentary"` or non-empty
  `toolRequests` narrate tool use, and subagent events carrying `agentId` are
  ignored);
- the agent failed if there is no `result` event, if `result.exitCode` is
  nonzero, if a top-level `session.error` (or `error`) event appeared after the
  last usable `assistant.message`, or if there is no final text; a nonzero exit
  is explained from a terminal `session.error` with an explicit message first,
  then stderr's first nonblank line, then any plain `Error:` line on stdout (as
  emitted for an unavailable `--model` with `copilot` 1.0.67), then a
  message-less terminal `session.error` or `result`-level error;
- tool calls refused by `--deny-tool=write` or for want of interactive approval
  (`tool.execution_complete` with `data.success == false` and
  `data.error.code == "denied"`, joined to `tool.execution_start` by
  `toolCallId` for the tool name and target `command`/`path`/`pattern`/`url`)
  become one warning with the count and deduplicated entries;
- `usage` returns `nil`: `copilot` 1.0.67's JSONL stream reports only
  `premiumRequests` and durations on `result.usage` and `outputTokens` on
  `assistant.message`, with no input or cache token counts and no USD cost.

The parser and the invocation live in `AgentCouncil::Harnesses::CopilotHarness`
(`lib/agent_council/harnesses/copilot_harness.rb`). The specs read sanitized
streams captured from `copilot` 1.0.67 (`spec/fixtures/copilot/`).

Not yet observed in live `copilot` runs: mid-stream `session.error` payloads,
quota/AI-credit exhaustion, and whether `copilot` stops child commands on
SIGTERM.

### Cursor Agent

agent-council reads `agent -p --output-format stream-json --mode ask`'s JSONL
event stream:

- the report is the joined text of all `assistant` events after the last
  `tool_call` event (or non-resumed `retry` event, i.e. without
  `is_resume: true`, joining `content` blocks with `type == "text"`), provided
  the stream ends with a `result` event whose `is_error` is not `true` (falling
  back to `result.result` only when there are no `assistant` events at all).
  Observed with `agent` `2026.10.22-27dcf5f`: `result.result` concatenates every
  `assistant` message (including pre-tool narration) without a separator, so
  reading only the post-tool `assistant` events keeps narration out of the
  report and avoids salvaging narration when the final turn gave no text, while
  joining handles answers split across multiple `assistant` events and skips any
  trailing empty `assistant` event;
- the agent failed if there is no `result` event, if `result.is_error` is
  `true`, or if there is no final message; a nonzero exit is explained from a
  failed `result` event's `errors`/`error`/`result` first, then stderr's first
  nonblank line (covering `Error: Authentication required...`,
  `⚠ Workspace Trust Required`, and `Cannot use this model: ...`), then any
  result-level error;
- refused tool calls (`tool_call` `completed` events whose inner
  `<name>ToolCall.result` has a truthy `rejected` or `permissionDenied`) become
  one warning with the count and deduplicated `tool (target)` entries;
- usage comes from `result.usage`: `inputTokens` (which excludes both
  `cacheReadTokens` and `cacheWriteTokens`), `outputTokens`, `cacheReadTokens`,
  and `cacheWriteTokens`, with no USD `cost` (so `known_cost` treats it as
  unknown, like Codex and Antigravity).

The parser and the invocation live in `AgentCouncil::Harnesses::CursorHarness`
(`lib/agent_council/harnesses/cursor_harness.rb`). The specs read sanitized
streams captured from `agent` `2026.10.22-27dcf5f`
(`spec/fixtures/cursor/success.jsonl` and `denied.jsonl`), plus a synthetic
`error.jsonl` for defensive `is_error: true` handling.

Not yet observed in live `agent` runs: mid-stream `is_error: true` payloads,
live MCP refusal events, quota exhaustion, and whether `agent` stops child
commands on SIGTERM.

### Meta Muse Code

agent-council runs
`muse exec --json --no-session-log --disable-request-user-input --disable-reminders --model MODEL --prompt-file <path>`
(writing `Harnesses.scaffold_text` plus the prompt to a temporary file inside
the agent's scratch directory via `Harness.prompt_argv`, since `muse exec` does
not read prompts from stdin and reserves stdin for `--api-key-stdin`) and reads
its `--json` JSONL event stream:

- the report is the joined text of all `run.output.delta` events after the last
  tool boundary (`tool.result`, or a `task.lifecycle.*` record whose `task_kind`
  is `tool.*`, which in observed streams only `task.lifecycle.proposed`
  carries), provided the top-level run has a `run.terminal.completed` record
  (`payload.terminal == "completed"`), falling back to `payload.text` only when
  no `run.output.delta` event has non-whitespace text. Observed with Muse Code
  `1.4.28`: `run.terminal.completed`'s `payload.text` concatenates every turn's
  `run.output.delta` (including pre-tool narration) without a separator, so
  reading only the post-tool deltas keeps narration out of the report and avoids
  salvaging narration when the final turn gave no text;
- the agent failed if there is no `run.terminal.*` record, if `payload.terminal`
  is not `"completed"`, or if there is no final message; a nonzero exit is
  explained from a non-completed terminal record's `reason` first, then the
  first primary (non-notice, non-secondary) line of stderr, then the first
  secondary stderr line (`muse: login did not complete:`, skipping startup
  notices and warnings like `muse: local session messaging disabled:`,
  `muse: workspace trust:`, and `muse: warning:` that `muse exec` emits on
  startup, and the `received SIGTERM; flushed session logs` line it prints when
  signaled), then the signal named in that line (`muse` 1.4.28 catches SIGTERM
  and exits 143, so the exit status doesn't show it: the reason reads
  `stopped by SIGTERM`), then any terminal-level error;
- refused tool calls (`task.lifecycle.rejected` for `tool.*` tasks, matched to
  `task.lifecycle.proposed`'s `task_kind`) become one warning with the count and
  the distinct tool names, grouped by the first line of `muse`'s `reason`, which
  follows them in parentheses, shortened to 200 characters. Reasons are compared
  before they are shortened. Tools refused with no usable reason are grouped
  too, and listed without one. Up to five groups are listed, with a count of the
  rest;
- tool calls that never ran because their environment was broken
  (`task.lifecycle.failed` for `tool.*` tasks whose `reason` says
  `The execution environment is broken`, matched the same way) become another,
  with the count, the tool names, and the first line of the first failure's
  reason, shortened to 200 characters. The `reason`'s `environment failure`
  prefix isn't matched: `muse` 1.4.28 also has
  `environment failure: terminal process running`, a passing condition. Observed
  with Muse Code `1.4.28` on Ubuntu 26.04, with
  `kernel.apparmor_restrict_unprivileged_userns=1` (the default since 24.04):
  `muse`'s bubblewrap shell sandbox fails to start on every shell call
  (`bwrap: loopback: Failed RTM_NEWADDR: Operation not permitted`), and `muse`
  tells the model that every later command will fail the same way, so the agent
  goes on without a shell. `muse` rejects the system `bwrap` 0.11.1 (no
  `--ro-bind-symlink`) and runs the bubblewrap embedded in its own binary
  (`/proc/self/exe __tbh_internal_bwrap`); AppArmor moves that binary's user
  namespace into the `unprivileged_userns` profile, which denies `net_admin`
  (seen in the kernel audit log), so the loopback setup fails.
  [Muse Code's sandbox](README.md#muse-codes-sandbox) gives users an AppArmor
  profile granting `userns` to `$HOME/.local/bin/muse-bin-*` (the installing
  user's); agent-council itself still leaves the sandbox alone. Other failed
  tasks (a command's own error, say) are ordinary tool results and aren't
  warned about;
- only the top-level run's records count (the run named by the first event
  carrying a `run_stream.id`, plus records without one), so a child run's
  deltas, terminal record, or `run.usage` naming the child's run are not taken
  for the agent's, whatever order they arrive in (every run record seen in live
  streams names its run; a child's record naming none would be taken for the
  agent's); refused tool calls and environment failures are the exception and
  include child runs';
- usage comes from the top-level run's last `run.usage` record's `models` array,
  which leaves out child runs' tokens (`children_included: false`), so an agent
  that delegates to child agents reports less than it used. Counts are read by
  OpenAI Responses API conventions: `input_tokens` includes `cached_tokens` (so
  uncached `input` subtracts `cached_tokens`; live `1.4.28` council runs bear
  this out, their uncached remainder staying positive alongside millions of
  cached tokens), `output_tokens` includes `reasoning_tokens` (live runs bear
  this out: it is always the larger), `cache_write` is 0, and no USD `cost` is
  reported (so `known_cost` treats it as unknown, like Codex, Antigravity, and
  Cursor Agent).

The parser and the invocation live in `AgentCouncil::Harnesses::MuseHarness`
(`lib/agent_council/harnesses/muse_harness.rb`). The specs read sanitized
streams captured from `muse` `1.4.28` against a local mock OpenAI Responses
endpoint (`spec/fixtures/muse/success.jsonl`, `denied.jsonl`, and
`error.jsonl`); streams from live runs against Meta's API have the same records
and fields. `environment_failure.jsonl` is the exception: the proposal and
failure records of a shell call from a live run whose bubblewrap sandbox failed
to start, with IDs and timestamps replaced.

Not yet observed in live runs: MCP refusal events, quota exhaustion, a child
run's own records in a live stream, whether `muse` stops child commands on
SIGTERM, and whether the stream marks an answer cut off at the output-token
limit (`muse` says so only on stderr, which agent-council reads only for an
agent that exited nonzero, so such an answer would be saved as the report).

---

## 14. Output Directory

Reports go into `agent-council-reports/` under the current working
directory — i.e. the repository being analyzed — so the tool can be run
from any project:

```text
agent-council-reports/
```

The name says which tool wrote the directory, since it lands in someone
else's tree. `-o` / `--output-dir` (given directly or in `AGENT_COUNCIL_OPTS`)
replaces only this base directory; everything beneath it is the same. The
README's [Running](README.md#running) section has the rules.

Each run writes a timestamped, day-bucketed run directory (see §12), so
repeated runs accumulate without overwriting; beyond `--consolidate` (§6),
no run management is implemented.

---

## 15. Basic Failure Handling

Failure handling is simple. If a harness invocation fails, agent-council:

- prints a useful error;
- writes no report for it;
- lets the other agents finish.

One failed model doesn't discard successful results from others. The
README's [What you get](README.md#what-you-get) section shows how
failures are reported.

There are no retries of agent-council's own (the harnesses may retry transient
provider failures), error taxonomies, fallback models, semantic report
validation, or separate process/report status systems.

---

## 16. Repository Layout

```text
README.md
CAUTIONS.md
INSTALL.md
USE_CASES.md
DESIGN.md
RUNAWAY_AGENTS.md
RELEASE_NOTES.md
LICENSE.txt
REVIEW_NOTES.md          # settled review findings; not shipped in the gem
CONTRIBUTING.md          # contribution process; not shipped in the gem
RELEASING.md             # release checklist; not shipped in the gem
agent-council.gemspec
exe/                     # executable entry points; each calls a main in lib/
  agent-council
  agent-council-ps       # helper: list running councils, their agents, and their commands
  pi-models              # helper: list models available to pi
lib/
  agent_council.rb       # harness-agnostic orchestration (AgentCouncil)
  agent_council/
    version.rb
    platform.rb          # windows? and the native-Windows abort (WSL is required)
    pi_models.rb         # backs exe/pi-models
    ps.rb                # backs exe/agent-council-ps
    worker_pool.rb       # worker threads, agent processes, and Ctrl-C handling
    progress_printer.rb  # the Started Agents and Finished Agents output
    safe_stdout.rb       # the $stdout that discards output it can't write
    plain_line.rb        # AgentCouncil.plain_line: text made safe to print on one line
    harnesses.rb         # harnesses by name (AgentCouncil::Harnesses)
    harnesses/
      harness.rb         # the base class every harness subclasses (Harness)
      scaffold.rb        # SCAFFOLD_PATH and .scaffold_text for the read-only scaffolding
      pi_harness.rb      # pi-specific behavior (AgentCouncil::Harnesses::PiHarness)
      claude_code_harness.rb  # Claude Code-specific behavior (ClaudeCodeHarness)
      codex_harness.rb   # Codex-specific behavior (CodexHarness)
      opencode_harness.rb  # OpenCode-specific behavior (OpenCodeHarness)
      antigravity_harness.rb  # Antigravity-specific behavior (AntigravityHarness)
      omp_harness.rb     # OhMyPi-specific behavior (OmpHarness)
      copilot_harness.rb # GitHub Copilot-specific behavior (CopilotHarness)
      cursor_harness.rb  # Cursor Agent-specific behavior (CursorHarness)
      muse_harness.rb    # Meta Muse Code-specific behavior (MuseHarness)
    templates/           # runtime data files (resolved via __dir__, shipped in the gem)
      consolidate_prompt.md  # instructions template for the consolidator
      analyst_format.md      # report-format addendum for analysts
      scaffold.md            # shared read-only scaffolding for every agent
spec/                    # RSpec; not shipped in the gem

examples/                # pure, non-runtime samples (prompts/ and configs/ ship in the gem)
  prompts/
    smoke-test-prompt.md
    two-plus-two.md
    state-of-the-code-base-prompt.md
    project-name-prompt.md
    recommend-model-ensemble-prompt.md
    review-latest-commit-prompt.md
    review-pull-request-prompt.md
    dnsruby-pull-221-prompt.md
    review-docs-prompt.md
    release-review-prompt.md
    test-coverage-analysis-prompt.md
  configs/
    single.yml
    consolidated.yml
    mixed-harness.yml
    antigravity.yml
    omp.yml
    copilot.yml
    cursor.yml
    muse.yml
  results/               # sample output; not shipped in the gem

agent-council-reports/   # created on demand; gitignored in this repository
```

Dev-only files (Gemfile, Rakefile, lint configs, CI workflows, `bin/setup`,
`bin/setup-hooks`, `bin/pre-release-check`, `scripts/release/`,
`hooks/pre-commit`, `dev/`) are omitted above. The gemspec's `spec.files` is
the authority on what ships.

`lib/` stays shallow, without namespaces deeper than `harnesses/`
(such as `lib/agent_council/services/...`) unless the project grows enough to
require them. A plain implementation is preferred to a speculative
framework.

---

## 17. Dependencies

The tool itself uses only the Ruby standard library (`yaml`, `json`, `open3`,
`optparse`, `fileutils`, `tmpdir`, `shellwords`, ...); tests use RSpec. Beyond
the harnesses, it runs only standard system commands: `agent-council-ps` reads
`ps`, and on Linux, `/proc` for processes' exact arguments, CPU time, and
working directories, or on macOS, which has no `/proc`, `lsof` for a process's
working directory.

New gems are added only if they solve a meaningful problem that would otherwise
require substantial code.

---

## 18. Status and Future Work

agent-council is at an early stage (0.x), so it does only what its core job
needs. Features we hope to add include support for more harnesses and telling a
Claude Code or Antigravity agent's billing source (subscription or API key)
apart in `run.json` (§11). A missing feature is usually just not built yet.

Worth considering, not decided: an option to keep agents' sessions. Six
harnesses now run agents without keeping their sessions (pi's and OhMyPi's
`--no-session`, Claude Code's `--no-session-persistence`, Codex's `--ephemeral`,
and Muse Code's `--no-session-log` save none; OpenCode's goes to `OPENCODE_DB`
in the scratch dir, deleted when the agent finishes), so a council doesn't flood
the user's history and concurrent OpenCode agents don't share a database.
Antigravity (`agy` 1.5.22), GitHub Copilot (`copilot` 1.0.67), and Cursor Agent
(`agent` 2026.10.22-27dcf5f) are the exceptions: none has an ephemeral flag, and
they persist conversations/sessions under
`~/.gemini/antigravity-cli/conversations/`, `~/.copilot/session-state/`, and
`~/.cursor/` respectively. A user might still want a session, to see what an
agent did beyond its report or to recover usage the stream leaves out
(OpenCode's subagents). An option for it would apply to every harness, and for
OpenCode would keep each agent's own database (in the run directory, say) rather
than use the user's.

`REVIEW_NOTES.md` separately tracks review findings that were considered and
don't need to be re-raised: accepted risks and non-issues.

---

## 19. Design Rule

Every proposed feature should pass this test:

> Does this help get independent answers to the same prompt from multiple
> models, or make sense of them?

If not, leave it out. Consolidation passes; a general-purpose agent framework
does not.
