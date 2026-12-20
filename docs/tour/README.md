# Building the interactive README

Use a dedicated clone. The build imports the Nix packages pinned by the root lock
file and passes only named inputs to the builder. It never runs the installer,
a shell helper, the home configuration or the host suite.

From the repository root, with a local Chromium available, run

```sh
nix build -f docs/tour site -o .git/tour-site
nix build -f docs/tour browser -o .git/tour-driver
node docs/tour/browser.mjs .git/tour-driver "$(command -v chromium)" .git/tour-site
node docs/tour/audit.mjs .git/tour-site
```

Open `.git/tour-site/README.html` directly for a preview. The browser test
intercepts requests at a mock Pages subpath. To repeat it against a deployed
site, append its HTTPS project URL with a trailing slash. Fallback tests always
use the standalone file.

Edit the lead, first console transcript and “Try the tools” section in the root
README. The generator extracts the sample records from the pipeline and checks
the expected output against the WebAssembly model. Keep the sample synthetic.
The model covers printable ASCII only. Its reference cases come from the public
descriptions and examples of `group_with_count` and `quote-lines`.

- `jobs.mjs` owns the exact command list, validation and output formats.
  `group.c` counts and sorts records without host imports.
- `terminal.mjs` owns the editor, prompt, presets, reset, focus and text fallback.
  The temporary file lives in the editor. The terminal receives only validated
  text and fixed styling sequences.
- `generate.mjs` assembles the page from the template and pinned ghostty-web
  distribution. The browser uses Berkeley Mono when installed, with a monospace
  fallback. The build includes no font files.

Only publish the five files accepted by `audit.mjs` at the root of the isolated
`gh-pages` branch. Check the file list and inspect the generated HTML and images
before deployment. Never point Pages at the default branch or the docs tree.
