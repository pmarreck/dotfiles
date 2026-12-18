# Shared agent hooks

Claude Code, Codex and Antigravity read their hooks from per-machine settings files
(`~/.claude/settings.json`, `~/.codex/hooks.json`, `~/.gemini/config/hooks.json`) that are not under version
control. Hand-editing them on each machine let the machines drift: stale copies
of a hook, hooks missing on some machines, and retired hooks still registered.
This repository now holds the shared hooks and the registrations they need, and
one command applies them on any machine:

```sh
git -C ~/dotfiles pull --ff-only
~/dotfiles/bin/install-agent-hooks           # apply
~/dotfiles/bin/install-agent-hooks --check   # report drift only; exit 1 if any
```

## What it manages

`bin/src/agent-hooks.json` is the manifest:

- **links**: each canonical hook path under `$HOME` becomes a symlink to its
  script in `bin/`, for example `~/.claude/hooks/block-rm/block-rm.sh` to
  `bin/block-rm-hook`. Settings, adapters and other hooks keep using the
  canonical paths, and a pull updates every machine's copy at once.
- **harnesses**: the registrations each settings file must hold, with commands
  written using `$HOME`. A registration is current when some group for the same
  event and matcher holds the same hook (command, timeout, status message),
  whether the command uses `$HOME` or the machine's absolute home path, so
  grouping and ordering differences are not drift.
- **named-events format**: Antigravity stores flat event handlers inside named
  groups. The installer manages its `dotfiles` group while preserving other
  groups and unrelated handlers.
- **retired**: scripts whose registrations are removed wherever they appear.

A hook whose script is not installed on a machine (for example the llmsend or
llm_skills hooks on a machine without those checkouts) is skipped and reported
rather than registered to fail on every tool call. Rerun the installer after
adding the checkout.

The installer leaves alone anything the manifest does not name: other settings,
machine-specific hooks (Herdr's session hooks, Supacode's), and hooks you add by
hand. Repository-awareness hooks belong to `bin/install-repo-awareness-hooks`,
which the installer runs at the end.

## Safety

Everything is checked before anything changes. Invalid settings JSON, or a
directory where a link belongs, refuses the whole run. A file replaced by a link
is moved, not deleted, into
`$XDG_STATE_HOME/agent-hooks/backups/<time>-<pid>/` along with each settings
file's previous contents, and every action (with the old file's SHA-256 or the
old link target) is appended to `$XDG_STATE_HOME/agent-hooks/log.jsonl`, one
JSON record per line with `schema` `agent-hooks-log/1` (records written before
2026-12-18 have no `schema` field). A
second run reports that the hooks are current and changes nothing.

Codex asks you to trust hook entries it has not seen before; expect that prompt
the first time Codex starts on a machine after the installer added entries.
Registration alone does not establish execution: headless sessions can skip
untrusted entries and still return a successful answer. Review the exact
requested commands through Codex's native hook review, then verify their
injected context in a real session transcript. Preserve explicitly disabled
entries and unrelated trust decisions.

## PLAN reminders

The hourly reminder uses turn events for Claude and Codex. Antigravity uses
`plan-open-items-hook --harness agy` on `PreInvocation`, with conversation IDs,
workspace fallback and the native nested `injectSteps` system-message envelope.
Its adapter and installation have fixture coverage; live receipt awaits natural
Antigravity activity. Qualification does not start or wake an agent.

The after-commit reminder pairs native pre/post shell-tool IDs for Claude and
Codex and inspects newly appended Git HEAD reflog records. Failed commits,
checkouts and Git-looking stdout produce no reminder. Repeated post events are
consumed once, and multiple commits in one tool call are reported together.
Missing tool identities or unavailable reflogs leave the hook silent.

The context is advisory and respects the user's limits on edits, tool calls,
commits and response format. Live tests verify injection while an explicit
request to leave PLAN.md unchanged is honored. Claude's failure event also
handles a successful commit followed by a failing shell command; its context
contract is documented in the [Claude hook reference](https://code.claude.com/docs/en/hooks#posttoolusefailure).

## Adding or changing a hook

1. Put the script in `bin/` with a test in `bin/test/` (the full `./test` runs
   it).
2. Add its link, if other tools expect it at a canonical path, and its
   registration to `bin/src/agent-hooks.json`.
3. Commit, push, then on each machine pull and run `install-agent-hooks`.

To retire a hook, move its path from the registrations to `retired`.
