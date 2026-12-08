#!/usr/bin/env bash
# shellcheck shell=bash
# Nesting guard for the wrappers that shadow a tool on PATH and hand off to
# the next one (chmod, cp, git, sed, ...). Each hand-off gives the native tool
# DOTFILES_WRAPPER_DEPTH one higher, an exported variable, so the tool and
# everything it starts inherit the count. If an external shim hands back to
# the wrapper, the chain could otherwise grow without bound. Once
# DOTFILES_WRAPPER_DEPTH_MAX hand-offs are nested, the next refuses.
#
# The limit is small on purpose. A wrapper that consults its native tool twice
# (a --help or --version probe, then the real call) doubles the work of a loop
# at every level, so a loop costs up to 2^limit short runs, one at a time,
# before it ends. Real chains of nested dotfiles wrappers are a few deep.
DOTFILES_WRAPPER_DEPTH_MAX=10

# dotfiles_wrapper_depth NAME: set _dotfiles_wrapper_next to the depth the
# native tool should see, or explain and return 126 at the limit. Wrappers that
# run only as executables export the result for the rest of their process;
# wrappers that may run as functions in an interactive shell pass it on the
# native command alone (DOTFILES_WRAPPER_DEPTH=$_dotfiles_wrapper_next CMD),
# so the shell's own count never changes.
dotfiles_wrapper_depth() {
	local depth=${DOTFILES_WRAPPER_DEPTH:-0}
	# Anything but a small count is noise from outside; a huge one is a loop.
	[[ $depth =~ ^[0-9]+$ ]] || depth=0
	((${#depth} <= 6)) || depth=$DOTFILES_WRAPPER_DEPTH_MAX
	if ((depth >= DOTFILES_WRAPPER_DEPTH_MAX)); then
		printf '%s: refusing to hand off: %s dotfiles wrappers are already nested (DOTFILES_WRAPPER_DEPTH); one is probably running another in a loop\n' \
			"$1" "$depth" >&2
		return 126
	fi
	_dotfiles_wrapper_next=$((depth + 1))
}

# Match the source statement used by both checkout and installed copies,
# including older copies with a different inode. The queued signal wrapper
# loads this helper through signal-audit.bash. Inspect only a bounded prefix
# of scripts so checking native binaries takes two bytes and no subprocess.
dotfiles_wrapper_script() {
	local LC_ALL=C magic prefix=''
	local source_line=$'(^|\n)[ \t]*\\.[ \t]+"[^"\n]*/(wrapper_depth|signal-audit)\\.bash"(\n|$)'
	{
		IFS= read -r -d '' -n 2 magic && [[ $magic == '#!' ]] || return 1
		IFS= read -r -d '' -n 4096 prefix || :
		[[ $prefix =~ $source_line ]]
	} 2>/dev/null < "$1"
}

dotfiles_native_candidate() {
	[[ -f $1 && -x $1 && ! $1 -ef $2 ]] && ! dotfiles_wrapper_script "$1"
}

# Save the first match but drain the lookup to avoid a broken pipe from
# Bash when the caller ignores SIGPIPE, as in the Nix builder.
dotfiles_native_tool() {
	local candidate native=''
	while IFS= read -r candidate; do
		if [[ -z $native ]] && dotfiles_native_candidate "$candidate" "$2"; then
			native=$candidate
		fi
	done < <(type -a -p -- "$1" 2>/dev/null)
	[[ -n $native ]] && printf '%s\n' "$native"
}
