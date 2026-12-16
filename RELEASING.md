# Release Process

[Back to main README](README.md)

This document provides the checklist for releasing new versions of
agent-council.

## Automated pre-release check

`bin/pre-release-check` is the canonical preflight script
(`bundle exec rake release:check` runs the same code; use
`bundle exec rake "release:check[rerun_ci]"` for `--rerun-ci`). Run it on `main`
after committing **and pushing** the version and release notes: it requires a
clean tree and `HEAD == origin/main`.

The script checks the newest run of both `ci.yml` and `security.yml` for the
exact HEAD commit:

- If the newest run is still in progress, it watches it.
- If the newest run completed with `success`, it reuses the result.
- Otherwise (no run yet, or the newest completed run failed/cancelled), it
  starts a new run via `workflow_dispatch` and waits for the result.

Use `bin/pre-release-check --rerun-ci` to force fresh CI and security runs even
when HEAD already passed. After dispatching, the script polls for up to about
five minutes for the new run to appear in GitHub's run list, then watches it to
completion.

The script then builds `pkg/release/agent-council-<VERSION>.gem` once and prints
the commit SHA it was built from and the gem's SHA256. That gem file is the
authoritative release artifact; do not rebuild it after tagging. Tagging,
pushing, and `gem push` remain manual steps.

The check requires the [GitHub CLI](https://cli.github.com/) (`gh`). Run
`gh auth status` to verify the login, or `gh auth login` to authenticate.
Listing and watching runs needs Actions read access; dispatching a new run,
including with `--rerun-ci`, also needs Actions write access. The installed
`gh` must support `gh run list --commit`; check with `gh run list --help`.

## Pre-Release Checklist

### 1. Bump version and finalize release notes

Set the release version once (for example, `0.4.0` or `0.5.0.pre.1`); the
commands below reuse it:

```bash
VERSION=0.4.0
bundle exec rake "release:bump[$VERSION]"
```

The task:

- validates that the version is well-formed, at least the current `VERSION`, and
  newer than the latest dated entry in `RELEASE_NOTES.md`, then updates
  `lib/agent_council/version.rb`
- finalizes the unreleased heading in `RELEASE_NOTES.md` (stripping any leftover
  `_No entries yet._` placeholder from the section being finalized;
  `bin/pre-release-check` ignores the placeholder under `## Unreleased` and
  rejects an empty finalized section):
  - for a final release over `## <x.y.z> (unreleased)`, verifies the version
    matches and replaces the heading with `## VERSION (YYYY-MM-DD)`
  - for a prerelease over `## <x.y.z> (unreleased)`, verifies the base version
    matches and inserts `## VERSION (YYYY-MM-DD)` below it (moving the existing
    bullets under the prerelease heading and leaving `_No entries yet._` under
    `## <x.y.z> (unreleased)`; before the final release, replace
    `_No entries yet._` with final notes or consolidate notes under
    `## <x.y.z> (YYYY-MM-DD)`)
  - for an `## Unreleased` heading, inserts `## VERSION (YYYY-MM-DD)` below it
    and leaves `_No entries yet._` under `## Unreleased` for the next cycle
- for a release that may carry breaking changes (see [Version
  Numbering](#version-numbering)), reminds you to make sure `RELEASE_NOTES.md`
  describes any, with migration notes. It compares the version with the latest
  dated release in `RELEASE_NOTES.md` (for a stable version, the latest stable
  one), so finalizing `0.5.0` after `0.5.0.pre.N` gets the reminder too when
  `RELEASE_NOTES.md` has an earlier stable release; with none (a first stable
  release), there is no reminder.
- prints the `git diff`, commit, push, and check commands to run next

Then check code quality and documentation:

- [ ] **Tests**: `PACKAGING=1 bundle exec rspec` passes (`PACKAGING=1` includes
  the specs that build and install the gem)
- [ ] **Lint**: `bundle exec rubocop` reports no offenses (the pre-commit hook
  enabled by `bin/setup-hooks` runs this and the tests, but not the specs that
  need `PACKAGING=1`)
- [ ] **Docs**: Review the diff and check that `RELEASE_NOTES.md`, `README.md`,
  and other docs are accurate and up to date

### 2. Commit, push, and run pre-release checks

If you resume in a new shell at any point from here on, set `VERSION=...` again
first.

- [ ] **Working tree**: Review `git status` for stray or untracked files

- [ ] **Commit and push**:

```bash
git add lib/agent_council/version.rb RELEASE_NOTES.md   # plus any docs you changed
git commit -m "Release version $VERSION"
git push origin main
```

- [ ] **Run pre-release check**:

```bash
bin/pre-release-check
```

Note the build commit SHA and SHA256 it prints. The
`pkg/release/agent-council-$VERSION.gem` file it produces is the authoritative
release artifact (kept under `pkg/release/` so `rake build` and `rake install`
in `pkg/` cannot overwrite it).

- [ ] **Smoke-test the built gem**:

```bash
bundle exec rake release:smoke_test
```

This installs `pkg/release/agent-council-$VERSION.gem` (built by
`bin/pre-release-check`) into a temporary isolated `GEM_HOME` (with
`AGENT_COUNCIL_OPTS` unset and Bundler unbundled), prints the resolved path and
SHA256, and verifies the installed `agent-council`, `agent-council-ps`, and
`pi-models` executables as well as packaged docs, examples, and prompt
templates. The gem is installed with `--ignore-dependencies`, after the
installed gems its declared runtime dependencies resolve to (and theirs,
recursively) are copied into the temporary directory, leaving out default gems,
which load from Ruby's own library directory. Nothing is downloaded, so the
dependencies must already be installed (`bundle install`). A dependency missing
from the gemspec is not found, unless a declared dependency depends on it or it
is a default gem. Pass a path explicitly if needed (for example, to test a gem
built by `rake build`):
`bundle exec rake "release:smoke_test[path/to/agent-council-$VERSION.gem]"`.

- [ ] **Optionally, try it on a real project**: Install the gem, run a council
  in a test project (for example, the smoke-test prompt and config under
  [Running](README.md#running) in the README), then uninstall it. It installs
  into your default gem directory, so uninstall it afterward to avoid shadowing
  your development setup:

```bash
gem install "./pkg/release/agent-council-$VERSION.gem"
# ...run agent-council in a test project...
gem uninstall agent-council -v "$VERSION"
```

### 3. Tag and push

If you resumed in a new shell, set `VERSION=...` again first (or copy the exact
commands printed by `bin/pre-release-check`). Tag the exact commit SHA printed
by `bin/pre-release-check`:

```bash
git tag -a "v$VERSION" -m "Version $VERSION" <build-commit-sha>
git push origin main --follow-tags
```

### 4. Publish gem

Do not rebuild the gem after tagging. Confirm the SHA256 matches what
`bin/pre-release-check` printed:

```bash
sha256sum "pkg/release/agent-council-$VERSION.gem"   # macOS: shasum -a 256 "pkg/release/agent-council-$VERSION.gem"
gem push "pkg/release/agent-council-$VERSION.gem"
```

Verify the new version appears on https://rubygems.org/gems/agent-council.

### 5. GitHub release

Create a GitHub release at
https://github.com/keithrbennett/agent-council/releases/new:

- Select the `v$VERSION` tag
- Title: `Version $VERSION`
- Description: Copy the body of the version's section from `RELEASE_NOTES.md`
  (omitting the `## <version> (<date>)` heading, since the title already has the
  version). Before pasting, join each item's hard-wrapped lines into a single
  line — GitHub renders newlines in release descriptions as line breaks — while
  keeping each list item and nested item on its own line (preserving nested
  indentation) and leaving code blocks and tables unchanged. Only rewrap the
  pasted text, not `RELEASE_NOTES.md` itself.

### 6. Start the next version

Right after publishing a final (non-prerelease) version, bump `VERSION` to the
next patch prerelease (for example, `0.11.0` → `0.11.1.pre`) and add an
`(unreleased)` heading to `RELEASE_NOTES.md`, so local development builds are
distinct from the released gem:

```bash
bundle exec rake release:start_next
git --no-pager diff
git add -u
git commit -m "Start development on 0.11.1.pre"
git push origin main
```

If the next release turns out to be a minor (or major) version instead of a
patch, simply change the `(unreleased)` heading in `RELEASE_NOTES.md` before
running `release:bump`.

## Version Numbering

Follow [Semantic Versioning](https://semver.org/):

- **Major (X.0.0)**: Breaking changes
- **Minor (x.Y.0)**: New features, backward compatible
- **Patch (x.y.Z)**: Bug fixes, backward compatible
- **Pre-release**: `X.Y.Z.pre` in `lib/agent_council/version.rb` during
  development, `X.Y.Z.pre.N` for a published prerelease

While the major version is 0, as now, a minor release may also carry breaking
changes (as 0.2.0 did); patch releases stay backward compatible.

## Rollback

If a critical issue is discovered after release:

1. Yank the gem: `gem yank agent-council -v "$VERSION"`
2. Fix the issue in a new patch version and release following this checklist.

## Notes

- GitHub Actions runs `ci.yml` (RSpec and RuboCop) and `security.yml` on
  pushes and pull requests to `main` and on demand, and `security.yml` also
  weekly; see [CI status](CONTRIBUTING.md#ci-status).
- `bin/setup-hooks` enables the pre-commit hook that runs RuboCop and RSpec
  (see [CONTRIBUTING.md](CONTRIBUTING.md)).
