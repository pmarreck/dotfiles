#!/usr/bin/env bash
# Shared harness for the reformat_spaces_to_tabs test files. Each file sets
# script_dir to its own directory, sources this and ends with finish_suite.

repo_root="$(dirname "$(dirname "$script_dir")")"
command_path="$repo_root/bin/reformat_spaces_to_tabs"
legacy_path="$repo_root/bin/reformat_spaces_to_tabs.awk.bash"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/reformat-spaces-to-tabs-test.XXXXXX")" || exit 1
backup_roots_file="$scratch/backup-roots"
: >"$backup_roots_file"

tests=0
fails=0
actual_status=0
actual_stdout="$scratch/actual.stdout"
actual_stderr="$scratch/actual.stderr"

cleanup() {
	local backup_root
	while IFS= read -r backup_root; do
		if [[ "$backup_root" =~ ^/tmp/rstt[0-9]+$ && -d "$backup_root" ]]; then
			rm -rf -- "$backup_root"
		fi
	done <"$backup_roots_file"
	rm -rf -- "$scratch"
}
trap cleanup EXIT

pass() {
	printf 'PASS: %s\n' "$1"
}

fail() {
	printf 'FAIL: %s\n' "$1" >&2
	((fails++))
}

expect_status() {
	local description="$1"
	local expected="$2"
	local actual="$3"
	((tests++))
	if [[ "$actual" -eq "$expected" ]]; then
		pass "$description"
	else
		fail "$description (expected status $expected, got $actual)"
	fi
}

expect_files_equal() {
	local description="$1"
	local expected="$2"
	local actual="$3"
	((tests++))
	if cmp -s "$expected" "$actual"; then
		pass "$description"
	else
		fail "$description"
		printf '%s\n' '--- expected bytes' >&2
		od -An -tx1c "$expected" >&2
		printf '%s\n' '--- actual bytes' >&2
		od -An -tx1c "$actual" >&2
	fi
}

expect_empty() {
	local description="$1"
	local path="$2"
	((tests++))
	if [[ ! -s "$path" ]]; then
		pass "$description"
	else
		fail "$description"
		od -An -tx1c "$path" >&2
	fi
}

expect_contains() {
	local description="$1"
	local needle="$2"
	local path="$3"
	((tests++))
	if rg -q --fixed-strings -- "$needle" "$path"; then
		pass "$description"
	else
		fail "$description (missing: $needle)"
		printf '%s\n' '--- actual text' >&2
		sed -n '1,120p' "$path" >&2
	fi
}

expect_value() {
	local description="$1"
	local expected="$2"
	local actual="$3"
	((tests++))
	if [[ "$actual" == "$expected" ]]; then
		pass "$description"
	else
		fail "$description (expected '$expected', got '$actual')"
	fi
}

run_command() {
	: >"$actual_stdout"
	: >"$actual_stderr"
	"$@" >"$actual_stdout" 2>"$actual_stderr"
	actual_status=$?
}

run_command_in() {
	local directory="$1"
	shift
	: >"$actual_stdout"
	: >"$actual_stderr"
	(
		cd "$directory" || exit 125
		"$@"
	) >"$actual_stdout" 2>"$actual_stderr"
	actual_status=$?
}

record_backup_root() {
	local backup_path="$1"
	local backup_root
	backup_root="$(dirname "$backup_path")"
	if [[ "$backup_root" =~ ^/tmp/rstt[0-9]+$ ]]; then
		printf '%s\n' "$backup_root" >>"$backup_roots_file"
	fi
}

permission_mode() {
	local path="$1"
	if command -v gstat >/dev/null 2>&1; then
		gstat -c '%a' "$path"
	elif stat --version 2>/dev/null | rg -q 'GNU coreutils'; then
		stat -c '%a' "$path"
	else
		stat -f '%Lp' "$path"
	fi
}

run_conversion_case() {
	local description="$1"
	local input="$2"
	local expected="$3"
	run_command "$command_path" "$input"
	expect_status "$description succeeds" 0 "$actual_status"
	expect_files_equal "$description emits the expected bytes" "$expected" "$actual_stdout"
	expect_empty "$description has clean stderr" "$actual_stderr"
	if [[ -x "$legacy_path" ]]; then
		"$legacy_path" "$input" \
			>"$scratch/legacy-case.stdout" 2>"$scratch/legacy-case.stderr"
		local legacy_status=$?
		expect_status "$description succeeds under Bash/Awk" 0 "$legacy_status"
		expect_files_equal "$description has the same Bash/Awk bytes" \
			"$expected" "$scratch/legacy-case.stdout"
		expect_empty "$description has clean Bash/Awk stderr" \
			"$scratch/legacy-case.stderr"
	fi
}

# Print the summary and exit with the number of failed checks.
finish_suite() {
	if [[ "$fails" -eq 0 ]]; then
		printf 'All %d tests passed\n' "$tests"
	else
		printf '%d of %d tests failed\n' "$fails" "$tests" >&2
	fi
	exit "$fails"
}
