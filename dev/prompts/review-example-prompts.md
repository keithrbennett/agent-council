# Review Example Prompts

Review every prompt in `examples/prompts/` for defects and substantive
improvements. Report only issues and improvements worth acting on.

**DO NOT EDIT ANY FILES, CHANGE GIT STATE, OR COMMIT.**

## Context to Check Against

Read these files first so you judge each prompt against how `agent-council`
actually runs, packages, and documents it:

- `lib/agent_council/templates/scaffold.md` — shared read-only scaffolding
  passed to every agent (no edits, no remote side effects, `$TMPDIR` for
  scratch, no test/build/coverage/server/DB commands unless the prompt
  explicitly permits them, deliver report as final message).
- `lib/agent_council/templates/analyst_format.md` — report-format addendum
  appended to every analyst prompt (no `#` heading, begin with `##`, metadata
  table prepended automatically).
- `lib/agent_council/templates/consolidate_prompt.md` — consolidation
  instructions (including conditional review sections and how analyst outputs
  are synthesized).
- `README.md` (the sample prompts list and usage instructions) and
  `USE_CASES.md` (links and descriptions of sample prompts).
- `agent-council.gemspec` (which packages `examples/prompts/*.md`) and
  `spec/markdown_line_length_spec.rb` (80-column prose wrapping for tracked
  Markdown).
- `REVIEW_NOTES.md`, if present (do not re-flag accepted risks or non-issues
  unless reasoning no longer holds).

## Evaluation Criteria

Evaluate each prompt in `examples/prompts/` on:

1. **Runtime alignment & contradictions**
   - Conflicts with `scaffold.md`: e.g., asking agents to run tests, linters,
     or tools without explicitly permitting them and noting `$TMPDIR` /
     lightweight concurrent execution; asking agents to write report files
     into the project; or asking for edits or remote mutations.
   - Conflicts with `analyst_format.md` (noting that tiny sanity-check prompts
     may intentionally ask for brief replies, as `README.md` documents).
   - Output structure that fights `consolidate_prompt.md` or omits evidence
     needed for synthesis (such as file/line references or verification
     status).
2. **Portability & first-run usability**
   - Unintended project-specific assumptions (hardcoded project names, paths,
     or repo-relative links like `examples/prompts/...` or `../../...` that
     break when a user runs the prompt from another repository or from the
     installed gem via `$AC_HOME`).
   - Missing preconditions or guards (expected working directory, required
     external CLIs/tools such as `gh`, `pi-models`, or `cov-loupe`, or what
     to report if a prerequisite is missing).
   - Concurrent multi-agent hazards (shared temp paths, heavy full-suite test
     runs across N parallel agents, or unauthenticated API rate limits).
3. **Clarity, effectiveness, and signal-to-noise**
   - Ambiguous, contradictory, or stale instructions, broken Markdown/URL
     syntax, or outdated tool flags/assumptions.
   - Guardrails against common failure modes in review/audit prompts:
     unverified claims, reporting gitignored files or `agent-council-reports/`,
     re-flagging `REVIEW_NOTES.md` items, or burying real bugs under
     micro-style nits.
   - Unnecessary verbosity or duplication that wastes tokens or dilutes key
     rules.
4. **Consistency & documentation accuracy**
   - Consistency of shared conventions and guardrails across sibling review
     prompts (`review-latest-commit-prompt.md`, `review-pull-request-prompt.md`,
     `review-docs-prompt.md`, `release-review-prompt.md`, etc.).
   - Accuracy and completeness of how each prompt is listed and described in
     `README.md` and `USE_CASES.md`.
   - Markdown formatting and 80-column wrapping (see
     `spec/markdown_line_length_spec.rb`).

## Scope and Verification

- Inspect all files in `examples/prompts/` directly; verify every claim
  against the prompt text and the context files above. Do not guess.
- **Respect intentional minimalism:** short sanity-check or illustrative
  prompts (such as `smoke-test-prompt.md`, `two-plus-two.md`,
  `project-name-prompt.md`, or one-line wrapper examples like
  `dnsruby-pull-221-prompt.md`) are meant to stay brief. Do not recommend
  bloating them into full audit prompts; do still report real defects in
  them (broken syntax, misleading paths, doc mismatches).
- Focus on substantive defects and high-value improvements; skip subjective
  phrasing preferences and micro-style nits.
- Do not report on gitignored files or `agent-council-reports/`. Do not run
  test suites, builds, installs, or remote/paid services.

## Report Format

1. **Cross-cutting findings:** defects, inconsistencies, or doc mismatches
   spanning multiple prompts (or between prompts and `scaffold.md` /
   `analyst_format.md` / `README.md` / `USE_CASES.md`).
2. **Per-prompt review:** one `### <filename>` subsection for each file in
   `examples/prompts/`, separating **Defects** (bugs, contradictions, broken
   syntax/paths, portability or concurrency hazards) from **Suggested
   improvements**, ordered by impact. Note explicitly if a prompt has no
   issues.
3. **Prioritized action list:** a short closing summary of the highest-value
   changes to make first.

For every defect or improvement, include:
- Exact file path and line number(s) (with a short quote where helpful).
- Why it matters when a user runs the prompt with `agent-council`.
- A concrete proposed fix or replacement wording.
