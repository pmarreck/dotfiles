#!/usr/bin/env bash
# Select a project's live agent across Herdr terminals.

_eas_hc() { "${ERECT_HC:-hc}" "$@"; }

_eas_hc_kind() {
 case "$1" in
  claude-code|claude) echo claude ;;
  codex) echo codex ;;
  grok) echo grok ;;
  gemini|gemini-cli) echo gemini ;;
  antigravity|agy) echo agy ;;
 esac
}

# One project can have only one live agent across both Herdr servers.
_eas_same_dir() { [ -d "$1" ] && [ "$(cd "$1" && pwd -P)" = "$dir" ]; }

# A reused terminal keeps its launch cwd. Use a foreground cwd only when
# herdr-core identifies the same live terminal and agent program.
_eas_hc_matches_dir() {
 local terminal="$1" address kind details foreground foreground_kind cwd
 address="$(jq -r '.address // empty' <<<"$terminal")"
 kind="$(_eas_hc_kind "$(jq -r '.agent // empty' <<<"$terminal")")"
 cwd="$(jq -r '.cwd // empty' <<<"$terminal")"
 if [[ -n "$kind" && "$address" =~ ^t[[:alnum:]]+$ ]] &&
    details="$(_eas_hc get --json "$address" 2>/dev/null)" &&
    foreground="$(jq -ce --arg address "$address" '
     select(.address == $address and .state == "live") |
     .foreground | select(.cwd | strings | startswith("/"))' <<<"$details" 2>/dev/null)"; then
  foreground_kind="$(_eas_hc_kind "$(jq -r '.name // empty' <<<"$foreground")")"
  if [[ "$foreground_kind" = "$kind" ]]; then
   cwd="$(jq -r '.cwd' <<<"$foreground")"
  fi
 fi
 _eas_same_dir "$cwd"
}

_eas_hc_project_matches() {
 local listing candidates terminal
 listing="$(_eas_hc ls --json 2>/dev/null)" || return 69
 candidates="$(jq -c '
  .terminals[] | select(.state == "live" and .agent != null) |
  select(.agent | IN("bash", "zsh", "sh", "fish", "dash", "nu") | not)' <<<"$listing")" || return 69
 while IFS= read -r terminal; do
  if [[ -n "$terminal" ]] && _eas_hc_matches_dir "$terminal"; then
   printf '%s\n' "$terminal"
  fi
 done <<<"$candidates" | jq -s .
}
