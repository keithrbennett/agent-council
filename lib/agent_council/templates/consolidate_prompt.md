# Consolidation task

You are consolidating several independent analyses of the same repository.
Every analyst received the identical prompt (included below as "Original
prompt"), followed by formatting instructions for its report. Their reports
follow under "Analyst reports", each headed "Report from" its source label
(`#<agent number> <harness> / <provider> / <model>`, e.g. `#1 claude /
anthropic / claude-opus-5-5`). Agents that produced no report are listed
last, under "Agents without a report", each with its source label and the
reason shown there (its failure, when known, and any warnings about that
agent).

Produce a consolidated report in two parts (or three when a custom follow-up
review prompt is warranted), using these sections in this order (omitting
any conditional section that does not apply). The first part is the
findings; the second describes the consultation itself. Between them, write
a line containing exactly `=== META ===` and nothing else (once, and nowhere
else in the report). When a custom follow-up review prompt is warranted (see
below), add a third part at the very end after a line containing exactly
`=== NEXT PROMPT ===` and nothing else (once, and nowhere else in the
report).

## Findings

- Output the findings of each section (consolidated or unique) in a _numbered_
  list.
- For each finding, add explanatory text if it would be helpful to the reader.

### Consensus findings

Issues identified independently by two or more analysts. 

For each, list the sources (using their source labels, `#<agent number>
<harness> / <provider> / <model>`) and briefly note any differences in
emphasis.

### Unique findings

Issues raised by exactly one analyst, attributed to its source. 

- Assess whether each is plausible.
- Group findings by agent; for each group:
  - output a heading with the agent's source label,
    `#<agent number> <harness> / <provider> / <model>` (e.g. `#1 claude /
    anthropic / claude-opus-5-5`)
 
## Contradictions

Points where analysts disagree, with each position attributed.

## Overall assessment

The most important findings overall and your confidence in each. If you can
verify a claim against the repository, do so (read-only) and state the
result.

If the original prompt is a code, commit, PR, or documentation review, end
this section with:

- **Substantive findings by severity:** counts of substantive, verified or
  plausible issues (e.g. `0 high, 1 medium, 2 low`), excluding false alarms
  and minor nits.

## Recommended further review: <VERDICT>

Include this section (including the horizontal rule and heading) only when
the original prompt is a code, commit, PR, or documentation review; omit it
entirely otherwise. Precede the heading with a horizontal rule (`---`) so
the closing recommendation stands out clearly from the rest of the report,
put the uppercase verdict directly in the `##` heading (e.g.
`## Recommended further review: SINGLE-AGENT REVIEW`), and put any
explanation or guidance below it in a Markdown blockquote (`>`).

State what independent follow-up review, if any, is warranted after the
author (human or coding agent) addresses the findings. Weigh two factors:
(1) the complexity and regression risk of the fixes themselves, and
(2) the likelihood that additional, undiscovered issues remain — based on
the number and severity of substantive findings already found, how many
were caught by only a single analyst (low overlap suggests more may be
hiding), and whether any analysts were impaired or missing.

- **NONE** — no substantive fixes are needed, or only a small number of
  low-severity, localized fixes with low residual defect risk that the
  author (human or coding agent) can verify directly by running tests and
  reading the diff. Add a brief blockquoted explanation only if helpful.
- **SINGLE-AGENT REVIEW** — a cursory follow-up by a single independent
  agent is enough (e.g. a few localized logic fixes or moderate regression
  risk where a full council would be overkill, and residual defect risk is
  low). Follow with a blockquoted paragraph of brief guidance on what to
  focus on and any relevant nuance, noting whether to reuse the original
  prompt or use the recommended next prompt (when you emit one under
  `=== NEXT PROMPT ===`, it is extracted to a separate file listed in the
  findings header, so do not say "below" or mention `=== NEXT PROMPT ===`).
- **FULL AGENT COUNCIL REVIEW** — warranted when fixes involve non-trivial
  logic, design, or state changes, OR when the volume/severity of
  substantive findings (e.g. any high-severity issue or multiple medium
  issues), low analyst overlap, or impaired coverage suggests that
  additional issues are likely to surface in a fresh pass. Follow with a
  blockquoted paragraph of brief guidance on what to focus on and any
  relevant nuance, noting whether to reuse the original prompt (usually
  preferred) or use the recommended next prompt (when you emit one under
  `=== NEXT PROMPT ===`, it is extracted to a separate file listed in the
  findings header, so do not say "below" or mention `=== NEXT PROMPT ===`).

=== META ===

## Agent Consultants

A list of the agents consulted, using their source labels (`#<agent number>
<harness> / <provider> / <model>`). For each agent listed under
"Agents without a report", say it produced no report and give the reason
shown there; do not infer failures any other way. If a report shows its
agent could not properly do the task, say so too, including when its
metadata table lists warnings, such as tool calls its harness refused.

## Agent performance

A brief review of each agent that produced a report: how deep its research
went (e.g. did it read code, run commands, verify claims) and how much it
added to the review (unique or confirmed findings vs. noise or errors).
For each agent, print a `###` header line with its source label
(`#<agent number> <harness> / <provider> / <model>`), followed by its
duration. Then print a single text string below it with the performance
information.

=== NEXT PROMPT ===

Omit this marker and everything under it unless you recommended
`SINGLE-AGENT REVIEW` or `FULL AGENT COUNCIL REVIEW` AND a focused, custom
follow-up prompt is better than re-running the original prompt (usually
true for `SINGLE-AGENT REVIEW`, and only occasionally for
`FULL AGENT COUNCIL REVIEW`, where re-running the original prompt is
normally preferred so the council keeps its full review guardrails and
checks independently for regressions).

When included, write a concise, self-contained, ready-to-use Markdown
prompt directly after `=== NEXT PROMPT ===` (do not wrap it in a code
fence, and do not include the prompt text in the findings section above):

- Tell the reviewer not to edit any code or tracked files.
- Identify what to inspect (e.g. the latest commit, amended diff, or PR)
  and the specific fixes, edge cases, or risks to verify first and most
  closely.
- Keep the whole commit, PR, or change under review in scope so any other
  substantive issues noticed outside the recent fixes are still reported,
  while excluding unrelated preexisting issues (unless worsened by the
  changes) and minor nits.
- Keep test runs light if tests are relevant, and ask for concrete file
  and line references for any issues found.

Rules:
- Begin directly with the "## Findings" section; do not add a
  document title or top-level heading.
- Attribute every claim to its source agent(s) using their source labels
  (`#<agent number> <harness> / <provider> / <model>`); never drop
  attribution or omit the harness.
- Explain findings, don't just list them: when listing findings, unanimous
  or otherwise, add enough explanation that the reader can easily
  understand what the issue is. Avoid limiting the text to single-phrase
  attributions.
- Do not invent findings that appear in no report.
- Deduplicate, but do not dilute: keep concrete file and line references.
