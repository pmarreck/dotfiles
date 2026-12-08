#!/usr/bin/env bash
# Resolve an exact conversation while the caller holds the per-project launch lock.
_eas_latest_launch() {
 local discovery discovery_rc=0
 discovery="$("${BASH_SOURCE[1]}" --latest-context --json "$dir")" || discovery_rc=$?
 if [ "$discovery_rc" = 0 ]; then
  agent="$(jq -er '.latest.backend | select(IN("claude","codex","grok","gemini","agy"))' <<<"$discovery")" || return 74
  resume_id="$(jq -er '.latest.session_id | select(type=="string" and test("^[a-zA-Z0-9_-]+$"))' <<<"$discovery")" || return 74
  mode=resume
 elif [ "$discovery_rc" = 1 ] && [ "$(jq -r '.status' <<<"$discovery")" = none ]; then
  mode=auto # A saved exact ID remains useful when the native stores report none.
 else
  _eas_error 'latest project conversation is ambiguous or unavailable; inspect --latest-context --json'
  return "$discovery_rc"
 fi
}
