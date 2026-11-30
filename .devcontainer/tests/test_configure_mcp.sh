#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Tests for configure-mcp.sh. The key is always sekret-123 so a test can
# prove it never reaches a file or an agent's argv.
# run_tests finds the test_* functions through `declare -F`, probes and
# stubs are single-quoted so they expand in the child, and assertions
# compare captured output, so a masked exit status is the point.
# shellcheck disable=SC2016,SC2249,SC2292,SC2312,SC2329
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

KAGI_URL="https://mcp.kagi.com/mcp"
JQ_BIN="$(command -v jq)"

# Sets HOME, JMC_WORKSPACE, a stub dir on PATH and CLAUDE_LOG. Agents
# are added with _agent.
_sandbox() {
    local base
    base="$(make_tmp)"
    HOME="${base}/home"
    JMC_WORKSPACE="${base}/ws"
    STUBS="${base}/stub"
    CLAUDE_LOG="${base}/claude.log"
    mkdir -p "${HOME}" "${JMC_WORKSPACE}" "${STUBS}"
    printf 'KAGI_API_KEY=sekret-123\n' >"${JMC_WORKSPACE}/.env"
    ln -s "${JQ_BIN}" "${STUBS}/jq"
    PATH="${STUBS}:/usr/bin:/bin"
    export HOME JMC_WORKSPACE CLAUDE_LOG PATH
    unset KAGI_API_KEY CLAUDE_GET_RC BASH_ENV ENV
}

_agent() {
    case "$1" in
        claude)
            cat >"${STUBS}/claude" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >>"${CLAUDE_LOG}"
[ "$1 $2" = "mcp get" ] && exit "${CLAUDE_GET_RC:-1}"
exit 0
STUB
            chmod +x "${STUBS}/claude"
            ;;
        opencode)
            printf '#!/bin/sh\nexit 0\n' >"${STUBS}/opencode"
            chmod +x "${STUBS}/opencode"
            ;;
        pi) mkdir -p "${HOME}/.pi/agent/npm/node_modules/pi-mcp-adapter" ;;
    esac
}

_run() {
    bash "${SCRIPTS_DIR}/configure-mcp.sh"
}

OC() { echo "${HOME}/.config/opencode/opencode.json"; }
PI() { echo "${HOME}/.agents/mcp.json"; }

test_opencode_entry_uses_env_reference() {
    _sandbox; _agent opencode; _run
    assert_eq 'Bearer {env:KAGI_API_KEY}' "$(jq -r '.mcp.kagi.headers.Authorization' "$(OC)")" "auth reference"
    assert_eq true "$(jq -r '.mcp.kagi.enabled' "$(OC)")" "enabled"
    assert_eq "${KAGI_URL}" "$(jq -r '.mcp.kagi.url' "$(OC)")" "url"
    assert_eq remote "$(jq -r '.mcp.kagi.type' "$(OC)")" "type"
}

test_pi_entry_uses_env_reference() {
    _sandbox; _agent pi; _run
    assert_eq 'Bearer ${KAGI_API_KEY}' "$(jq -r '.mcpServers.kagi.headers.Authorization' "$(PI)")" "auth reference"
    assert_eq "${KAGI_URL}" "$(jq -r '.mcpServers.kagi.url' "$(PI)")" "url"
}

test_claude_add_json_uses_env_reference() {
    _sandbox; _agent claude; _run
    assert_contains "$(cat "${CLAUDE_LOG}")" "mcp add-json --scope user kagi" "add-json call"
    assert_contains "$(cat "${CLAUDE_LOG}")" 'Bearer ${KAGI_API_KEY}' "literal reference"
}

test_secret_never_written() {
    _sandbox; _agent claude; _agent opencode; _agent pi; _run
    if grep -r sekret-123 "${HOME}" >/dev/null; then fail "key written under HOME"; fi
    if grep sekret-123 "${CLAUDE_LOG}" >/dev/null; then fail "key passed to claude"; fi
}

test_config_files_are_mode_600() {
    _sandbox; _agent claude; _agent opencode; _agent pi; _run
    assert_file_mode "$(OC)" 600 "opencode.json"
    assert_file_mode "$(PI)" 600 "mcp.json"
}

test_existing_entry_is_preserved() {
    _sandbox; _agent opencode
    mkdir -p "${HOME}/.config/opencode"
    printf '{"theme":"x","mcp":{"kagi":{"url":"https://custom"}}}\n' >"$(OC)"
    _run
    assert_eq "https://custom" "$(jq -r '.mcp.kagi.url' "$(OC)")" "user url kept"
    assert_eq x "$(jq -r '.theme' "$(OC)")" "other keys kept"
}

test_other_keys_kept_when_adding() {
    _sandbox; _agent opencode
    mkdir -p "${HOME}/.config/opencode"
    printf '{"theme":"x"}\n' >"$(OC)"
    _run
    assert_eq x "$(jq -r '.theme' "$(OC)")" "theme kept"
    assert_eq "${KAGI_URL}" "$(jq -r '.mcp.kagi.url' "$(OC)")" "kagi added"
}

test_claude_skipped_when_present() {
    _sandbox; _agent claude
    CLAUDE_GET_RC=0 _run
    assert_not_contains "$(cat "${CLAUDE_LOG}")" "add-json" "no add-json"
}

test_no_env_file_is_noop() {
    _sandbox; _agent opencode; _agent pi
    rm "${JMC_WORKSPACE}/.env"
    local rc
    _run; rc=$?
    assert_eq 0 "${rc}" "exit code"
    if [ -e "$(OC)" ] || [ -e "$(PI)" ]; then fail "config written without a key"; fi
}

test_empty_key_is_noop() {
    _sandbox; _agent opencode; _agent pi
    printf 'KAGI_API_KEY=\n' >"${JMC_WORKSPACE}/.env"
    local rc
    _run; rc=$?
    assert_eq 0 "${rc}" "exit code"
    if [ -e "$(OC)" ] || [ -e "$(PI)" ]; then fail "config written without a key"; fi
}

test_absent_agents_untouched() {
    _sandbox
    local rc
    _run; rc=$?
    assert_eq 0 "${rc}" "exit code"
    if [ -e "$(OC)" ] || [ -e "$(PI)" ]; then fail "config written for absent agent"; fi
}

run_tests
finish
