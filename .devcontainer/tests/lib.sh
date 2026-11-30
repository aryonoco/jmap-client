# shellcheck shell=bash
# Plain [ ] tests and unchecked substitutions keep the helpers readable;
# a failing probe shows up as a failed assertion, not an exit status.
# shellcheck disable=SC2292,SC2312
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Assertion helpers for the devcontainer script tests. Plain bash rather
# than bats so the tests run anywhere the scripts do, including macOS's
# Bash 3.2 for the host-side initialize.sh.

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${TESTS_DIR}/../.." && pwd)"
SCRIPTS_DIR="${REPO_ROOT}/.devcontainer/scripts"
export TESTS_DIR REPO_ROOT SCRIPTS_DIR

# Tests swap HOME for a sandbox. Pin mise's directories to the real ones
# first, so mise shims on PATH (jq, python3 on a host) still find their
# config, installs and trust store.
export MISE_CONFIG_DIR="${MISE_CONFIG_DIR:-${HOME}/.config/mise}"
export MISE_DATA_DIR="${MISE_DATA_DIR:-${HOME}/.local/share/mise}"
export MISE_STATE_DIR="${MISE_STATE_DIR:-${HOME}/.local/state/mise}"
export MISE_CACHE_DIR="${MISE_CACHE_DIR:-${HOME}/.cache/mise}"

_current_test=""

# A failed assertion records failure in a marker file rather than a
# variable, because each test runs in a subshell whose variables die
# with it.
_fail_marker="$(mktemp "${TMPDIR:-/tmp}/devc-test-status.XXXXXX")"

_cleanup() {
    local d
    if [ -f "${_fail_marker}.dirs" ]; then
        while IFS= read -r d; do rm -rf "${d}"; done <"${_fail_marker}.dirs"
    fi
    rm -f "${_fail_marker}" "${_fail_marker}.dirs"
}
trap _cleanup EXIT

fail() {
    printf 'FAIL: %s: %s\n' "${_current_test}" "$1"
    echo 1 >"${_fail_marker}"
}

assert_eq() {
    if [ "$1" != "$2" ]; then
        fail "$3 (expected [$1], got [$2])"
    fi
}

assert_contains() {
    case "$1" in
        *"$2"*) ;;
        *) fail "$3 (no [$2] in output: [$1])" ;;
    esac
}

assert_not_contains() {
    case "$1" in
        *"$2"*) fail "$3 (unexpected [$2] in output)" ;;
        *) ;;
    esac
}

# GNU stat takes -c, BSD stat takes -f; try GNU first because the
# container is the common case.
_file_mode() {
    stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1" 2>/dev/null
}

assert_file_mode() {
    local mode
    mode="$(_file_mode "$1")"
    assert_eq "$2" "${mode}" "$3"
}

# Echoes a fresh directory. Recorded in a file, not a variable, so
# directories made inside a test's subshell are still removed on exit.
make_tmp() {
    local d
    d="$(mktemp -d "${TMPDIR:-/tmp}/devc-test.XXXXXX")"
    d="$(cd "${d}" && pwd -P)"
    echo "${d}" >>"${_fail_marker}.dirs"
    echo "${d}"
}

run_tests() {
    local t
    for t in $(declare -F | awk '{print $3}' | grep '^test_'); do
        _current_test="${t}"
        ( set -u; "${t}" )
    done
}

finish() {
    if [ -s "${_fail_marker}" ]; then exit 1; fi
    exit 0
}
