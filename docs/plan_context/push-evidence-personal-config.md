# A personal-configuration exception to git-push-evidence

Requested by the owner on 2026-12-05. The owner's home-directory configuration
repository (`pmarreck/dotconfig`, cloned at `~/.config`, branch `yolo`) is, in
the owner's words, "just my personal home directory configs" and "doesn't need all the
push-evidence ceremony". `bin/git-push-evidence` should exempt personal
configuration repositories from the push-evidence gate, starting with that one.

## Ownership

The policy belongs to dotfiles. Dotfiles added the gate (`bd03eea`,
2026-10-31) and made every later change to it, including the fork exemption
(`5c8b016`) and the no-code exemption (`5450846`, `7c685ac`). Mechatron Prime
uses the gate and builds pushed commits; it does not own the push-time policy.

## Why the existing rules do not fit

- `pushEvidence.noCode` is checked against the pushed tree and refuses any file
  that is not notes or data. dotconfig holds hook scripts, their tests and a
  flake (a nix-darwin system), so the gate refuses the exemption, and it is
  right to.
- dotconfig's `.git/config` is a symlink to its tracked `gitconfig/config`, so
  filters and `core.hooksPath` reach every clone without a setup step. Any
  per-clone `git config` setting, such as `pushEvidence.flakeDir = nix` or a
  future opt-out flag, therefore edits a tracked file: it either sits as an
  uncommitted change or risks a merge conflict when another clone pulls. The
  exemption must not depend on per-clone configuration.

## What the ceremony cost on 2026-12-05

Pushing a Starship segment and a hooks fix took a full `./test` (seven Nix
checks) on the clean tree after every commit and amend, a manual
`git-push-evidence --prepare REV` after a refused push, and rewriting
dotconfig's fixture tests to call native git, because the dotfiles `git`
wrapper applied the gate to pushes between throwaway scratch repositories.

## Requirements

1. Print the skip on every push, as the no-code exemption does: no checks were
   verified, and why.
2. Nothing per-clone (see above).
3. It must not be a way to dodge the gate. If a repository could exempt itself
   with a file it tracks, any agent working there could turn off push testing
   for a code repository. Keep the list in dotfiles, matched by remote URL or
   another stable identity of the repository, so adding a repository is a
   reviewed dotfiles change.
4. Tests first, beside the existing exemption tests: an exempted repository
   pushes with the notice, a repository not on the list keeps the full rule,
   and the list cannot be extended from inside the pushed repository.
5. Then add dotconfig to the list and push it once to confirm the notice.

Only the push gate is in scope. dotconfig keeps its `./test` and its
commit-time gates (the global staged-file checks plus its fail-closed gitleaks
pre-commit). Once this lands, the uncommitted `[pushEvidence] flakeDir = nix`
lines in dotconfig's `gitconfig/config` can be dropped.

## As implemented (2026-12-06, committed 2026-12-07)

On review the owner asked for the exclusions to live in a configuration file
rather than a purpose-built list, so the gate now reads general per-remote
settings and the exception is one setting in that file.

- `bin/src/git-push-evidence.conf` holds the settings in Git config syntax:
  a `[remote "URL"]` section with `evidence = none` and a required `reason`.
  Git parses it, so no new parser or dependency was needed (no TOML parser is
  installed). It lists `https://github.com/pmarreck/dotconfig`. Nothing takes
  effect until the file is committed.
- `bin/git-push-evidence-hook` passes the URL Git is pushing to as
  `--remote-url URL` and includes it in the identity that suppresses a repeat
  check, so a check made for one URL never covers another. Git hands the hook
  that URL after `insteadOf`, `pushInsteadOf` and `pushurl` (verified with git
  2.56), so a push can only skip the checks by actually going to a configured
  remote.
- `bin/git-push-evidence` reads the file with `git config --blob` from the
  committed HEAD of its own checkout, with `--no-includes` and with Git's
  repository and command-line configuration variables cleared. A matching
  section prints the reason and that no checks were verified, then succeeds.
  An unrecognized `evidence` value or a missing reason is reported and leaves
  the full rule in force. The gate's own repository (or a worktree of it)
  ignores the file; a missing checkout or file keeps the full rule silently.
- Two Git behaviors shaped this: `git config --blob` follows `include.path`
  unless told not to, and on a malformed file it prints the settings before
  the error and still exits 0. The gate therefore disables includes and treats
  any complaint on stderr as an unreadable file, which it reports.
- Remotes compare by host and path, ignoring the user name, port, host case
  and a trailing `.git`. A local path matches only the same path, never a
  host, and a URL that normalizes to nothing matches no section.
- `bin/test/git-push-evidence_test` covers the configured URL forms, other and
  look-alike remotes, an included file, a bad value, a missing or blank
  reason, configuration injected through `GIT_CONFIG_PARAMETERS` and
  `GIT_CONFIG_COUNT`, a staged but uncommitted edit, a committed file Git
  cannot parse, a commit without the file, settings planted in the pushed
  repository (with `GIT_DIR` exported), the gate's own repository and
  worktree, a gate outside any checkout, one commit pushed to two branches,
  real pushes through the hook to a configured and an unconfigured remote, a
  `--git-dir` push, and the URL in the repeat-check identity. Each of the
  mutations tried on the new logic fails the suite.

Hulk holds two separate push-evidence reports (documentation-only reuse when
tests read Markdown or fixtures, and a working preparation path for a cached
check) until this change lands, to avoid editing the script concurrently.
