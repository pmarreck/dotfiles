# Test once in projects that stamp the commit into their build

Fleet builds carry a label `rN-abcdef`: the commit count and the built commit's short hash. Before a commit
exists, its hash is unknown, so a project whose checks build the stamped program tests a different derivation
from the one it commits ("dirty"), and the push gate cannot find evidence for the committed build. Dotfiles is
unaffected because its check never reads the commit. The trial below confirmed the problem in a stamped
project (glob) on 2026-12-19. About a dozen of the fleet's flakes read `shortRev`, `dirtyShortRev` or
`revCount`. Projects that stamp nothing, such as validate, already test once whatever their size.

## Option 1: stamp in a thin layer (conventional)

Build and test the program without the label. A trivial derivation on top writes the label (a wrapper, a
data file or a patched string), so only that layer depends on the commit. Evidence keys on the unstamped
derivation, which is identical before and after committing. Bazel's stamping works this way. The shipped
artifact differs from the tested one only by the label.

## Option 2: seal the label and mine the commit (owner idea, 2026-12-18)

Before testing, write the predicted label to a tracked seal file the build reads instead of `self.rev`:
N is the current count plus one, and the hex digits are chosen at random (not an existing abbreviation).
Test, then commit with a nonce in a commit-message trailer and vary it until the commit hash starts with the
sealed digits. The tree, and so the derivation, never changes during mining. The push gate verifies that
the commit hash matches the seal.

- Cost: each hex digit is 4 bits. 6 digits average 2^24, about 16.8 million SHA-1 tries, which takes about a
  second on a multicore CPU (measured below). nixpkgs packages `lucky-commit`, which mines prefixes by
  padding the message with trailing spaces and tabs.
- The cost does not depend on the size of the code or of any built binary. A commit ID is the SHA-1 of the
  commit object alone (tree ID, parents, author, committer, message), a few hundred bytes; the tree is
  hashed once when it is staged. Mining varies only the message.
- The label then names the commit that sealed the code; a later documentation-only commit keeps it.
- Signed commits are out: the signature is part of the hashed object, so every try would need re-signing.
- Every amend, rebase or cherry-pick needs re-mining (cheap); a changed N means a changed tree and a re-test.
- Storing the difficulty in the hashed content makes the seal self-describing. It does not by itself make
  history harder to rewrite: a rewriter pays the same cost per commit and can declare a lower difficulty
  unless verifiers enforce a floor from outside the commit. Raising the floor costs every honest commit the
  same as every rewritten one. Tamper evidence already comes from other copies of the hashes (remotes,
  clones, shipped labels); anchoring them externally (OpenTimestamps, a transparency log such as Rekor) is
  the stronger tool if that is the goal.

Its advantage over option 1: the shipped binary is byte-identical to the tested one, label included.

## Trial, 2026-12-19

Machine: a 64-core x86_64 Linux workstation, lucky-commit 2.2.5 from nixpkgs, no OpenCL driver registered,
so mining ran on CPU threads. Times are user plus system CPU seconds from bash's `time`; wall times are
context, not a verdict.

**Size does not matter.** Two fresh repositories, one committing a 1 KiB file and one a 100 MiB file, each
mined three random 6-digit prefixes. Both commit objects were 176 bytes.

| Tree | CPU seconds per prefix (3 runs) | Wall seconds |
|---|---|---|
| 1 KiB | 2.48, 0.94, 0.96 | 3.9, 1.3, 1.2 |
| 100 MiB | 0.94, 0.99, 1.26 | 1.4, 1.2, 1.7 |

The spread is the luck of the search: the number of tries is geometric, averaging 2^24.

**End to end on a stamped project.** On a scratch clone of glob, whose flake stamps
`r${revCount}-${substring 0 6 rev}` into `glob --version`:

1. Control: an ordinary change, evaluated staged and then committed, gave a different package derivation
   and a different test derivation. Evidence from before the commit cannot cover it.
2. Sealed: the flake's stamp became "the contents of `./BUILD_SEAL` when it exists, else the old
   expression". The seal held `r23-a0ce28` (current count plus one, random digits). Staged, the package
   and its tests were built and run once; `glob --version` printed `r23-a0ce28` before the commit
   existed.
3. After `git commit` and `lucky_commit a0ce28` (0.7 CPU seconds), HEAD was `a0ce2845…` with count 23,
   matching the seal. The package and test derivations were identical to the staged ones, and
   `nix build --dry-run` had nothing left to build: the commit ships the binary that was tested.

The flake change was one line:

```nix
buildRevision = if builtins.pathExists ./BUILD_SEAL
  then nixpkgs.lib.removeSuffix "\n" (builtins.readFile ./BUILD_SEAL)
  else if self ? rev && self ? revCount then "r${toString self.revCount}-${builtins.substring 0 6 self.rev}"
  else "unavailable";
```

## What adopting it would take

- A `build-seal` command with three verbs: `seal` (write the predicted label), `mine` (amend HEAD until it
  matches, through lucky-commit) and `check` (exit nonzero unless HEAD's count and hash match the seal).
- The one-line flake change in each stamped project, and `build-seal check` in the push gate for projects
  that carry a seal, so an amend, rebase or extra commit is caught before it is pushed.
- A decision on lucky-commit's whitespace padding versus a visible trailer, which would need a miner of our
  own. The padding is invisible in `git log` and survives a push; it does not survive an amend, which
  needs re-mining anyway.
