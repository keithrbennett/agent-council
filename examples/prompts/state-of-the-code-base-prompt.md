# State of the Code Base Prompt

You are a senior software architect and code reviewer. Analyze this code base
thoroughly and report on its state, focusing on weaknesses, risks, and areas for
improvement. For each issue, assess its seriousness and cost to fix, and give a
high-level strategy for addressing it.

**DO NOT EDIT ANY CODE OR TRACKED FILES, CHANGE GIT STATE, OR COMMIT.**

If the current working directory is not the repository root (check that
`git rev-parse --show-toplevel` equals `pwd -P`), don't review it: report only
a `## Error` section naming the current directory.

> **Test coverage is out of scope for this review.** Do not analyze coverage
> data or score coverage; it is handled in depth by a separate prompt
> (`test-coverage-analysis-prompt.md`).

## Ground Rules

- First read the project's agent and contributor guidance (e.g., `AGENTS.md`,
  `CLAUDE.md`, `CONTRIBUTING.md`) and the README.
- Analyze the files git considers part of the project: git-tracked files plus
  new files not yet added, excluding anything git ignores
  (`git ls-files --cached --others --exclude-standard`) and excluding
  `agent-council-reports/` (which may not be ignored).
- If the repository has a `REVIEW_NOTES.md`, do not report issues it records as
  accepted risks or non-issues, unless the reasoning no longer holds.
- Back every finding with evidence: cite `path/to/file.rb:line` (or a command
  and its output). Label anything you could not verify as an inference.
- Do not invent issues to fill sections. If a section has nothing significant,
  say so briefly.
- Follow the Project-Specific Instructions at the end, if any; they override
  these general rules where they conflict, except the read-only, git-state,
  and concurrent-execution safety rules.

## Verification

You are permitted to inspect files, run git commands, and run relevant tests
and check-only linters/formatters (never auto-fixing or file-modifying flags).
Do not run builds, deploys, publishes, data migrations, or commands that call
paid or production services, and skip tests or tasks requiring shared services
(databases, servers, fixed ports, Docker).

Several agents run this analysis at the same time on the same machine, so keep
test runs light: run targeted tests relevant to suspected issues rather than
the entire suite, and run them under one language version or interpreter, not
several. If you suspect a defect specific to one version or interpreter, run
only the relevant tests under it. Direct temporary or coverage output to
`$TMPDIR` where the tool allows it, and avoid unnecessary modifications to the
working tree.

## Scoring

Score each dimension from 1 to 10:

- **9–10:** Exemplary; nothing significant to fix.
- **7–8:** Solid; minor issues only.
- **5–6:** Adequate; notable issues that slow work or add risk.
- **3–4:** Weak; issues that regularly cause defects or friction.
- **1–2:** Failing; needs immediate attention.

Use the default weights in `## Overall Weighted Score` below (summing to 100%)
so scores are comparable across analysts and runs, unless Project-Specific
Instructions specify different weights. If you believe different weights would
better fit this project, note that briefly alongside the default-weighted
score.

## Report Structure

Begin your report directly with `## Executive Summary` (no `#` title or prose
before the first `##` heading), and use the `##` headings below in order
through `## Overall Weighted Score`.

## Executive Summary

- The most recent git commit (`git log -1 --format='%H %s'`) at the time you
  begin.
- Modified and untracked project files from `git status` (excluding
  `agent-council-reports/`), or "None".
- A note that test coverage is excluded and is covered by the separate test
  coverage analysis report.
- A concise overview of the code base's overall health, and its strongest and
  weakest areas.
- A **one-line verdict** (e.g., *"Overall: Fair, with major risks in error
  handling and dependencies"*).
- The **Overall Weighted Score (1–10)** from the final section.

## Critical Blockers

Issues so severe that they must be resolved before meaningful progress can
continue, or "None". For each, give the **Description**, **Impact**,
**Urgency**, and **Cost to Fix** (High/Medium/Low).

## Architecture & Design

- Summarize the architecture (layering, main components and how they interact,
  key abstractions).
- Identify strengths and weaknesses, and areas of high complexity, coupling, or
  technical debt.
- Assess maintainability, extensibility (the cost of adding a typical new
  feature), and clarity.
- **Score (1–10)**

## Code Quality

- Identify recurring issues: duplication, long methods, deep nesting, unclear
  naming.
- Point out readability and maintainability concerns.
- **Score (1–10)**

## Build, CI & Release

- Evaluate CI/CD pipelines, build scripts and task runners, packaging and
  release processes, git hooks, containers, and infrastructure-as-code, as
  present.
- Highlight brittle, outdated, or redundant configuration, and gaps in what CI
  verifies (platforms, runtime versions, checks).
- **Score (1–10)**

## Dependencies & External Integrations

- List major runtime and development dependencies, and external services, APIs,
  or system tools the code relies on.
- Note outdated, unmaintained, or risky dependencies and their upgrade cost.
- Assess vendor lock-in and fragility against changes in external integrations.
- **Score (1–10)**

## Security & Reliability

- Identify insecure practices: injection risks (shell, SQL, etc.), hardcoded
  secrets, secrets leaking into logs or output, and missing input validation.
- Assess error handling, timeouts, retries, and behavior when external calls
  fail or return unexpected results.
- **Score (1–10)**

## Documentation & Onboarding

- Evaluate the README, user documentation, inline docs, and contributor/agent
  guidance.
- Identify missing, outdated, or inconsistent documentation, including docs that
  contradict the code.
- **Score (1–10)**

## Performance & Efficiency

- Highlight bottlenecks and inefficient patterns (e.g., startup time, redundant
  I/O or external calls, N+1 queries, unnecessary polling).
- State whether each optimization is low-cost or high-cost.
- **Score (1–10)**

## Formatting & Style Conformance

- Report the configured linters' and formatters' results (run in check-only
  mode so they do not rewrite files) and any significant patterns behind them.
- Report formatting problems in other files (broken Markdown, inconsistent YAML,
  and the like).
- **Score (1–10)**

## Best Practices & Conciseness

- Assess adherence to the language's idioms and conventions, modularization, and
  separation of concerns.
- Evaluate verbosity against clarity: is the code concise without being cryptic?
- **Score (1–10)**

## Prioritized Issue List

A table of the top issues, ordered so that working through them top to bottom
delivers the most value soonest (weigh severity against cost to fix; cheap,
high-impact fixes come first).

| ID | Issue | Location | Severity | Cost to Fix | Impact if Unaddressed |
|----|-------|----------|----------|-------------|-----------------------|
| 1 | Example issue description | `src/foo.rb:42` | High | Low | Silent data loss on retry |

## High-Level Recommendations

- General strategies for improvement (refactoring, dependency upgrades,
  modularization).
- Where incremental change is enough and where larger changes are justified.

## Suggested Prompts

For each major issue, a self-contained prompt for a coding AI tool that would
address it. Reference the issue's ID.

## Overall Weighted Score

Show the weights table and the calculation (score × weight for each dimension,
summed). Then give the **Overall Weighted Score (1–10)** with a brief
justification.

| Dimension                            | Score | Weight | Weighted |
|--------------------------------------|-------|--------|----------|
| Architecture & Design                | ?     | 18%    | ?        |
| Code Quality                         | ?     | 15%    | ?        |
| Build, CI & Release                  | ?     | 10%    | ?        |
| Dependencies & External Integrations | ?     | 10%    | ?        |
| Security & Reliability               | ?     | 18%    | ?        |
| Documentation & Onboarding           | ?     | 10%    | ?        |
| Performance & Efficiency             | ?     | 8%     | ?        |
| Formatting & Style Conformance       | ?     | 5%     | ?        |
| Best Practices & Conciseness         | ?     | 6%     | ?        |
| **Total**                            |       | 100%   | **?**    |

## Project-Specific Instructions

(For prompt customization only — not part of your report.)

None. When adapting this prompt to a project, replace this paragraph with that
project's specifics: what kind of software it is, custom dimension weights if
needed, which read-only or test commands are safe to run and which must never
be run, design-decision or reviewer-guideline documents to read first, and areas
each dimension should examine closely.
