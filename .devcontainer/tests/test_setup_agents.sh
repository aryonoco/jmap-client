#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Tests for setup-agents.sh, the guard that keeps agent installs and MCP
# config inside the devcontainer.
# run_tests finds the test_* functions through `declare -F`, probes and
# stubs are single-quoted so they expand in the child, and assertions
# compare captured output, so a masked exit status is the point.
# shellcheck disable=SC2016,SC2249,SC2292,SC2312,SC2329
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

# Sets D to a copy of setup-agents.sh beside stub installers that log
# their names to MARKER.
_sandbox() {
    D="$(make_tmp)"
    MARKER="${D}/marker"
    export MARKER
    cp "${SCRIPTS_DIR}/setup-agents.sh" "${D}/" 2>/dev/null
    local s
    for s in install-agents.sh configure-mcp.sh; do
        printf '#!/usr/bin/env bash\necho %s >>"${MARKER}"\nexit ${%s:-0}\n' "${s}" "STUB_RC_${s%%[-.]*}" >"${D}/${s}"
    done
    unset JMC_DEVCONTAINER
}

test_agents_skipped_outside_devcontainer() {
    _sandbox
    local out rc
    out="$(bash "${D}/setup-agents.sh" 2>&1)"; rc=$?
    assert_eq 0 "${rc}" "exit code"
    if [ -e "${MARKER}" ]; then fail "an installer ran outside the devcontainer"; fi
    assert_contains "${out}" "skipping agent install" "skip note"
}

test_agents_run_inside_devcontainer() {
    _sandbox
    JMC_DEVCONTAINER=1 bash "${D}/setup-agents.sh" >/dev/null 2>&1
    assert_eq "install-agents.sh
configure-mcp.sh" "$(cat "${MARKER}" 2>/dev/null)" "both ran, in order"
}

test_agent_failure_is_not_fatal() {
    _sandbox
    local out rc
    out="$(JMC_DEVCONTAINER=1 STUB_RC_install=1 bash "${D}/setup-agents.sh" 2>&1)"; rc=$?
    assert_eq 0 "${rc}" "exit code"
    assert_contains "${out}" "WARN: install-agents.sh failed" "warning"
    assert_contains "$(cat "${MARKER}")" "configure-mcp.sh" "configure still ran"
}

test_missing_script_warns() {
    _sandbox
    rm "${D}/configure-mcp.sh"
    local out rc
    out="$(JMC_DEVCONTAINER=1 bash "${D}/setup-agents.sh" 2>&1)"; rc=$?
    assert_eq 0 "${rc}" "exit code"
    assert_contains "${out}" "WARN: configure-mcp.sh failed" "warning"
}

run_tests
finish
