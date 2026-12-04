# shellcheck shell=bash
# __stderr_log_prompt: the precmd hook behind stderr-log's prompt flag.
#
# stderr-log runs in a pipe, so it cannot set this shell's environment; it leaves
# an "unseen" marker in its log directory instead. Before each prompt this hook
# checks for the marker and exports STDERR_LOG_UNSEEN=1 while it exists, or
# unsets it once stderr-log --show or --ack has removed it. The check is one
# builtin file test: no subprocess per prompt.
#
# Drawing the flag: with starship, the env_var.STDERR_LOG_UNSEEN module in
# starship.toml shows it, so apply-hooks registers this hook before
# starship_precmd, which renders the prompt from the environment. Starship only
# reads the variable; like any program the shell runs, it cannot unset it. With
# any other prompt, this hook puts STDERR_LOG_ICON (default ⚠️; empty for none)
# in front of PS1 itself, first stripping its own prefix so a static PS1 never
# accumulates icons.
__stderr_log_prompt() {
	if [ -e "${STDERR_LOG_DIR:-${TMPDIR:-/tmp}/stderr-log-$UID}/unseen" ]; then
		export STDERR_LOG_UNSEEN=1
	else
		unset STDERR_LOG_UNSEEN
	fi
	declare -F starship_precmd >/dev/null && return 0
	local icon=${STDERR_LOG_ICON-⚠️}
	[ -n "$icon" ] || return 0
	icon+=' '
	PS1=${PS1#"$icon"}
	[ -z "${STDERR_LOG_UNSEEN-}" ] || PS1=$icon$PS1
}
