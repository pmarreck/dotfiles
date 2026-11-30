# PLAN

Open work is listed in priority order. Completed history is in `docs/PLAN_LOG.md`; background for migrated legacy items is in `docs/plan_context/legacy-open-work.md`.

## Test reliability (five-alarm, 2026-11-30)

- [x] Fix the Codex context adapter's early-reader-exit race found by the fork full-suite run: ignored SIGPIPE made printf emit Broken pipe when a helper closed stdin; an explicit FIFO handshake reproduces all three helper pipes, here-strings remove the producer race, 19 focused checks pass through three rounds, and all 274 test files pass including clean commit qualification (done 2026-11-30 16:11 EST; commit 8ca4a4c).
- [x] Reproduce and fix interactive startup tests stopping before initialization: timeout retained the caller's controlling terminal and Bash sent SIGTTIN to the background test group; workers now enter a new session before timeout, with unchanged assertions and deadlines; the kernel-oracle regression fails before and passes after, the real startup pair passed three PTY rounds, and all 274 test files passed (the first incident lost its signal and exit status, so its exact signal cannot be confirmed retroactively; private evidence retained; done 2026-11-30 15:47 EST; commit e387006).

## NAS mount failure reporting (2026-10-26)


## Completed: no system Python; NFC file names (2026-11-09)


## LuaJIT shell startup rewrite

- [ ] Verify fresh Ghostty and WezTerm GUI tabs on each supported host before calling the LuaJIT startup rewrite shipped; actual-host SSH/script quadrants and exec budgets now pass on all four hosts, and the local headless Ghostty check passes (verified 2026-11-30).

## Host configuration drift coverage (2026-11-28)


## Shared agent hooks (owner request 2026-11-28)

- [x] Apply Hulk's quoted ripgrep-pattern guard fix: literal pipeline filters now pass while real whole-store path operands and nested commands remain blocked; the new regression fails before and passes after, and the full 276-file suite passes (done 2026-11-30 16:53 EST; commit f3abfdc).

- [ ] Proposed, awaiting owner go-ahead: warn when a machine's agent settings drift from bin/src/agent-hooks.json (repo-awareness or a session hook running install-agent-hooks --check), so a hook wired by editing one machine's settings file is caught.
- [x] Allow plain rm in block-rm-hook when it resolves to the rm_safe shim (recognized by its header); keep blocking GNU rm, rm named by path, and any rm in commands that run it elsewhere or change how it resolves (sudo, ssh, nix develop -c rm, PATH=, OBLITERATE); verified the hook and the Bash tool resolve rm alike on each host; a follow-up stops flagging rm paths that are only read (cat bin/rm) and resolves relative ones from the session cwd (owner decision relayed by the orchestrator 2026-11-29; done 2026-11-29 21:35 EST; commits 57053f7, fb2d20b).
- [x] Block agents' whole-Nix-store searches even where Claude Code bypasses bin/rg (its own find and grep functions, its Grep and Glob tools): block-nix-store-search-hook reads each Bash, Grep and Glob request and Codex shell command, with no agent override; installed and verified live on Thelio (owner request 2026-11-29; done 2026-11-29 22:32 EST; commit f40cd85).
- [ ] Install shellcheck on the Mac and the WSL host; without it shellcheck-gate-hook does not lint there (it fails open with a notice). Owner approved 2026-11-29; both config changes are pushed and pulled (nix_machine_configs 4f2c806 for the WSL host, dotconfig bb75308 and 8fa315e for the Mac) and await the owner's nixos-rebuild switch and darwin-rebuild switch. Then verify the gate blocks SC2259 on both hosts.
- [ ] Owner decision: rotate the cache credential in dotconfig's ignored nix/netrc. dotconfig's tests copied it world-readable into the local Nix store on 2026-11-29; both copies were deleted and logged privately, and dotconfig 8fa315e stops the copying.
- [ ] Owner decision: clone llmsend on the WSL host, then rerun install-agent-hooks so its skipped hooks register; the previously approved llm_skills updates on all three remote hosts were completed with backups and plan-lint --stats is present.
- [x] Remind agents and the user hourly when PLAN.md has more open items than MAX_OPEN_PLAN_REMINDER_LIMIT (default 20): plan-open-items-hook for Claude Code (SessionStart, UserPromptSubmit, PostToolUse) and Codex (through codex-time-awareness-hook), proven from real claude -p and codex exec transcripts with 20-item controls (owner request 2026-11-30; done 2026-11-30 13:40 EST; commit 3216039).
- [x] Correct the PLAN reminder: turn events only, gentle wording that preserves recording new work and requires evidence for closure, no instruction to announce the count in scripted output, and an atomic hourly debounce across concurrent tools; eight simultaneous events previously emitted eight reminders, and a synchronized regression now proves one; live Claude and Codex 21-item sessions inject the new wording and reply exactly ok, with silent 20-item controls (done 2026-11-30 15:47 EST; commit 1a06011).
- [x] Push and verify CI for the corrected PLAN reminder and install on all four hosts, preserving unrelated staged work: CI passed 4007f21; live Claude transcripts prove 21-item injection and silent 20-item controls on three hosts, and Codex transcripts prove both on all four after native approval of the two reminder adapter entries; WSL has no Claude executable and Antigravity remains a named gap; report sent to the orchestrator (done 2026-11-30 16:00 EST; commits e387006, 1a06011, 4007f21).
- [x] Ship the advisory after-commit PLAN reminder: 72 focused checks, all 276 test files and exact-commit CI pass; installed on all four hosts with native Codex approval; live transcripts show one commit, injected advice, unchanged fixture PLAN and exact ok replies for Claude on three hosts and Codex on all four; WSL Claude remains separately tracked (done 2026-11-30 16:53 EST; commit dad8738).
- [ ] Verify Antigravity hourly PLAN reminder receipt during natural activity; dad8738 installs the tested PreInvocation injectSteps adapter and named event group on all four hosts, but no live receipt has been observed; do not start or wake an agent solely for qualification.
- [ ] Verify hourly and after-commit PLAN reminders from real WSL Claude transcripts when a Claude executable is available; registrations are installed, but no executable is on PATH; Codex live receipts for both reminders pass.


## Dotfiles cleanup (owner request 2026-11-28)

- [ ] Delete .gitconfig.old-possibly-useful once the owner confirms, porting whatever they want kept.
- [ ] Owner decision: which entries in docs/dotfiles-recommendations.md to adopt; 6 was adopted 2026-11-28, and no other entry is started until chosen.

## Current

- [x] Make fork load aliases and functions by default, retain --shell, and add --noshell for non-interactive Bash; the focused regression fails on the old default and passes with the change, both option orders are verified, and all 274 test files pass including clean commit qualification (owner request 2026-11-30; done 2026-11-30 16:11 EST; commit aa17eca).
- [ ] Await Mechatron Prime's owned `capture`/`strace -f` child-pipe deadlock regression and placement decision; do not rerun or modify the shared helper without delegation.
