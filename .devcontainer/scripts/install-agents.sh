#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Installs the coding agents with their own self-updating installers;
# versions float by design. Every install lands on a volume, so each
# step is skipped once it has run, and nothing here is required for
# `just ci`: a failure is reported, never fatal.
set -uo pipefail

# Pi and pi-mcp-adapter run on node, which mise resolves from the
# workspace's mise.toml.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${JMC_WORKSPACE:-${here}/../..}" || exit 0

failed=()

if ! command -v claude >/dev/null 2>&1; then
    echo "Installing Claude Code..."
    curl -fsSL https://claude.ai/install.sh | bash || failed+=("Claude Code")
fi

if ! command -v opencode >/dev/null 2>&1; then
    echo "Installing OpenCode..."
    curl -fsSL https://opencode.ai/install | bash || failed+=("OpenCode")
fi

if ! command -v bun >/dev/null 2>&1; then
    echo "Installing bun..."
    curl -fsSL https://bun.sh/install | bash || failed+=("bun")
fi
# The installers above extend PATH only through rc files, which this
# shell has already read.
PATH="${HOME}/.local/bin:${HOME}/.opencode/bin:${HOME}/.bun/bin:${PATH}"

if ! command -v pi >/dev/null 2>&1; then
    echo "Installing Pi..."
    bun add --global @earendil-works/pi-coding-agent || failed+=("Pi")
fi

if [[ ! -d "${HOME}/.pi/agent/npm/node_modules/pi-mcp-adapter" ]]; then
    echo "Installing pi-mcp-adapter..."
    pi install npm:pi-mcp-adapter || failed+=("pi-mcp-adapter")
fi

# Pi and Claude share global instructions through this symlink.
pi_instructions="${HOME}/.pi/agent/AGENTS.md"
if [[ ! -e "${pi_instructions}" && ! -L "${pi_instructions}" ]]; then
    mkdir -p "${HOME}/.pi/agent"
    ln -s "${CLAUDE_CONFIG_DIR:-${HOME}/.claude}/CLAUDE.md" "${pi_instructions}"
fi

if ((${#failed[@]} > 0)); then
    echo "WARNING: not installed: ${failed[*]}. Rerun .devcontainer/scripts/install-agents.sh." >&2
fi
exit 0
