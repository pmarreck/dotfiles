#!/usr/bin/env bash
# shellcheck shell=bash
# The live time display and line-prefix stream for timed, sourced by
# bin/timed. The functions read and update timed's globals when called, and
# find the PTY helper through timed_lib_dir, the directory bin/timed is in.

# Format one sampled epoch value as a local wall-clock timestamp. Calendar and
# fractional fields come from the same sample, including at second boundaries.
format_live_timestamp() {
		local epoch=$1
		local epoch_seconds=${epoch%%.*}
		local fraction=""
		if [[ "$epoch" == *.* ]]; then
			fraction=${epoch#*.}
		fi
		fraction="${fraction}0"

		local calendar=""
		calendar=$(MUTE_GNU_WRAPPER_WARNINGS=1 date -d "@$epoch_seconds" '+%Y%m%d%H%M%S' 2>/dev/null) ||
			calendar=$(MUTE_GNU_WRAPPER_WARNINGS=1 date -r "$epoch_seconds" '+%Y%m%d%H%M%S' 2>/dev/null) ||
			calendar=$(perl -MPOSIX=strftime -e 'print strftime("%Y%m%d%H%M%S", localtime($ARGV[0]))' "$epoch_seconds" 2>/dev/null) ||
			return 1

		printf '%s.%s' "$calendar" "${fraction:0:1}"
}

format_live_display() {
		local start_epoch=$1
		local current_epoch=$2
		local precision=${3:-3}

		if [[ "$LIVE_TIME_MODE" == "timestamp" ]]; then
			format_live_timestamp "$current_epoch"
		else
			local elapsed
			elapsed=$(calculate_duration "$start_epoch" "$current_epoch")
			format_duration "$elapsed" "$precision"
		fi
}

live_precision_for_interval() {
		awk -v interval="$1" 'BEGIN {
			if (interval >= 1) print 0
			else if (interval >= 0.1) print 1
			else print 2
		}'
}

# Fit a live label into an exact-width gutter. The final column is always a
# separator. When the label is too wide, keep its least-significant end because
# elapsed seconds and wall-clock subsecond fields change there.
fit_prefix_field() {
		local formatted=$1
		local width=$2
		local content_width=$((width - 1))

		if [[ $content_width -le 0 ]]; then
				printf ' '
				return
		fi

		if [[ ${#formatted} -gt $content_width ]]; then
				if [[ $content_width -eq 1 ]]; then
						formatted=">"
				else
						formatted=">${formatted: -$((content_width - 1))}"
				fi
		fi

		printf "%-${content_width}s " "$formatted"
}

blank_prefix_field() {
		printf "%${1}s" ""
}

clear_prefix_status() {
		if [[ $PREFIX_STATUS_VISIBLE -eq 0 ]]; then
				return
		fi

		if [[ -n "$COLOR_RESET" ]]; then
				printf '\r\033[K' >&2
		else
				printf "\r%${PREFIX_WIDTH}s\r" "" >&2
		fi
		PREFIX_STATUS_VISIBLE=0
}

render_prefix_status() {
		local start_epoch=$1
		local current_time formatted precision
		current_time=$(get_time_ns)
		precision=$(live_precision_for_interval "$UPDATE_INTERVAL")
		formatted=$(format_live_display "$start_epoch" "$current_time" "$precision")
		PREFIX_STATUS_FIELD=$(fit_prefix_field "$formatted" "$PREFIX_WIDTH")

		if [[ $UPDATE_INLINE -eq 0 ]]; then
				printf "%s%s%s\n" "$COLOR_GRAY" "$PREFIX_STATUS_FIELD" "$COLOR_RESET" >&2
				PREFIX_STATUS_VISIBLE=0
				return
		fi

		if [[ $PREFIX_STATUS_VISIBLE -eq 1 ]]; then
				printf '\r' >&2
		fi
		printf "%s%s%s" "$COLOR_GRAY" "$PREFIX_STATUS_FIELD" "$COLOR_RESET" >&2
		PREFIX_STATUS_VISIBLE=1
}

emit_prefixed_line() {
		local line=$1
		local has_newline=$2
		local field

		if [[ $PREFIX_STATUS_VISIBLE -eq 1 ]]; then
				field=$PREFIX_STATUS_FIELD
				clear_prefix_status
		else
				field=$(blank_prefix_field "$PREFIX_WIDTH")
		fi

		printf '%s%s' "$field" "$line"
		if [[ $has_newline -eq 1 ]]; then
				printf '\n'
		fi
}

cleanup_stream_files() {
		if [[ $STREAM_FD_OPEN -eq 1 ]]; then
				exec 3<&-
				STREAM_FD_OPEN=0
		fi
		if [[ $STREAM_INPUT_FD_OPEN -eq 1 ]]; then
				exec 5<&-
				STREAM_INPUT_FD_OPEN=0
		fi
		if [[ $STREAM_TTY_FD_OPEN -eq 1 ]]; then
				exec 6>&-
				STREAM_TTY_FD_OPEN=0
		fi
		if [[ -n "$STREAM_FIFO" ]]; then
				rm -f -- "$STREAM_FIFO"
				STREAM_FIFO=""
		fi
		if [[ -n "$STREAM_DIR" ]]; then
				rmdir -- "$STREAM_DIR" 2>/dev/null || true
				STREAM_DIR=""
		fi
}

# Run the command behind a FIFO so one process owns both timer and stdout
# rendering. This deliberately buffers at most one logical output line.
run_prefixed_stream() {
		local start_epoch=$1
		shift

		STREAM_DIR=$(mktemp --tmpdir -d timed_stream.XXXXXX) || return 1
		STREAM_FIFO="$STREAM_DIR/stdout"
		mkfifo "$STREAM_FIFO" || {
				cleanup_stream_files
				return 1
		}
		exec 5<&0
		STREAM_INPUT_FD_OPEN=1
		local use_stdout_pty=0
		if [[ $NON_INTERACTIVE -eq 0 && -t 1 ]]; then
			if ! command -v luajit >/dev/null 2>&1; then
				printf 'timed: interactive --prefix requires luajit\n' >&2
				cleanup_stream_files
				return 126
			fi
			exec 6>&1
			STREAM_TTY_FD_OPEN=1
			use_stdout_pty=1
		fi

		(
				exec 4>"$STREAM_FIFO"
				if [[ $use_stdout_pty -eq 1 ]]; then
					"${timed_lib_dir:?}/src/timed_pty_stdout.lua" 6 "$@" <&5 >&4
				else
					"$@" <&5 >&4
				fi
				local command_status=$?
				exec 4>&-
				exit "$command_status"
		) &
		COMMAND_PID=$!
		exec 5<&-
		STREAM_INPUT_FD_OPEN=0
		if [[ $STREAM_TTY_FD_OPEN -eq 1 ]]; then
			exec 6>&-
			STREAM_TTY_FD_OPEN=0
		fi

		exec 3<"$STREAM_FIFO"
		STREAM_FD_OPEN=1

		local line=""
		local pending=""
		local read_status=0
		while true; do
				line=""
				if IFS= read -r -t "$UPDATE_INTERVAL" line <&3; then
					if [[ $use_stdout_pty -eq 1 && "$line" == *$'\r' ]]; then
						line=${line%$'\r'}
					fi
					emit_prefixed_line "${pending}${line}" 1
					pending=""
					continue
				else
						read_status=$?
				fi

				pending="${pending}${line}"
				if [[ $read_status -gt 128 ]]; then
						if [[ $QUIET_MODE -eq 0 ]]; then
							render_prefix_status "$start_epoch"
						fi
						continue
				fi

				if [[ -n "$pending" ]]; then
						emit_prefixed_line "$pending" 0
				fi
				break
		done

		clear_prefix_status
		exec 3<&-
		STREAM_FD_OPEN=0

		wait "$COMMAND_PID"
		local command_status=$?
		COMMAND_PID=""
		cleanup_stream_files
		return "$command_status"
}
