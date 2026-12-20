# dotfiles

Keep the same Bash prompt, aliases and tools on Linux (including NixOS) and macOS. Peter Marreck’s scripts chart word frequencies, extract Markdown sections and calculate with a stack. Try `group_with_count` to turn repeated lines into a sorted tally.

```console
$ printf '%s\n' build test lint test build test | group_with_count
build	2
lint	1
test	3
```

[Try the interactive README](https://pmarreck.github.io/dotfiles/README.html) to explore 22 commands from [bin/](bin/). Edit sample files, try a calculation or grow a cellular automaton. The simulations run locally in your browser.

## Try the tools

With the helpers on your path, pipe one record per line into either command.

```sh
printf '%s\n' build test lint test build test | group_with_count --json
printf '%s\n' 'build app' 'test "cli"' | quote-lines
```

The first pipeline produces an ordered array of keys and counts. The second wraps each line in double quotes and escapes embedded quotes. See [group_with_count](bin/group_with_count) and [quote-lines](bin/quote-lines) for the implementations.

Try a few more tools on synthetic data. The playground links open the same examples with editable inputs.

| Task | Command | Playground |
| --- | --- | --- |
| Plot frequent words | `printf '%s\n' 'Sun, sun, sun!' 'Rain or sun?' 'Rain and wind.' 'Wind, rain.' \| wordhist -n 5` | [wordhist](https://pmarreck.github.io/dotfiles/README.html#demo-wordhist) |
| Truncate a fraction | `div 22 7 5` | [div](https://pmarreck.github.io/dotfiles/README.html#demo-div) |
| Count days across leap day | `date_difference_days 2024-02-28 2024-03-01` | [date_difference_days](https://pmarreck.github.io/dotfiles/README.html#demo-date_difference_days) |
| Add two squares | `rpn 3 dup '*' 4 dup '*' +` | [rpn](https://pmarreck.github.io/dotfiles/README.html#demo-rpn) |
| Draw 12 generations | `WIDTH=41 LINES=12 rule30` | [rule30](https://pmarreck.github.io/dotfiles/README.html#demo-rule30) |

## Install

Review [the project’s scope](INTENT.md) and [the installer](install_dotfiles) first. This setup manages links in your home directory. Back up existing files before using it.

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

The original setup drew on [rtomayko/dotfiles](https://web.archive.org/web/20180611032507/https://github.com/rtomayko/dotfiles) (archived) and [ryanb/dotfiles](https://github.com/ryanb/dotfiles).
