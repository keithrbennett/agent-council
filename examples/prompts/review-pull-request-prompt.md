# Review Pull Request

Review the GitHub pull request for the branch checked out in the current
working directory. Report only issues needing addressing.

The user has checked out the PR's head branch (for example with
`gh pr checkout <number>`) before starting this run. Use the local checkout
for reading and searching code; use the `gh` CLI only for what exists only
on GitHub.

## Gathering the PR

- For the PR's metadata and review summaries, run
  `gh pr view --json number,title,body,author,baseRefName,headRefName,headRefOid,files,reviews,reviewDecision,statusCheckRollup`,
  and for its discussion, `gh pr view --comments`. Read inline review comments
  with `gh api --paginate repos/{owner}/{repo}/pulls/<number>/comments`; without
  `--paginate` only the first 30 are returned. To tell resolved threads from
  open ones, query `reviewThreads` via `gh api graphql` using the repo owner,
  name, and PR number:

  ```bash
  gh api graphql -f owner='<owner>' -f repo='<repo>' -F pr=<number> -f query='
    query($owner: String!, $repo: String!, $pr: Int!, $after: String) {
      repository(owner: $owner, name: $repo) {
        pullRequest(number: $pr) {
          reviewThreads(first: 100, after: $after) {
            pageInfo { hasNextPage endCursor }
            nodes {
              isResolved
              comments(first: 50) {
                pageInfo { hasNextPage endCursor }
                nodes { path line body }
              }
            }
          }
        }
      }
    }'
  ```

  Paginate `reviewThreads` with `-f after=<endCursor>` while the outer
  `pageInfo.hasNextPage` is true (`$after` paginates `reviewThreads` only). If
  any thread's inner `comments.pageInfo.hasNextPage` is true (more than 50
  comments in one thread), cross-reference the full inline comment list from
  the paginated REST call above and note any remaining truncation in
  `## Verdict`. If you cannot fetch all threads or comments, say so in
  `## Verdict`.
- Take the PR's changes from `gh pr diff`; it is authoritative even if the
  local base branch is stale.
- For failing checks, read their URLs from the `statusCheckRollup` fetched by
  `gh pr view` (or from `gh pr checks` output). For GitHub Actions check URLs,
  extract the `<run-id>` and inspect failures with
  `gh run view <run-id> --log-failed` (saving large logs to `$TMPDIR` if needed
  for searching); report non-Actions failing checks by name and URL.
- Compare `git rev-parse HEAD` with `headRefOid`. If they differ, or there
  are uncommitted changes, note that in `## Verdict` and verify disputed lines
  against `gh pr diff` rather than trusting stale local files.
- If `gh` is missing, unauthenticated, or finds no PR for this branch, don't
  review: report only a `## Error` section with the command and its error.
  Reach GitHub only through `gh`: no `curl`, `wget`, or other HTTP client
  against the API or web pages, which unauthenticated allows only 60 requests
  an hour, shared by all concurrent agents.
- Do not run `gh pr checkout`, `git fetch`, `git pull`, or anything else that
  changes git state, and do not post comments, reviews, or approvals.

## Evaluation

Evaluate whether the changes are:

- Correct and complete, including edge cases and error paths.
- As simple as practical.
- Consistent with the PR's stated intent, with no unrelated changes.
- Consistent with the code base's existing architecture, naming, and idioms.
- Accompanied by appropriate tests and documentation updates.
- Compatible: changes to public interfaces (CLI options, APIs, output
  formats, configuration) are intended, and incompatible ones are recorded
  where the project records them (changelog, release notes, version).

The PR description may describe an implementation strategy rather than the
underlying problem. Infer the intended outcome and assess whether a better
solution would be appropriate.

Also report:

- Review comments that remain unaddressed by the current head.
- Failing CI checks, with your assessment of whether this PR causes them.

## Scope

- Report only issues introduced by the PR. Do not report preexisting issues
  unless the PR introduces or worsens them.
- Don't review or report on files that git ignores, or on
  `agent-council-reports/` (agent-council's output, which may not be
  ignored).
- If the repository has a `REVIEW_NOTES.md`, don't report issues it records as
  accepted risks or non-issues, unless the PR makes one worse or its reasoning
  no longer holds.
- You may suggest improvements to the PR title and description.
- Follow the Project-Specific Instructions section at the end, if any; it
  overrides these general rules where they conflict, except the read-only,
  git/GitHub mutation, and concurrent-execution safety rules.

## Verification

Investigate thoroughly before reaching conclusions.

You are permitted and encouraged to inspect files, run Git commands, execute
relevant tests and linters, and reproduce suspected defects.

Several agents run this review at the same time on the same machine, so
keep your test runs light: where you can, run the tests relevant to the
change rather than the whole suite, and run them under one language
version or interpreter, not several. If you suspect a defect specific
to one version or interpreter, run only the relevant tests under it.

**DO NOT EDIT ANY CODE OR TRACKED FILES, CHANGE GIT STATE, OR COMMIT.**

Tests and linters that generate temporary files or coverage data are permitted
(builds are not); direct their output to your scratch directory (`$TMPDIR`)
where the tool allows it. Avoid unnecessary modifications to the working tree.

## Report

Begin directly with `## Verdict` (no `#` title or prose before the first `##`
heading), stating the PR number, title, `headRefOid`, any mismatch with local
`HEAD` or uncommitted changes, and a one-line verdict: ready to merge, needs
minor changes, or needs significant changes.

Then list the issues under `## Issues`, most severe first, each marked with a
severity (`high`, `medium`, or `low`) and whether it is blocking or
non-blocking. For each issue, identify the affected file and location,
explain the problem and its impact, and propose a fix. Say how you verified
it (for example, a reproduction or a test run), or that it is unverified.

If you find no issues, say so, and mention any limits of the review.

## Project-Specific Instructions

(For prompt customization only — not part of your report.)

None. When adapting this prompt to a project, replace this paragraph with that
project's specifics (such as commands that are safe to run, architecture docs
to read first, or high-risk areas to inspect closely).
