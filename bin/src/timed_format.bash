#!/usr/bin/env bash
# shellcheck shell=bash
# Duration and report formatting for timed, sourced by bin/timed. The
# functions read timed's globals (FORMAT, NO_COLOR, colors) when called.

# Format duration from seconds to human-readable format
format_duration() {
		local total_seconds=$1
		local precision=${2:-3}

		# Extract integer and fractional parts
		local int_seconds=${total_seconds%.*}
		local frac_seconds=${total_seconds#*.}

		# Handle case where there's no decimal point
		if [[ "$total_seconds" == "$int_seconds" ]]; then
				frac_seconds="000"
		else
				# Pad or truncate fractional part to desired precision
				frac_seconds=$(printf "%-${precision}s" "${frac_seconds:0:$precision}" | tr ' ' '0')
		fi

		local hours=$((int_seconds / 3600))
		local minutes=$(((int_seconds % 3600) / 60))
		local seconds=$((int_seconds % 60))

		if [[ $hours -gt 0 ]]; then
				if [[ $precision -eq 0 ]]; then
						printf "%dh %dm %ds" "$hours" "$minutes" "$seconds"
				else
						printf "%dh %dm %d.%${precision}ss" "$hours" "$minutes" "$seconds" "$frac_seconds"
				fi
		elif [[ $minutes -gt 0 ]]; then
				if [[ $precision -eq 0 ]]; then
						printf "%dm %ds" "$minutes" "$seconds"
				else
						printf "%dm %d.%${precision}ss" "$minutes" "$seconds" "$frac_seconds"
				fi
		else
				if [[ $precision -eq 0 ]]; then
						printf "%ds" "$seconds"
				else
						printf "%d.%${precision}ss" "$seconds" "$frac_seconds"
				fi
		fi
}

# Format output based on selected format
format_output() {
		local duration=$1
		local exit_code=$2
		local resources=${3:-}
		local formatted_duration=$(format_duration "$duration")

		case "$FORMAT" in
				simple)
						printf "%.3f\n" "$duration"
						;;
				json)
						printf '{"real_time": %.3f, "formatted": "%s", "exit_code": %d' \
									 "$duration" "$formatted_duration" "$exit_code"
						if [[ -n "$resources" ]] && [[ $SHOW_RESOURCES -eq 1 ]]; then
								# Parse resource string
								local user_time=$(echo "$resources" | grep -o 'user:[0-9.]*' | cut -d: -f2)
								local sys_time=$(echo "$resources" | grep -o 'sys:[0-9.]*' | cut -d: -f2)
								local max_rss=$(echo "$resources" | grep -o 'maxrss:[0-9]*' | cut -d: -f2)

								[[ -n "$user_time" ]] && printf ', "user_time": %s' "$user_time"
								[[ -n "$sys_time" ]] && printf ', "sys_time": %s' "$sys_time"
								[[ -n "$max_rss" ]] && printf ', "max_rss_kb": %s' "$max_rss"
						fi
						printf '}\n'
						;;
				tsv)
						printf "real\t%.3f\t%s\texit_code\t%d" "$duration" "$formatted_duration" "$exit_code"
						if [[ -n "$resources" ]] && [[ $SHOW_RESOURCES -eq 1 ]]; then
								printf "\t%s" "$resources"
						fi
						printf "\n"
						;;
				default|*)
						# Color code based on exit status
						local status_color=""
						if [[ $exit_code -eq 0 ]]; then
								status_color="$COLOR_GREEN"
						else
								status_color="$COLOR_RED"
						fi

						printf "\n"
						printf "%s%s%s\t%s\n" "$COLOR_YELLOW" "real" "$COLOR_RESET" "$formatted_duration"

						if [[ -n "$resources" ]] && [[ $SHOW_RESOURCES -eq 1 ]]; then
								local user_time=$(echo "$resources" | grep -o 'user:[0-9.]*' | cut -d: -f2)
								local sys_time=$(echo "$resources" | grep -o 'sys:[0-9.]*' | cut -d: -f2)
								local max_rss=$(echo "$resources" | grep -o 'maxrss:[0-9]*' | cut -d: -f2)

								[[ -n "$user_time" ]] && printf "%s%s%s\t%ss\n" "$COLOR_YELLOW" "user" "$COLOR_RESET" "$user_time"
								[[ -n "$sys_time" ]] && printf "%s%s%s\t%ss\n" "$COLOR_YELLOW" "sys" "$COLOR_RESET" "$sys_time"
								[[ -n "$max_rss" ]] && printf "%s%s%s\t%s KB\n" "$COLOR_YELLOW" "mem" "$COLOR_RESET" "$max_rss"
						fi

						printf "%s%s%s\t%s%d%s\n" "$COLOR_YELLOW" "exit" "$COLOR_RESET" "$status_color" "$exit_code" "$COLOR_RESET"
						;;
		esac
}
