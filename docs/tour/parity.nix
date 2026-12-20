let
  nodes = (builtins.fromJSON (builtins.readFile ../../flake.lock)).nodes;
  pkgs = import (builtins.fetchTree nodes.${nodes.root.inputs.nixpkgs}.locked) {};
  commands = [
    "group_with_count" "wordhist" "shannon_entropy" "md-section" "align-on-equals"
    "name-value-to-table.lua" "quote-lines" "counted" "wrap" "unwrap" "String.split"
    "Lines.join" "downcase" "trim" "ltrim" "rtrim" "tac" "bin2hex" "hex2bin" "rpn"
    "div" "date_difference_days" "rule30" "rule110" "src/wrapper_depth.bash"
    "src/rpn.awk" "choose_awk" "reverse_args"
  ];
in pkgs.runCommand "tour-parity" {
  nativeBuildInputs = with pkgs; [ nodejs_24 coreutils bash xxd gnused gawk which
    (luajit.withPackages (p: [ p.lua-cjson ])) llvmPackages.clang-unwrapped llvmPackages.lld ];
} ''
  mkdir -p bin/src "$out"
  ${pkgs.lib.concatMapStringsSep "\n" (name: "cp ${../../bin + ("/" + name)} bin/${name}") commands}
  patchShebangs bin
  cp ${../../README.md} README.md
  cp ${./jobs.mjs} jobs.mjs
  cp ${./parity.mjs} parity.mjs
  clang --target=wasm32 -nostdlib -Oz -Wl,--no-entry,--strip-all,--export=group,--export=input \
    ${./group.c} -o group.wasm
  HOME="$TMPDIR" PATH="$PWD/bin:$PATH" SED="$(command -v sed)" \
    node parity.mjs > "$out/result"
''
