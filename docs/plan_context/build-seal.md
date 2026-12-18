# Test once in projects that stamp the commit into their build

Fleet builds carry a label `rN-abcdef`: the commit count and the built commit's short hash. Before a commit
exists, its hash is unknown, so a project whose checks build the stamped program tests a different derivation
from the one it commits ("dirty"), and the push gate cannot find evidence for the committed build. Dotfiles is
unaffected because its check never reads the commit. This is unverified elsewhere: check one stamped project
before relying on a single pre-commit `./test` fleet-wide.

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
  second on a multicore CPU. nixpkgs packages `lucky-commit`, which mines prefixes by padding the message.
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
