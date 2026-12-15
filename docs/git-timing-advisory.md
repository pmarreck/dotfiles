# Staged timing advisory

The shared pre-commit and pre-merge hooks run this advisory through
`bin/git-staged-gates`. To preview it from any repository with staged work,
run `luajit ~/dotfiles/bin/git-timing-advisory.lua`. Findings and scanner
failures leave the other checks and the commit decision intact.

The scanner shows up to five locations without printing source. It checks
added lines in Zig, Rust, Elm, JS (including MJS, CJS and JSX), Roc, Bash
(including extensionless scripts), WAT and WAST. It also looks for newly
introduced clock and sleep import names in the first MiB of core Wasm
binaries. No module is executed. A new import alone cannot show its purpose.

Use CPU time or comparable retired instructions for resource budgets.
For algorithmic growth, prefer verified operation counts. Reserve wall time
for a generous watchdog. In tests, inject clocks and use completion events.
See the shared `performance-profiling` skill for counter selection.

Ignore legitimate app clocks, deadlines and watchdogs. Obvious same-line
timeout cues and ordinary timer callbacks generally stay quiet. A promise
that just delays resolution can still trigger a sleep hint. Local patterns
can miss aliases, split expressions and custom wrappers, and can misread
comments or strings. Add small examples to `bin/test/git-timing-advisory_test`
when a pattern needs adjustment.
