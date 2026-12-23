<h1>
  <img src="https://raw.githubusercontent.com/keithrbennett/agent-council/main/images/banner.svg"
       alt="Agent Council: Many agents. One report.">
</h1>

Run one prompt through several AI coding agents at once, against your
own project, and get two things back: a **consolidated report** that is
better than any single agent's, and a **head-to-head comparison** of the
models and providers behind the agents, measured on speed, token usage,
estimated cost, and quality.

agent-council runs the **same analytical prompt** through each agent, under the
coding-agent harness each one names: the
[Pi](https://github.com/earendil-works/pi) harness, for any provider's models;
[OpenCode](https://opencode.ai/docs/cli), likewise for any provider's; [Claude
Code](https://code.claude.com/docs), for Anthropic's, billed however your
`claude` login is; or [Codex](https://developers.openai.com/codex/cli), for
OpenAI's, billed however your `codex` login is; or [Google
Antigravity](https://antigravity.google/docs/getting-started) (`agy`), billed
however your `agy` login is (Google AI subscription, Gemini API key, or Vertex
AI); or [OhMyPi](https://github.com/can1357/oh-my-pi) (`omp`), likewise for any
provider's models; or [GitHub Copilot
CLI](https://docs.github.com/copilot/how-tos/copilot-cli) (`copilot`), billed
however your `copilot` login is (GitHub Copilot plan or BYOK provider); or
[Cursor Agent CLI](https://cursor.com/docs/cli/overview) (`cursor`, running the
`agent` CLI), billed however your Cursor login is; or [Meta Muse
Code](https://developer.meta.com/ai/lp/muse-code/) (`muse`), billed however your
`muse` login or `META_API_KEY` is. The agents can use any mix of harnesses,
providers, and models, including the same model more than once, or under each
harness.

A **consolidator** agent then reads every agent's report, checks their
claims against the project where it can, and writes two reports:

- **The consolidated findings report**, better than any single agent's:
  - consensus findings;
  - unique findings;
  - contradictions;
  - for code, commit, PR, and documentation reviews: finding counts by
    severity, a follow-up review recommendation, and (when warranted) an
    extracted next-review prompt.
- **A companion meta report**, on each agent:
  - its statistics: duration, token counts, and estimated cost;
  - how deeply it researched: did it read the code, run commands,
    verify its claims?
  - how much it added, as opposed to noise or errors.

Each agent's own report is saved too, and each run's measurements
(every agent's outcome, duration, token usage, and estimated cost)
go into a machine-readable `run.json`, so your runs build up into a
dataset for comparing models and providers on your own work.

**New to Ruby? [Install agent-council from scratch](INSTALL.md)**

> **Read [`CAUTIONS.md`](CAUTIONS.md) before running on sensitive code or
> pay-per-token accounts.** agent-council is a process orchestrator, not a
> sandbox, security boundary, spend cap, or billing auditor: it does not
> sandbox agents, they get shell access and send what they read to
> configured providers, you are responsible for each harness's security
> and billing, and reported token and cost figures are rough estimates
> that can miss subagents, hidden calls, and real pricing.

## Why use it

### A council of second opinions

- **Catch what one model misses.** Different models notice different
  problems and weigh trade-offs differently; asking several surfaces
  blind spots that no single answer reveals.
- **Get one report to read, not five.** The optional consolidator reads
  every analyst report, checks their claims against your project where it
  can, and writes a synthesis, so you can see where the models agree and
  where they differ.

### A benchmark built from your own work

Public leaderboards tell you how models do on someone else's tasks.
agent-council tells you how they do on *yours*: your codebase, your
questions, your standards. Every run is a controlled experiment, with the
same prompt, the same repository, and, under each harness, the same tools,
at the same moment, so the differences you see are differences in the
models and in the providers serving them (and, in a run that mixes
harnesses, in the harnesses, whose tools and loaded context differ).

- **Speed.** Every agent's wall-clock duration, side by side. Find out
  which models answer in two minutes and which take twenty, and whether
  the wait buys anything.
- **Tokens and estimated cost.** Input, cached input, and output tokens, and an
  estimated dollar cost where the harness can price the model, per agent and in
  total. Useful for rough order-of-magnitude comparisons, not as a bill or exact
  benchmark: estimates can be far from what you actually pay or consume, in
  either direction (subagents, hidden calls, subscriptions, price tables, and
  more); see [How far to trust the cost](#how-far-to-trust-the-cost) and
  [`CAUTIONS.md`](CAUTIONS.md#token-counts-and-cost-estimates-why-they-are-unreliable).
- **Quality.** The reports sit side by side, labeled by source. The
  consolidator shows which findings each model shared with the others,
  which only it found, and where models contradicted each other, and its
  *Agent performance* section assesses each agent's depth of research
  (did it read the code, run commands, verify its claims?) and how much it
  added, as opposed to noise or errors.
- **Providers, not just models.** Run the same model through different
  providers, such as its maker's API and an aggregator, and compare their
  latency, price, and reliability. Failures are recorded with their
  reasons, so an unreliable provider shows up in the record.
- **Evidence that accumulates.** Each run's measurements are saved in a
  machine-readable `run.json`. Over weeks of real work, those files
  become a dataset for choosing your default model, your ensemble, and
  your budget from your own results, not from marketing or hunches.

### Repeatable and cheap to set up

A prompt file and a short YAML config are all a run needs; every run's
reports, prompt, config, and measurements are saved together in a
timestamped directory, so a comparison can be rerun next month, against
next month's models.

Because the harness is chosen per agent, a comparison can also pit the
same model against itself under different harnesses. The project is at
an early stage; see its
[planned features](DESIGN.md#18-status-and-future-work), and
[`DESIGN.md`](DESIGN.md) for the rationale.

## What makes a good fit

agent-council can help with any question about a set of readable files
(or about no files at all) that meets these conditions:

- **It can be asked in one prompt.** Agents run non-interactively, with
  no clarification or steering partway through.
- **It can be investigated by several agents at once without
  collisions.** Reading files and running read-only commands is fine.
  Agents run tests and builds only when the prompt permits them, and
  even then skip any that need shared services (databases, servers,
  fixed ports, Docker).
- **It has a text answer.** Only each agent's final message is saved as
  its report. Agents are told not to change the project and to keep
  temporary files in a scratch directory, which is deleted when the
  agent finishes, and not to act outside the machine: posting or
  deploying, if an agent did it anyway, would happen once per agent.
- **It gains from several independent answers and a synthesis of
  them.** Open-ended questions ("what's wrong with this?", "what should
  we do?") gain the most; one with an obvious answer gains nothing.

Weigh two costs as well: a council costs several times what one agent
costs and takes as long as its slowest agent plus the consolidation, and
whatever the agents read goes to their providers (see
[`CAUTIONS.md`](CAUTIONS.md) and [Safety and privacy](#safety-and-privacy)).

For a catalog of uses, from code review to choosing models, see
[`USE_CASES.md`](USE_CASES.md).

> **Between releases**, the documentation in the repository describes the
> next release, not the latest published one, so it may cover features
> (and a version) that are not yet in a released gem. The documentation
> installed with the gem matches the installed version.

## Quick start

A first run from scratch, using two models and a consolidator that
synthesizes their reports. The sections after this one cover each step
in detail.

1. **Install the prerequisites:** Ruby 3.3+ (or JRuby 10+) and the [`pi`
   CLI](https://github.com/earendil-works/pi) (`pi --version`). See
   [Prerequisites](#prerequisites), or [INSTALL.md](INSTALL.md) if you need to
   install Ruby too. These steps run every agent under pi; to run agents under
   OpenCode, Claude Code, Codex, Antigravity, OhMyPi, GitHub Copilot, Cursor
   Agent, or Meta Muse Code as well, or instead (then without pi), see [Choosing
   a harness](#choosing-a-harness).
2. **Set up credentials for at least one provider in pi** (see
   [pi's documentation][pi-docs]), then list the models available to pi
   (a listed model can still be one your plan doesn't include). Two
   different providers give more diverse viewpoints, but two models from
   one provider work too:

   ```bash
   pi --list-models
   ```

3. **Install the gem:**

   ```bash
   gem install agent-council
   ```

4. **Go to the project you want analyzed:**

   ```bash
   cd /path/to/the/project/you/want/analyzed
   ```

5. **Write a config** named `agent-council.yml` there, replacing the
   placeholders with providers and models from step 2 (copy its
   `provider` and `model` columns as they are). The
   `consolidator` can be any model, including one of the agents:

   ```yaml
   # agent-council.yml
   agents:
     - harness: pi
       provider: <provider-1>
       model: <model-1>
     - harness: pi
       provider: <provider-2>
       model: <model-2>
   consolidator:
     harness: pi
     provider: <provider-1>
     model: <model-1>
   ```

6. **Write a prompt and run it** from that same directory (the prompt
   file can live anywhere):

   ```bash
   echo 'In one paragraph, what does this project do?' > what-is-this-prompt.md
   agent-council what-is-this-prompt.md
   ```

   This calls each configured model at your providers' usual rates. Any
   files an agent reads, and the output of any commands it runs, go to
   that agent's provider; see [`CAUTIONS.md`](CAUTIONS.md) and
   [Safety and privacy](#safety-and-privacy).

Each model's answer is saved as a Markdown file under
`agent-council-reports/<yyyy-mm-dd>/<hh-mm-ss>/reviews/`, and the consolidated
report is written to the run directory itself, split into a `*_findings.md` file
(findings, contradictions, overall assessment, and — for code, commit, PR, and
documentation reviews — a severity summary and follow-up review recommendation,
with no front matter or orchestration tables, so it can be pasted into an AI
chat as is) and a
`*_meta.md` file (front matter, tables, agents consulted, and agent
performance), or a single `_consolidated_...md` file if the model's report
couldn't be split; see [What you get](#what-you-get). To add more models or
change the consolidator, see [Discovering and configuring
models](#discovering-and-configuring-models).

## Prerequisites

- Ruby 3.3 or later, or JRuby 10 or later (standard library only for the
  tool itself; CI tests 3.3, 3.4, 4.0, JRuby 10.0 and the latest
  JRuby)
- The harness CLIs your config uses (each run checks for them first):
  - for pi: the
    [`pi` CLI](https://github.com/earendil-works/pi)
    (`pi --version`), 1.0.4 or later (`pi-models` runs pi with
    `--no-mcp`; tested with pi 1.3.0, 1.4.0, 1.5.2, and 1.8.0, with agents'
    MCP access checked with 1.5.2), with credentials for at least one provider
    (several give more diverse viewpoints), configured through pi itself
    (see [pi's documentation][pi-docs]);
  - for Claude Code: the [`claude` CLI](https://code.claude.com/docs)
    (`claude --version`; tested with 2.1.325, 2.1.327, 2.1.329, and 2.1.354,
    and earlier versions may lack flags agent-council passes),
    logged in or set up with an API key;
  - for Codex: the [`codex` CLI](https://developers.openai.com/codex/cli)
    (`codex --version`; tested with 0.167.0, and earlier versions may
    lack flags agent-council passes), logged in with a ChatGPT plan or
    an API key;
  - for OpenCode: the [`opencode` CLI](https://opencode.ai/docs/cli)
    (`opencode --version`; tested with 1.19.6; 1.2.4 ignores
    `OPENCODE_DB`, so its agents' sessions would be saved to your
    history), with credentials for at least one provider
    (`opencode auth login`);
  - for Google Antigravity: the [`agy`
    CLI](https://antigravity.google/docs/getting-started) (`agy --version`;
    tested with 1.5.22, and earlier versions may lack flags agent-council
    passes), signed in interactively beforehand (e.g. a Google AI subscription,
    or API key / Vertex AI configured in `agy`);
  - for OhMyPi: the [`omp` CLI](https://github.com/can1357/oh-my-pi)
    (`omp --version`; tested with 19.1.1 and 19.4.4, and earlier versions may
    lack flags agent-council passes), with credentials for at least one
    provider (`omp login` or provider API key environment variables);
  - for GitHub Copilot: the [`copilot`
    CLI](https://docs.github.com/copilot/how-tos/copilot-cli)
    (`copilot --version`; tested with 1.0.67, and earlier versions may lack
    flags agent-council passes), authenticated with `copilot login` (or
    `COPILOT_GITHUB_TOKEN` / `GH_TOKEN`, or a BYOK provider via
    `COPILOT_PROVIDER_BASE_URL`);
  - for Cursor Agent: the [`agent` CLI](https://cursor.com/docs/cli/overview)
    (`agent --version`; tested with `2026.10.22-27dcf5f`, and earlier versions
    may lack flags agent-council passes), authenticated with `agent login`
    (or `CURSOR_API_KEY`), with the analyzed repository (or a parent
    directory) trusted interactively once via `agent`;
  - for [Meta Muse Code](https://developer.meta.com/ai/lp/muse-code/): the
    `muse` CLI (`muse --version`; tested with `1.4.28`, and earlier versions may
    lack flags agent-council passes), authenticated with `muse login`,
    `META_API_KEY`, or `~/.config/muse/auth.json` (run `muse` interactively once
    in the repository if you want it to trust the workspace and load project
    `AGENTS.md` and `.mcp.json`).

  agent-council runs the `pi`, `opencode`, `claude`, `codex`, `agy`, `omp`,
  `copilot`, `agent`, and `muse` executables found on its `PATH`, not your
  shell's aliases or functions of those names. If yours add something, such as
  an environment variable or a directory on `PATH`, set it in the environment
  you run agent-council from (for one case, see [Claude Code's
  sandbox](#claude-codes-sandbox)).
- On Windows, WSL (e.g. Ubuntu): native Windows is not supported. Install and
  run Ruby, the harness CLIs your config uses, and agent-council inside WSL,
  from a WSL shell ([INSTALL.md](INSTALL.md) has the steps). Windows drives are
  reachable at `/mnt/c/...`, but file access there is much slower than in the
  Linux filesystem (e.g. `~/projects`). Set up pi's provider credentials (and
  log in to OpenCode, Claude Code, Codex, Antigravity, OhMyPi, GitHub Copilot,
  Cursor Agent, or Meta Muse Code) inside WSL too; WSL doesn't share them with
  Windows.

## Installation

With [the prerequisites](#prerequisites) in place (or following
[INSTALL.md](INSTALL.md) from scratch), install the gem to make the
`agent-council` command available on your RubyGems executable path:

```bash
gem install agent-council
agent-council -h
```

The gem creates no config for you; it ships samples in `examples/configs/`. See
[Discovering and configuring models](#discovering-and-configuring-models)
to write one. To work on agent-council itself, see
[Development](#development).

### Finding the installed documentation and examples

The installed gem contains this README, [`CAUTIONS.md`](CAUTIONS.md),
[`INSTALL.md`](INSTALL.md), [`USE_CASES.md`](USE_CASES.md),
[`DESIGN.md`](DESIGN.md), [`RUNAWAY_AGENTS.md`](RUNAWAY_AGENTS.md),
`RELEASE_NOTES.md`, and the sample prompts and configs under
`examples/`, all matching the installed version. The help
output shows where they are for the copy of `agent-council` you are
actually running:

```bash
agent-council -h   # see "Documentation (Local)", "Cautions (Local)", and "Examples (Local)"
```

To get that copy's directory in a shell variable, used by the examples
below:

```bash
AC_HOME=$(agent-council --gem-dir)
```

## Discovering and configuring models

Each harness has its own way to find the models it can use. pi, OpenCode, Codex,
Antigravity, OhMyPi, Cursor Agent, and Meta Muse Code list theirs:

```bash
# pi: the models of the providers you have credentials for
pi --list-models

# OpenCode: its models, as provider/model
opencode models
opencode models opencode-go      # only one provider's
opencode models --refresh        # refresh its model catalog, then list

# Codex: its model names (slugs), leaving out the ones it marks hidden
codex debug models | jq -r '.models[] | select(.visibility != "hide") | .slug'

# Antigravity: its model slugs (effort is baked into the slug)
agy models

# OhMyPi: its models, grouped by provider
omp models
omp models openai-codex          # only one provider's

# Cursor Agent: its available model IDs (including `auto`)
agent --list-models

# Meta Muse Code: its model IDs (not all may be usable by your account)
muse exec --list-models
```

- **pi.** An entry's `provider` and `model` are a listed model's
  `provider` and `model` columns. `pi --list-models` lists only the
  models of providers pi has credentials for, not its whole catalog, so
  a provider missing from it may just lack credentials. A listed model
  can still be unusable, e.g. one your plan doesn't include.
  Credentials, and which one pi uses when a provider has several, are
  pi's business; see [pi's documentation][pi-docs].
- **OpenCode.** An entry's `provider` is the part of a listed name
  before the first `/`, and its `model` the rest. OpenCode keeps a
  cached catalog of models from models.dev; `--refresh` updates it
  first, for a model too new to be listed. See [OpenCode's CLI
  commands](https://opencode.ai/docs/cli/commands), and
  `opencode models --help` for the options.
- **Codex.** `codex debug models` prints Codex's model catalog as JSON
  (the `jq` command above picks out the names); a listed model's `slug`
  is what an entry's `model` takes. The catalog is Codex's own models,
  so with a custom `model_provider` in your Codex config, give the
  names that provider takes instead. It's a debugging command, so its
  output may change between Codex versions (this was checked with
  0.171.0).
- **Claude Code.** `model` is an alias, such as `opus` or `sonnet`, or
  a full model name; Claude Code's [Model
  configuration](https://code.claude.com/docs/en/model-config) page
  lists the aliases.
- **Antigravity.** `agy models` prints model slugs such as
  `gemini-4-neon-high` or `claude-sonnet-5-5-high` (reasoning effort is
  part of the slug). `provider` is label-only, as with Claude Code and
  Codex (use `google`, or `anthropic`/`openai` for non-Gemini models
  served through Antigravity).
- **OhMyPi.** `omp models` lists models grouped under their provider
  name (e.g. `openai-codex` and `gpt-5.6-luna`). An entry's `provider`
  and `model` are joined as `provider/model` for `omp --model`.
- **GitHub Copilot.** `model` is any model name `copilot --model` accepts
  (such as `gpt-5.3-codex` or `claude-sonnet-4.6`), or `auto` to let
  Copilot pick automatically; run `/model` in an interactive `copilot`
  session to see the models available to your account. `provider` is
  label-only (e.g. `github-copilot`).
- **Cursor Agent.** `agent --list-models` (or `agent models`) lists the
  model IDs available to your account (including `auto` and effort-suffixed
  or parameterized models). `provider` is label-only (e.g. `cursor`).
- **Meta Muse Code.** `muse exec --list-models` lists Muse model IDs
  (such as `muse-spark-1.3`), but the list can include models your
  account can't use; an agent given one of those fails with ``model `…`
  does not exist or you lack access``. To check a model, run
  `muse exec --no-session-log --model M "Reply OK"`. `provider` is
  label-only (e.g. `meta`).

Edit the config to choose the ensemble. The config is the optional second
argument; if omitted, `./agent-council.yml` in the current directory is used
(parent directories are not searched), else `~/.agent-council.yml` in your home
directory. It is an error if neither exists. Each entry becomes one agent, which
runs under the harness it names (see [Choosing a harness](#choosing-a-harness))
with that model and provider (see [How it
works](#how-it-works-and-what-the-agents-are-told) for the full commands), so no
Ruby changes are needed to add, remove, or swap models. A small config (replace
the providers and models with ones you have credentials for):

```yaml
# agent-council.yml
agents:
  - harness: pi
    provider: opencode-go
    model: kimi-k2.7-code
  - harness: pi
    provider: openai
    model: gpt-6.1-sol
consolidator:            # optional; omit to skip consolidation
  harness: pi
  provider: opencode-go
  model: kimi-k2.7-code
```

Use at least two agents: a council of one gives a single viewpoint, and
consolidating a single report adds cost without adding anything.

The config must be a YAML mapping with a non-empty `agents` list. Each agent,
and the consolidator, needs nonblank string `harness`, `provider`, and `model`
values (quote any value YAML would read as something else, such as a number, a
date, or `yes`). None has a default; a 0.1.0 config needs `harness: pi` added to
each entry. `harness` names the harness the entry runs under, `pi`, `claude`,
`codex`, `opencode`, `agy`, `omp`, `copilot`, `cursor`, or `muse`; an unknown
name is rejected at startup (with `--consolidate`, only the consolidator's,
since no analysts run). Other keys are ignored. A config error lists every bad
entry, named as in `'agents' entry #2` or `'consolidator'`, with every problem
it has.

More samples are in [`examples/configs/`](examples/configs/), which is included
in the installed gem; `mixed-harness.yml` mixes pi, Claude Code, Codex,
OpenCode, Antigravity, OhMyPi, GitHub Copilot, Cursor Agent, and Meta Muse Code
agents, `antigravity.yml` shows an Antigravity-only council, `omp.yml` shows an
OhMyPi-only council, `copilot.yml` shows a Copilot-only council, `cursor.yml`
shows a Cursor-only council, and `muse.yml` shows a Muse-only council. For
scripts and agents, [`pi-models`](#occasional-utility-pi-models) lists the
models in machine-readable forms.

An optional top-level `consolidator:` entry (the same shape as an
agent's: a harness, a provider, and a model) runs after all agents
finish. That model receives:

- the original prompt;
- the analyst reports in `reviews/`, each labeled with its source model;
- a list of the agents without a report, each with its harness and its
  failure reason, followed by any warnings about that agent;
- the instructions in `lib/agent_council/templates/consolidate_prompt.md` in the
  gem's directory (`$AC_HOME`; see [Finding the installed documentation and
  examples](#finding-the-installed-documentation-and-examples)) or a source
  checkout, where you can edit it to tune the consolidation.

agent-council saves its response as a report in the run dir itself (see [What
you get](#what-you-get) for its name). Remove the key to skip consolidation. To
consolidate a run that has already finished, see [Consolidating a finished
run](#consolidating-a-finished-run).

### Choosing a harness

An entry with `harness: claude` runs under
[Claude Code](https://code.claude.com/docs) instead of pi, so one config
can mix the two, and can compare a model under each:

```yaml
agents:
  - harness: pi
    provider: openai
    model: gpt-6.1-sol
  - harness: claude
    provider: anthropic
    model: claude-opus-5-5
consolidator:
  harness: claude
  provider: anthropic
  model: claude-sonnet-5-5
```

- **Models.** `model` is any model name or alias `claude --model`
  accepts (see [Discovering and configuring
  models](#discovering-and-configuring-models)). Claude Code takes no
  provider, so `provider` only labels the
  agent: `anthropic`, or e.g. `bedrock` if your `claude` is set up to use
  it.
- **Billing.** agent-council leaves authentication and billing to Claude
  Code: an agent bills however `claude` would at your terminal, to your
  subscription if you are logged in with one, or to an API key if one is
  configured. Unlike an interactive session, `claude -p` doesn't ask
  before using an `ANTHROPIC_API_KEY` in your environment, so a key
  exported for another tool bills council runs to the API. On a
  subscription, agents share your plan's usage limits with your
  interactive work (several agents at once use them up faster), and the
  reported cost is Claude Code's estimate at API prices, not a charge
  (see [How far to trust the cost](#how-far-to-trust-the-cost)).
- **Context.** Each agent runs as an interactive session started in your
  project would, so your `CLAUDE.md` files, settings, hooks, and plugins
  apply, and so does Claude Code's auto memory: agents see the memory
  notes Claude Code has kept for the project, and are told, as an
  interactive session is, that they may add to them. See
  [Safety and privacy](#safety-and-privacy).
- **MCP tools need a permission rule.** Your MCP servers load (see
  [Safety and privacy](#safety-and-privacy)), but `-p` can't ask, and
  agent-council doesn't add MCP tools to `--allowedTools`, so an agent's
  MCP tool call is refused unless a `permissions.allow` rule in your
  settings or the project's allows it (checked). A refused call is
  reported as described next.
- **Refused tool calls.** Claude Code can still refuse a tool call: an MCP call
  no rule allows, or one that a `permissions.deny` rule in your settings or the
  project's forbids. The agent then carries on without it; its report is kept,
  and a warning naming the call (up to five distinct calls, with a count of the
  rest) is printed under its finish line (the consolidator's, under its result
  table), shown in the report's metadata table (so the consolidator sees an
  analyst's too), and recorded in `run.json`, since the report may lack what the
  call would have found. If the agent fails anyway (say, it runs out of turns
  after repeated refusals), the warning still follows its failure reason, on the
  console, in `run.json`, and in what the consolidator is told about it, since
  the refusals may be why it failed.

An entry with `harness: codex` runs under
[Codex](https://developers.openai.com/codex/cli) (`codex exec`):

```yaml
agents:
  - harness: codex
    provider: openai
    model: gpt-5.6-terra
```

- **Models.** `model` is any model name `codex --model` accepts (`codex
  debug models` lists them; see [Discovering and configuring
  models](#discovering-and-configuring-models)). As with Claude Code,
  `provider` only labels the agent: Codex uses the
  `model_provider` its own config names.
- **Billing.** agent-council leaves authentication and billing to Codex:
  an agent bills however `codex` would at your terminal, to your ChatGPT
  plan if you are logged in with one, or to an API key. Codex reports
  tokens but no price, so a Codex agent's cost is blank, and the run's
  total has no cost; the console summary gives the other analysts'
  estimated cost, labeled as such, and `run.json` records it as
  `known_cost`.
- **Context and sandbox.** Each agent runs as an interactive session
  started in your project would: your Codex `config.toml` applies,
  including its `sandbox_mode`, and so do the project's `AGENTS.md`
  files. Your `approval_policy` doesn't: `codex exec` never asks for
  approval, so a command that would need it is refused (checked:
  `on-request` became `never`, and `untrusted` makes Codex exit with an
  error). agent-council passes no sandbox option, so
  what an agent can write is whatever your `sandbox_mode` allows (see
  [Codex's sandbox](#codexs-sandbox)). The read-only rules are
  given as `developer_instructions`, which replaces any your config sets.
- **Tools.** Codex agents keep Codex's whole built-in toolset,
  including its file-editing tool (`apply_patch`) and its subagent
  tools: this Codex version has no way to withhold them. (pi, OhMyPi, and Claude
  Code agents get read and shell built-ins, plus MCP tools, as
  described here, OpenCode agents lose their file-editing tools, and
  Antigravity agents deny `write_file(*)`, `execute_url(*)`, and
  `download_url(*)`.)
  The subagent tools fail, though, since agent-council runs Codex with
  `--ephemeral` (no session files), which subagents need, so a Codex
  agent works alone.
- **MCP tools need approval in your config.** Your MCP servers load (see
  [Safety and privacy](#safety-and-privacy)), but `codex exec` never asks
  for approval, so an agent's MCP tool call is refused unless your config
  approves the tool in advance, e.g. with
  `default_tools_approval_mode = "approve"` in a server's
  `[mcp_servers.<name>]` table (checked). A refused call is printed as a
  warning, recorded the same way as Claude Code's refused calls.
- **Outside a git repository.** Codex normally refuses to run outside one
  it trusts; agent-council passes `--skip-git-repo-check`, so Codex agents
  run wherever pi, Claude Code, OpenCode, Antigravity, and OhMyPi agents do.
- **Warnings.** Errors Codex reports without failing the agent (such as
  missing metadata for a model name) are printed as one warning, and
  failed MCP tool calls (such as those refused for lack of approval) as
  another, each recorded the same way as Claude Code's refused calls.

An entry with `harness: opencode` runs under
[OpenCode](https://opencode.ai/docs/cli) (`opencode run`), which, like
pi, reaches many providers, so a council can compare one model under
both:

```yaml
agents:
  - harness: opencode
    provider: opencode-go
    model: glm-5.3
  - harness: pi
    provider: opencode-go
    model: glm-5.3
```

- **Models.** Unlike Claude Code's and Codex's, `provider` is passed:
  the agent runs `--model <provider>/<model>`, so give a provider and a
  model as `opencode models` lists them, split at the first `/` (see
  [Discovering and configuring
  models](#discovering-and-configuring-models)).
- **Billing.** agent-council leaves authentication and billing to
  OpenCode: an agent uses the credentials `opencode auth login` saved.
  Cost is OpenCode's estimate from its own model catalog (see
  [How far to trust the cost](#how-far-to-trust-the-cost)).
- **Context.** Each agent runs as an interactive session started in your
  project would: your OpenCode config, plugins, and MCP servers apply,
  and so do the project's `AGENTS.md` files and `opencode.json`.
  agent-council adds its settings through `OPENCODE_CONFIG_CONTENT`,
  which OpenCode merges over your config and the project's (a value of
  your own for it is replaced): the read-only rules, as an
  `instructions` file, and the settings below.
- **Agent.** Agents run as OpenCode's `build` agent (`--agent build`),
  whatever `default_agent` your config or the project's names.
- **Tools.** Editing is denied (`permission.edit: deny`, globally and
  for `build`), which withholds OpenCode's file-editing tools; `bash`
  and the rest stay, its subagent tool (`task`) included. This is a
  default, not a guarantee: your config or the project's can allow
  editing again (for `build` or for a subagent it defines), and `bash`
  can write files regardless, as under every harness.
- **No session history.** Each agent's session goes to a database in its scratch
  directory (`OPENCODE_DB`), deleted afterward, so it isn't added to your
  history (pi, OhMyPi, Claude Code, Codex, and Muse Code save no session either;
  Antigravity, Copilot, and Cursor Agent are the exceptions). Snapshots
  (OpenCode's undo) are turned off, so a run doesn't copy the project's files,
  untracked ones included, into OpenCode's data directory. OpenCode still writes
  its logs there.
- **Permissions that ask are refused.** `opencode run` can't ask, so a
  tool call set to `ask`, by your permissions or OpenCode's defaults
  (e.g. for files outside the project), is refused with a warning, and
  the agent goes on without it (agent-council sets
  `experimental.continue_loop_on_deny`). The agent's scratch directory
  is allowed, so it can read what it puts in `$TMPDIR`. To let agents
  make other such calls, allow them in your permissions. MCP tools need
  no permission by default.
- **Usage.** OpenCode's title request is turned off (its usage isn't
  reported). A subagent's usage isn't reported either, so an agent that
  starts subagents reports less than it used.
- **A `.gitignore` in the project's `.opencode` directory.** If the
  analyzed project has one, OpenCode writes a `.gitignore` there, as an
  interactive session would.

An entry with `harness: agy` runs under
[Google Antigravity](https://antigravity.google/docs/getting-started)
(`agy`), using its NDJSON stream-json input/output mode:

```yaml
agents:
  - harness: agy
    provider: google
    model: gemini-4-neon-high
  - harness: agy
    provider: anthropic
    model: claude-sonnet-5-5-high
```

- **Provider and model.** `agy` takes only `--model` (a slug from
  `agy models`); `provider` only labels the agent in tables and
  filenames.
- **Authentication, billing, and quotas.** Authentication and billing
  are left to `agy`: an agent uses whatever account or provider `agy`
  would at your terminal (a personal Google AI subscription, a Gemini
  API key when `modelProvider: "gemini"` is set in `settings.json`, or
  Vertex AI when `AGY_ADC_AUTH=true`). Sign in interactively before
  running headless councils (under WSL or SSH, inside that environment)
  so concurrent agents do not stall waiting for OAuth. All concurrent
  `agy` agents share your subscription's weekly and 5-hour quota windows
  per model group (`agy usage`), and if `useG1Credits` is enabled, runs
  past quota can spend purchased AI credits with no dollar figure shown.
  Like Codex, `agy` reports tokens but no dollar cost, so Antigravity
  agents are counted as unknown-cost runs.
- **Context and permissions.** Agents load your `agy` settings, global
  and workspace rules (`AGENTS.md`, `GEMINI.md`, `.agents/rules/`),
  hooks (`.agents/hooks.json`), skills (prompt-level skill expansion is
  disabled by `--disable-slash-commands`), plugins, and MCP servers as an
  interactive session would (subject to `agy`'s workspace trust rules).
  Session-only `--settings` merges `permissions.deny` for `write_file(*)`,
  `execute_url(*)`, and `download_url(*)` (to block file-editing tools,
  browser actions, and direct URL downloads while keeping allow rules for
  other actions such as MCP servers). `agent-council` does not pass
  `--sandbox` or `--mode`, so shell commands stay governed by your `agy`
  settings (`$TMPDIR` is writable from the shell, while file tools are
  read-only). Tool calls that require approval in headless mode (such as
  MCP tools without an allow rule, or commands under an `ask` rule) are
  soft-denied and surfaced as warnings.
- **Scaffolding.** `agy` has no system-prompt flag, so the shared
  read-only scaffolding is prepended to the user message sent on stdin.
  `--disable-slash-commands` disables slash command and prompt-level
  skill expansion in print mode.
- **Sessions persist on disk.** `agy` has no ephemeral flag, so each
  agent saves a conversation database under
  `~/.gemini/antigravity-cli/conversations/` (containing the prompt and
  report). Use `agy conversations clean` to reclaim space.
- **Subagents.** Subagent tools cannot be disabled via CLI flags; as
  with OpenCode, a subagent's token usage may not appear in its parent's
  usage totals.

An entry with `harness: omp` runs under
[OhMyPi](https://github.com/can1357/oh-my-pi) (`omp`), using your own
`omp` credentials, MCP servers, and approval settings:

```yaml
agents:
  - harness: omp
    provider: openai-codex
    model: gpt-5.6-luna
  - harness: omp
    provider: anthropic
    model: claude-sonnet-5-5
```

- **Provider and model.** `provider` and `model` are joined as
  `provider/model` for `--model` (see `omp models`).
- **Authentication and billing.** Left to `omp`: an agent uses whatever
  OAuth logins (`omp login`) or provider API keys `omp` has. Token usage
  and estimated cost are summed across turns from `omp`'s JSONL stream.
- **Tools, permissions, and context.** `--tools read,grep,glob,bash` requests
  only `read`, `grep`, `glob`, and `bash` from `omp`'s built-ins (withholding
  all other built-ins unless auto-added by enabled `omp` settings such as
  memory, `autolearn`, `astGrep`, or experimental context management — all off
  by default; extension, custom, and MCP tools also remain governed by `omp`
  config). Note that if `omp` config disables `bash.enabled`, `grep.enabled`, or
  `glob.enabled`, `omp` exits 2. `agent-council` also passes
  `--allow-home --no-session --no-title --no-lsp --no-pty` and appends the
  shared read-only scaffolding via `--append-system-prompt` (which replaces any
  discovered `APPEND_SYSTEM.md`). It passes neither `--approval-mode` nor
  `--auto-approve`, so tool approvals and shell restrictions follow `omp`'s
  effective config (`~/.omp/agent/config.yml` merged with project-layer
  `.omp/config.yml`, `.omp/settings.json`, or `.claude/settings.json`, with no
  trust prompt): `tools.approvalMode` defaults to `yolo`, where `bash` and MCP
  calls run without prompting; calls that require approval (`always-ask`,
  per-tool `tools.approval` or `bash.patterns` `prompt` rules,
  `tools.restrictedFolders`, or provider safety checks) fail closed in `-p` mode
  and `agent-council` reports those refusals as warnings (explicit `deny` rules
  are ordinary tool errors).

An entry with `harness: copilot` runs under the
[GitHub Copilot CLI](https://docs.github.com/copilot/how-tos/copilot-cli)
(`copilot`), using your own `copilot` login, MCP servers, and config:

```yaml
agents:
  - harness: copilot
    provider: github-copilot
    model: gpt-5.3-codex
  - harness: copilot
    provider: github-copilot
    model: claude-sonnet-4.6
```

- **Provider and model.** `provider` only labels the agent (as with
  Claude Code, Codex, and Antigravity). `model` is passed to `--model`
  (`auto` lets Copilot pick automatically; check `/model` in an
  interactive `copilot` session for available names).
- **Authentication and billing.** Left to `copilot`: an agent uses
  whatever GitHub Copilot plan, enterprise host, or BYOK provider
  `copilot` would at your terminal. `copilot --output-format json` does
  not report input/cache token counts or USD cost (only AI-credit /
  premium-request counts and per-message `outputTokens`), so
  `agent-council` records no token usage or cost for `copilot` agents.
- **Tools, permissions, and context.** `agent-council` passes
  `--allow-tool=shell` (pre-approving shell commands for read-only
  investigation, matching Claude Code's `Bash` allowlist),
  `--deny-tool=write` (withholding built-in file-creating and
  file-editing tools such as `apply_patch`, `create`, and `edit`; denial
  rules take precedence over allow rules, even `COPILOT_ALLOW_ALL=true`),
  `--no-auto-update`, `--no-color`, `--no-ask-user`, and
  `--no-remote-export`. It does not pass `--allow-all` or
  `--allow-all-tools`: MCP tools and URL fetches stay governed by your
  `copilot` config, and any refused tool call is surfaced as a warning
  (with its target command/path when present). Repository custom
  instructions, skills, hooks, plugins, and MCP servers (including
  built-in `github-mcp-server`) load per your `copilot` config.
- **Scaffolding.** `copilot` has no `--append-system-prompt` flag, so
  the shared read-only scaffolding is prepended to the prompt piped on
  stdin (as for Antigravity).
- **Sessions.** Like `agy`, `copilot` has no ephemeral flag and saves
  session state under `~/.copilot/session-state/`.

An entry with `harness: cursor` runs under the
[Cursor Agent CLI](https://cursor.com/docs/cli/overview) (`agent`),
using your own Cursor login, workspace trust, MCP servers, and config:

```yaml
agents:
  - harness: cursor
    provider: cursor
    model: composer-2.5
  - harness: cursor
    provider: cursor
    model: gpt-5.3-codex
```

- **Provider and model.** `provider` only labels the agent (as with
  Claude Code, Codex, Antigravity, and Copilot). `model` is passed to
  `agent --model` (run `agent --list-models` for available IDs, including
  `auto` and parameterized models).
- **Authentication and billing.** Left to `agent`: an agent uses whatever
  Cursor login (`agent login` or `CURSOR_API_KEY`) `agent` would at your
  terminal. Token counts (`input`, `output`, `cache_read`, `cache_write`)
  are read from the terminal `result` event, with no USD cost (like Codex
  and Antigravity).
- **Tools, permissions, and workspace trust.** `agent-council` runs
  `agent -p --output-format stream-json --mode ask --model M` and passes
  neither `--trust`, `-f`/`--force`/`--yolo`, `--approve-mcps`, nor
  `--sandbox`. Untrusted directories fail closed immediately
  (`⚠ Workspace Trust Required`) until you run `agent` interactively once
  in the repository or a parent folder (such as `~/code`). `--mode ask`
  puts the model in Cursor's read-only Q&A mode and rejects unapproved
  shell calls in `-p` mode (surfaced as warnings), though in `agent`
  `2026.10.22-27dcf5f` it is instructional rather than a hard runtime
  block on file edits (add `"Write(*)"` to `permissions.deny` in
  `~/.cursor/cli-config.json` or `.cursor/cli.json` for hard denial of
  Cursor's file-edit tools; shell writes are governed separately by
  `--mode ask`, `Shell(...)` rules, and the sandbox).
- **Scaffolding and sessions.** `agent` has no `--append-system-prompt`
  flag, so the shared read-only scaffolding is prepended to the prompt
  piped on stdin (as for Antigravity and Copilot). Like `agy` and
  `copilot`, `agent` has no ephemeral flag and persists chat sessions
  under `~/.cursor/`.

An entry with `harness: muse` runs under Meta's Muse Code CLI (`muse`),
using your own Muse login or `META_API_KEY`, workspace trust, MCP servers,
and config:

```yaml
agents:
  - harness: muse
    provider: meta
    model: muse-spark-1.3
  - harness: muse
    provider: meta
    model: muse-spark-1.2
```

- **Provider and model.** `provider` only labels the agent (as with
  Claude Code, Codex, Antigravity, Copilot, and Cursor Agent). `model` is
  passed to `muse exec --model` (run `muse exec --list-models` for
  model IDs; not every listed model may be usable by your account).
- **Authentication and billing.** Left to `muse`: an agent uses whatever
  credentials (`muse login`, `META_API_KEY`, or `~/.config/muse/auth.json`)
  `muse` would at your terminal. Token counts (`input`, `output`,
  `cache_read`; `cache_write` is always `0`) are read from `run.usage`,
  with no USD cost (like Codex, Antigravity, and Cursor Agent). They leave
  out any child agents' tokens, so an agent that delegates reports less
  than it used.
- **Updates.** `agent-council` sets `MUSE_NO_AUTO_UPDATE=1`, so `muse`
  doesn't update itself in the background during a council; update it
  yourself (run `muse` without that variable).
- **Tools, permissions, and workspace trust.** `agent-council` runs
  `muse exec --json --no-session-log --disable-request-user-input --disable-reminders --model M --prompt-file <path>`.
  `--disable-request-user-input` withholds interactive user-input prompts, and
  `--disable-reminders` disables reminder child agents. `--disable-write` is not
  passed because with `muse` `1.4.28` it causes Meta's backend to reject the
  `muse-ember-1.0` and `muse-ember-1.1` models
  (`does not exist or you lack access`), which run without it. So, like Codex
  agents, Muse agents keep their built-in file-write tools, limited only by your
  Muse approval policy and sandbox (and the shared read-only scaffolding's
  instructions). With `--no-session-log`, `muse` also refuses to start if
  `TMPDIR` is inside the directory agent-council runs from or the repository
  containing it (`... inside the configured workspace or repository`). If
  `TMPDIR` is inside the analyzed repository, set it to a directory outside it.
  If agent-council runs from a directory that contains `TMPDIR`, such as `/`, or
  `/tmp` where `TMPDIR` is unset (as on Linux), run it from the repository
  instead. Neither `--trust-workspace` nor
  `--disable-approval`/`--disable-sandbox`/`--yolo` is passed: workspace trust
  (untrusted workspaces skip `AGENTS.md` and `.mcp.json`), approval policy,
  approval judge, and OS sandboxing follow your Muse Code configuration and
  defaults, and any refused tool calls surface as warnings. So does a tool call
  that never ran because `muse`'s environment for it was broken
  (`Muse could not run ...`). On Ubuntu 24.04 and later, while its default
  AppArmor restriction of unprivileged user namespaces is on, `muse` 1.4.28's
  shell sandbox fails to start on every shell call
  (`bubblewrap setup failed ... Failed RTM_NEWADDR: Operation not permitted`):
  `muse` passes over the distribution's `bwrap`, which lacks an option it
  wants, for a bubblewrap built into the `muse` binary, which no AppArmor
  profile covers. The agent then works without a shell, so its report may rest
  on less checking than it claims. This is `muse`'s sandbox, which your Muse
  settings and system configuration control; agent-council doesn't change it.
  See [Muse Code's sandbox](#muse-codes-sandbox) for the AppArmor profile that
  fixes it.
- **Scaffolding and sessions.** `muse exec` has no `--append-system-prompt`
  flag and reserves stdin for `--api-key-stdin`, so `agent-council` writes
  the shared read-only scaffolding plus prompt to a temporary file inside
  the agent's scratch directory and passes `--prompt-file` (removed when
  the agent finishes). `--no-session-log` keeps runs ephemeral with no
  session logs persisted to disk.

## Running

```bash
cd /path/to/the/repo/you/want/analyzed
agent-council /path/to/prompt.md
```

There is no option to choose the directory analyzed: each agent analyzes its
**own working directory**, which is the directory you run `agent-council` from.
Run it from the project you want analyzed; the prompt file can live anywhere, as
can a config given as an argument. Reports land in `./agent-council-reports`
under that working directory, so each analyzed project gets its own reports
tree. To put them elsewhere, pass `-o DIR` / `--output-dir DIR`; a relative
`DIR` is resolved against the working directory. (An explicit `--output-dir`
can't be combined with `--consolidate`, which works on the reports of an
existing run and writes its consolidated report into that run's directory.)

```bash
# Uses ./agent-council.yml, else ~/.agent-council.yml
agent-council my-analysis-prompt.md
# Uses another config
agent-council my-analysis-prompt.md other-config.yml
# Writes reports under ./tmp/council
agent-council -o tmp/council my-analysis-prompt.md
# Usage, options, and any AGENT_COUNCIL_OPTS value
agent-council -h
# Version
agent-council -v
# Root directory of agent-council, holding its docs and examples
agent-council --gem-dir
# The project's GitHub URL
agent-council --project-url
# See Consolidating a finished run
agent-council --consolidate agent-council-reports/2026-09-03/09-14-02
```

Relative paths are resolved from the working directory. agent-council
expands `~` itself only in `--output-dir`; in other paths, the shell
must expand it.

[`examples/`](examples/) holds sample prompts and configs — pure samples, not
used at runtime. `examples/prompts/` and `examples/configs/` are included in
the installed gem. The commands below use `$AC_HOME`, agent-council's
root directory (see [Finding the installed documentation and
examples](#finding-the-installed-documentation-and-examples)). To use a
source checkout instead, use its `exe/agent-council` wherever
`agent-council` appears, including when setting `AC_HOME`: run it by its
full path, or put its `exe/` on your `PATH` (see
[Development](#development)). They still analyze your
current directory, and the sample configs name specific providers and
models — copy and edit one if yours differ.

- `examples/prompts/state-of-the-code-base-prompt.md` — a real codebase-analysis
  prompt; with `examples/configs/consolidated.yml` this is the full
  ensemble:

```bash
agent-council \
  "$AC_HOME/examples/prompts/state-of-the-code-base-prompt.md" \
  "$AC_HOME/examples/configs/consolidated.yml"
```

- `examples/prompts/smoke-test-prompt.md` +
  `examples/configs/single.yml` — a tiny, cheap prompt (one multiplication
  question — enough to prove a real answer came back) and a one-model
  config, for verifying your setup in seconds (the
  [report-format addendum](#how-it-works-and-what-the-agents-are-told) may wrap
  the number in a short report):

```bash
agent-council \
  "$AC_HOME/examples/prompts/smoke-test-prompt.md" \
  "$AC_HOME/examples/configs/single.yml"
```

- `examples/prompts/two-plus-two.md` — an even more minimal sanity-check
  prompt (`2 + 2 =`) for verifying harness, provider, and model connectivity
  with minimal token usage; it tells agents not to use tools or inspect files
  and asks for any self-known model or runtime details (name, version,
  thinking level, etc.).

- `examples/prompts/project-name-prompt.md` +
  `examples/configs/consolidated.yml` — a small creative-writing prompt useful
  for spotting prompt-sensitivity differences across models:

```bash
agent-council \
  "$AC_HOME/examples/prompts/project-name-prompt.md" \
  "$AC_HOME/examples/configs/consolidated.yml"
```

- `examples/prompts/recommend-model-ensemble-prompt.md` — a reusable prompt for
  recommending a provider-diverse `pi`-harness (`harness: pi`) model ensemble
  for a task (agents run [`pi-models`](#occasional-utility-pi-models), which is
  on your `PATH` once the gem is installed, or read a fallback model list
  pasted into the prompt); its sample code-review recommendation is in
  [`examples/results/recommend-model-ensemble-code-review.md`](https://github.com/keithrbennett/agent-council/blob/main/examples/results/recommend-model-ensemble-code-review.md)
  (generated output, in the source repository only — not in the gem).
- `examples/prompts/review-latest-commit-prompt.md` — a code-review prompt
  for the latest commit (plus any uncommitted changes); run it from the
  repository under review with a multi-model config.
- `examples/prompts/review-pull-request-prompt.md` — the same review for a
  GitHub pull request, plus its unaddressed review comments and failing
  checks. Check out the PR first (`gh pr checkout <number>`) and run from
  that checkout; agents need an authenticated
  [`gh`](https://cli.github.com/) and read the PR through it.
- `examples/prompts/dnsruby-pull-221-prompt.md` — a minimal wrapper example
  showing how to point `review-pull-request-prompt.md` at a specific GitHub
  pull request (run from a checkout of PR #221 with an authenticated `gh`).
- `examples/prompts/review-docs-prompt.md` — a documentation review: checks
  the README, other Markdown files, help output, code comments, and samples
  against the code for accuracy, completeness, consistency, first-run
  usability, and clarity (including duplication);
  run it from the repository whose docs you want reviewed.
- `examples/prompts/release-review-prompt.md` — a pre-release readiness
  review: checks release notes, version numbering, documentation, packaging
  manifests, and working-tree state against the changes since the previous
  tag, returning a prioritized checklist and the remaining release steps.
  Works before or after a version bump; run it from the repository being
  released.
- `examples/prompts/test-coverage-analysis-prompt.md` — a Ruby line-coverage
  analysis organized by the logical parts of the system, with gaps ranked by
  risk and a ready-to-use prompt for each recommended fix. It reads
  SimpleCov's coverage data through
  [cov-loupe](https://github.com/keithrbennett/cov-loupe) and runs no tests,
  so run your full test suite first; it stops with an error if the coverage
  data looks out of date.

### What a run prints

A run of `review-latest-commit-prompt.md` with four review agents and a
consolidator, from a repository's root with the default config:

```text
Working Dir: /home/me/code/my-project
Config:      [default] /home/me/.agent-council.yml
Prompt:      examples/prompts/review-latest-commit-prompt.md
Run Dir:     agent-council-reports/2026-11-18/22-46-15

Configured Review Agents (4):
  #1 pi / deepseek   / deepseek-flash
  #2 pi / deepseek   / deepseek-flash
  #3 pi / openrouter / deepseek/deepseek-v4.1-flash-1017
  #4 pi / openrouter / deepseek/deepseek-v4.1-flash-1017

Configured Consolidator Agent:
  pi / anthropic / claude-sonnet-5-5

Run this in another terminal to see (sub)process statuses:
agent-council-ps 48200

Started Agents:
  - pid 48211  #1 pi / deepseek   / deepseek-flash
  - pid 48212  #2 pi / deepseek   / deepseek-flash
  - pid 48214  #3 pi / openrouter / deepseek/deepseek-v4.1-flash-1017
  - pid 48216  #4 pi / openrouter / deepseek/deepseek-v4.1-flash-1017

Finished Agents:
  ✓ 00:01:53  #3 pi / openrouter / deepseek/deepseek-v4.1-flash-1017
  ✓ 00:02:31  #4 pi / openrouter / deepseek/deepseek-v4.1-flash-1017
  ✓ 00:02:42  #2 pi / deepseek   / deepseek-flash
  ✓ 00:03:45  #1 pi / deepseek   / deepseek-flash

Reviews (in agent-council-reports/2026-11-18/22-46-15/reviews):
  Ok  Duration  Agent                                                       In  Cached    Out  Est. Cost
  ✓   00:03:45  #1 pi / deepseek   / deepseek-flash                       1.1M    1.1M  29.4k      $0.05
  ✓   00:02:42  #2 pi / deepseek   / deepseek-flash                     967.2k  924.8k  22.8k      $0.05
  ✓   00:01:53  #3 pi / openrouter / deepseek/deepseek-v4.1-flash-1017    1.4M    1.4M  30.0k      $0.06
  ✓   00:02:31  #4 pi / openrouter / deepseek/deepseek-v4.1-flash-1017    1.4M    1.3M  25.6k      $0.02

--- Reviews complete (4/4 succeeded; 4.9M in (4.7M cached) / 107.9k out, $0.18) ---

Consolidation Report (in agent-council-reports/2026-11-18/22-46-15):
  - pid 48390  pi / anthropic / claude-sonnet-5-5
  Ok  Duration  Agent                                  In  Cached   Out  Est. Cost
  ✓   00:00:17  pi / anthropic / claude-sonnet-5-5  11.7k       0  2.2k      $0.05
```

Each agent gets a line under `Started Agents:` as it starts, with its
process ID, and one under `Finished Agents:` as it finishes, with `✓` or
`✗`. In the agent lists, these lines, and the `Reviews` table, review
agents' labels are padded so that their harnesses, providers, and models
line up; elsewhere (the `Errors:` lines under the table, reports,
`run.json`, and the consolidator) they're unpadded
(`#1 pi / deepseek / deepseek-flash`). Costs are the harness's
estimates and can be far off; see [How far to trust the
cost](#how-far-to-trust-the-cost). The files the run wrote are described
in [What you get](#what-you-get).

### Setting your own defaults with `AGENT_COUNCIL_OPTS`

To use the same options on every run, put them in the
`AGENT_COUNCIL_OPTS` environment variable. agent-council inserts its
arguments before the command-line ones, so an option given on the command
line overrides the same option there:

```bash
export AGENT_COUNCIL_OPTS="--output-dir tmp/council"
agent-council my-analysis-prompt.md
# Overrides AGENT_COUNCIL_OPTS
agent-council --output-dir other-reports my-analysis-prompt.md
```

Its arguments are treated exactly as if typed first on the command line, so set
it with care: for example, an `--output-dir` there makes `--consolidate` fail,
as if both were typed on the command line. The value is split into words like a
shell would, but agent-council doesn't expand variables in it: `~` works, but a
literal `$HOME` stays literal. (In a double-quoted `export`, your shell has
already expanded it.) A malformed value, such as one with an unclosed quote,
makes every command fail, `-h`, `-v`, `--gem-dir`, and `--project-url` included,
with a message naming `AGENT_COUNCIL_OPTS`.

For copy-pasteable `SINGLE-AGENT REVIEW` follow-up commands printed at the end
of consolidated findings and on the console, set `AGENT_COUNCIL_SINGLE_CONFIG`
to your single-agent config file:

```bash
export AGENT_COUNCIL_SINGLE_CONFIG="$HOME/.agent-council-single.yml"
```

agent-council does not read `AGENT_COUNCIL_SINGLE_CONFIG` itself; the shell
expands it when you run a proposed follow-up command.

### Stopping a run

Ctrl-C (or SIGTERM, SIGHUP, or SIGQUIT) stops the run, keeping reports
already written:

- Running agents, the consolidator included, get SIGTERM (pi, Claude Code,
  Codex, and Antigravity then also stop the commands they started; OpenCode
  doesn't, and didn't exit within the 5 seconds in a check with 1.19.6;
  OhMyPi's, Copilot's, Cursor Agent's, and Muse Code's behavior is not yet
  observed) and a shared 5 seconds to exit before they are killed. A killed
  agent can't stop the commands it started, so those may keep running.
- A second SIGINT, SIGTERM, or SIGQUIT kills them at once; further SIGHUPs
  are ignored.
- agent-council then dies by that signal, so a shell loop running it
  stops too; for SIGQUIT it exits with status 131 instead of dumping core.
- A signal agent-council was started ignoring (e.g. SIGHUP under `nohup`)
  stays ignored, and Ctrl-Z suspends agent-council but not the agents.
- Under JRuby, SIGQUIT is left to the JVM, which prints a thread dump,
  and doesn't stop the run.

[`DESIGN.md`](DESIGN.md) §7 explains why it works this way.

agent-council has no time limit, so an agent that never finishes holds up the
run until you stop it. To stop a run automatically after a set time, run it
under the `timeout` command; [`RUNAWAY_AGENTS.md`](RUNAWAY_AGENTS.md) explains
how, the options to use and avoid, and why there's no built-in limit yet. It
also explains how to [see what an agent is
doing](RUNAWAY_AGENTS.md#seeing-what-an-agent-is-doing) with `agent-council-ps`
(which the gem includes), including an example of [asking a coding assistant to
look closer](RUNAWAY_AGENTS.md#asking-a-coding-assistant-to-look-closer), and
how to [stop one agent](RUNAWAY_AGENTS.md#stopping-one-agent) by the process ID
printed as it started, letting the others finish.

### Consolidating a finished run

To consolidate a finished run later — say its consolidation failed, it
had no consolidator, or you want another model's synthesis — pass its
run dir:

```bash
agent-council --consolidate agent-council-reports/2026-09-03/09-14-02
```

This runs only the consolidator, over the analyst reports in that run's
`reviews/`, and writes its report (split into findings and meta files, as in a
normal run) into the same run dir, named as in a normal run, with the run's
original `run_stamp` (its date and time, plus any suffix). Exit status is 0 only
if the consolidation succeeded.

- **Run it from the analyzed project's directory**, as for a normal run:
  the consolidator is asked to check the reports' claims against the
  current directory where it can.
- **The prompt and config are the run's own copies**, and the
  consolidator is the one in the config copy:
  - To try a different model, edit the copy's `consolidator:` (the copy
    then no longer records the run's original consolidator).
  - If the run had no consolidator, add a `consolidator:` entry to the
    copy first; otherwise `--consolidate` exits with an error.
  - A run made by agent-council 0.1.0, before entries named their
    harness, has a consolidator with no `harness`; it ran under pi, so
    add `harness: pi` to it (the error message says so).
  - Leave the copy's `agents:` exactly as they were (same order,
    harnesses, providers, and models): an agent counts as having no
    report when no report carries its number, harness, provider, and model.
- **The consolidation instructions are the current template's** (the
  installed gem's, or a checkout's own), which may have changed since
  the run.
- **Existing reports are kept.** If a file with the name the new
  report would get, or the name of its `_findings` or `_meta` file, already
  exists (as it does when the same model configuration, meaning harness,
  provider, and model, consolidated the run before), nothing runs; rename
  or delete the file or files the message lists to redo it. `run.json`
  keeps the earlier consolidation's entry, so after a redo two entries
  name the same report file: the later one describes the file now there,
  and the earlier one the report you renamed or deleted.
  Reports from different model configurations have different names and sit
  side by side, so you can compare their syntheses.
- **Run metadata and extracted follow-up prompt are updated.** When
  `commands.json` is present and valid, `--consolidate` appends the new
  consolidation's launch command (warning without modifying a missing,
  unreadable, or invalid file). When the report splits,
  `recommended-next-prompt.md` is overwritten with any newly extracted
  follow-up prompt or removed if none was emitted; see
  [What you get](#what-you-get).
- **The run needs at least one analyst report written by
  agent-council**: the prompt and config copies are found through the
  reports' front matter (`prompt_file` and `config_file`, with
  `run_stamp` and `query` naming the consolidated report). A run where
  every analyst failed, or that was interrupted before any report was
  written, can't be consolidated.
- **Failure reasons come from `run.json`.** The consolidator is told
  each configured agent without a report, with the error and warnings
  `run.json` records for it when it failed; for an agent with no such
  entry (an interrupted run, a removed report, or no readable
  `run.json`), with a note that the reason wasn't recorded.

### Time zone

Run dir names, report filenames, and the front matter's `timestamp` and
`consolidated_at` all use the **local time zone**. There is no
agent-council option to change it; instead, set the standard `TZ`
environment variable, which Ruby (like most programs) honors. Timestamps
always carry their UTC offset (`2026-09-02T16:21:43+00:00` in UTC), so
they stay unambiguous whatever the zone.

| Platform | One run in UTC | Value format |
|---|---|---|
| Linux, macOS, WSL (bash, zsh, fish) | `TZ=UTC agent-council prompt.md` | IANA name [[1]][tz-iana] |
| Windows PowerShell | `$env:TZ = 'UTC0'; agent-council prompt.md` | POSIX-style [[2]][tz-gnu] [[3]][tz-posix-db] [[4]][tz-ms] |
| Windows cmd | `set "TZ=UTC0" && agent-council prompt.md` | POSIX-style [[2]][tz-gnu] [[3]][tz-posix-db] [[4]][tz-ms] |

On Windows, `TZ` set this way lasts for the rest of the shell session.
Git Bash on Windows accepts the Linux syntax but runs Windows Ruby, so it
takes POSIX-style values.

**Finding the value to use:**

- **IANA names** (Linux, macOS, WSL): `Area/City`, such as
  `America/Chicago` or `Europe/Berlin`, plus `UTC`. List them with
  `ls /usr/share/zoneinfo`, or see the list on Wikipedia [[1]][tz-iana].
  A misspelled name isn't reported: it silently falls back to UTC, so
  check the timestamp in a report's front matter.
- **POSIX-style values** (native Windows): a zone abbreviation, its
  hours **west** of UTC (so the sign is the reverse of the usual
  offset), and an optional daylight saving abbreviation: `UTC0`,
  `EST5EDT` (US Eastern), `PST8PDT` (US Pacific), `CET-1CEST`
  (Central Europe). The GNU C Library manual explains the format with
  examples [[2]][tz-gnu]; to find your zone's value, look up its IANA
  name in the `posix_tz_db` table [[3]][tz-posix-db] and use the part
  before the first comma (`America/Chicago` gives
  `CST6CDT,M3.2.0,M11.1.0`, so use `CST6CDT`), since Windows doesn't
  support the daylight saving rules after it and always follows US
  rules instead [[4]][tz-ms]. These values also work on Linux and
  macOS.

References:

1. [List of tz database time
   zones](https://en.wikipedia.org/wiki/List_of_tz_database_time_zones)
   (Wikipedia)
2. [The TZ
   Variable](https://www.gnu.org/software/libc/manual/html_node/TZ-Variable.html)
   (GNU C Library manual)
3. `posix_tz_db`: [IANA names mapped to POSIX TZ
   strings](https://github.com/nayarsystems/posix_tz_db/blob/master/zones.csv)
4. `_tzset`: [Microsoft C runtime
   documentation](https://learn.microsoft.com/en-us/cpp/c-runtime-library/reference/tzset)

[tz-iana]: https://en.wikipedia.org/wiki/List_of_tz_database_time_zones
[tz-gnu]: https://www.gnu.org/software/libc/manual/html_node/TZ-Variable.html
[tz-posix-db]: https://github.com/nayarsystems/posix_tz_db/blob/master/zones.csv
[tz-ms]: https://learn.microsoft.com/en-us/cpp/c-runtime-library/reference/tzset

To always use a zone, set `TZ` in your shell profile (e.g.
`export TZ=UTC`), keeping in mind that this affects every program
started from that shell. The agents inherit `TZ` either way, so it also
changes the time they see.

## What you get

Each run creates one run directory, holding its inputs and reports,
day-bucketed
(`--consolidate` instead writes into the existing run directory it is
given):

```text
agent-council-reports/
  2026-09-02/
    16-21-43/
      codebase-review.md   # prompt copy
      analyst_format.md    # report-format addendum copy
      consolidated.yml     # config copy
      run.json             # every agent's outcome, duration, and token usage
      commands.json        # constructed argv and agent-council env overrides
      reviews/             # analyst reports
        2026-09-02-16-21-43_codebase-review_01_pi_opencode-go_glm-5.3.md
        2026-09-02-16-21-43_codebase-review_02_pi_opencode-go_kimi-k3.md
        2026-09-02-16-21-43_codebase-review_03_pi_openai_gpt-6.1-sol.md
        2026-09-02-16-21-43_codebase-review_04_pi_cursor_claude-sonnet-5-5-high.md
      # consolidated report, if a consolidator is configured, normally in two
      # files: the findings, ready to paste into a chat, and the run's
      # metadata (a report that can't be split is one file, without the
      # _findings or _meta suffix)
      2026-09-02-16-21-43_codebase-review_consolidated_pi_opencode-go_glm-5.3_findings.md
      2026-09-02-16-21-43_codebase-review_consolidated_pi_opencode-go_glm-5.3_meta.md
      recommended-next-prompt.md  # optional follow-up prompt, if extracted
    18-05-11/
      ...
  2026-09-03/
    09-14-02/
      ...
```

- **Run dir name**: `hh-mm-ss` inside a `yyyy-mm-dd` day bucket (local
  time, second resolution). Pure time, nothing else — except that if that
  name is already taken (two runs started in the same second, or local
  time repeating when clocks fall back or are set back), the new run gets
  `hh-mm-ss-2`, `-3`, ... instead, so each run has its own directory.
- **Time zone**: local by default; see [Time zone](#time-zone) to use
  UTC or another zone.
- **Report filenames** carry everything else:
  `<yyyy-mm-dd>-<hh-mm-ss>_<query-slug>_<agent-number>_<harness>_<provider>_<model>.md`,
  so a report stays self-describing when you copy or attach it outside the tree
  (a consolidated report has `consolidated` in place of `<agent-number>`, and,
  if the report was split, ends in `_findings` or `_meta` before `.md`);
  `<hh-mm-ss>` includes the run dir's suffix, if any, and `<provider>` and
  `<model>` are sanitized like the query slug below, but keep their case.
  `<harness>` is the agent's (or consolidator's) `harness` config value, `pi`,
  `claude`, `codex`, `opencode`, `agy`, `omp`, `copilot`, `cursor`, or `muse`
  (see [Choosing a harness](#choosing-a-harness)). `<agent-number>` is the
  agent's 1-based position in the config's `agents` list (`01`, `02`, ...), so
  every report has a unique name even if the same provider/model is configured
  more than once. The query slug is the prompt file name without its extension,
  minus any trailing `-prompt` or `_prompt` in any case
  (`codebase-review-prompt.md` and `codebase-review_prompt.md` both become
  `codebase-review`), lowercased, with each run of characters other than ASCII
  letters, digits, `.`, `_`, and `-` replaced by `-` and leading or trailing `-`
  and `.` dropped (`My Prompt (draft).md` becomes `my-prompt-draft`); a name
  left empty becomes `prompt`.
- **Day buckets** keep the reports directory itself navigable when you have
  hundreds of runs.
- Each report file, except a consolidated report's `*_findings.md`, begins with
  a small **YAML front matter** block, written by the orchestrator (never by the
  model), identifying the report (what was measured about the agent that wrote
  it is in `run.json`, below):
  - in every report: `role` (`analyst` or `consolidator`), `timestamp` (unquoted
    ISO 8601), `query` (the query slug), `project_root` (the working directory
    being analyzed, with `~` for the home directory; omitted by `--consolidate`
    on older runs without it; informational only), `harness`, `provider`,
    `model`, `prompt_file` and `config_file` (the names of the run dir's input
    copies), `config_source` (where the config was found, with `~` for the home
    directory; informational only) and `run_stamp` (the report filenames'
    date-time prefix, with the run dir's suffix, if any);
  - in analyst reports: `agent_index` (the agent number, as an integer);
  - in consolidated reports: `sources` (the analyst labels that were
    synthesized) and `consolidated_at` (when the
    consolidation ran; with `--consolidate`, possibly long after
    `timestamp`, the run's start).

- The run dir's **`run.json`** records every analyst and consolidation, for
  tools and for analysis across many runs: `analysts` and `consolidations`, one
  entry for each analyst and each consolidation (`--consolidate`'s included),
  with its `agent_index` (analysts only), `harness`, `provider`, `model`, `ok`,
  `duration_seconds`, `usage`, and `report` (its path in the run dir; for a
  split consolidation, the `*_findings.md` file) or `error`. A split
  consolidation also has `meta_report`, the `*_meta.md` file, which has the
  front matter, and (when a follow-up prompt was extracted)
  `recommended_next_prompt`, the extracted prompt's filename. Any entry the
  harness warned about (such as a Claude Code agent
  with refused tool calls) also has `warnings`, a list of messages. The file
  also has `total_usage`, the entries' summed usage (`null` when no entry
  reported usage), whose `cost` is included only if every summed entry's cost is
  known; `total_usage_runs`, how many entries reported usage (and so are in the
  total); and, always, `known_cost` and `known_cost_runs`, the summed cost of
  the entries whose cost is known and how many they are (`null` and 0 when none
  is), which differs from `total_usage`'s `cost` in a run that mixes priced
  agents with ones such as Codex agents, which have no cost. The console summary
  gives the analysts' estimated cost the same way, as "$1.00 for the 2 of 3
  agents having an estimated cost"; `known_cost` also covers consolidations.
  Failed agents are included, since their tokens were spent, but a Claude Code
  agent that ends without its final `result` event (e.g. because its `claude`
  was killed) reports no usage, since only that event gives the agent's totals.
  It is written once the reviews finish and updated after each consolidation,
  including each `--consolidate`; a `--consolidate` of a run dir without a
  readable `run.json` warns and writes none.

  `usage` is the agent's token usage, summed over every model request it made
  (for pi, its tools' requests too, such as a `codemode` script's
  `models.classify` calls), as reported by the harness: `input` (excluding
  cached input), `cache_read`, `cache_write`, and `output` token counts, plus
  `cost` in US dollars when the harness could price the usage (pi and OhMyPi use
  their own price tables, so models missing from them have no cost; OpenCode
  uses its own model catalog; Claude Code prices usage at Anthropic's API list
  prices; Codex, Antigravity, Cursor Agent, and Muse Code price nothing, and
  Copilot's JSONL stream reports neither input/cache tokens nor USD cost, so
  Codex, Antigravity, Copilot, Cursor Agent, and Muse Code agents have no cost),
  recorded as the harness reports it, only rounded to six decimal places. It is
  an estimate, not what you're billed; see [How far to trust the
  cost](#how-far-to-trust-the-cost). `usage` is `null` when the provider reports
  no usage. OpenCode and Antigravity agents' `usage` can leave out their
  subagents' (see [Choosing a harness](#choosing-a-harness)).

  `--consolidate` relies on the analysts' `prompt_file`, `config_file`,
  `run_stamp`, and `query`, and on `agent_index` to tell which configured
  agents have no report. Reports are identified by their front matter,
  not by filename parsing, so `.md` files in `reviews/` without
  `provider` and `model` front matter are ignored.
- The run dir's **`commands.json`** records the constructed launch command
  (`argv` array) and the environment overrides `agent-council` sets (`env`
  hash: `TMPDIR` plus any harness-specific variables, never ambient `ENV`
  secrets) for every analyst and consolidation, in `analysts` (ordered by
  `agent_index`) and `consolidations` (aligned 1-to-1 with `run.json`'s
  entries, carrying the consolidated report's `consolidated_at` timestamp, or
  `argv: null`, `env: null`, and `error` if an agent or consolidation failed
  before launching a process). It is written as agents launch (so it can be
  inspected while a run is in progress and after Ctrl-C) and updated on
  `--consolidate`; a `--consolidate` on a run dir whose `commands.json` is
  missing, unreadable, or malformed warns up front and leaves it untouched.
  Note that `commands.json` is a launch record rather than a standalone replay
  script: `argv` paths are verbatim (so the shipped `scaffold.md` path can
  contain your home directory, and ephemeral scratch paths like `TMPDIR`,
  `OPENCODE_DB`, and Muse's `--prompt-file` are removed when each agent
  exits), Codex still includes its inline scaffolding string in `argv`, and
  stdin/prompt-file harnesses (`agy`, `copilot`, `cursor`, `muse`) receive the
  prompt outside `argv`. For OpenCode, inspect the embedded config JSON with:
  `jq -r '(.analysts + .consolidations)[] | select(.harness == "opencode") | .env.OPENCODE_CONFIG_CONTENT | select(.) | fromjson' commands.json`.
- Below the front matter, the orchestrator adds a metadata table summarizing its
  main fields, the agent's duration and token usage, and any warnings about the
  agent, such as tool calls Claude Code refused (for consolidated reports, under
  a `# Consolidated Report` title and a `### Prompt:` line, and followed by a
  `### Sources` table giving each source's duration, input (cached included),
  cached input, output, and estimated cost, from `run.json`), followed by the
  model's final message, minus any top-level `#` heading the message starts
  with. The consolidator is asked to put a line containing only `=== META ===`
  between its findings and its `Agent Consultants` and `Agent performance`
  sections, and the report is split there: the text after the marker stays with
  this header and front matter in the `*_meta.md` file, and the text before it
  goes to the `*_findings.md` file under a `# Consolidated Findings` title, a
  few lines identifying the run (its stamp and query, the project root, the
  prompt file, the consolidator and time, any warnings about the consolidator,
  and a `Recommended next prompt:` line giving either the extracted prompt's
  filename or `[none]`), and a legend of the agents (number, harness, provider,
  model). For code, commit, PR, and documentation reviews, `*_findings.md`
  also includes a `Substantive findings by severity` summary at the end of
  `Overall assessment` and a standalone
  `## Recommended further review: <VERDICT>` section (`NONE`,
  `SINGLE-AGENT REVIEW`, or `FULL AGENT COUNCIL REVIEW`). When the verdict is
  `SINGLE-AGENT REVIEW` or `FULL AGENT COUNCIL REVIEW`, agent-council appends a
  `Proposed command:` fenced shell block at the end of `*_findings.md` and
  prints it on the console so you can copy and paste the follow-up run without
  navigating the dated report directory tree: it uses the extracted
  `recommended-next-prompt.md` path when present (falling back to the original
  prompt path otherwise), appends `"$AGENT_COUNCIL_SINGLE_CONFIG"` for
  `SINGLE-AGENT REVIEW`, and omits the config argument (or includes the run's
  explicit config path) for `FULL AGENT COUNCIL REVIEW`. When a custom
  follow-up review prompt is warranted, the consolidator adds an optional
  `=== NEXT PROMPT ===` marker after `Agent performance`; that section is
  stripped from `*_meta.md`, written to `recommended-next-prompt.md` in the
  run dir, and its path is printed on the console. That file reflects the
  latest split consolidation: when the report splits, a later `--consolidate`
  overwrites it if a prompt is extracted or removes a stale one if no
  `=== NEXT PROMPT ===` marker is present (leaving any existing file intact if
  the marker is malformed or the report cannot be split, while `run.json` keeps
  earlier entries' historical values). If `recommended-next-prompt.md` matches
  a protected run file (the prompt or config copy, `analyst_format.md`,
  `run.json`, or `commands.json`, matched case-insensitively), the splitter
  uses `recommended-next-prompt-2.md` (`-3.md`, ...) instead. A malformed
  `=== NEXT PROMPT ===` marker (repeated, indented too far, inside a code
  fence, before `=== META ===`, not in the `Agent performance` section (e.g.
  another `#`/`##` heading intervenes), or missing text) warns and leaves the
  section in place without aborting the findings/meta split. If
  `=== META ===` is missing, repeated, inside a code fence, or not followed by
  the `Agent Consultants` heading, or the report no longer starts with the
  header written to it, the report is left unsplit, under the unsuffixed name,
  and a warning says why.
- The copied prompt, config, and report-format addendum keep an analyst's inputs
  recoverable after the fact. The harness and agent-council versions, the
  scaffolding file contents (`lib/agent_council/templates/scaffold.md`), and
  the consolidation template are not copied into the run dir.
- The prompt and config copies keep their own file names (e.g.
  `single.yml`), so the prompt, the config, and `analyst_format.md` must
  have different file names, and none can be named `reviews`, `run.json`, or
  `commands.json` (matched case-insensitively); a run that would break either
  rule stops before starting.

Each run starts by printing its working directory (`Working Dir:`, which
relative paths below are shown against), config, prompt, and run
directory (`Run Dir: agent-council-reports/2026-09-03/09-14-02`), then
its agents under `Configured Review Agents (N):` and, if there is one,
`Configured Consolidator Agent:`; every agent label uses the standard
`<harness> / <provider> / <model>` format (with `#<index>` for analysts,
e.g. `#2 pi / openai / gpt-6.1-sol`; in the agent lists and the `Reviews`
table, analysts' labels are padded so that their parts line up, as in
[What a run prints](#what-a-run-prints)). A line follows naming the
`agent-council-ps` command, with the run's process ID, that shows what
its agents are doing (see [Seeing what an agent is
doing](RUNAWAY_AGENTS.md#seeing-what-an-agent-is-doing)).
You can open the run dir while agents are still working, or after a
Ctrl-C (see [Stopping a run](#stopping-a-run)). Other access patterns:

```bash
# Last run by name: usually the newest
ls -d agent-council-reports/*/* | tail -1
# Today's runs
ls agent-council-reports/$(date +%F)/
# Every analyst report for one question, all runs
ls agent-council-reports/*/*/reviews/*codebase-review*
```

While the agents run, a `Started Agents:` section prints a line per agent as it
starts: `- pid`, its process ID (also the ID of its process group, so
`kill -TERM -<pid>` stops that agent alone; see [Stopping one
agent](RUNAWAY_AGENTS.md#stopping-one-agent)), and its label. A
`Finished Agents:` section follows, with a line per agent as it finishes (held
until every agent has started, so the sections don't mix): `✓` or `✗`, its
duration, its label (e.g. `#2 pi / openai / gpt-6.1-sol`, padded like the
others) and, for a failure, the reason on the line below; any warnings about an
agent (such as tool calls Claude Code refused) follow as indented `Warning:`
lines, under its finish line or, for the consolidator, under its result row.
When all reviews finish, a `Reviews` table shows which models succeeded, how
long each took (`HH:MM:SS`) and their token usage in `In`, `Cached`, `Out`, and
`Est. Cost` columns (`In` counts cached input too; `-` when unknown; failed
agents show what they used; `Est. Cost` is an estimate, see [How far to trust
the cost](#how-far-to-trust-the-cost)), with the failures' reasons listed
below it under `Errors:`. A
`--- Reviews complete (N/M succeeded; <total usage>) ---`
line follows, e.g. `2.1M in (2.0M cached) / 32.7k out, $0.18`. The total's cost
is shown only when every counted analyst's cost is known; otherwise the cost of
the analysts whose cost is known follows, e.g.
`; $0.12 for the 2 of 3 agents having an estimated cost`. The total notes
`(from K of M agents)` when some reported no usage (as some providers don't).
With a consolidator, the `Consolidation Report (in <run dir>):` heading (with
`--consolidate`, `(in <run dir>, from N review(s)):`) then prints, then its
`- pid` line as it starts, its result row when it finishes, and finally
`--- Consolidation complete ---` (or `--- Consolidation error ---`). One model's
failure does not affect the others. Exit status is 0 only if every analyst agent
succeeded; the consolidator's result doesn't affect it.

Output paths are printed relative to the current working directory (shown
on the `Working Dir:` line; e.g.
`agent-council-reports/2026-09-04/21-39-01/reviews`), not to where
agent-council is installed. Paths outside the working directory (such
as an `--output-dir` elsewhere) are printed absolute, as is a default
config's (`Config: [default] /path/to/agent-council.yml`), to show
which default was picked up.

### How far to trust the cost

Every token count and dollar figure agent-council prints (in the
`Est. Cost` columns, console summaries, and report metadata tables) or
records in `run.json` is a rough, incomplete estimate relayed from each
harness — **not a bill, an accounting record, or an exact cross-provider
benchmark.** Actual spend or token consumption can differ dramatically in
either direction, because:

- harnesses that spawn subagents (such as OpenCode's `task` tool) or make
  background/MCP calls can omit large amounts of real usage;
- subscription plans are priced notionally at API list rates while
  consuming opaque plan quotas;
- bundled price tables go stale and miss tiered/cache/host pricing, while Codex,
  Antigravity, Cursor Agent, and Muse Code report no prices at all and Copilot
  reports neither token counts nor prices (leaving only the priced agents in the
  partial cost summary and `run.json`'s `known_cost`);
- interrupted agents usually record no usage (Claude Code and Codex agents
  killed individually report none, while Antigravity reports usage on
  graceful SIGTERM); and
- tokenizers, reasoning-token accounting, cumulative multi-turn input,
  and per-harness prompt/tool overhead make cross-provider and
  cross-harness comparisons only rough (and `Reviews complete` excludes
  the consolidator, printed separately).

See
[`CAUTIONS.md`](CAUTIONS.md#token-counts-and-cost-estimates-why-they-are-unreliable)
for the complete breakdown. For what you were actually charged or how much of
your plan was used, always check your provider's billing or usage page.

## How it works (and what the agents are told)

- Every analyst agent receives the **same substantive prompt**: the prompt
  file's contents (with one trailing newline removed), a blank line, and the
  report-format addendum (`lib/agent_council/templates/analyst_format.md`,
  copied into each run dir), passed to the agent's harness: piped on stdin,
  verbatim for pi, OhMyPi, Claude Code, Codex, and OpenCode, with the shared
  scaffolding prepended for Copilot and Cursor Agent, and wrapped as an NDJSON
  user message with the shared scaffolding prepended for Antigravity; or, for
  Meta Muse Code, which doesn't read prompts from stdin, written with the shared
  scaffolding prepended to a scratch file passed as `--prompt-file`. No roles,
  no per-model customization. The addendum asks for a Markdown report with `##`
  section headings, which can conflict with a prompt that asks for some other
  output form (the smoke-test prompt's "Reply with just the number, then one
  sentence explaining how you got it.", for example); models usually reconcile
  the two. (The consolidator gets its own prompt; see [Discovering and
  configuring models](#discovering-and-configuring-models).)
- Under pi, each agent runs as
  `pi -p --mode json --no-session
   --tools 'read,grep,find,ls,bash,codemode,mcp__*,tool_search,list_mcp_resources,list_mcp_resource_templates,read_mcp_resource'
   --provider P --model M --append-system-prompt <scaffold.md>`.
  - `--no-session` keeps agents independent: no conversation state leaks
    between ensemble members.
  - The MCP servers configured for pi start as in any pi session, and
    agents get their tools: `--tools` also lists `codemode`, through
    which pi exposes MCP tools by default, `mcp__*`, for servers with
    direct exposure, `tool_search`, for servers with deferred exposure,
    and pi's MCP resource tools. A `codemode` script can call only the
    listed tools and MCP tools, plus pi's `models` API, which calls
    models (its usage is counted in the agent's), and `tool_search`
    loads only MCP tools (checked with pi 1.5.2: neither reached
    `write`).
  - `--tools` is an allowlist for pi's built-in, extension, and custom
    tools: `bash` remains for investigation (`git log`, dependency
    inspection, ...), while file-editing tools and unlisted extension and
    custom tools are unavailable.
  - Otherwise pi behaves normally: it loads context files such as
    `AGENTS.md` and `CLAUDE.md` as in any pi session, and the analyzed repo's
    `.pi` project resources only if pi already trusts the project
    (agent-council passes no `--approve`). See
    [pi's documentation][pi-docs] for what loads from where.
  - The final response is read from pi's JSONL event stream. pi exits 0
    even when the provider rejects the request (e.g. Copilot's
    `model_not_available_for_integrator`) or the output is cut off;
    agent-council detects these in the event stream and reports them as
    failures, not reports. [`DESIGN.md`](DESIGN.md) §13 has the details.
- Under Claude Code, each agent runs as
  `claude -p --output-format stream-json --verbose --no-session-persistence
   --tools Read,Grep,Glob,Bash --allowedTools Read,Grep,Glob,Bash
   --permission-mode manual --model M
   --append-system-prompt-file <scaffold.md>`.
  - `--no-session-persistence` keeps agents independent: no session is
    saved, to be resumed or to show up in your session list.
  - `--tools` limits the built-in tools to these four: `Bash` remains for
    investigation, while `Edit`, `Write`, and the rest are unavailable.
    `--allowedTools` pre-approves the four, since `-p` mode can't ask
    (a call that needs approval is refused), and `--permission-mode
    manual` keeps your own default mode (such as `plan`) from applying.
  - Your MCP servers load, yours and your plugins' and the project's approved
    ones, as in an interactive session, but `-p` mode can't ask before a tool
    runs, so an MCP tool call goes through only if your settings allow it (a
    `permissions.allow` rule such as `mcp__cov-loupe`); otherwise it is refused
    and reported as a warning (checked).
  - Otherwise Claude Code behaves as an interactive session started in
    the analyzed repo would: it loads `CLAUDE.md` files (and what they
    import, such as `@AGENTS.md`), your user and the project's settings,
    hooks, and plugins, and its auto memory for the project (the
    `MEMORY.md` index, with the instruction to keep it up to date).
    (`--bare`, which would skip them, also permits only API-key
    authentication, so it isn't used.)
  - The final response is the stream's `result` event; an agent that fails
    (not logged in, an unknown model, the output cut off) is reported
    with the reason Claude Code gives. [`DESIGN.md`](DESIGN.md) §13 has
    the details.
- Under Codex, each agent runs as
  `codex exec --json --ephemeral --skip-git-repo-check --color never
   --model M
   -c developer_instructions=<scaffolding> -`.
  - `--ephemeral` keeps agents independent: no session files are saved.
  - Your MCP servers, plugins, and apps connectors load as in an
    interactive session, but `codex exec` never asks for approval, so an
    MCP tool call goes through only if your config approves the tool in
    advance; otherwise it is refused and reported as a warning (checked).
  - No sandbox or approval option is passed (`codex exec` never asks for
    approval, whatever your `approval_policy`), and no tool is withheld:
    Codex behaves as an interactive session started in the analyzed repo
    would, with your `config.toml` (its `sandbox_mode` included) and the
    project's `AGENTS.md` files. See [Codex's sandbox](#codexs-sandbox).
  - The scaffolding is passed as `developer_instructions`, replacing any
    your config sets.
  - The final response is the last agent message with text in a completed turn;
    an agent whose turn fails (say, a model your account can't use) is reported
    with the reason Codex gives. [`DESIGN.md`](DESIGN.md) §13 has the details.
- Under OpenCode, each agent runs as
  `opencode run --format json --agent build --model P/M`:
  - `OPENCODE_CONFIG_CONTENT`, merged over your config and the
    project's, adds the scaffolding as an `instructions` file and the
    settings listed under OpenCode in [Choosing a
    harness](#choosing-a-harness).
  - `OPENCODE_DB`, a database in the scratch directory, keeps agents
    independent: no session is added to your history.
  - No `--auto` is passed, so a tool call your permissions set to `ask`
    is refused, with a warning; `experimental.continue_loop_on_deny`
    lets the agent go on.
  - The final response is the text of the last message with text; an
    `error` event fails the agent, whatever the exit status, and so does
    a model request cut off or failed (by the token limit, a content
    filter, or an error) if it was the last one or the report's.
    [`DESIGN.md`](DESIGN.md) §13 has the details.
- Under Antigravity, each agent runs as
  `agy --input-format stream-json --output-format stream-json --disable-slash-commands --model M --settings '{"permissions":{"deny":["write_file(*)","execute_url(*)","download_url(*)"]}}'`,
  with the shared scaffolding prepended to the prompt inside one NDJSON `user`
  message on stdin (`AntigravityHarness.stdin_data`).
  - `--disable-slash-commands` keeps prompts starting with `/` literal.
  - `--settings` merges the deny rules over your `settings.json` for the
    session without saving them; MCP servers and shell commands stay
    governed by your `agy` settings and terminal sandbox.
  - Conversations persist under `~/.gemini/antigravity-cli/conversations/`
    (`agy` has no ephemeral flag; clean up with `agy conversations clean`).
  - The final response, usage (without cost), and soft-denied tool call
    warnings (`denied_actions`) are read from the terminal `result` event.
    [`DESIGN.md`](DESIGN.md) §11 and §13 have the details.
- Under OhMyPi, each agent runs as
  `omp -p --mode json --allow-home --no-session --no-title --no-lsp --no-pty --tools read,grep,glob,bash --model P/M --append-system-prompt <scaffold.md>`,
  with the prompt on stdin.
  - `--tools` requests only `read`, `grep`, `glob`, and `bash` from
    `omp`'s built-ins (withholding all other built-ins unless auto-added
    by enabled `omp` settings; extension, custom, and MCP tools remain
    governed by `omp` config).
  - `--allow-home` keeps `omp` in the current directory if run from `$HOME`;
    `--no-session` keeps runs ephemeral; `--no-title` disables auto-title
    generation; `--no-lsp` avoids LSP contention across parallel agents;
    `--no-pty` runs `bash` non-interactively.
  - The final response, token usage, and estimated cost are read from
    `message_end` events (as for `pi`); approval and provider safety-check
    refusals in `-p` mode surface as warnings, and error-level `notice`
    events serve as a fallback reason on nonzero exits.
    [`DESIGN.md`](DESIGN.md) §11 and §13 have the details.
- Under GitHub Copilot, each agent runs as
  `copilot --output-format json --no-auto-update --no-color --no-ask-user --no-remote-export --allow-tool=shell --deny-tool=write --model M`,
  with the shared scaffolding prepended to the prompt on stdin.
  - `--allow-tool=shell` pre-approves shell commands (matching Claude
    Code's `Bash` allowlist), while `--deny-tool=write` withholds
    built-in file-editing tools (even if `COPILOT_ALLOW_ALL=true` is
    set); MCP and URL permissions stay governed by `copilot`'s defaults
    and your config.
  - Sessions persist under `~/.copilot/session-state/` (`copilot` has no
    ephemeral flag); `--no-remote-export` disables exporting them to
    GitHub web/mobile.
  - The final response is read from the last `assistant.message` in a
    stream ending in a successful `result` event, and denied tool calls
    (`tool.execution_complete` with `error.code == "denied"`) surface as
    warnings. No token usage or USD cost is recorded because `copilot`'s
    JSONL stream omits input/cache token counts and USD cost.
    [`DESIGN.md`](DESIGN.md) §11 and §13 have the details.
- Under Cursor Agent, each agent runs as
  `agent -p --output-format stream-json --mode ask --model M`, with the
  shared scaffolding prepended to the prompt on stdin.
  - `--mode ask` reinforces read-only analysis and rejects unapproved
    shell calls in `-p` mode (unless allowed by Cursor's config); neither
    `--trust` nor `--force`/`--yolo`/`--approve-mcps`/`--sandbox` is
    passed, so untrusted directories fail closed until trusted
    interactively once via `agent`.
  - Sessions persist under `~/.cursor/` (`agent` has no ephemeral flag).
  - The final response is the joined text of all `assistant` events after
    the last `tool_call` (or non-resumed `retry`) event in a stream ending
    in a non-error `result` event (avoiding `result.result`'s concatenation
    of pre-tool narration), token usage (without USD cost) is read from
    `result.usage`, and refused tool calls (`tool_call` `completed` with
    truthy `result.rejected` or `result.permissionDenied`) surface as
    warnings. [`DESIGN.md`](DESIGN.md) §11 and §13 have the details.
- Under Meta Muse Code, each agent runs as
  `muse exec --json --no-session-log --disable-request-user-input --disable-reminders --model M --prompt-file <path>`,
  with the shared scaffolding prepended to the prompt written into a temporary
  file in the agent's scratch directory (since `muse exec` does not read prompts
  from stdin; the file is removed when the agent finishes).
  - `--disable-request-user-input` withholds interactive prompts, and
    `--disable-reminders` disables reminder child agents; neither
    `--disable-write`, `--trust-workspace`, nor
    `--disable-approval`/`--disable-sandbox`/`--yolo` is passed.
  - `--no-session-log` keeps runs ephemeral (no session logs saved to disk).
  - The final response is the joined text of `run.output.delta` events
    after the last tool boundary, provided the top-level run has a
    `run.terminal.completed` record (avoiding `run.terminal.completed`'s
    concatenation of pre-tool narration), token usage (without USD cost) is
    read from `run.usage`, and refused tool calls
    (`task.lifecycle.rejected` for `tool.*` tasks) and tool calls whose
    environment was broken (`task.lifecycle.failed` with a reason saying
    `The execution environment is broken`) surface as warnings.
    [`DESIGN.md`](DESIGN.md) §11 and §13 have the details.
- The tool limits above are the only restrictions agent-council enforces (see
  [Safety and privacy](#safety-and-privacy)). A fixed scaffolding text appended
  to the system prompt (or prepended to the user message for Antigravity,
  Copilot, Cursor Agent, and Muse Code; identical for all agents, the
  consolidator included) tells agents not to modify project files, git state,
  software, or configuration, or start persistent services (they get a scratch
  directory for temporary files); not to act outside the machine (post, comment,
  or change remote data, MCP tools included); and, unless the prompt permits
  them, not to run tests, builds, or similar commands, which can collide between
  concurrent analysts (as `examples/prompts/review-latest-commit-prompt.md` does
  for tests and linters); where such a command isn't permitted but would help,
  the agent describes what it would run instead. The full text is in
  `lib/agent_council/templates/scaffold.md` (loaded by
  `Harnesses.scaffold_text` in `lib/agent_council/harnesses/scaffold.rb`);
  [`DESIGN.md`](DESIGN.md) §10 explains the rules.
- Each agent gets its own disposable temp directory, as its `TMPDIR`, which the
  scaffolding tells it to use for scratch space, deleted when the agent finishes
  (under Claude Code's sandbox, `TMPDIR` is a directory Claude Code makes inside
  it; see [Claude Code's sandbox](#claude-codes-sandbox); under Codex's
  `read-only` sandbox it isn't writable; see [Codex's
  sandbox](#codexs-sandbox)). After Ctrl-C, a directory can be left behind if a
  second signal stops agent-council at once, or if cleanup after a killed agent
  doesn't finish in time.

## Safety and privacy

**See [`CAUTIONS.md`](CAUTIONS.md) for the full cautions and disclaimers,
including your responsibility for harness security, upstream CLI changes,
billing/quotas, data privacy, and AI output reliability (including false
consensus).** Any "checked with version X" notes below are point-in-time
observations from development, not guarantees about your installed harness
versions.

agent-council does not sandbox the agents (Claude Code's own sandbox,
off by default, restricts Claude Code agents' commands if Claude
Code's settings enable it, and the analyzed repository's settings can
enable or disable it; see
[Claude Code's sandbox](#claude-codes-sandbox); Codex's, whatever your
Codex config's `sandbox_mode` sets, restricts Codex agents; see
[Codex's sandbox](#codexs-sandbox); Antigravity's terminal sandbox
restricts Antigravity shell commands as configured by your `agy`
settings — `agent-council` passes neither `--sandbox` nor `--mode`;
Muse Code's OS sandbox, on by default, restricts Muse agents' shell
commands, and on Ubuntu 24.04 and later, while Ubuntu's default
user-namespace restriction is on, needs an AppArmor profile to start;
see [Muse Code's sandbox](#muse-codes-sandbox)).
Before running it, know that:

- **Agents have a shell.** Each agent, the consolidator included, gets a shell
  tool (pi's, OpenCode's, OhMyPi's, and Copilot's `bash`, Claude Code's `Bash`,
  Codex's, Antigravity's `run_command`, Cursor Agent's `shell`, or Muse Code's
  `bash`, subject to your harness config), running as you, in the directory you
  run from, with your environment (including any API keys in it; agent-council
  only sets `TMPDIR`, to the agent's scratch directory, and, by harness,
  `CLAUDE_CODE_TMPDIR` (the same directory), `OPENCODE_DB` and
  `OPENCODE_CONFIG_CONTENT`, or `MUSE_NO_AUTO_UPDATE`), your file permissions,
  and your network access (for Claude Code agents, unless its sandbox restricts
  writes and network access; for Codex agents, unless your Codex config allows
  it, its sandbox blocks network access; for Antigravity agents, unless your
  `agy` settings enable its terminal sandbox). Of pi's built-in tools, only
  `edit` and `write` (and the Windows-only `powershell`) are withheld; of
  OpenCode's, the file-editing ones, unless your config or the project's allows
  them; of Claude Code's, all but `Read`, `Grep`, `Glob`, and `Bash`; of
  OhMyPi's built-ins, all but `read`, `grep`, `glob`, and `bash` unless
  auto-added by enabled `omp` settings (such as write-capable memory or
  `autolearn` skill tools, all off by default; extension, custom, and MCP tools
  also follow `omp` config); of Antigravity's, `write_file(*)`,
  `execute_url(*)`, and `download_url(*)` are denied via `--settings`; of
  Copilot's, built-in file-editing tools are denied via `--deny-tool=write`; of
  Codex's, none, so Codex agents also have its file-editing tool, and only
  Codex's sandbox limits what they can write; of Cursor Agent's, `--mode ask` is
  instructional rather than a hard runtime block on `editToolCall` in `-p` mode
  unless `"Write(*)"` is denied in your Cursor config; of Muse Code's, built-in
  write tools are not disabled via `--disable-write` (with which Meta's backend
  rejects the `muse-ember-1.0` and `muse-ember-1.1` models in `muse` `1.4.28`),
  so file writes and shell commands follow Muse's approval policy, OS sandbox,
  and the shared scaffolding, and its web tools (`web_search`, `web_fetch`) are
  not disabled via `--disable-web-tools` either, so they follow your Muse config
  too. The read-only rules described above are instructions (in the system
  prompt, or in the user message for Antigravity, Copilot, Cursor Agent, and
  Muse Code), which a model can ignore or misapply.
- **Agents get your MCP servers.** Every harness loads the MCP servers it would
  load for you interactively, so agents can use their tools: the ones you've
  configured, the analyzed project's (for pi and Codex, if you trust the
  project; for Claude Code, those you've approved; for OpenCode, those its
  `opencode.json` names, without asking; for Antigravity, those
  `.agents/mcp_config.json` names; for OhMyPi, those its `mcp.json` files name,
  with no trust prompt; for Copilot, built-in `github-mcp-server` and
  `~/.copilot/mcp-config.json`; for Cursor Agent, your user and
  trusted-workspace MCP servers; for Muse Code, your user and trusted-workspace
  `.mcp.json` servers), those your pi or OhMyPi extensions or your OpenCode,
  Claude Code, Codex, Antigravity, Copilot, Cursor, and Muse Code plugins
  provide, and Codex's bundled apps connectors (GitHub and others). A server
  that writes (posting to chat, commenting on an issue, changing a ticket or a
  database) is as available to a pi agent as it is to you, and only the
  read-only instructions keep the agent from using it. In a council, that would
  happen once per agent: five agents, five comments. Each agent also starts
  every server it loads, so a server that does something merely by starting does
  it once per agent. Claude Code, Codex, Antigravity, Copilot, Cursor Agent, and
  Muse Code agents run an MCP tool only if your settings or config (or, for
  Claude Code, the analyzed project's settings) already allow it, since they
  can't ask (see [Choosing a harness](#choosing-a-harness)); pi agents can call
  any MCP tool pi gives them, OpenCode agents any that their permissions don't
  set to `ask` or `deny`, and OhMyPi agents any under `omp`'s default
  `tools.approvalMode: yolo` (unless your `tools.approvalMode`,
  `tools.approval`, or `tools.restrictedFolders` settings block or prompt for
  it). The read-only instructions tell agents not to act outside the machine
  (post, comment, or change records), but they are only instructions. Before a
  run, remove or disable servers you don't want agents to have (in pi, OpenCode,
  OhMyPi, Claude Code, Codex, Antigravity, Copilot, Cursor Agent, or Muse Code's
  own config, the analyzed project's, or the extension or plugin that provides
  them; Codex's apps connectors are its `apps` feature), or run in an
  environment without them.
- **pi agents can call other models.** `codemode`, which every pi agent
  gets (it's how pi reaches MCP tools), whether or not any MCP server is
  configured, also gives scripts pi's `models` API
  (`models.classify`, `models.generateImages`), which sends what a
  script passes it to any model pi has credentials for, billed to you
  (its usage is counted in the agent's). The read-only instructions
  don't limit it.
- **Your pi and OhMyPi extensions, your OpenCode plugins, your Claude Code hooks
  and plugins, your Codex skills, plugins, and trusted hooks, your
  Antigravity hooks, skills, and plugins, your Copilot skills, hooks,
  and plugins, your Cursor rules, hooks, and plugins, and your Muse Code
  rules, hooks, skills, and plugins load.**
  Extensions you've installed load for every pi agent, as you; OhMyPi
  extensions, hooks, skills, and plugins (yours and the project's) load
  for every OhMyPi agent; and
  OpenCode plugins, yours and the project's, for every OpenCode agent.
  Your Claude Code hooks and plugins run for every Claude Code agent, as
  you, and so do hooks the analyzed repository's `.claude` settings
  define (see the next item). Antigravity hooks (`.agents/hooks.json`),
  skills, and plugins, Copilot skills, hooks, and plugins, Cursor
  rules, hooks, and plugins, and Muse Code rules, hooks, skills, and
  plugins likewise load for every Antigravity, Copilot, Cursor Agent, or
  Muse Code agent. Agents also get Claude Code's auto memory
  for the project, so your memory notes go to their provider, and an
  agent may add or change a memory file (with `Bash`), as an
  interactive session may. `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1` in the
  environment you run agent-council from turns auto memory off.
- **The analyzed repository can steer the agents.** Agents read the repository's
  files, and the harness loads the repository's context files and settings: pi
  its context files (such as `AGENTS.md`) and, if the project is trusted, its
  `.pi` resources; Codex its `AGENTS.md` files and, if you trust the project,
  its `.codex` config; OpenCode its `AGENTS.md` files and `opencode.json`, with
  no trust step (checked); Antigravity its `AGENTS.md`, `GEMINI.md`,
  `.agents/rules/`, and `.agents/hooks.json` (subject to `agy`'s workspace trust
  rules); OhMyPi its context files (such as `AGENTS.md`), project settings
  (`.omp/config.yml`, `.omp/settings.json`, `.claude/settings.json`, which merge
  over `~/.omp/agent/config.yml` and can override approval rules), and
  `.omp`/`.claude` resources, hooks, extensions, and MCP definitions with no
  trust prompt; Copilot its repository custom instructions (such as
  `.github/copilot-instructions.md` and `AGENTS.md`), hooks, skills, and plugins
  per `copilot`'s config; Cursor Agent its `AGENTS.md` and, once the workspace
  is trusted, its `.cursor/` rules, hooks, plugins, and MCP configs; Muse Code
  its `AGENTS.md`, skills, hooks, and `.mcp.json` when the workspace is trusted
  (untrusted workspaces skip them); Claude Code its `CLAUDE.md` files and
  `.claude` settings, which apply without the trust prompt an interactive
  session would show first (their hooks, for one, run commands; checked). So the
  repository can direct what runs: its text by prompt injection, and its hooks
  by running commands of their own, whatever the agent does. To run Claude Code
  agents without customizations, whether the repository's or yours (hooks,
  plugins, skills, and the like), set `CLAUDE_CODE_SAFE_MODE=1` in the
  environment you run agent-council from. Permission rules and admin-managed
  settings still apply. It also skips `CLAUDE.md` files, so agents no longer see
  the project's own instructions. Prompts that permit tests, such as
  `examples/prompts/review-latest-commit-prompt.md`, run the project's own code.
- **Your code goes to every configured provider.** Whatever an agent reads,
  and the output of whatever it runs, is sent to that agent's provider
  (for a Claude Code agent, wherever your `claude` sends it: Anthropic,
  unless it is set up for another; for a Codex agent, wherever your
  `codex` sends it: OpenAI, unless its config names another provider;
  for an OpenCode agent, to its entry's provider; for an OhMyPi agent,
  to its entry's provider (plus any other providers configured for `omp`
  auxiliary roles such as compaction/`smol`, `judge`, or Spotlight unless
  restricted in `omp` config); for an Antigravity
  agent, wherever your `agy` sends it: Google AI, Gemini API, or Vertex
  AI; for a Copilot agent, wherever your `copilot` sends it: GitHub
  Copilot or your configured BYOK provider; for a Cursor Agent agent,
  wherever your `agent` sends it: Cursor's API or `CURSOR_API_ENDPOINT`;
  for a Muse Code agent, wherever your `muse` sends it: Meta's API or your
  configured base URL, under whatever contributor-mode setting your Muse
  settings hold, since agent-council doesn't pass `--contributor-mode`). The
  consolidator's provider receives the prompt and all reports, plus
  anything the consolidator itself reads or runs. Check those providers'
  data policies before analyzing private code.
- **Reports stay in the analyzed project by default.** They are written
  under `agent-council-reports/` in the working directory, unless you give
  an `--output-dir`; add that directory to the project's `.gitignore` if
  you don't want them committed.

Run agent-council only on repositories you trust, or inside a container, VM,
or disposable checkout that holds no credentials you aren't willing to
expose.

### Claude Code's sandbox

agent-council doesn't turn Claude Code's sandbox on or off: Claude
Code's settings decide (`sandbox.enabled`, off by default), as in an
interactive session, including settings committed to the analyzed
repository, which can enable it or disable one you enabled (only
`--settings` or managed settings take precedence over them). When it's
enabled, Claude Code agents' `Bash` commands run in it, except those
matching `sandbox.excludedCommands`, which run outside it, and to which
the analyzed repository's settings can add (not checked). The points
below are from Claude Code's [sandboxing
docs](https://code.claude.com/docs/en/sandboxing) unless marked as
checked; most apply on any platform, the last two were checked on Linux.

- **It doesn't protect the repository.** The working directory, which is
  the analyzed repository, stays writable, apart from protected files
  such as the `.claude` settings files and `.git/hooks`. In a check
  (Claude Code 2.1.325, with the sandbox's other settings at their
  defaults), it blocked network access and writes to the home directory
  outside the working directory; reads weren't checked.
- **An agent's request to run a command outside it was refused.** Claude
  Code's docs say an allow rule matching a command also approves an
  unsandboxed retry without a prompt, but in a check (Claude Code
  2.1.327) with agent-council's options, the retry was refused, and
  Claude Code reported the refusal, which agent-council shows as a
  warning. To disable such retries altogether, set
  `sandbox.allowUnsandboxedCommands` to `false` in your user settings
  (the analyzed repository's settings could otherwise override it). This
  doesn't affect `sandbox.excludedCommands`.
- **The scratch directory itself isn't writable.** Inside the sandbox,
  Claude Code points `TMPDIR` at a directory of its own inside
  agent-council's scratch directory (agent-council sets
  `CLAUDE_CODE_TMPDIR` so that it is). In a check (2.1.327), writes under
  `$TMPDIR` worked, but writes to the scratch directory's own path
  failed ("read-only file system"). The scaffolding sends agents to
  `$TMPDIR`, not to that path, so this only matters to an agent that
  finds the path some other way.
- **agent-council doesn't notice other sandbox trouble.** When the
  sandbox can't start, commands run unsandboxed unless
  `sandbox.failIfUnavailable` is `true`; an agent whose commands fail or
  run unsandboxed is still reported like any other.
- **Every `Bash` call failed** in a check on Ubuntu, whose AppArmor
  restricts unprivileged user namespaces, with a `setgroups` error from
  the distribution's `/usr/bin/bwrap` (bubblewrap, which runs the
  sandbox on Linux, alongside `socat`). The docs' fixes are an AppArmor
  profile for `/usr/bin/bwrap` or a sysctl. A copy of `bwrap` elsewhere
  with its own such profile also worked. Claude Code runs the first
  `bwrap` on the `PATH` it inherits, and agent-council runs `claude`
  directly, not through your shell, so a shell alias or function doesn't
  reach agents: put the working `bwrap`'s directory first on `PATH` in
  the environment you run agent-council from.
- **Commands ran unsandboxed** in a check where a socket path under the
  temporary directory exceeded the Unix limit of about 108 bytes.
  agent-council sets each agent's `TMPDIR`, and each Claude Code agent's
  `CLAUDE_CODE_TMPDIR`, to a
  scratch directory inside your own temporary directory (from `TMPDIR`,
  `TMP`, or `TEMP`, else `/tmp`), which adds about 36 bytes, so keep
  yours short, e.g. `TMPDIR=/tmp agent-council ...`. A
  `CLAUDE_CODE_TMPDIR` of your own doesn't reach Claude Code agents.

### Codex's sandbox

agent-council passes Codex no `--sandbox` option: your Codex config's
`sandbox_mode` decides, as in an interactive session, and with it what
Codex agents' commands can write. Checked with codex-cli 0.167.0:

- **Under `read-only`** (Codex's default), commands can't write anywhere,
  `$TMPDIR` included ("read-only file system"), so agents have no
  scratch space although the scaffolding offers it, and must do without.
- **Under `workspace-write`**, commands can write `$TMPDIR`, and also the
  working directory, which is the analyzed repository. Only the
  scaffolding's instructions keep agents from changing it, as for pi
  agents.
- **Network access is blocked** under both, unless your config allows
  it (e.g. `sandbox_workspace_write.network_access`): commands such as
  `curl` can't reach the network. The model itself is reached by Codex,
  not through the sandbox.

### Muse Code's sandbox

agent-council passes `muse` no `--disable-sandbox` or `--yolo`, so Muse
agents' shell commands run in Muse's OS sandbox, which is on by default.
On Linux the sandbox is bubblewrap, which needs a *user namespace*: a
kernel feature that lets a program act as root inside a private view of
the system, so it can make folders read-only and cut off the network
for the command it runs, without real root. The fake root can change
only that private view, but it reaches kernel code that ordinary
programs can't, and bugs there have let programs become real root.

**With Ubuntu's user-namespace restriction on, every Muse shell call
fails** (checked with `muse` 1.4.28). The restriction is on by default
since Ubuntu 24.04 (23.10 shipped it but left it off). With it, Ubuntu
lets any program create a user namespace but, through AppArmor
(`kernel.apparmor_restrict_unprivileged_userns=1`), takes away its
root powers unless an AppArmor profile grants them to that program.
Ubuntu ships such profiles for browsers and Flatpak (and, since 25.04,
for its own `/usr/bin/bwrap`), but `muse` 1.4.28 doesn't use the
system's `bwrap`: it lacks an option `muse` wants
(`--ro-bind-symlink`, checked with bubblewrap 0.11.1), so `muse` runs
a bubblewrap built into its own binary, which no profile covers. Its
sandbox then can't set up its network, and the shell call fails before
the command starts:

```text
bubblewrap setup failed before command execution: bwrap: loopback: Failed RTM_NEWADDR: Operation not permitted
```

`muse` tells the model that every later command will fail the same
way, so the agent works without a shell, keeping its other tools
(file, search, and web): no `git`, no tests, no command-line tools.
agent-council warns (`Muse could not run 1 tool call: bash
(environment failure: ...)`), but the agent's report may rest on less
checking than it claims. To check whether your system restricts user namespaces:

```bash
sysctl kernel.apparmor_restrict_unprivileged_userns   # 1 = restricted
```

If the setting is `0` or doesn't exist (as on distributions without
AppArmor), this section doesn't apply.

The failure is reported to Meta as
[muse-code-sdk issue 163](https://github.com/meta-models/muse-code-sdk/issues/163);
check there whether a later `muse` fixes it, making the profile below
unnecessary.

**The fix is an AppArmor profile for `muse`**, of the kind Ubuntu ships
for browsers. It lets `muse`'s binaries keep their root powers in the
user namespaces they create, as every program can on most other
distributions. The `muse` launcher installs each version's binary next
to itself as `muse-bin-<version>` (`~/.local/bin` by default), and the
profile's pattern covers future versions, so it survives `muse`
updates. It names your own home directory (your shell fills in
`$HOME` as you run the command), so it covers only your `muse`: run it
as the user whose `muse` it's for, not from a root shell, where `$HOME`
is `/root`. Install it and load it (this needs `sudo`):

```bash
sudo tee /etc/apparmor.d/muse-code >/dev/null <<EOF
# Lets Muse Code's built-in bubblewrap sandbox use user namespaces on
# systems that restrict them (kernel.apparmor_restrict_unprivileged_userns=1).
# Covers the versioned binaries the muse launcher installs and updates.
abi <abi/4.0>,
include <tunables/global>

profile muse-code $HOME/.local/bin/muse-bin-* flags=(unconfined) {
  userns,

  include if exists <local/muse-code>
}
EOF
sudo apparmor_parser -r /etc/apparmor.d/muse-code
```

If `muse` is installed elsewhere (`ls -l "$(command -v muse)"` shows
where), put that directory in the profile's path instead.
`grep '^profile' /etc/apparmor.d/muse-code` shows the path installed.
If several accounts use `muse`, don't run the command again as each
(that replaces the file): edit the file (`sudoedit /etc/apparmor.d/muse-code`)
to list their homes in the path, as in
`/home/{ann,bob}/.local/bin/muse-bin-*`, and run the
`apparmor_parser -r` line again. The profile takes effect for `muse`
processes started afterward; no reboot is needed.
Checked with `muse` 1.4.28 on Ubuntu 26.04: before the profile, every
shell call failed as above; with it, commands such as `git log` ran in
the sandbox, which still refused writes outside the folders it allows
("Read-only file system"). To remove it:

```bash
sudo apparmor_parser -R /etc/apparmor.d/muse-code
sudo rm /etc/apparmor.d/muse-code
```

Know before installing it:

- **The path it trusts is one you can write to.** Any program running
  as you could put a binary at `~/.local/bin/muse-bin-something` and
  get the same user-namespace powers (as could any account whose
  directory you list in the profile), so the profile loosens Ubuntu's
  restriction for programs that know to do that, though no more than
  most other distributions allow every program.
- **Turning the restriction off instead is broader.** It also fixes
  `muse`, but for every program. Ubuntu's
  `/usr/lib/sysctl.d/10-apparmor.conf` turns it on at boot and
  suggests overriding it in its own file, so that the change lasts
  (`sudo sysctl ...=0` alone lasts only until reboot):

  ```bash
  echo 'kernel.apparmor_restrict_unprivileged_userns = 0' |
    sudo tee /etc/sysctl.d/20-apparmor.conf
  sudo sysctl --system
  ```

  To undo it, remove `/etc/sysctl.d/20-apparmor.conf` and run
  `sudo sysctl --system` again.
- **Without the fix, the safer state is the broken one.** A Muse agent
  that can't run commands can't do anything with a shell. Turning the
  sandbox off instead (`muse`'s `--disable-sandbox`, which
  agent-council doesn't pass) would let its commands run with your
  full access, as pi's, OhMyPi's, Copilot's, and OpenCode's do.
- **It's Muse's sandbox, not agent-council's.** agent-council doesn't
  change Muse's sandbox settings; this is a change to your system so
  that the sandbox Muse chose can work.

## Limitations (deliberate)

No retries or timeouts of agent-council's own (the harnesses themselves
may retry transient provider failures), no ranking
or scoring of reports
(beyond the optional consolidator's synthesis), no manifests or indexes —
the directory layout is the index. See [`DESIGN.md`](DESIGN.md) §18–19.

## Stability

This is a 0.x release. The config format, command-line interface, run
directory layout, and report front matter may change incompatibly before 1.0.

## Development

In a git checkout (the gemspec lists files with `git ls-files`),
`./exe/agent-council`, `./exe/agent-council-ps`, and `./exe/pi-models` are
equivalent to the installed `agent-council`, `agent-council-ps`, and
`pi-models`. Agents analyze the working directory, so running
`./exe/agent-council` from the checkout analyzes agent-council itself; to
analyze another project, `cd` there and run the checkout's executable by
its full path. Sample prompts such as `recommend-model-ensemble-prompt.md`
expect `pi-models` on your `PATH`; to use them from a checkout, add its
`exe/` directory (`export PATH="/path/to/agent-council/exe:$PATH"`).

Setup, tests, lint, the pre-commit hook, checking CI status, and the security
audit are described in
[`CONTRIBUTING.md`](https://github.com/keithrbennett/agent-council/blob/main/CONTRIBUTING.md)
in the source repository. Before submitting a pull request, open an issue and
wait for explicit approval; `CONTRIBUTING.md` describes the process.

## Occasional utility: `pi-models`

To choose models yourself, use `pi --list-models` (see
[Discovering and configuring models](#discovering-and-configuring-models)).
The gem also includes `pi-models`, which lists the same kind of
provider/model pairs in forms meant for scripts and agents; the sample
`recommend-model-ensemble-prompt.md` has its agents run it. They differ in
two ways:

- **Output.** `pi --list-models` prints a table for people. `pi-models` prints a
  table, JSON with pi's model fields (`--json`, for `jq`), or one `provider/id`
  per line (`--ids`, for shell loops), and exits non-zero with a clear message
  if pi is missing or fails. `pi-models -h` lists the options and the JSON
  fields. In a config entry (with `harness: pi`), its `provider` is `provider`
  and its `id` is `model`.
- **Source.** `pi-models` asks pi over its RPC interface instead of running
  `pi --list-models`, so its list can include models that
  `pi --list-models` omits (e.g. extra `github-copilot` models), and those
  may not be usable on your account.

`pi-models` requires `pi` and is on your `PATH` once the gem is installed;
like agent-council, it needs WSL on Windows.

[pi-docs]: https://github.com/earendil-works/pi/tree/main/packages/coding-agent/docs
