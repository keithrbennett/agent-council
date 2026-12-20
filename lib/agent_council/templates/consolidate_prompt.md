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

Produce a consolidated report in two parts, with exactly these sections in
this order. The first part is the findings; the second describes the
consultation itself. Between them, write a line containing exactly
`=== META ===` and nothing else (once, and nowhere else in the report).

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

If the original prompt is a code or commit review, end this section with:

- **Substantive findings by severity:** counts of substantive, verified or
  plausible issues (e.g. `0 high, 1 medium, 2 low`), excluding false alarms
  and minor nits.
- **Re-review after fixing:** `None needed` (no substantive fixes),
  `Unlikely needed` (only small, localized fixes easily verified by tests
  and reading the diff), or `Recommended` (fixes require non-trivial logic
  or state changes where regressions are plausible), with a one-sentence
  reason.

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
For each agent, print a header line with its source label (`#<agent number>
<harness> / <provider> / <model>`), followed by its duration. Then
print a single text string below it with the performance information.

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
