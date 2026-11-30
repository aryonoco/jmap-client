#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Adds the Kagi MCP server to each installed agent when the repo .env
# holds a key. An existing entry is left alone, so user edits survive
# restarts. Configs store only a reference to KAGI_API_KEY, which
# shell-env.sh exports from .env; the key itself is never written.
set -euo pipefail

workspace="${JMC_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
readonly ENV_FILE="${workspace}/.env"
readonly URL=https://mcp.kagi.com/mcp

[[ -f "${ENV_FILE}" ]] || exit 0
# Lifecycle hooks start no login shell, so read the key from .env rather
# than inheriting it, and only to learn whether it is set.
key="$(
    set -a
    # shellcheck source=/dev/null
    . "${ENV_FILE}" >/dev/null 2>&1
    printf '%s' "${KAGI_API_KEY:-}"
)"
[[ -n "${key}" ]] || exit 0
unset key

# Literal references, expanded by each agent at connect time.
# shellcheck disable=SC2016
readonly CLAUDE_AUTH='Bearer ${KAGI_API_KEY}'
readonly OPENCODE_AUTH='Bearer {env:KAGI_API_KEY}'
# shellcheck disable=SC2016
readonly PI_AUTH='Bearer ${KAGI_API_KEY}'

entry_json() {
    local type="$1" auth="$2" extra="$3"
    JMC_TYPE="${type}" JMC_URL="${URL}" JMC_AUTH="${auth}" jq -nc \
        "{type: env.JMC_TYPE, url: env.JMC_URL, headers: {Authorization: env.JMC_AUTH}} ${extra}"
}

# Agent configs can hold other credentials, so the files are owner-only.
add_server() {
    local file="$1" path="$2" entry="$3" merged
    if [[ ! -f "${file}" ]]; then
        mkdir -p "${file%/*}"
        printf '{}\n' >"${file}"
    fi
    if jq -e "${path} // empty" "${file}" >/dev/null; then
        return 0
    fi
    merged="$(mktemp)"
    JMC_ENTRY="${entry}" jq "${path} = (env.JMC_ENTRY | fromjson)" "${file}" >"${merged}"
    install -m 600 "${merged}" "${file}"
    rm -f "${merged}"
}

# Claude's own CLI can fail for reasons outside this script (auth,
# config migrations); that must not stop the other agents' config.
if command -v claude >/dev/null 2>&1 && ! claude mcp get kagi >/dev/null 2>&1; then
    entry="$(entry_json http "${CLAUDE_AUTH}" "")"
    claude mcp add-json --scope user kagi "${entry}" >/dev/null ||
        echo "configure-mcp.sh: claude mcp add-json failed" >&2
fi

if command -v opencode >/dev/null 2>&1; then
    entry="$(entry_json remote "${OPENCODE_AUTH}" "+ {enabled: true}")"
    add_server "${HOME}/.config/opencode/opencode.json" '.mcp.kagi' "${entry}"
fi

if [[ -d "${HOME}/.pi/agent/npm/node_modules/pi-mcp-adapter" ]]; then
    entry="$(entry_json http "${PI_AUTH}" "")"
    add_server "${HOME}/.agents/mcp.json" '.mcpServers.kagi' "${entry}"
fi
