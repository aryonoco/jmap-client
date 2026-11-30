# shellcheck shell=sh
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Sourced from ~/.zshenv, ~/.profile and ~/.bashrc, so every shell gets
# the same environment, interactive or not: Debian's /etc/profile resets
# PATH for login shells, and VS Code tasks and `bash -lc` never read
# .zshrc. POSIX sh because both bash and zsh source it; it must never
# exit, enable errexit, or leave helpers behind.

_jmc_path_prepend() {
    case ":${PATH}:" in
        *":$1:"*) ;;
        *) PATH="$1:${PATH}" ;;
    esac
}
# Prepended in reverse so the resulting PATH reads in this order.
_jmc_path_prepend "${HOME}/.local/bin"
_jmc_path_prepend "${HOME}/.bun/bin"
_jmc_path_prepend "${HOME}/.opencode/bin"
_jmc_path_prepend "${HOME}/.nimble/bin"
_jmc_path_prepend "${HOME}/nim/bin"
_jmc_path_prepend "${HOME}/.local/share/mise/shims"
export PATH
unset -f _jmc_path_prepend

# Prefer the forwarded host agent, but only when it answers: a macOS
# agent socket often cannot cross the OrbStack VM boundary, and a dead
# socket in SSH_AUTH_SOCK stops ssh falling back to the keys in ~/.ssh.
# ssh-add -l exits 1 for an agent with no keys (still usable) and 2 for
# one it cannot reach.
if [ -z "${SSH_AUTH_SOCK:-}" ]; then
    _jmc_sock="${JMC_SSH_AGENT_SOCK:-/ssh-agent}"
    if [ -S "${_jmc_sock}" ]; then
        SSH_AUTH_SOCK="${_jmc_sock}" ssh-add -l >/dev/null 2>&1
        case $? in
            0 | 1) SSH_AUTH_SOCK="${_jmc_sock}" && export SSH_AUTH_SOCK ;;
            *) ;;
        esac
    fi
    unset _jmc_sock
fi

if [ -n "${JMC_WORKSPACE:-}" ]; then
    # Secrets for MCP servers live in the gitignored repo .env; agent
    # configs hold only references to these variables.
    if [ -f "${JMC_WORKSPACE}/.env" ]; then
        # shellcheck source=/dev/null
        case $- in
            *a*) . "${JMC_WORKSPACE}/.env" ;;
            *) set -a; . "${JMC_WORKSPACE}/.env"; set +a ;;
        esac
    fi
    # Pi runs `env node` from whatever directory it is in, where mise.toml
    # is not in scope, so pin mise's node globally to the repo's choice.
    if [ -f "${JMC_WORKSPACE}/mise.toml" ]; then
        _jmc_node="$(sed -n 's/^node = "\(.*\)"$/\1/p' "${JMC_WORKSPACE}/mise.toml")"
        if [ -n "${_jmc_node}" ]; then
            MISE_NODE_VERSION="${_jmc_node}" && export MISE_NODE_VERSION
        fi
        unset _jmc_node
    fi
fi
