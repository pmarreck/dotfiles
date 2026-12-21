# confirm_test's one sandbox failure: cause not confirmed

## What failed

In the Nix sandbox, the full suite at commit 07f1c12 failed confirm_test
once. The test finished with exit 2; it did not hang. It reported the wrong
status for the interrupted prompt and found a buffer file left in its
scratch directory. Its stdout was empty. The test of that time deleted its
transcripts and statuses on exit, so only the two failing labels survived.

## What the signature means

Before 2a1a974, confirm buffered its input in a temporary file inside a
subshell. An `EXIT` trap removed the file, and `trap 'exit 130' INT` turned
Ctrl-C into an exit. A file left behind means the `EXIT` trap never ran.

## What was ruled out

- A Ctrl-C that lands after Bash checks for pending signals, but before
  `read` blocks, leaves the prompt waiting for a line. That stall was
  reproduced, but it would have hung the run, because the harness waits
  with no deadline (`timeout -1`). The sandbox run did not hang, so the
  stall is not this failure.
- expect's `wait` reported a child killed by a signal as status 0, and one
  of confirm_test's two helpers passed that on. That could explain a wrong
  status but not the leftover file.
- 600 runs of the old code under load on a workstation, and 40 probes in
  the Nix sandbox, never returned anything but 130 and never left a file.

## What changed since

- 2a1a974: confirm unlinks its buffer as soon as it has opened it and holds
  no signal trap while the answer is read. SIGINT keeps its default action,
  so a calling script stops too. A leftover is possible only in the short
  setup window, which a test drives with a stand-in `rm` that sends SIGINT
  inside it.
- c5406e7: every expect script in the tests reads `wait` through
  `bin/test/_expect_wait_status.tcl`, so a killed child no longer reads as
  success. When any confirm_test check fails, the test prints each prompt
  run's status, transcript and expect stderr, the processes at the
  interrupt prompt and any files left in its buffer directories.
- 6f58024: `wait_outcome` tells an exit of 130 from a SIGINT kill, and
  `wait_status` refuses an exit status above 128, so confirm_test's 130 and
  137 checks can only pass for a real SIGINT or SIGKILL.

## If it happens again

Keep the whole failing log, including the report confirm_test prints. Do
not rerun to get a pass. Start from the failing run's status and
transcript, then the process listing and leftover files, and fix the cause
the report shows.
