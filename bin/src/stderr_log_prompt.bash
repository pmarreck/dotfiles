#!/usr/bin/env bash
# shellcheck shell=bash
# __stderr_log_prompt: the precmd hook behind stderr-log's prompt count.
#
# stderr-log runs in a pipe, so it cannot set this shell's environment; each
# entry it saves leaves a marker in the log directory's unseen.d instead, and
# stderr-log --show N or --ack removes markers. Before each prompt this hook
# counts the markers and exports STDERR_LOG_UNSEEN as that count, or unsets it at
# none. Counting is one builtin glob of that small directory: no subprocess per
# prompt. The shell's own noglob and failglob settings are restored afterwards.
#
# Drawing the count: with starship, the env_var.STDERR_LOG_UNSEEN module in
# starship.toml shows it, so apply-hooks registers this hook before
# starship_precmd, which renders the prompt from the environment. Starship only
# reads the variable; like any program the shell runs, it cannot unset it. With
# any other prompt, this hook puts STDERR_LOG_ICON (default ⚠️; empty for none)
# and the count in front of PS1 itself, first removing the prefix it added last
# time, so a static PS1 never accumulates them.
__stderr_log_prompt() {
	local markers n=0 noglob='' failglob='' icon
	case $- in *f*) noglob=1; set +f ;; esac
	if shopt -q failglob; then failglob=1; shopt -u failglob; fi
	markers=("${STDERR_LOG_DIR:-${TMPDIR:-/tmp}/stderr-log-$UID}"/unseen.d/*)
	[ -z "$noglob" ] || set -f
	[ -z "$failglob" ] || shopt -s failglob
	[ ! -e "${markers[0]-}" ] || n=${#markers[@]}
	if ((n)); then export STDERR_LOG_UNSEEN=$n; else unset STDERR_LOG_UNSEEN; fi
	declare -F starship_precmd >/dev/null && return 0
	PS1=${PS1#"${__stderr_log_prefix-}"}
	__stderr_log_prefix=''
	icon=${STDERR_LOG_ICON-⚠️}
	if ((n)) && [ -n "$icon" ]; then
		__stderr_log_prefix="$icon $n "
		PS1=$__stderr_log_prefix$PS1
	fi
}
