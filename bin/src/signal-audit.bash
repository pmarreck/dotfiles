#!/usr/bin/env bash
# shellcheck source=destructive-audit.bash
. "${BASH_SOURCE[0]%/*}/destructive-audit.bash"
# shellcheck source-path=SCRIPTDIR source=wrapper_depth.bash
. "${BASH_SOURCE[0]%/*}/wrapper_depth.bash"

signal_identity() {
	local pid="$1" row=''
	local -a fields
	if [[ "$OSTYPE" == linux* ]]; then
		IFS= read -r -d '' row 2>/dev/null <"/proc/$pid/stat" || [[ -n "$row" ]] || return 1
		# The name is parenthesized and can itself contain whitespace or ')'.
		read -ra fields <<< "${row##*) }"
		[[ "${fields[19]:-}" =~ ^[0-9]+$ ]] || return 1
		printf '%s\n' "${fields[19]}"
	else
		LC_ALL=C ps -p "$pid" -o lstart= 2>/dev/null
	fi
}

# An unavailable start time alone does not prove exit. In particular, do
# not treat an inaccessible or replaced process as a successful delivery.
signal_gone() {
	local diagnostic
	diagnostic=$(LC_ALL=C builtin kill -0 -- "$1" 2>&1) && return 1
	[[ $diagnostic == *"No such process" ]]
}

# Send only to the snapshotted positive PIDs. Record the full batch before
# the first signal, since one of the targets may be the invoking shell.
signal_logged() {
	local operation="$1" signal="$2" echo_targets="$3" queue="$4"
	shift 4
	local journal pid before after row description status=1 failed=0 native=''
	local target table pgid group index diagnostic sent
	local -a pids=() groups=() pending=() identities=() names=()
	builtin kill -l "$signal" >/dev/null 2>&1 || [[ "$signal" == 0 ]] ||
		{ audit_error "$operation" "invalid signal: $signal"; return 2; }
	[[ $# -gt 0 ]] || return 1
	if [[ -n "$queue" ]]; then
		# util-linux supports queued signals to explicit PIDs.
		native=$(dotfiles_native_tool kill "${BASH_SOURCE[0]%/*}/../kill") ||
			{ audit_error "$operation" 'queued signals require a native kill executable'; return 2; }
		dotfiles_wrapper_depth "$operation" || return
	fi
	journal=$(audit_batch signals) || return 1
	printf 'command=%s signal=%q queue=%q\n' "$operation" "$signal" "$queue" > "$journal/log" || return 1
	# Track each group operand separately, including repeated groups. A
	# successful PID or another group must not cover a wholly missed group.
	for target in "$@"; do
		if [[ $operation == kill && $target =~ ^-[1-9][0-9]*$ ]]; then
			group=${target#-}
			table=$(LC_ALL=C ps -A -o pid= -o pgid=) || return 1
			index=${#pending[@]}
			pending+=("$group")
			while read -r pid pgid; do
				[[ $pgid == "$group" ]] || continue
				pids+=("$pid"); groups+=("$index")
			done <<< "$table"
		else
			pids+=("$target"); groups+=('')
		fi
	done
	for index in "${!pids[@]}"; do
		pid=${pids[index]}
		group=${groups[index]}
		[[ "$pid" =~ ^[1-9][0-9]*$ ]] || { audit_error "$operation" "invalid PID: $pid"; return 2; }
		before=$(signal_identity "$pid") || before=''
		row=$(LC_ALL=C ps -ww -p "$pid" -o ppid= -o pgid= -o uid= -o command= 2>/dev/null) || row=''
		after=$(signal_identity "$pid") || after=''
		if [[ -z "$before" || -z "$row" || "$before" != "$after" ]]; then
			if [[ -n $group && -z $after ]] && signal_gone "$pid"; then
				printf 'skip pid=%s reason=gone\n' "$pid" >> "$journal/log" || return 1
				continue
			fi
			printf 'skip pid=%s reason=process-unavailable-or-replaced\n' "$pid" >> "$journal/log" || return 1
			failed=1
			continue
		fi
		description=''
		if [[ "$echo_targets" == true ]]; then
			description=$(LC_ALL=C ps -p "$pid" -o comm= 2>/dev/null) || description=''
		fi
		printf 'target pid=%s started=%q ppid_pgid_uid_command=%q\n' "$pid" "$before" "$row" >> "$journal/log" || return 1
		identities[index]=$before
		names[index]=${description##*/}
	done
	# Only successfully journaled targets have an identity at their index.
	for index in "${!identities[@]}"; do
		pid=${pids[index]}
		group=${groups[index]}
		after=$(signal_identity "$pid") || after=''
		if [[ "$after" != "${identities[index]}" ]]; then
			if [[ -n $group && -z $after ]] && signal_gone "$pid"; then
				printf 'skip pid=%s reason=gone\n' "$pid" >> "$journal/log" || return 1
				continue
			fi
			printf 'skip pid=%s reason=process-exited-or-replaced\n' "$pid" >> "$journal/log" || return 1
			failed=1
			continue
		fi
		sent=0
		if [[ -n $queue ]]; then
			DOTFILES_WRAPPER_DEPTH=$_dotfiles_wrapper_next "$native" --queue "$queue" -s "$signal" -- "$pid" && sent=1
		elif [[ -n $group ]]; then
			# A previous signal can hang up the terminal between the identity
			# check and this send. Classify only the builtin's C-locale ESRCH.
			if diagnostic=$(LC_ALL=C builtin kill -s "$signal" -- "$pid" 2>&1); then
				pending[group]=''
				sent=1
			elif [[ $diagnostic == *"No such process" ]]; then
				printf 'skip pid=%s reason=gone\n' "$pid" >> "$journal/log" || return 1
				continue
			else
				printf '%s\n' "$diagnostic" >&2
			fi
		else
			builtin kill -s "$signal" -- "$pid" && sent=1
		fi
		if ((sent)); then
			printf 'result pid=%s status=sent\n' "$pid" >> "$journal/log" || return 1
			[[ "$echo_targets" == false ]] || printf '%s killed (pid %s)\n' "${names[index]}" "$pid"
			status=0
		else
			printf 'result pid=%s status=failed\n' "$pid" >> "$journal/log" || return 1
			failed=1
		fi
	done
	for group in "${pending[@]}"; do
		[[ -n $group ]] || continue
		audit_error kill "no processes in group $group received the signal"
		failed=1
	done
	if [[ "$operation" == kill && "$failed" == 1 ]]; then return 1; fi
	return "$status"
}
