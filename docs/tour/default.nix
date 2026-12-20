# Reuse the project's pin without evaluating the shell configuration or
# passing a checkout (even a filtered checkout) to the builder.
let
  nodes = (builtins.fromJSON (builtins.readFile ../../flake.lock)).nodes;
  pin = nodes.${nodes.root.inputs.nixpkgs}.locked;
  pkgs = import (builtins.fetchTree pin) {};
  ghostty = pkgs.fetchurl {
    url = "https://registry.npmjs.org/ghostty-web/-/ghostty-web-0.4.0.tgz";
    hash = "sha256-kL9HO2x/Q6teUu6Y2CleBPscawe5KOl5VInfHoy4gC4=";
  };
  elm = import ./elm { inherit pkgs; };
  checks = import ./elm/checks.nix { inherit pkgs; };
in {
  inherit elm checks;
  tools = pkgs.buildEnv {
    name = "tour-format";
    paths = with pkgs.elmPackages; [ elm-format elm-test-rs pkgs.elmPackages.elm ];
  };
  browser = pkgs.playwright-driver;
  site = pkgs.runCommand "dotfiles-tour" {
    nativeBuildInputs = with pkgs; [ nodejs pandoc imagemagick
      llvmPackages.clang-unwrapped llvmPackages.lld ];
    allowedReferences = [];
  } ''
    tar -xzf ${ghostty} package/dist/ghostty-web.umd.cjs package/LICENSE
    clang --target=wasm32 -nostdlib -Oz -Wl,--no-entry,--strip-all,--export=group,--export=input \
      ${./group.c} -o group.wasm
    cp ${../../README.md} README.md
    cp ${./page.html} page.html
    cp ${./style.css} style.css
    test -e ${checks}
    cp ${elm}/elm.min.js elm.min.js
    cp ${elm}/licenses elm.licenses
    cp ${./bridge.mjs} bridge.mjs
    cp ${./terminal.mjs} terminal.mjs
    cp ${./jobs.mjs} jobs.mjs
    cp ${./cat.svg} cat.svg
    cp ${./LICENSE.ghostty} LICENSE.ghostty
    cp ${./check.mjs} check.mjs
    node check.mjs
    mkdir "$out"
    cp ${./generate.mjs} generate.mjs
    node generate.mjs "$out"
    magick -background none ${./icon.svg} -resize 180x180 -strip "$out/icon.png"
    sed -i 's/fill="#172e38" d="M15 9/fill="#ffffff" d="M15 9/' cat.svg
    magick -size 1200x630 xc:'#193549' -font ${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSansMono-Bold.ttf \
      -fill '#ffc600' -pointsize 108 -annotate +85+297 '$ dotfiles' \
      -fill white -pointsize 36 -annotate +90+385 'Bash tools for Linux and macOS' \
      \( -background none cat.svg -resize 310x \) -geometry +810+180 -composite -strip "$out/card.png"
    touch "$out/.nojekyll"
    node ${./audit.mjs} "$out"
  '';
}
