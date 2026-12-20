# Building the interactive README

Use a dedicated clone. The site build imports the Nix packages pinned by the root lock
file and passes only named inputs to the builder. It never runs the installer,
a shell helper, the home configuration or the host suite.

From the repository root, with a local Chromium available, run

```sh
nix build -f docs/tour site -o .git/tour-site
nix build -f docs/tour browser -o .git/tour-driver
node docs/tour/browser.mjs .git/tour-driver "$(command -v chromium)" .git/tour-site
node docs/tour/audit.mjs .git/tour-site
```

To compare all default examples with native output, run this separate test in a
Nix sandbox. It copies only the helpers listed in [parity.nix](parity.nix) and
uses the checked-in Lua version of `name-value-to-table`. It sets the delay
between Rule 110 rows to zero. Neither the test nor the helpers enter the site.

```sh
nix build -f docs/tour/parity.nix -o .git/tour-parity
cat .git/tour-parity/result
```

Open `.git/tour-site/README.html` directly for a preview. The browser test
intercepts requests at a mock Pages subpath. To repeat it against a deployed
site, append its HTTPS project URL with a trailing slash. Fallback tests always
use the standalone file.

Edit the lead, first console transcript and “Try the tools” section in the root
README. The generator extracts the sample records from the pipeline and checks
the expected output against the WebAssembly model. Keep the sample synthetic.
Use printable ASCII and line breaks. Each example has a stable `#demo-ID` link.
Only that ID travels in the URL. Inputs and edits stay in the current page.

- `jobs.mjs` owns the reviewed commands, sample files, argument formats and output models.
  `group.c` counts and sorts records without host imports.
- `terminal.mjs` owns the editor, prompt, presets, reset, focus and text fallback.
  Samples with the same file name share edits. Reset restores that sample.
  The terminal receives only validated text and fixed styling sequences.
- `generate.mjs` assembles the page from the template and pinned ghostty-web
  distribution. The browser uses Berkeley Mono when installed, with a monospace
  fallback. The build includes no font files.

Only publish the five files accepted by `audit.mjs` at the root of the isolated
`gh-pages` branch. Check the file list and inspect the generated HTML and images
before deployment. Never point Pages at the default branch or the docs tree.
