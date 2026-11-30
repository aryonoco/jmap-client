#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Runs on the host as initializeCommand, before the container exists.
# Host startup must work with macOS's Bash 3.2: no associative arrays,
# no mapfile, no ${var,,}.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "${root}"

# The ~/.ssh bind source must exist before Docker can start the container.
if [[ ! -d "${HOME}/.ssh" ]]; then
    mkdir -m 700 "${HOME}/.ssh"
fi

# --- Filtered host git config -------------------------------------------
# The image includes this file from its system config. Only global-scope
# settings come across, minus host paths and host commands that would be
# missing in the container and break commits.
readonly OUT=.devcontainer/host.gitconfig

listing="$(mktemp)"
staged="$(mktemp "${OUT}.XXXXXX")"
trap 'rm -f "${listing}" "${staged}"' EXIT

# Run from the repo so the host's includeIf gitdir: rules select this
# repo's identity. Included entries are reported under the scope of the
# file that includes them, so they arrive here as plain global user.*.
# -z gives a scope record, then a key<newline>value record; a key with
# no value is a boolean true.
if command -v git >/dev/null 2>&1; then
    git config --list --show-scope --includes -z >"${listing}" || true
fi
while IFS= read -r -d '' scope && IFS= read -r -d '' entry; do
    [[ "${scope}" == global ]] || continue
    key="${entry%%$'\n'*}"
    value=true
    if [[ "${entry}" == *$'\n'* ]]; then
        value="${entry#*$'\n'}"
    fi
    case "${key}" in
        # Already resolved into the entries that follow them.
        include.* | includeif.*) continue ;;
        # Host executables and helpers may be absent in the container.
        credential.* | filter.* | gpg.* | pager.* | *.gpgsign) continue ;;
        *.program | *.cmd | *.path | *.driver | *.textconv) continue ;;
        core.pager | core.editor | core.askpass | core.sshcommand | core.gitproxy | core.fsmonitor) continue ;;
        sequence.editor | diff.external | interactive.difffilter | web.browser) continue ;;
        # Host paths that do not exist inside the container.
        core.hookspath | core.excludesfile | core.attributesfile | commit.template) continue ;;
        init.templatedir | mailmap.file | safe.directory | http.*ssl*) continue ;;
        *) ;;
    esac
    git config --file "${staged}" --add "${key}" "${value}"
done <"${listing}"

chmod 644 "${staged}"
mv -f "${staged}" "${OUT}"

# --- Nim version for the image build ------------------------------------
# Compose reads .devcontainer/.env for build args. mise may not be on the
# host, so read the registry in mise.toml directly.
nim_version="$(sed -n 's/^NIM_VERSION = "\(.*\)"$/\1/p' mise.toml)"
if [[ -z "${nim_version}" ]]; then
    echo "initialize.sh: NIM_VERSION not found in mise.toml" >&2
    exit 1
fi
printf 'NIM_VERSION=%s\n' "${nim_version}" >.devcontainer/.env
