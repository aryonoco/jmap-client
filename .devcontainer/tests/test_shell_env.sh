#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Tests for shell-env.sh, which both bash and zsh source. Every probe
# runs under bash and, where installed, zsh.
# run_tests finds the test_* functions through `declare -F`, probes and
# stubs are single-quoted so they expand in the child, and assertions
# compare captured output, so a masked exit status is the point.
# shellcheck disable=SC2016,SC2249,SC2292,SC2312,SC2329
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

SHELL_ENV="${REPO_ROOT}/.devcontainer/config/shell-env.sh"
SHELLS="bash"
if command -v zsh >/dev/null 2>&1; then SHELLS="bash zsh"; fi

# Sets HOME, JMC_WORKSPACE, a stub ssh-add on PATH and a socket at
# JMC_SSH_AGENT_SOCK. The stub exits with STUB_SSH_ADD_RC.
_sandbox() {
    local base
    base="$(make_tmp)"
    HOME="${base}/home"
    JMC_WORKSPACE="${base}/ws"
    mkdir -p "${HOME}" "${JMC_WORKSPACE}" "${base}/stub"
    printf '#!/bin/sh\nexit "${STUB_SSH_ADD_RC:-0}"\n' >"${base}/stub/ssh-add"
    chmod +x "${base}/stub/ssh-add"
    JMC_SSH_AGENT_SOCK="${base}/agent.sock"
    # From the sandbox, so a mise python3 shim is not resolving against
    # (possibly untrusted) repo config.
    (cd "${base}" && python3 -c 'import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])' "${JMC_SSH_AGENT_SOCK}")
    PATH="${base}/stub:/usr/bin:/bin"
    export HOME JMC_WORKSPACE JMC_SSH_AGENT_SOCK PATH
    # Keep the host's own startup files out of the probe shells.
    unset BASH_ENV ENV ZDOTDIR
    unset SSH_AUTH_SOCK STUB_SSH_ADD_RC KAGI_API_KEY MISE_NODE_VERSION
}

# Runs a probe after sourcing shell-env.sh in the given shell.
_probe() {
    "$1" -c ". '${SHELL_ENV}'; $2"
}

test_agent_usable_is_selected() {
    _sandbox
    local sh
    for sh in ${SHELLS}; do
        assert_eq "${JMC_SSH_AGENT_SOCK}" "$(STUB_SSH_ADD_RC=0 _probe "${sh}" 'echo "${SSH_AUTH_SOCK:-}"')" "${sh}: agent with keys"
    done
}

test_agent_without_keys_is_selected() {
    _sandbox
    local sh
    for sh in ${SHELLS}; do
        assert_eq "${JMC_SSH_AGENT_SOCK}" "$(STUB_SSH_ADD_RC=1 _probe "${sh}" 'echo "${SSH_AUTH_SOCK:-}"')" "${sh}: agent without keys"
    done
}

test_agent_unreachable_leaves_unset() {
    _sandbox
    local sh
    for sh in ${SHELLS}; do
        assert_eq "" "$(STUB_SSH_ADD_RC=2 _probe "${sh}" 'echo "${SSH_AUTH_SOCK:-}"')" "${sh}: unreachable agent"
    done
}

test_agent_socket_missing_leaves_unset() {
    _sandbox
    rm -f "${JMC_SSH_AGENT_SOCK}"
    local sh
    for sh in ${SHELLS}; do
        assert_eq "" "$(_probe "${sh}" 'echo "${SSH_AUTH_SOCK:-}"')" "${sh}: no socket"
    done
}

test_existing_sock_untouched() {
    _sandbox
    local sh
    for sh in ${SHELLS}; do
        assert_eq "/fwd" "$(SSH_AUTH_SOCK=/fwd _probe "${sh}" 'echo "${SSH_AUTH_SOCK}"')" "${sh}: preset socket kept"
    done
}

test_path_is_idempotent() {
    _sandbox
    local sh out d n
    for sh in ${SHELLS}; do
        out="$("${sh}" -c ". '${SHELL_ENV}'; . '${SHELL_ENV}'; echo \"\${PATH}\"")"
        for d in .local/share/mise/shims nim/bin .nimble/bin .opencode/bin .bun/bin .local/bin; do
            n="$(printf '%s\n' "${out}" | tr ':' '\n' | grep -cx "${HOME}/${d}")"
            assert_eq 1 "${n}" "${sh}: ${d} once on PATH"
        done
    done
}

test_env_file_exported() {
    _sandbox
    printf 'KAGI_API_KEY=k1\n' >"${JMC_WORKSPACE}/.env"
    local sh
    for sh in ${SHELLS}; do
        assert_eq "k1" "$(_probe "${sh}" "sh -c 'echo \$KAGI_API_KEY'")" "${sh}: .env exported"
    done
}

test_missing_env_file_ok() {
    _sandbox
    local sh out rc
    for sh in ${SHELLS}; do
        out="$(_probe "${sh}" 'echo alive')"
        rc=$?
        assert_eq "alive" "${out}" "${sh}: alive"
        assert_eq 0 "${rc}" "${sh}: exit code"
    done
}

test_node_version_exported() {
    _sandbox
    printf '[tools]\nnode = "24"\n' >"${JMC_WORKSPACE}/mise.toml"
    local sh
    for sh in ${SHELLS}; do
        assert_eq "24" "$(_probe "${sh}" 'echo "${MISE_NODE_VERSION:-}"')" "${sh}: node version"
    done
}

test_does_not_enable_errexit() {
    _sandbox
    local sh
    for sh in ${SHELLS}; do
        assert_contains "$(_probe "${sh}" 'false; echo alive')" "alive" "${sh}: no errexit"
    done
}

test_leaves_no_helpers_behind() {
    _sandbox
    local sh
    for sh in ${SHELLS}; do
        assert_eq "" "$(_probe "${sh}" 'set | grep "^_jmc" || true')" "${sh}: no _jmc helpers"
    done
}

test_install_is_idempotent() {
    _sandbox
    local rc="${HOME}/.zshenv"
    bash "${SCRIPTS_DIR}/install-shell-env.sh" "${rc}"
    bash "${SCRIPTS_DIR}/install-shell-env.sh" "${rc}"
    assert_eq 1 "$(grep -c shell-env.sh "${rc}")" "source line once"
    assert_contains "$(cat "${rc}")" "${JMC_WORKSPACE}/.devcontainer/config/shell-env.sh" "uses JMC_WORKSPACE"
}

run_tests
finish
