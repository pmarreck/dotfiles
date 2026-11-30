# Temporary oMLX updater

`omlx-update` installs the latest official stable release on Apple Silicon
macOS 27 while the in-app updater's legacy mount command fails. It uses
`diskutil image attach` and `diskutil eject` without modifying macOS utilities
or the vendor-signed app. See [upstream issue #5788](https://github.com/jundot/omlx/issues/5788).

```sh
omlx-update --check  # report availability without changing the installation
omlx-update          # install and restart when a newer release exists
```

The workaround expires on **December 30, 2026, at 00:00 UTC**. After that time,
operational invocations warn and exit **2** before contacting the network or
changing anything, unless `OVERRIDE_OMLX_BYPASS` is set. Help remains available.
Review the upstream issue before deliberately overriding:

```sh
OVERRIDE_OMLX_BYPASS=1 omlx-update
```

An override still prints a warning. Setting the variable to an empty value also
counts as setting it; do not put it in a shell startup file.

The command requires `curl` and `jq`, uses GitHub's official stable release
metadata, checks the release asset's SHA-256 digest, and verifies the app's
signature, pinned vendor team, bundle identifier, version, and Gatekeeper
acceptance before stopping the installed app. It never downgrades. Its scope
is the existing `/Applications/oMLX.app` installation; models and settings are
preserved. Pending inference requests should finish before you run it.

Each installation attempt retains its download, private logs, and any staging
artifacts. The previous app is moved to a unique directory under
`~/Library/Caches/omlx-update.*`, and the command prints its rollback path.
If the final move fails, it restores the previous app automatically. If relaunch
fails after installation, it reports failure and retains the previous app for
manual recovery. Failed downloads, mounts, signature checks, or staging leave
the installed app untouched. An existing update lock blocks concurrent runs;
inspect its owner/process state before manually clearing a stale lock.

The complete test suite discovers `bin/test/omlx-update_test`. Its adapters
confine network, mounts, process control, and installation to disposable
fixtures; the clock is injected to check the expiration boundary.
