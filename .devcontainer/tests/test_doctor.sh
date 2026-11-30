#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Tests for doctor.sh, run against a PATH holding nothing but stubs.
# run_tests finds the test_* functions through `declare -F`, probes and
# stubs are single-quoted so they expand in the child, and assertions
# compare captured output, so a masked exit status is the point.
# shellcheck disable=SC2016,SC2249,SC2292,SC2312,SC2329
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

REQUIRED="nim nimble nph nimlangserver nimalyzer testament just reuse
clang-format gcc rg fd bat delta jq yq sg shellcheck shfmt watchexec docker
gh sd python3 eza dust hyperfine tokei bwrap socat"
OPTIONAL="claude opencode bun pi"

# Sets STUBS to a directory holding a stub per tool. docker, gh and
# ssh-add take per-subcommand exit codes from the environment.
_stubs() {
    local t
    STUBS="$(make_tmp)"
    for t in ${REQUIRED} ${OPTIONAL}; do
        printf '#!/bin/sh\nexit ${STUB_RC:-0}\n' >"${STUBS}/${t}"
    done
    cat >"${STUBS}/docker" <<'STUB'
#!/bin/sh
case "$1" in
    compose) exit ${STUB_DOCKER_COMPOSE_RC:-0} ;;
    info) exit ${STUB_DOCKER_INFO_RC:-0} ;;
esac
exit 0
STUB
    cat >"${STUBS}/gh" <<'STUB'
#!/bin/sh
[ "$1" = auth ] && exit ${STUB_GH_AUTH_RC:-0}
exit 0
STUB
    printf '#!/bin/sh\nexit ${STUB_SSH_ADD_RC:-0}\n' >"${STUBS}/ssh-add"
    chmod +x "${STUBS}"/*
    export KAGI_API_KEY=k JMC_WORKSPACE="${STUBS}"
}

_doctor() {
    PATH="${STUBS}" /bin/bash "${SCRIPTS_DIR}/doctor.sh" "$@" 2>&1
}

test_all_present_passes() {
    _stubs
    local out rc
    out="$(_doctor)"; rc=$?
    assert_eq 0 "${rc}" "exit code"
    assert_contains "${out}" "doctor: OK" "OK line"
}

test_missing_required_fails() {
    _stubs
    rm "${STUBS}/nph"
    local out rc
    out="$(_doctor)"; rc=$?
    assert_eq 1 "${rc}" "exit code"
    assert_contains "${out}" "MISSING (required): nph" "names nph"
    assert_contains "${out}" "1 required tool(s) missing" "summary"
}

test_missing_optional_warns_only() {
    _stubs
    rm "${STUBS}/pi" "${STUBS}/opencode"
    local out rc
    out="$(_doctor)"; rc=$?
    assert_eq 0 "${rc}" "exit code"
    assert_contains "${out}" "WARN (optional): pi not installed" "warns about pi"
    assert_contains "${out}" "WARN (optional): opencode not installed" "warns about opencode"
}

test_compose_checked() {
    _stubs
    local out rc
    out="$(STUB_DOCKER_COMPOSE_RC=1 _doctor)"; rc=$?
    assert_eq 1 "${rc}" "exit code"
    assert_contains "${out}" "MISSING (required): docker compose" "names compose"
}

test_status_lines_never_fail() {
    _stubs
    local out rc
    out="$(STUB_GH_AUTH_RC=1 STUB_DOCKER_INFO_RC=1 STUB_SSH_ADD_RC=2 _doctor)"; rc=$?
    assert_eq 0 "${rc}" "exit code"
    assert_contains "${out}" "gh: not authenticated" "gh status"
    assert_contains "${out}" "ssh agent: none" "ssh status"
    assert_contains "${out}" "docker: daemon unreachable" "docker status"
}

test_missing_kagi_key_warns_only() {
    _stubs
    unset KAGI_API_KEY
    local out rc
    out="$(_doctor)"; rc=$?
    assert_eq 0 "${rc}" "exit code"
    assert_contains "${out}" "KAGI_API_KEY not set" "kagi status"
}

test_kagi_key_value_never_printed() {
    _stubs
    export KAGI_API_KEY=sekret-123
    assert_not_contains "$(_doctor)" "sekret-123" "key value hidden"
}

test_versions_only_never_fails() {
    _stubs
    rm "${STUBS}/nph"
    local out rc
    out="$(_doctor --versions-only)"; rc=$?
    assert_eq 0 "${rc}" "exit code"
    assert_not_contains "${out}" "MISSING" "no checks"
    assert_contains "${out}" "jmap-client Development Environment:" "banner"
}

run_tests
finish
