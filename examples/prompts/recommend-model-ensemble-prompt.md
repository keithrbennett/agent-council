# Recommend a Model Ensemble

Discover the available `pi`-harness provider/model entries with
`pi-models --json`, then recommend a small `harness: pi` ensemble for the
user's task and constraints. (Copy and fill in the `## Inputs` placeholders
before running.)

## Inputs

- **Task:** [Describe the task, such as code review]
- **Number of agents:** [How many recommendations to make]
- **Priorities:** [Optional: for example, insightful findings, speed, cost,
  provider diversity]
- **Unavailable providers or models:** [Optional: list any that do not work]
- **Current config:** [Optional existing `agents:` / `consolidator:` YAML]
- **Available models (fallback):** [Optional `pi-models --json` output if
  `pi-models` is not available to agents]
- **Other constraints:** [Optional]

## Instructions

1. First check `## Inputs`: if **Task** or **Number of agents** still contains
   an unfilled `[...]` placeholder (or is blank), stop and report only a
   `## Error` section listing which required inputs need to be filled in before
   running; do not guess. Treat an unfilled `[...]` placeholder in any optional
   input (including **Available models (fallback)**) as not provided.
2. Run `pi-models --json` to discover the provider/model entries available
   to pi: those of the providers the user has set up credentials for. Use
   this as the source for model names and listed attributes, but do not
   assume every entry is covered by the user's plan. Exclude any providers or
   models the user marked unavailable. If `pi-models` is not installed, fails,
   or returns an empty catalog, use **Available models (fallback)** from
   `## Inputs` if provided; otherwise stop and report only a `## Error` section
   naming the command and failure (or empty catalog) and noting that the model
   list must be provided in **Available models (fallback)**. Do not invent
   models.
3. Recommend exactly the requested number of agents and one consolidator,
   choosing only from the discovered `pi` catalog. If a current config is
   provided, use it as the baseline and explain any meaningful changes; if it
   contains non-`pi` harness entries (e.g. `claude`, `codex`, `opencode`), do
   not silently rewrite them to `harness: pi` — either keep them as-is and
   note that only `pi` entries were checked against `pi-models`, or explain
   explicitly why you are proposing a `pi` replacement.
4. Optimize the full ensemble for the stated priorities. When provider
   diversity matters, spread recommendations across distinct provider routes
   where practical. Prefer different underlying model families too, since
   multiple routes to the same model may provide less useful independent
   feedback.
5. Balance capability with speed. A useful ensemble can combine a strong
   primary reviewer, a fast broad pass, and one or more independent deep or
   critical reviews. Avoid making every selection a slow, heavyweight model.
6. Assign each recommendation a clear role and briefly explain why it fits.
   Note meaningful tradeoffs, such as a slower model reserved for
   consequential changes.
7. Do not infer subscription quotas, actual latency, or cost from provider
   names alone. State when a recommendation depends on an assumption about the
   user's subscriptions or plan limits.
8. If browsing is available and current capability claims affect the choice,
   verify them with reliable, preferably primary sources. Cite factual claims
   near where they appear. Separate source-backed claims from judgment based
   on the user's priorities. If browsing is unavailable, say that the ranking
   is based on the discovered catalog and general model-family knowledge.
9. Begin your report directly with `## Recommendations` (no `#` title or prose
   before the first `##` heading). Keep the result concise and actionable: use
   a table with provider, model, and role/reason for each agent and the
   consolidator, followed by a short explanation of the overall mix.
10. End with a `## Suggested Config` section containing a fenced `yaml` code
    block with a ready-to-copy config of this shape (mapping each
    `pi-models --json` entry's `provider` to `provider` and its `id` to
    `model`):

    ```yaml
    agents:
      - harness: pi
        provider: ...
        model: ...
    consolidator:
      harness: pi
      provider: ...
      model: ...
    ```

    Ensure every `harness: pi` provider/model pair in the YAML appears verbatim
    in the discovered catalog and preserve the requested number of agent
    entries.
