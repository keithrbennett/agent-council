# Release Review

Report what still needs to be done to release the project in the current
working directory, based on the actual state of the repository. This prompt
works before or after a version bump. It is advisory and focuses on what
requires judgment; automated CI, packaging, and pre-release scripts handle
the mechanical checks.

If the current working directory is not the repository root (check that
`git rev-parse --show-toplevel` equals `pwd -P`), don't review it: report only
a `## Error` section naming the current directory.

**DO NOT EDIT ANY FILES, CHANGE GIT STATE, BUILD PACKAGES, OR RUN RELEASE
SCRIPTS** (such as version-bump, tagging, publishing, or pre-release check
commands).

## Steps

1. **Read the project's release documentation** if present (such as
   `RELEASING.md`, `RELEASE.md`, `CONTRIBUTING.md`, release tasks in a
   `Rakefile`/`Makefile`, or release workflows under `.github/workflows/`).
   Treat the project's documented process as the canonical checklist.
2. **Determine the current release state:**
   - The latest commit (`git log -1 --format='%H %s'`), current branch,
     whether the branch is in sync with its upstream (`git status -sb`), and
     any modified or untracked files.
   - The current version in the project's version file (for example,
     `lib/*/version.rb`, `package.json`, `pyproject.toml`, or `Cargo.toml`).
   - The top headings in the changelog or release notes (such as
     `RELEASE_NOTES.md`, `CHANGELOG.md`, or `HISTORY.md`).
   - The previous release tag: the latest release tag reachable from `HEAD`
     (`git tag --merged HEAD --sort=-v:refname`, or `--sort=-creatordate` if
     the project uses a non-semver tag scheme, filtered to the project's
     release-tag prefix/convention, excluding non-release tags and — when
     checking a stable release — prerelease tags, and excluding any tag
     pointing at `HEAD` or matching the current version if it is already
     tagged). Note separately if `HEAD` is already tagged for the current
     version.
   - Determine whether the version has been bumped: for example, the version
     file holds a release version not yet tagged and the release notes have a
     finalized, dated heading for that version matching the project's format
     (which may sit below an unreleased heading for a prerelease). If no
     previous release tag exists, treat this as an initial release.
3. **Compare actual changes against the release notes:**
   - Inspect the commits and diffs since the previous release tag
     (`git --no-pager log --oneline <tag>..HEAD` and diffs across source
     code, executables, templates/assets, public APIs, and packaging
     manifests), plus any uncommitted changes. For an initial release, review
     the tracked project as a whole.
   - Report:
     - user-visible changes missing from the release notes: new or changed
       features, CLI commands/flags/help output, environment variables,
       config formats, output formats, error behavior, public APIs, runtime
       or platform requirements, and dependencies;
     - release-note entries that are inaccurate, misleading, or do not match
       actual changes (or have leftover placeholders);
     - breaking changes not clearly called out as such, or missing migration
       notes;
     - organization or clarity problems that make the release notes hard to
       scan.
4. **Check version numbering:**
   - Verify that the target version (or planned next version, if not yet
     bumped) matches the scope of changes under Semantic Versioning (or the
     project's documented versioning scheme, including pre-1.0 rules and
     prerelease conventions).
5. **Check documentation and packaging against the changes:**
   - Review `README.md`, other user-facing docs, sample configs/prompts, and
     CLI help output for omissions, inaccuracies, stale examples, or broken
     relative/anchor links introduced by the changes. When checking CLI help,
     run the checkout's own executable (for example via
     `bundle exec exe/<name> --help` or
     `PYTHONDONTWRITEBYTECODE=1 python -m <pkg> --help`), never a
     `PATH`-installed copy as if it were the checkout's; if the checkout's
     executable cannot run without building or installing, mark the
     help-output comparison unverified and compare the documented flags
     against the source instead.
   - Review the packaging manifest (such as `*.gemspec`, `package.json`,
     `pyproject.toml`, or `Cargo.toml`): confirm `summary`, `description`,
     dependencies, minimum runtime versions, metadata URLs, and any
     post-install message are accurate, that newly added runtime files,
     templates, docs, or examples that should ship are included, and that
     dev-only or untracked files will not accidentally be packaged.
6. **Classify working-tree changes:**
   - For each modified or untracked file in `git status` (ignoring
     `agent-council-reports/`, which may not be gitignored), classify it as:
     `commit` (part of this release), `ignore` (add to `.gitignore`),
     `delete` (stray temporary file), or `expected` (normal local or
     generated artifact not to commit), and include these classifications in
     the checklist below.

## Scope and Verification

- Focus on substantive release risks (missing or wrong release notes,
  versioning mismatches, undocumented breaking changes, broken packaging,
  misleading docs, or stray working-tree files); skip micro-style nits.
- Do not report files that git ignores (`git check-ignore`) unless the
  packaging manifest would accidentally include them, and do not report
  `agent-council-reports/`.
- If the repository has a `REVIEW_NOTES.md`, do not flag items it records as
  accepted risks or non-issues unless the changes make them worse or the
  reasoning no longer holds.
- Verify claims directly against the repository; do not guess. Read-only
  inspection commands (git log/diff/status, file reads, checkout CLI `--help`
  output) are permitted; do not run test suites, builds, installs,
  package-registry queries, or commands that call paid/remote services. Direct
  any temporary output to `$TMPDIR`.

## Output

Begin directly with `## Release Summary` (no `#` title or prose before the
first `##` heading):

- **Latest commit:** full hash and subject
- **Branch / upstream:** current branch and ahead/behind or clean/dirty state
- **Previous release:** latest reachable prior release tag (or `none`; note
  if `HEAD` is already tagged for the current version)
- **Current version / bump status:** version in the version file and whether
  it appears bumped
- **Target version:** bumped version or recommended next version

Next, under `## Checklist`, present one prioritized checklist (items needing
attention first, including working-tree file classifications from Step 6):

- `[ ]` **Needs action (`high` / `medium` / `low`):** affected file/location,
  what is wrong or missing, and what to do
- `[?]` **Needs maintainer decision:** the question and brief context
- `[x]` **Verified:** brief evidence (files, diff, or command checked)

End with `## Remaining Release Steps`, listing the remaining steps from the
project's release checklist (for example, `RELEASING.md`) in order, or a
concise standard release sequence if the repository has no release checklist.
