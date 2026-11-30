#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Adds the shell-env.sh source line to the rc file given as $1. Safe to
# rerun: post-create runs on every rebuild against a home directory
# that may already carry the line.
set -euo pipefail

rc="${1:?usage: install-shell-env.sh <rcfile>}"
workspace="${JMC_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
env_file="${workspace}/.devcontainer/config/shell-env.sh"
line="[ -f \"${env_file}\" ] && . \"${env_file}\""

touch "${rc}"
if ! grep -qxF "${line}" "${rc}"; then
    printf '%s\n' "${line}" >>"${rc}"
fi
