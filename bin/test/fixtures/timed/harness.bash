#!/usr/bin/env bash
# Shared harness for the timed test files (timed_test, timed_prefix_test).
# Each file sets REPO_ROOT, sources this, defines its test_* functions and calls
# run_timed_suite with them in order.

# shellcheck source=../../../src/capture.bash
. "$REPO_ROOT/bin/src/capture.bash"

# Test helper functions
setup_test() {
    TEST_COUNT=0
    PASS_COUNT=0
    FAIL_COUNT=0
    TEST_TEMP_DIR=$(mktemp --tmpdir -d timed_test.XXXXXX)
    cd "$TEST_TEMP_DIR" || exit 1
}

cleanup_test() {
    cd - >/dev/null 2>&1
    rm -rf "$TEST_TEMP_DIR"
}

assert_equal() {
    local expected="$1"
    local actual="$2"
    local test_name="${3:-Test}"

    ((TEST_COUNT++))
    if [[ "$expected" == "$actual" ]]; then
        ((PASS_COUNT++))
        printf "✓ %s\n" "$test_name"
        return 0
    else
        ((FAIL_COUNT++))
        printf "✗ %s\n" "$test_name" >&2
        printf "  Expected: %s\n" "$expected" >&2
        printf "  Actual:   %s\n" "$actual" >&2
        return 1
    fi
}

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local test_name="${3:-Test}"

    ((TEST_COUNT++))
    if [[ "$haystack" == *"$needle"* ]]; then
        ((PASS_COUNT++))
        printf "✓ %s\n" "$test_name"
        return 0
    else
        ((FAIL_COUNT++))
        printf "✗ %s\n" "$test_name" >&2
        printf "  Expected to contain: %s\n" "$needle" >&2
        printf "  Actual: %s\n" "$haystack" >&2
        return 1
    fi
}

assert_not_contains() {
    local haystack="$1"
    local needle="$2"
    local test_name="${3:-Test}"

    ((TEST_COUNT++))
    if [[ "$haystack" != *"$needle"* ]]; then
        ((PASS_COUNT++))
        printf "✓ %s\n" "$test_name"
        return 0
    else
        ((FAIL_COUNT++))
        printf "✗ %s\n" "$test_name" >&2
        printf "  Expected NOT to contain: %s\n" "$needle" >&2
        printf "  Actual: %s\n" "$haystack" >&2
        return 1
    fi
}

assert_matches() {
	local actual="$1"
	local pattern="$2"
	local test_name="${3:-Test}"

	((TEST_COUNT++))
	if [[ "$actual" =~ $pattern ]]; then
		((PASS_COUNT++))
		printf "✓ %s\n" "$test_name"
		return 0
	else
		((FAIL_COUNT++))
		printf "✗ %s\n" "$test_name" >&2
		printf "  Expected pattern: %s\n" "$pattern" >&2
		printf "  Actual:           %s\n" "$actual" >&2
		return 1
	fi
}

assert_exit_code() {
    local expected="$1"
    local actual="$2"
    local test_name="${3:-Exit code test}"

    assert_equal "$expected" "$actual" "$test_name"
}

assert_file_exists() {
    local file="$1"
    local test_name="${2:-File exists test}"

    ((TEST_COUNT++))
    if [[ -f "$file" ]]; then
        ((PASS_COUNT++))
        printf "✓ %s\n" "$test_name"
        return 0
    else
        ((FAIL_COUNT++))
        printf "✗ %s\n" "$test_name" >&2
        printf "  File does not exist: %s\n" "$file" >&2
        return 1
    fi
}

# Source bin/timed for its functions, run each named test in order and print a
# summary. A test_* function that is defined but not named fails the suite, so
# a test cannot be dropped from its runner silently.
run_timed_suite() {
	local title=$1 test_fn declared listed=" ${*:2} "
	shift
	printf 'Running %s\n' "$title"
	printf '================================\n'
	setup_test
	. "$REPO_ROOT/bin/timed" || return 1
	while read -r _ _ declared; do
		if [[ $declared == test_* && $listed != *" $declared "* ]]; then
			((TEST_COUNT++)); ((FAIL_COUNT++))
			printf '✗ %s is defined but not run\n' "$declared" >&2
		fi
	done < <(declare -F)
	for test_fn in "$@"; do "$test_fn"; done
	printf '\n================================\n'
	printf 'Test Summary:\n'
	printf '  Total:  %d\n' "$TEST_COUNT"
	printf '  Passed: %d\n' "$PASS_COUNT"
	printf '  Failed: %d\n' "$FAIL_COUNT"
	cleanup_test
	[[ $FAIL_COUNT -eq 0 ]]
}
