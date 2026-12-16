# Contributing to agent-council

[Back to the main README](README.md)

Thank you for your interest in contributing.

Bug reports, feature proposals, documentation suggestions, and other feedback
are welcome.

---

## Before Submitting a Pull Request

Please do not submit a pull request unless you have first opened an issue and
received explicit approval from the maintainer to proceed.

Discussing a proposal in an issue does not by itself constitute approval. Please
wait until the maintainer specifically confirms that a pull request would be
welcome.

This project is maintained by a single developer. Even a well-intentioned and
technically sound pull request can require substantial review, testing,
discussion, and ongoing maintenance. A proposed change may also conflict with
the project's scope, design, priorities, or planned work. agent-council is
deliberately small: see the design rule and the status and future work section
in [DESIGN.md](DESIGN.md).

The contribution process is:

1. Open an issue describing the problem or proposed improvement.
2. Discuss the desired behavior and, when useful, the likely implementation.
3. Wait for explicit approval to prepare a pull request.
4. Submit a pull request only after receiving that approval.

Pull requests submitted without prior approval may be closed without detailed
review.

### AI-Assisted Contributions

AI-assisted work is welcomed. The same prior-approval requirement applies
whether the work is produced manually or with AI assistance.

Contributors are responsible for supervising and validating their work. A pull
request should not shift the primary burden of reviewing, debugging, or
establishing correctness to the maintainer.

---

## Reporting Issues

Before opening an issue:

- Check whether an existing issue already addresses the subject.
- Include clear reproduction steps when reporting a problem.
- Describe the expected and actual behavior.
- Include your agent-council version (`agent-council -v`), the version of each
  harness involved (`pi --version`, `claude --version`, `codex --version`,
  `opencode --version`, `agy --version`, `omp --version`, `copilot --version`,
  `agent --version`, `muse --version`), Ruby version (`ruby -v`), and operating
  system (and whether you are running under WSL).
- Name the providers and models involved, if the problem concerns particular
  ones.
- Include relevant agent-council output, while removing API keys and other
  sensitive information.

Reports and agent output can quote the analyzed project's code and anything the
agents read or ran. Review them before posting, especially for a private
project.

---

## Preparing an Approved Change

After receiving explicit approval to submit a pull request:

1. Fork the repository on GitHub.
2. Clone your fork and enter the project directory:

   ```bash
   git clone https://github.com/YOUR-USERNAME/agent-council.git
   cd agent-council
   ```

3. Create a branch for your work:

   ```bash
   git checkout -b feature/my-change
   ```

4. With Ruby 3.3 or later (or JRuby 10 or later), install dependencies, and
   optionally the pre-commit hook that runs the tests and RuboCop:

   ```bash
   bin/setup
   bin/setup-hooks
   ```

5. Make your changes, following the project's existing coding style. Wrap
   Markdown at 80 columns, except fenced code, tables, headings, and long
   code spans, links, and URLs; `spec/markdown_line_length_spec.rb` checks
   this.
6. Test and validate the changes as described below.
7. Commit the changes with a clear, informative message.
8. Push the branch and open a pull request against `main`.

Pull requests should:

- Link to the issue in which the change was approved.
- Include or update tests for new or changed behavior.
- Pass the tests and RuboCop checks.
- Update documentation and examples when behavior changes.
- Explain how the change was tested and validated.
- Clearly distinguish testing with stubs from testing with real harnesses.

---

## Testing Approved Changes

Run the tests and RuboCop before submitting a pull request:

```bash
bundle exec rspec
bundle exec rubocop
```

This skips the specs that build the gem and install it into a temporary
directory, which CI always runs. If your change affects packaging (the gemspec,
the executables in `exe/`, or which files the gem includes) or the release smoke
test (`scripts/release/release_smoke_test.rb`), run them too:

```bash
PACKAGING=1 bundle exec rspec
```

The tests make no model calls. For changes affecting how a harness is invoked or
how its output is handled, also run agent-council for real, for example with the
smoke-test prompt:

```bash
./exe/agent-council \
  examples/prompts/smoke-test-prompt.md \
  examples/configs/single.yml
```

`single.yml` names one pi provider and model; if you lack credentials for them,
copy it and substitute a pair from `pi --list-models`, so a missing credential
isn't mistaken for a bug in your change. Real runs send whatever the agents read
and run to the configured providers, and cost money; see
[CAUTIONS.md](CAUTIONS.md) and "Safety and privacy" in the
[README](README.md#safety-and-privacy).

In the pull request, identify:

- The harness versions (pi, Claude Code, Codex, OpenCode, Antigravity, OhMyPi,
  GitHub Copilot, Cursor Agent, Meta Muse Code) and Ruby implementations and
  versions tested (CI covers several Ruby and JRuby versions).
- Whether testing used real harnesses, and with which harnesses and providers.
- Any relevant behavior that could not be tested.

---

## Maintenance

### CI status

`bundle exec rake ci` shows the latest run of each GitHub Actions workflow for
`HEAD`'s commit, one line per workflow and event (such as `Security (push)` and
`Security (schedule)`), and prints the logs of any failed jobs, or the run's URL
when `gh` shows none (as for a cancelled run, or with an old `gh`). It shows the
newest run of each, not just the newest run overall, because a quick Security
pass, or a later scheduled one, would otherwise hide a failure. It exits 0 only
if every run finished and passed (`success`, `neutral`, or `skipped`); a run
still in progress, a cancelled one, or one awaiting approval exits nonzero. The
workflows run for the head commit of each push or pull request to `main` and on
demand (`workflow_dispatch`, with Security also running weekly), so a commit
that never was one has no runs unless dispatched, and a just-pushed commit may
have none for a minute. When `HEAD`'s commit has no runs, as when it isn't
pushed to `main` yet, `rake ci` shows instead the runs of the commit that the
most recently started run on the current branch was for, or on `main` if the
branch has none (as for one pushed only to a backup branch) or `HEAD` is
detached. That's usually the newest commit with runs, and it shows when that run
started, since on a quiet branch that may be long ago. It exits nonzero then
even if those runs passed, since they aren't `HEAD`'s. `spec/rake_ci_spec.rb`
tests it against a fake `gh`. It needs the [GitHub
CLI](https://cli.github.com/), logged in with `gh auth login`; any GitHub
account can read this public repository's runs. `gh` reads the runs of the
repository your checkout's remote points to; in a clone of a fork, set
`GH_REPO=keithrbennett/agent-council` to see a pull request's runs.

### Security audit

`bundle exec rake security` runs bundler-audit (the bundle's gems) and
ruby-audit (the Ruby and RubyGems versions). CI runs it on pushes and pull
requests to `main`, on demand, and weekly to catch new advisories. GitHub
disables scheduled workflows in public repositories after 60 days without
activity; re-enable the Security workflow from the Actions tab.

agent-council has no runtime gem dependencies, so bundler-audit findings concern
the development environment, not what users install; ruby-audit findings concern
the Ruby and RubyGems versions it runs on.

- **A vulnerable gem:** run `bundle update <gem>`, then rerun the audit and the
  tests. If a Gemfile constraint blocks the fixed version, raise the constraint
  (CI resolves fresh, since `Gemfile.lock` isn't committed).
- **A ruby-audit finding:** upgrade Ruby, or RubyGems with
  `gem update --system`.

### Dependencies

The RuboCop versions are pinned in the Gemfile and bumped deliberately.

### Releasing

See [RELEASING.md](RELEASING.md) for the release checklist and helper commands
(`rake release:bump`, `bin/pre-release-check` / `rake release:check`,
`rake release:smoke_test`, and `rake release:start_next`).
