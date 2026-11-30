#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# The agent half of `just setup`. It runs only inside the devcontainer,
# so `just setup` on the host never touches the host's own agent
# installs or their config. Agents are optional: a failure warns and
# bootstrap carries on.
set -uo pipefail

if [[ "${JMC_DEVCONTAINER:-}" != "1" ]]; then
    echo "setup: skipping agent install and MCP config (not inside the jmap-client devcontainer)"
    exit 0
fi

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for script in install-agents.sh configure-mcp.sh; do
    if [[ ! -f "${here}/${script}" ]] || ! bash "${here}/${script}"; then
        echo "WARN: ${script} failed"
    fi
done
exit 0
