{
  description = "Peter Marreck's dotfiles — shell configuration and bin/ utilities";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    glob = {
      # A git fetch, not github:, so the build gets the commit count it stamps
      # into `glob --version` (rN-abcdef); a GitHub archive has none.
      url = "git+https://github.com/pmarreck/glob?ref=yolo";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    jumpscript.url = "github:pmarreck/jumpscript/88486ae0278fa8a702314bf11d6826a21d081bac";
    roc_luajit.url = "github:pmarreck/roc_luajit/fbc131fe353ccbad9ca2f77ab652b6f75d5180fe";
    # Locale-free ordering for the test inventory, so the Nix check and a host run list it alike.
    romantic_collation.url = "github:pmarreck/romantic_collation/a1eab7e17248ceb8b62052b5d5017c7da2870e46";
    # Portable extended attributes: zst archives and restores them with it.
    xattr_stream.url = "github:pmarreck/xattr_stream/a1da4da6a32d046188129bb106feaab72c8d17ad";
    printable_binary_src = {
      url = "github:pmarreck/printable-binary/cdefa95e4590fa016967e0e6ccb3b96c19c44c7e";
      flake = false;
    };
    zig_overlay = {
      url = "github:mitchellh/zig-overlay/71c0e07037115906981da3ce2bbfa55584332ac5";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, flake-utils, glob, jumpscript, roc_luajit, romantic_collation, xattr_stream, printable_binary_src, zig_overlay }:
    flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ] (system:
      let
        pkgs = import nixpkgs { inherit system; };
        zig = zig_overlay.packages.${system}."0.16.0";

        printableBinary = pkgs.stdenv.mkDerivation {
          pname = "printable-binary";
          version = "1.0.0";
          src = printable_binary_src;
          strictDeps = true;
          nativeBuildInputs = [ zig ];

          buildPhase = ''
            export HOME="$TMPDIR"
            zig build -Doptimize=ReleaseFast
          '';

          installPhase = ''
            mkdir -p "$out/bin"
            cp zig-out/bin/printable-binary "$out/bin/"
            cp character_map.txt "$out/bin/"
          '';
        };

        # libghostty-vt's shared library, for the LuaJIT FFI in lib/ghostty_vt.
        libghosttyVt = "${pkgs.libghostty-vt}/lib/libghostty-vt${pkgs.stdenv.hostPlatform.extensions.sharedLibrary}";

        # Tools the suite shells out to. This is deliberately explicit rather than
        # inheriting the builder's environment: the point of the check is to prove
        # the dotfiles work against a declared toolset, not against whatever happens
        # to be installed on the machine running it.
        suiteTools = (with pkgs; [
          bash coreutils gnused gnugrep gawk findutils diffutils
          jq ripgrep fd tmux expect git openssh b3sum zsh
          nodejs_24  # erect-agent-stack native context discovery uses node:sqlite
          gzip gnutar zip unzip xz zstd bc file which
          libarchive   # bsdtar, the tar zst falls back to without GNU tar
          gnupg rage rsync
          (luajit.withPackages (luaPackages: [ luaPackages.lua-cjson ]))
          perl
          util-linux   # hexdump
          xxd
          ncurses      # infocmp, the oracle for the intro's terminfo reader
          imagemagick  # magick
          libjxl       # cjxl, djxl
          ffmpeg       # ffmpeg, ffprobe
          tokei        # fleet-status local primary-language fallback
          dash         # a strict POSIX shell for profile_posix_test (bash --posix accepts arrays)
          shellcheck   # the oracle shellcheck-gate-hook wraps; its test needs the real linter
          shfmt        # glob-state-check parses scripts with it; no other tool here parses bash
        ]) ++ pkgs.lib.optionals pkgs.stdenv.isLinux [ pkgs.procps ]
          # Apple's ps for Darwin, where the check's PATH holds only these tools;
          # confirm_test lists the processes waiting at its prompt.
          ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isDarwin [ pkgs.ps ]
          ++ [
            glob.packages.${system}.default
            jumpscript.packages.${system}.default
            roc_luajit.packages.${system}.roc
            romantic_collation.packages.${system}.default
            xattr_stream.packages.${system}.default
            printableBinary
          ];
        # The check's source without the documentation no check reads; the push
        # gate and host test evidence share its rules (bin/src/documentation-rules).
        codeSource = import ./nix/code-source.nix { inherit (pkgs) lib; root = ./.; };
      in {
        checks = {
          test = pkgs.stdenv.mkDerivation {
            pname = "dotfiles-test";
            version = "0.1.0";
            # The repository without the documentation no check reads, so a
            # documentation edit keeps this derivation and its cached result.
            src = codeSource.source;
            # The paths left out, one per line. The check phase compares them
            # with the push gate's rules, and push-test-inputs_test counts them
            # as present.
            excludedDocumentation = pkgs.lib.concatMapStrings (path: path + "\n") codeSource.excludedPaths;
            passAsFile = [ "excludedDocumentation" ];
            nativeBuildInputs = suiteTools;
            dontConfigure = true;
            dontBuild = true;

            # The Linux Nix sandbox has no /usr/bin/env, so every
            # `#!/usr/bin/env bash` script in bin/ dies with "bad interpreter".
            # patchShebangs rewrites them to absolute store paths. The failure is
            # semi-silent — the interpreter never runs, so assertions fail with
            # confusing downstream symptoms rather than an obvious shebang error —
            # and Darwin sandboxes DO have /usr/bin/env, so a green macOS check
            # would prove nothing about Linux.
            postPatch = ''
              patchShebangs test bin .githooks .global-githooks .repository-budget-hooks
            '';

            checkPhase = ''
              runHook preCheck

              # Reproduce the real layout: the suite and many bin/ scripts resolve
              # things through $HOME/dotfiles and $HOME/bin. Point HOME at a fixture
              # so we are testing this checkout rather than the builder's account,
              # and so nothing can reach a developer's live configuration.
              export HOME="$NIX_BUILD_TOP/home"
              mkdir -p "$HOME"
              # Preserve mtimes so checked-in generated artifacts remain paired
              # with their sources instead of spuriously invoking compilers.
              cp -a "$PWD" "$HOME/dotfiles"
              chmod -R u+w "$HOME/dotfiles"
              ln -s "$HOME/dotfiles/bin" "$HOME/bin"

              export XDG_CACHE_HOME="$HOME/.cache"
              export XDG_CONFIG_HOME="$HOME/.config"
              export XDG_DATA_HOME="$HOME/.local/share"
              export XDG_STATE_HOME="$HOME/.local/state"
              mkdir -p "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME"
              PATH="$HOME/bin:$PATH"
              # Native Git ahead of the checkout's bin/git launcher. The launcher adds
              # its branch-budget lock, hook proxy and post-commit checkpoint to every
              # fixture commit, which doubled to quadrupled the CPU time of Git-heavy
              # tests and ran them into the watchdog on a loaded host (2026-12-15).
              # The launcher's own tests and the pushes that check its hook proxy
              # call it by path.
              mkdir -p "$NIX_BUILD_TOP/native-git"
              ln -s "${pkgs.git}/bin/git" "$NIX_BUILD_TOP/native-git/git"
              PATH="$NIX_BUILD_TOP/native-git:$PATH"
              # unicode_nfc_test's oracle (NormalizationTest.txt); outside the
              # sandbox the test finds the same pinned package through nix.
              export UNICODE_UCD_DIR="${pkgs.unicode-character-database}/share/unicode"
              # Jumpscript's Roc plugin normally realizes its pinned compiler
              # lazily. The check already carries that compiler as a declared
              # input, so supply its exact executable and avoid nested Nix.
              export JUMPSCRIPT_ROC="${roc_luajit.packages.${system}.roc}/bin/roc"
              export TMPDIR="$NIX_BUILD_TOP/tmp"
              mkdir -p "$TMPDIR"
              # The headless Ghostty runner (lib/ghostty_vt) drives shells through
              # Ghostty's own terminal engine; host runs build the same package.
              export DOTFILES_LIBGHOSTTY_VT="${libghosttyVt}"
              # pathconfig_differential_test checks glob order under en_US.UTF-8
              # collation, and a Linux sandbox has no locale archive. A dedicated
              # name keeps every other test's locale behavior unchanged.
              ${pkgs.lib.optionalString pkgs.stdenv.isLinux ''
                export DOTFILES_TEST_LOCALE_ARCHIVE="${pkgs.glibcLocalesUtf8}/lib/locale/locale-archive"
              ''}

              cd "$HOME/dotfiles"

              # nix/code-source.nix and the push gate's Lua rules read one rules
              # file, and must agree on every path: each file the source kept is
              # code to bin/documentation-filter, and each one it left out is
              # documentation.
              export DOTFILES_EXCLUDED_DOCUMENTATION="$excludedDocumentationPath"
              kept=$(find . \( -type f -o -type l \) -print | sed 's#^\./##' | bin/documentation-filter --documentation)
              left_out=$(bin/documentation-filter <"$DOTFILES_EXCLUDED_DOCUMENTATION")
              if [ -n "$kept$left_out" ]; then
                printf 'nix/code-source.nix and bin/documentation-filter disagree.\nKept documentation:\n%s\nLeft out code:\n%s\n' \
                  "$kept" "$left_out" >&2
                exit 1
              fi

              # The unified entry point owns report validation and uses the same
              # strict manifest parser as the later host phase. This internal mode
              # runs the manifest complement directly and never invokes Nix again.
              ./test --nix-phase "$NIX_BUILD_TOP/dotfiles-test-evidence"

              runHook postCheck
            '';
            doCheck = true;

            installPhase = ''
              mkdir -p "$out"
              cp "$NIX_BUILD_TOP/dotfiles-test-evidence" "$out/result"
            '';
          };
        };

        # Ghostty's terminal engine for the headless shell runner, pinned with
        # the rest of nixpkgs; host-phase tests build it from here.
        packages.libghostty-vt = pkgs.libghostty-vt;
        # The xattr-stream zst's attribute tests use in the host phase, where
        # the host may have any version of it installed, or none.
        packages.xattr-stream = xattr_stream.packages.${system}.default;

        devShells.default = pkgs.mkShell {
          packages = suiteTools ++ [ pkgs.hyperfine pkgs.shellcheck ];
          UNICODE_UCD_DIR = "${pkgs.unicode-character-database}/share/unicode";
        };
      });
}
