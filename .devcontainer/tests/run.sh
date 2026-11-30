#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Runs every test_*.sh beside this file in its own bash process, so one
# file's fixtures and traps cannot reach another.
set -uo pipefail

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
status=0
for f in "${dir}"/test_*.sh; do
    [[ -e "${f}" ]] || continue
    name="$(basename "${f}")"
    if bash "${f}"; then
        echo "PASS ${name}"
    else
        echo "FAIL ${name}"
        status=1
    fi
done
exit "${status}"
