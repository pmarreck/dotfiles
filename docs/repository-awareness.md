# Repository awareness

`repo-awareness` measures Git state once and presents it through small harness
adapters. It never fetches, stages, commits, pushes or runs tests.

The default dirty-work reminder starts at 500 non-Markdown added plus removed
lines and repeats at most hourly. Stage a focused change with its tests and run
the required checks for that increment before committing. If other working
tree edits could affect the result, test the staged increment in isolation.
Keep existing coverage and required checks intact.

The pre-commit gate refuses 4,000 or more staged non-Markdown line changes
across the commit, counting additions and removals. It uses Git's effective
index and preserves staged and unstaged work on refusal. It leaves room to
commit a smaller, independently green subset of a large working tree. The
line budget measures text churn. It does not run the required checks.

When splitting would break a single change, give the reason on that command:

```sh
ALLOW_LARGE_COMMIT="Regenerate parser tables together with the grammar" git commit -m "Update grammar and parser tables"
```

Keep the variable local to that invocation. Exporting it would also exempt
later commits in the same environment. Blank values and common switches
such as `1`, `yes` and `true` do not qualify. The gate still measures the
index and warns when the exception applies. All other gates and required
tests remain in effect. `gate-stats --rule staged-lines --events` reports
the decision even if a later gate stops the commit. The log omits the
reason, but your shell history may retain it.

The primary count is the net diff between HEAD and the working tree, plus
untracked text. Staged changes are reported separately, because staged edits can
be undone in the working tree without removing them from the index. Either count
can trigger the reminder; they are not summed, which would double-count ordinary
staged work. Binary files and unmeasured inputs are reported separately. An unborn
repository counts current tracked file contents, including edits after staging.
Untracked reads have a shared 4 MiB budget and exclude symlinks. The count is a
useful bounded estimate, not a claim to have read every byte in the repository.

Two or three outgoing commits, or any incoming commits, produce an hourly
advisory. At four outgoing commits the advice escalates to a push checkpoint.
It directs the agent to push once required checks pass and it has authorization,
or tell the owner what blocks the push. A newly reached tier appears at the
next sample. Active sessions repeat the reminder after 20 minutes for 4–9
commits, 10 minutes for 10–15, and 5 minutes for 16 or more.

The post-commit hook reports current counts and uses the same push checkpoint.
Git's branch update gate permits up to eight unpushed commits on a branch with
a cached remote-tracking upstream. It counts commits unreachable from any
remote-tracking ref. For example, merging ten commits from a fork's upstream
adds only the new merge commit to the count. A fast-forward to that same
upstream adds none. The gate refuses a branch update that would grow
the backlog beyond eight, including a ninth commit. A branch already over the
limit can still reduce its backlog or replace its tip without increasing it.
Fetching and pushing can advance the cached upstream. A missing upstream
means the count is unknown.

## Host configuration repositories

Some repositories configure the machine itself rather than a project: a NixOS
flake checkout, or a dotconfig repository that may hold a nix-darwin flake.
Agents rarely work inside them, so the per-repository checkpoint above never
sees their drift, and unpushed commits there can sit on one disk for weeks where
the other hosts cannot pull them. The hook therefore also reports drift in this
host's configuration repositories, whatever the session's working directory,
even outside any repository.

They are found mechanically: the Git checkout containing `/etc/nixos` (followed
through a symlink into a subdirectory) and `$XDG_CONFIG_HOME` (default
`~/.config`) when that directory is itself a repository's top level, not merely
inside one. A host that rebuilds from a checkout neither path reveals lists it
in `REPO_AWARENESS_HOST_REPOS`, colon-separated. `REPO_AWARENESS_NIXOS_DIR`
replaces `/etc/nixos`, for tests.

A repository is reported when it has any unintegrated remote commits, or
unpushed commits whose oldest is at least `REPO_AWARENESS_HOST_AGE` seconds old
(default one day) or that number at least `REPO_AWARENESS_HOST_AHEAD` (default
10). A fresh local commit during ordinary work is not drift. The report names
each repository, its counts and the age of its oldest unpushed commit, and asks
for a privacy check before pushing. Repositories without an upstream are
skipped. Drift is measured at most every ten minutes while absent, a warning
repeats at most every `REPO_AWARENESS_HOST_INTERVAL` seconds (default four
hours) while drift persists, and compaction forces the next event to repeat it.
Host state is per session, separate from repository state, under the same state
directory.

```sh
repo-awareness --host          # print the report, if anything is drifting
repo-awareness --host --json   # {"count": N, "repos": [...]}
repo-awareness --host-repos    # list the discovered checkouts
```

### Keeping incoming counts current

The hook never fetches, and the nightly fleet maintenance only covers `~/Code`,
so without help a host configuration checkout's "behind" count stays frozen at
its last manual pull. `host-config-fetch` runs `git fetch` in each repository
`repo-awareness --host-repos` lists. It never merges, rebases or touches a
working tree, refuses credential prompts (`GIT_TERMINAL_PROMPT=0`, SSH
`BatchMode`), bounds each fetch with a timeout, keeps going past a failed fetch,
then prints the drift report. Its exit status counts failed fetches.

`install-host-config-fetch` schedules it daily on every supported host: on Linux
it links the committed `systemd/user/host-config-fetch.{service,timer}` units and
enables the timer, which catches up after downtime (`Persistent=true`); on macOS
it writes the `dotfiles.host-config-fetch` LaunchAgent (daily at 03:45 and at
login), logging to `~/Library/Logs/host-config-fetch.log`. Reinstalling is a
no-op, a foreign Linux unit is never replaced, and a changed LaunchAgent is kept
as a timestamped backup. `--run-now` also runs one fetch through the scheduler.
A NixOS or nix-darwin host can instead declare the same job in its system
configuration, as Thelio does for fleet maintenance.

```sh
install-host-config-fetch --run-now
host-config-fetch --dry-run    # list what it would fetch
journalctl --user -t host-config-fetch     # Linux log, by identifier: journald can
                                           # drop the unit tag from a child's last line
```

## Configuration

```sh
git config repoAwareness.dirtyLines 500
git config repoAwareness.dirtyInterval 3600
repo-awareness --json --repo .
repo-awareness --commit --repo .
repo-awareness --staged-gate --repo .
install-repo-awareness-hooks
```

`REPO_DIRTY_LINES` and `REPO_DIRTY_INTERVAL` override the corresponding Git
settings. Positive integer values are required; invalid values use the defaults.
State lives under `$XDG_STATE_HOME/repo-awareness`, or
`$HOME/.local/state/repo-awareness`. Each repository/session gets independent
state and a nonblocking lock. Ordinary events sample at most every 30 seconds;
reminder deadlines and compaction bypass that cache. Clock rollback permits a
fresh reminder. Tests inject `REPO_AWARENESS_NOW`; normal operation uses wall time.

The installer preserves unrelated configuration and stores a backup before
replacing each changed file. Repeated installation is a no-op. It replaces the
older Git-status and Git-drift notifications, not time, inbox or safety hooks.
It does not change hook trust approvals; reload/restart a harness and accept its
hook configuration review if that harness requires one.
The implementation uses POSIX shell tools and `flock` through LuaJIT. Linux is
tested; macOS uses its corresponding open flags but has not been qualified for
this change. Native Windows is not covered; WSL uses the Linux implementation.

## Harness events and limits

| Harness | Regular delivery | Compaction recovery |
|---|---|---|
| Codex | PostToolUse, UserPromptSubmit | SessionStart with source `compact` |
| Claude Code | PostToolUse, UserPromptSubmit | SessionStart with source `compact` |
| Grok Build | PostToolUse, PreToolUse | PostCompact marks pending; next supported tool hook delivers |
| Gemini CLI | AfterTool, BeforeAgent | PreCompress marks pending; next supported event delivers |

Grok imports Claude hooks by default. Its `GROK_SESSION_ID` identifies the host
even for an imported adapter, so a prompt event that discards context cannot
consume the pending reminder. Both hook sources share the debounce state.
Gemini's precompression marker may also produce a reminder after an abandoned
compression; it is deliberately an advisory, not a claim that compaction finished.
Neither fallback guarantees injection before the very first postcompaction model
call. Configuration tests verify emitted hooks and simulated payloads; they do
not establish delivery inside every installed harness version.

The global Git dispatcher and the repository-budget wrapper preserve existing
post-commit hooks. The wrapper also covers custom hook directories. Native Git
invoked with a different custom hook directory can bypass the shared dispatcher;
this remains an accidental-error control, not an adversarial sandbox.

## Cached test evidence before pushing

Do not turn a push into an unannounced full test run. The hard gate
checks already-successful Nix check outputs for each **pushed commit tip**, rather
than accepting an unrelated checkout's last green result. `nix path-info` does
not build or substitute outputs. Evaluation must also disallow import-from-
derivation builds, remain offline and have a bounded timeout. Absent or stale
evidence needs an explicit diagnosis, not an automatic rebuild.

`git-push-evidence` reads the actual ref updates supplied by Git. Every changed
tip must qualify; annotated tags resolve to their commits. Deletions and unchanged
refs need no evidence. Intermediate commits are not individually qualified: the
gate establishes the tested state at each published tip. Dirty working files
never substitute for the pushed source. Bare repositories and tags of noncommit
objects are refused rather than falsely labeled tested.

Declare required attributes in a tracked `.push-checks` file, one
`checks.SYSTEM.NAME` per line. Blank lines and `#` comments are allowed. Without
that file, the gate uses the current host platform's `checks.*` entries in the
committed `.mechatron-prime/targets` manifest. The host is identified from the
LuaJIT runtime's OS and architecture; cross-OS checks stay with CI. Packages are
not accepted as test evidence. Explicit declarations can require other platforms
too, provided their successful outputs have been obtained from trusted builders.
An explicit owner-configured `git config --add pushEvidence.check ATTRIBUTE`
overrides file selection. Missing declarations or missing flakes refuse the
push and explain what is needed; they never imply a green suite. The check list
must describe the complete required suite, including applicable integration
checks. Only the owner changes its scope; agents must not reduce it to pass.

A documentation change reuses the last code commit's evidence. That reuse is
wrong when the checks read the file. Name those paths in a tracked
`.push-test-inputs` file, one relative path or single-segment glob per line
(`plans/*.md` matches `plans/cli.md` and not `plans/sub/cli.md`). Blank lines
and `#` comments are allowed. `git config --add pushEvidence.testInput PATTERN`
adds patterns for one clone. A change to a named path keeps the full rule.
So does a documentation file whose path names tests, fixtures, data or
examples. A pattern that leaves the tree, or a `**` glob, refuses the push.
When the code commit's checks were never built, because `./test` ran only at
the documentation tip, the tip's own checks are accepted instead: they cover
the documentation too.

Darwin checks follow the fleet's Mac builder switch, which Mechatron Prime CI
owns. While the Mac builder is included, a declared `checks.*-darwin.*`
attribute is required like any other. When `mechatron-ci darwin status --json`
reports it excluded, a push or `--check` may skip missing Darwin checks, and
only those. Every other check is verified first, and the output lists each
skipped check. A skipped Darwin check must still evaluate, since evaluation
needs no Mac builder. The limit is 10 code commits since the last commit whose
Darwin checks passed; documentation-only commits do not count. The gate
records each commit whose Darwin checks pass under
`refs/push-evidence/darwin-verified/` in the clone that verified it, so a
clone without a recent record asks for an override sooner. Past the limit,
`PUSH_EVIDENCE_DARWIN_OVERRIDE="TIP: reason"` skips them for that one tip; the
gate prints it and logs it privately under
`$XDG_STATE_HOME/push-evidence/darwin-overrides.jsonl`, one JSON record per
line with schema `darwin-override/1`, time, repository, tip and reason.
Overrides logged before 2026-12-18 stay in the TSV file `darwin-overrides.log`
beside it, unchanged. An unreachable,
slow or malformed status means included, so nothing is skipped.
`git config pushEvidence.darwinClient` names another client command.
Counting history rather than pushes keeps racing, failed and repeated
pushes harmless: Git serializes ref updates, and a push that loses a race
rebases onto the winner, whose commits then count too.

```sh
# Preferred complete preparation: build/reuse Nix, then run host-only checks.
./test
# Nix-only preparation remains available for repositories without host checks.
git-push-evidence --prepare HEAD
# Query only. The push hook performs the same kind of verification.
git-push-evidence --check HEAD
git push
```

The query runs offline, refuses lock updates and import-from-derivation builds,
and has a 60-second timeout: the first query for a new commit evaluates its
flake from scratch, which took 17 seconds on a busy machine.
`git config pushEvidence.timeoutSeconds N` can set 1..120 seconds. Preparation is explicit and permits ordinary pinned dependency
downloads. No human-readable log or arbitrary project-written green marker
replaces Nix's realized check output. A collected output, missing input cache or
cold evaluation timeout refuses the push; the diagnostic gives the preparation
command. Evaluation itself is not guaranteed to be instantaneous.

The global dispatcher and PATH Git wrapper apply the gate and preserve existing
hook arguments, input bytes and failure status, including custom hook directories.
Repeated shared dispatch for the same repository/ref input is suppressed. Direct
native Git with custom hooks or `--no-verify` can bypass local enforcement; this
is an accidental-error control, not a protected remote policy. Unrelated custom
pre-push hooks are preserved and may still run their own tests until migrated.

Dotfiles' root `./test` is the one complete entry point. It builds or reuses
`checks.<system>.test`, validates that check's structured inventory evidence,
then runs only the exact host-only set in `bin/test/NOT_HERMETIC`. The same
manifest selects the host phase and its exact complement in Nix, so neither
phase can silently omit or duplicate a test. The Nix sandbox currently owns 210
files and the supplemental host phase owns four; a cached Nix result therefore
does not rerun 210 files merely to qualify four host checks.

`pre-push-gate --check-only` is retained as a compatibility spelling for
`./test`. Hook mode is read-only: it never launches tests or writes evidence.
The test floor, skip allowlist, explicit completion summary and failure checks
still apply. The runner writes an atomic machine result whose destination is
removed from child environments; child output that happens to begin with
`PASS` or `FAIL` cannot inflate, suppress or forge suite totals. `./test`
reports Nix setup/build time, the hermetic execution time carried by the cached
result, supplemental host execution time and total wall time separately.

A successful `./test` records a host qualification under
`$XDG_STATE_HOME/dotfiles-host-evidence` (with the usual HOME fallback), keyed by
repository, the code hash of the tested content, kernel, system profile, and the
Bash, Nix, Git and LuaJIT versions used by the host phase. The code hash covers
the tracked files as they are, committed or not, without the documentation no
check reads: the same classifier and `.push-test-inputs` declarations the push
gate uses (`bin/src/push_evidence_docs.lua`). So the suite runs once, before
committing, and the push gate accepts that qualification for the commit of the
same content and for documentation-only commits after it. Untracked code files
must be added or ignored before testing, since Nix tests only tracked files;
untracked documentation, such as a log or a scratch note, never blocks. Raw PATH
and wrapper ordering are not identity when they report those same runtime
versions: the code hash already binds repository wrappers, and the system
profile binds system packages. The key does not evaluate an unused development
shell. A real rerun invalidates the old qualification before testing; failure
leaves it invalid. A change to the content or runtime during the run prevents
recording success. Injected
test runners never create qualifications. These local receipts are writable
accident-prevention records, not signatures or proof that arbitrary host state
has remained unchanged. The reproducible Nix check remains independently required.

Mechatron Prime CI invokes ordinary `nix build`, not forced `--rebuild`. Identical
derivations with available successful outputs can therefore reuse results;
different platforms, source inputs or test definitions still need their own
results. A cached derivation proves its declared check succeeded, not that its
author declared a complete suite or preserved every important assertion.
The dotfiles check builds from `nix/code-source.nix`: the flake source without
the documentation no check reads (owner 2026-12-17), so a documentation edit
keeps the check's derivation and its cached result. `bin/src/documentation-rules`
defines that documentation for every reader: the Nix source, the push gate, the
code hash and `bin/documentation-filter`. The check phase compares the Nix side
with the Lua side over every path and fails on any disagreement. A
documentation file a check reads is declared in `.push-test-inputs`, which
`push-test-inputs_test` enforces in the sandbox too, and stays in the source.
The PATH export policy covers code only, since documentation never runs.

References: [Codex hooks](https://learn.chatgpt.com/docs/hooks),
[Claude Code hooks](https://code.claude.com/docs/en/hooks),
[Gemini CLI hooks](https://geminicli.com/docs/hooks/reference/), and Grok Build's
installed `docs/user-guide/10-hooks.md`. The installed Nix `path-info --help`
documents its no-build/no-substitution behavior.
