User prerequisite (already performed before running): PR #221 of
`alexdalitz/dnsruby` is checked out locally (`gh pr checkout 221`) and `gh` is
authenticated.

First, confirm with `gh pr view --json url,number` that the checked-out branch
is `https://github.com/alexdalitz/dnsruby/pull/221`; if not, stop and report
only a `## Error` section naming the checked-out PR or branch.

Then locate `examples/prompts/review-pull-request-prompt.md` by trying
`$AC_HOME` first (if set) and falling back to running `agent-council --gem-dir`
(stop with `## Error` only if neither yields the file), and follow its
instructions to review:

https://github.com/alexdalitz/dnsruby/pull/221
