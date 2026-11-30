# PLAN

Open work is listed in priority order. Completed history is in `docs/PLAN_LOG.md`; background for migrated legacy items is in `docs/plan_context/legacy-open-work.md`.

## Test reliability (five-alarm, 2026-11-30)

- [ ] Fix the Codex context adapter's early-reader-exit race found by the fork full-suite run: ignored SIGPIPE made printf emit Broken pipe when a helper closed stdin; the synchronized regression reproduces all three helper pipes, and replacing producers with here-strings passes it; qualify the full suite before committing.
- [x] Reproduce and fix interactive startup tests stopping before initialization: timeout retained the caller's controlling terminal and Bash sent SIGTTIN to the background test group; workers now enter a new session before timeout, with unchanged assertions and deadlines; the kernel-oracle regression fails before and passes after, the real startup pair passed three PTY rounds, and all 274 test files passed (the first incident lost its signal and exit status, so its exact signal cannot be confirmed retroactively; private evidence retained; done 2026-11-30 15:47 EST; commit e387006).

## NAS mount failure reporting (2026-10-26)


## Completed: no system Python; NFC file names (2026-11-09)


## LuaJIT shell startup rewrite

- [ ] Verify fresh Ghostty and WezTerm tabs, SSH commands, and scripts on each supported host, including luajit availability before PATH exists, before calling the rewrite shipped.

## Host configuration drift coverage (2026-11-28)


## Shared agent hooks (owner request 2026-11-28)

- [x] Track the shared Claude and Codex hooks in dotfiles and install them everywhere: scripts moved into bin/ with tests, bin/src/agent-hooks.json lists links, registrations and retired hooks, install-agent-hooks links each canonical path and syncs settings; installed and verified on Thelio, the Mac, the WSL host and the Framework, which retired the Mac's no-op block-git and jj-orphan-check registrations (context: docs/agent-hooks.md; done 2026-11-28 18:33 EST; commits 7224f6a, a8db381).
- [ ] Proposed, awaiting owner go-ahead: warn when a machine's agent settings drift from bin/src/agent-hooks.json (repo-awareness or a session hook running install-agent-hooks --check), so a hook wired by editing one machine's settings file is caught.
- [x] Restore quote-unaware separator splitting in block-rm-hook (Hulk bugfix1): a8db381 had stopped blocking rm inside quoted bash -c and ssh strings; applied, pushed and pulled on all four machines, each blocking those cases live (done 2026-11-29 09:27 EST; commit 50dab82).
- [x] Let the push gate verify a flake kept in a subdirectory (git config pushEvidence.flakeDir) so dotconfig, whose flake is nix/flake.nix, can push; a query that outlives the time limit is now reported as a timeout, not as missing evidence (owner chose this route 2026-11-29; done 2026-11-29 09:42 EST; commit 5e5c7da).
- [x] Allow plain rm in block-rm-hook when it resolves to the rm_safe shim (recognized by its header); keep blocking GNU rm, rm named by path, and any rm in commands that run it elsewhere or change how it resolves (sudo, ssh, nix develop -c rm, PATH=, OBLITERATE); verified the hook and the Bash tool resolve rm alike on each host; a follow-up stops flagging rm paths that are only read (cat bin/rm) and resolves relative ones from the session cwd (owner decision relayed by the orchestrator 2026-11-29; done 2026-11-29 21:35 EST; commits 57053f7, fb2d20b).
- [x] Block agents' whole-Nix-store searches even where Claude Code bypasses bin/rg (its own find and grep functions, its Grep and Glob tools): block-nix-store-search-hook reads each Bash, Grep and Glob request and Codex shell command, with no agent override; installed and verified live on Thelio (owner request 2026-11-29; done 2026-11-29 22:32 EST; commit f40cd85).
- [ ] Install shellcheck on the Mac and the WSL host; without it shellcheck-gate-hook does not lint there (it fails open with a notice). Owner approved 2026-11-29; both config changes are pushed and pulled (nix_machine_configs 4f2c806 for the WSL host, dotconfig bb75308 and 8fa315e for the Mac) and await the owner's nixos-rebuild switch and darwin-rebuild switch. Then verify the gate blocks SC2259 on both hosts.
- [ ] Owner decision: rotate the cache credential in dotconfig's ignored nix/netrc. dotconfig's tests copied it world-readable into the local Nix store on 2026-11-29; both copies were deleted and logged privately, and dotconfig 8fa315e stops the copying.
- [ ] Owner decision: clone llmsend on the WSL host, then rerun install-agent-hooks so its skipped hooks register; the previously approved llm_skills updates on all three remote hosts were completed with backups and plan-lint --stats is present.
- [x] Remind agents and the user hourly when PLAN.md has more open items than MAX_OPEN_PLAN_REMINDER_LIMIT (default 20): plan-open-items-hook for Claude Code (SessionStart, UserPromptSubmit, PostToolUse) and Codex (through codex-time-awareness-hook), proven from real claude -p and codex exec transcripts with 20-item controls (owner request 2026-11-30; done 2026-11-30 13:40 EST; commit 3216039).
- [x] Correct the PLAN reminder: turn events only, gentle wording that preserves recording new work and requires evidence for closure, no instruction to announce the count in scripted output, and an atomic hourly debounce across concurrent tools; eight simultaneous events previously emitted eight reminders, and a synchronized regression now proves one; live Claude and Codex 21-item sessions inject the new wording and reply exactly ok, with silent 20-item controls (done 2026-11-30 15:47 EST; commit 1a06011).
- [x] Push and verify CI for the corrected PLAN reminder and install on all four hosts, preserving unrelated staged work: CI passed 4007f21; live Claude transcripts prove 21-item injection and silent 20-item controls on three hosts, and Codex transcripts prove both on all four after native approval of the two reminder adapter entries; WSL has no Claude executable and Antigravity remains a named gap; report sent to the orchestrator (done 2026-11-30 16:00 EST; commits e387006, 1a06011, 4007f21).
- [ ] After successful agent commits, remind the agent to review PLAN.md and check off or update only evidence-backed completions, with done stamps and commit IDs; cover Claude and Codex on all hosts and prove injection from live commit transcripts (owner request 2026-11-30; isolated prototype compares Git reflog changes across matching native tool events).
- [ ] Wire plan-open-items-hook into Antigravity: agy 1.5.19 reads ~/.gemini/config/hooks.json (named groups of PreInvocation, PostInvocation, PreTool, PostTool and Stop commands) and can inject context through a PreInvocation result's injectSteps; needs that step JSON format and an install-agent-hooks harness for the file's shape.


## Dotfiles cleanup (owner request 2026-11-28)

- [x] Merge the dotfiles-cleanup branch into master, push, and fast-forward every host: all 256 test files passed on Linux, macOS and WSL, and fresh shells on the Framework, Mac and WSL host set VISUAL to choose_editor --wait locally and leave it unset over SSH (owner approved; done 2026-11-28 09:35 EST; pushed 00e24b7).
- [ ] Delete .gitconfig.old-possibly-useful once the owner confirms, porting whatever they want kept.
- [ ] Owner decision: which entries in docs/dotfiles-recommendations.md to adopt; 6 was adopted 2026-11-28, and no other entry is started until chosen.

## Current

- [ ] Make fork load aliases and functions by default, retain --shell, and add --noshell for non-interactive Bash; verify both modes and option precedence (owner request 2026-11-30; focused regression fails on the old default and passes with the change).
- [ ] Await Mechatron Prime's owned `capture`/`strace -f` child-pipe deadlock regression and placement decision; do not rerun or modify the shared helper without delegation.
