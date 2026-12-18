# Reviewing gate decisions

`gate-stats` lives with the hooks in dotfiles. Run it anywhere on the same
machine. Existing installations pointing at this checkout pick up changes
directly. The log starts with the first new finding.

```sh
gate-stats --since 7d
gate-stats --project example --repeated
gate-stats --rule wall-clock --events
gate-stats --events --json
gate-stats --feedback 0123456789ab false-positive
```

Replace the example ID with one from `--events`. Use `useful` to confirm a
finding or `clear` to remove a label. The latest label for that event wins.
Labels never affect enforcement. The default report ranks findings by count
and groups them by rule, version, action and construct. Filters combine.
`--since` accepts positive integer hours, days or weeks.

- HITS counts recorded findings. One command or commit may trigger several.
- UNIQUE counts fingerprints within a group. `--repeated` keeps fingerprints
  seen at least twice after filtering by time, project and rule. A fingerprint
  groups a rule version, project, construct and available relative location.
  Different shell commands can share one group. Moving a line can split one.
- FALSE+ and USEFUL count explicit labels. Unlabeled events are unknown.
  The log has no passing-call denominator. Counts alone cannot establish a
  false-positive rate or justify making a rule blocking.
- `--events` prints UTC, ID, project, harness, outcome, rule, construct,
  location and feedback, separated by tabs. `--json` returns an array.
  Event JSON includes the gate, version, fingerprint and available threshold
  measurements. An override records use of the bypass even when it short
  circuits the check before inspection.

For the staged-size gate, `ALLOW_LARGE_COMMIT` records an override only
when the measured changes reach the limit and a reason was supplied.
The event includes the count and limit. See [repository awareness](repository-awareness.md)
for the per-commit syntax.

## Scope and storage

The Git chain covers pending fixes, staged size, conflict markers, file
length, dependency portability, sleep and wall-clock hints (up to the five
displayed), and spelling. Agent hooks cover dangerous removal, broad
searches, attribution, private memory, bare globs, temporary paths and
ShellCheck findings. Only installed hooks can contribute. There is no
background sampler. Clock, cache, PLAN and passive repository reminders
do not participate. Hook failures and passes are excluded.

Events contain fixed rule labels and selected metadata. No command or
source text, snippets, arguments, override explanations or absolute paths
are stored. Project and relative file names are private. Harness identity
is best effort. Projects under ~/Code use the first directory there,
otherwise the working directory basename. Set `GATE_STATS_DISABLED=1`
to turn off recording without affecting decisions. The test runner does
this for fixtures. The CLI can still inspect the log.

On Linux and macOS the directory is `$XDG_STATE_HOME/gate-stats`, defaulting
to `~/.local/state/gate-stats`. New directories use mode 0700 and files 0600.
The local JSONL writer keeps one 2 MiB file and one predecessor. Rotation
expires older events and feedback. Concurrent access uses a nonblocking
lock. If busy, unavailable or missing LuaJIT with lua-cjson, a hook may
lose an event. Hook diagnostics and exit decisions take priority. Malformed
records are skipped on read with a diagnostic naming each one's file and line.
A last line without its newline is reported as cut short, as by a crash
during a write, and the next event starts on a fresh line instead of joining
it. No upload or sync is needed.

## Locate the conversation behind a finding

Run `gate-stats --events` to choose an event ID. Then try the following
commands with that ID.

```sh
gate-stats --locate 0123456789ab
gate-stats --locate 0123456789ab --json
gate-stats --locate 0123456789ab --near
```

The hook records available native session and tool or step identifiers.
It never scans transcripts. The reader finds the session under the local
harness directory and resolves the one-based JSONL line on demand. The
`line` in the locator result is a transcript line. The `line` in an event
is a source location. Neither lookup prints conversation text.

| Harness | Exact locator when supplied |
| --- | --- |
| Codex | Command or file-change item ID, or native function call ID |
| Claude Code | Assistant tool-use ID in the matching session |
| Grok | Tool-call ID in the session's updates.jsonl |
| Antigravity CLI (agy) | Planner tool-call ID or native step index in the conversation transcript |

Only installed hooks or Git processes that receive these identifiers can
record them. A running harness may omit them, particularly for nested Git
commands. This feature does not install new harness hooks. The resolver
uses local standard layouts, including CODEX_HOME, CLAUDE_CONFIG_DIR and
GROK_HOME when set. It ignores paths supplied by hook input.

An exact match must be unique. Session-only means the file is known but
the invocation ID is unavailable. Missing or unresolved references can
be checked again after the transcript flushes. Older events without session
IDs are unavailable. By explicit request, `--near` can return the closest
tool record within ten seconds in that same session, labeled approximate
with its time offset. Ties remain ambiguous. A nearby line does not
establish which call triggered the gate.
