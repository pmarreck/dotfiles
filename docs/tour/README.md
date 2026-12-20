# Building the interactive README

Use a dedicated clone. The site build imports the Nix packages pinned by the root lock
file and passes only named inputs to the builder. It never runs the installer,
a shell helper, the home configuration or the host suite.

From the repository root, with a local Chromium available, run

```sh
nix build --max-jobs 1 --cores 2 -f docs/tour site -o .git/tour-site
nix build --max-jobs 1 --cores 2 -f docs/tour browser -o .git/tour-driver
node docs/tour/browser.mjs .git/tour-driver "$(command -v chromium)" .git/tour-site
node docs/tour/audit.mjs .git/tour-site
```

The site build checks formatting, runs the Elm tests and elm-review, and compiles
with `elm make --optimize`. To run just the offline frontend checks use
`nix build --max-jobs 1 --cores 2 -f docs/tour checks --no-link`. Both Elm
manifests match the compiler in the repository lock. Keep the corresponding
`elm-srcs.nix` pins in sync when updating dependencies.

To compare the 24 defaults and three more division cases with native output, run this separate test in a
Nix sandbox. It copies only the helpers listed in [parity.nix](parity.nix) and
uses the checked-in Lua version of `name-value-to-table`. It sets the delay
between Rule 110 rows to zero. Neither the test nor the helpers enter the site.

```sh
nix build --max-jobs 1 --cores 2 -f docs/tour/parity.nix -o .git/tour-parity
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
- `elm/src/Main.elm` owns navigation, validation, command state and errors.
  The root redirects to `README.html`. The page keeps the `#playground`,
  `#examples`, `#guide`, `#runtime` and `#demo-ID` fragments. Samples with the
  same file name share edits. Reset restores that sample and clears history.
- `bridge.mjs` connects the engine and browser APIs to Elm ports. Each request
  specifies a serial number, operation, catalog ID and bounded input.
  Elm only accepts a matching reply while a request is active.
- `terminal.mjs` paints short, printable output with an inert Ghostty renderer.
  The separate command field uses native selection and input. The block follows
  the actual selection, with a steady cursor on blur or reduced motion.
  Elm handles history and submission. Try `rpn 82 82 +` or `help`.
- `generate.mjs` assembles the page from the template and pinned ghostty-web
  distribution. The browser uses Berkeley Mono when installed, with a monospace
  fallback. The build includes no font files.

Only publish the five files accepted by `audit.mjs` at the root of the isolated
`gh-pages` branch. Check the file list and inspect the generated HTML and images
before deployment. Never point Pages at the default branch or the docs tree.
