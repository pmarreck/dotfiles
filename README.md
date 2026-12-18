# dotfiles

[![Mechatron Prime CI](https://img.shields.io/endpoint?url=https%3A%2F%2Fthelio-nixos.tail66c90.ts.net%2Fbadges%2Fdotfiles.json&style=for-the-badge)](https://thelio-nixos.tail66c90.ts.net/mechatron-prime/)

Welcome to my dotfiles, for Linux (NixOS included) and macOS. Truly exciting stuff. Enjoy.

I got tired of manually syncing my commandline config across machines and losing old versions of things. I took some tips from [rtomayko/dotfiles](https://web.archive.org/web/20180611032507/https://github.com/rtomayko/dotfiles) (archived; the repository is gone) as well as [ryanb/dotfiles](https://github.com/ryanb/dotfiles). This is a work in progress and (hopefully) all sensitive information has been removed. [INTENT.md](INTENT.md) says what this repository is for, and what it isn't.

Bash is assumed. (I decided to skip the zsh bandwagon once oh-my-bash showed up.) I may eventually move to my fork of [es-shell](https://github.com/pmarreck/es-shell).

## Install

1. Install [direnv](https://direnv.net/) and [Starship](https://starship.rs/). The tests also need [Nix](https://nixos.org/download/).
2. Clone this repository right inside your home directory, at `~/dotfiles`.
3. Run `~/dotfiles/install_dotfiles`. It symlinks the dotfiles into `~` and links `~/bin`, `~/lib` and `~/Scripts`, making those directories if they don't exist yet.
4. Open a new terminal to make sure you're golden.

## Test

Run `./test` in the repository. It builds or reuses the hermetic Nix check, then runs the few host-only tests. `./test --help` explains the evidence it records for the push gate.

## Where things are

- `bin/` holds the commands, and `bin/test/` their tests.
- [PLAN.md](PLAN.md) lists open work, and [RULES.md](RULES.md) records standing policy decisions.
- [docs/](docs/) holds the design notes, such as [shell startup and PATH](docs/shell-startup-path.md) and [repository awareness and push evidence](docs/repository-awareness.md).

The deterministic fixture generator that used to live here is its own project now: [gen_fake_fs_tree](https://github.com/pmarreck/gen_fake_fs_tree), installed with `nix profile install github:pmarreck/gen_fake_fs_tree`.
