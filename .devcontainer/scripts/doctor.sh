#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Health check for the dev environment: required tools fail it, optional
# agents and the status lines only report. Uses bash builtins alone
# outside the tools it checks, so it still gives a straight answer when
# PATH is broken and so the tests can run it against stubs.

# The version banner substitutes helpers that print N/A rather than fail.
# shellcheck disable=SC2312
set -uo pipefail

REQUIRED=(nim nimble nph nimlangserver nimalyzer testament just reuse
    clang-format gcc rg fd bat delta jq yq sg shellcheck shfmt watchexec
    docker gh sd python3 eza dust hyperfine tokei bwrap socat)
OPTIONAL=(claude opencode bun pi)

# First line of a command's output, or N/A when it is missing or fails.
first_line() {
    local out
    out="$("$@" 2>/dev/null)" || { echo "N/A"; return; }
    echo "${out%%$'\n'*}"
}

# Line $1 (1-based) of a command's output.
nth_line() {
    local n="$1" out line i=0
    shift
    out="$("$@" 2>/dev/null)" || { echo "N/A"; return; }
    while IFS= read -r line; do
        i=$((i + 1))
        if [[ "${i}" -eq "${n}" ]]; then echo "${line}"; return; fi
    done <<<"${out}"
    echo "N/A"
}

nim_version() {
    local line
    line="$(first_line nim --version)"
    # "Nim Compiler Version 2.2.10 [Linux: arm64]"
    if [[ "${line}" == "Nim Compiler Version "* ]]; then
        line="${line#Nim Compiler Version }"
        line="${line%% *}"
    fi
    echo "${line}"
}

nimalyzer_version() {
    local out line
    out="$(nimble dump nimalyzer 2>/dev/null)" || { echo "N/A"; return; }
    while IFS= read -r line; do
        if [[ "${line}" == version:* ]]; then
            line="${line#version:}"
            line="${line//\"/}"
            echo "${line// /}"
            return
        fi
    done <<<"${out}"
    echo "N/A"
}

banner() {
    echo "jmap-client Development Environment:"
    echo "======================================"
    echo "  Nim:           $(nim_version)"
    echo "  Nimble:        $(first_line nimble --version)"
    echo "  nph:           $(first_line nph --version)"
    echo "  nimlangserver: $(first_line nimlangserver --version)"
    echo "  nimalyzer:     $(nimalyzer_version)"
    echo "  just:          $(first_line just --version)"
    echo "  reuse:         $(first_line reuse --version)"
    echo ""
    echo "CLI utilities:"
    echo "  ripgrep:       $(first_line rg --version)"
    echo "  shellcheck:    $(nth_line 2 shellcheck --version)"
    echo "  Python:        $(first_line python3 --version)"
    echo "  delta:         $(first_line delta --version)"
    echo "  GitHub CLI:    $(first_line gh --version)"
    echo "  Docker:        $(first_line docker --version)"
    echo "  Compose:       $(first_line docker compose version)"
    echo ""
    echo "Agents:"
    echo "  Claude Code:   $(first_line claude --version)"
    echo "  OpenCode:      $(first_line opencode --version)"
    echo "  Pi:            $(first_line pi --version)"
}

if [[ "${1:-}" == "--versions-only" ]]; then
    banner
    exit 0
fi

missing=0
for tool in "${REQUIRED[@]}"; do
    if ! command -v "${tool}" >/dev/null 2>&1; then
        echo "MISSING (required): ${tool}"
        missing=$((missing + 1))
    fi
done
if command -v docker >/dev/null 2>&1 && ! docker compose version >/dev/null 2>&1; then
    echo "MISSING (required): docker compose"
    missing=$((missing + 1))
fi
for tool in "${OPTIONAL[@]}"; do
    if ! command -v "${tool}" >/dev/null 2>&1; then
        echo "WARN (optional): ${tool} not installed"
    fi
done

echo ""
banner
echo ""

if gh auth status >/dev/null 2>&1; then
    echo "gh: authenticated"
else
    echo "gh: not authenticated (run 'gh auth login')"
fi

# Listing keys rather than signing with one, so an agent that asks for
# approval per use never prompts.
keys="$(ssh-add -l 2>/dev/null)"
case $? in
    0)
        n=0
        while IFS= read -r line; do [[ -n "${line}" ]] && n=$((n + 1)); done <<<"${keys}"
        echo "ssh agent: ${n} keys"
        ;;
    1) echo "ssh agent: 0 keys" ;;
    *) echo "ssh agent: none (using ~/.ssh)" ;;
esac

kagi_set=0
if [[ -n "${KAGI_API_KEY:-}" ]]; then
    kagi_set=1
elif [[ -f "${JMC_WORKSPACE:-.}/.env" ]]; then
    while IFS= read -r line; do
        if [[ "${line}" == KAGI_API_KEY=?* ]]; then kagi_set=1; fi
    done <"${JMC_WORKSPACE:-.}/.env"
fi
if [[ "${kagi_set}" -eq 1 ]]; then
    echo "kagi: KAGI_API_KEY set"
else
    echo "kagi: KAGI_API_KEY not set (see .env.example)"
fi

if docker info >/dev/null 2>&1; then
    echo "docker: daemon reachable"
else
    echo "docker: daemon unreachable"
fi

echo ""
if [[ "${missing}" -eq 0 ]]; then
    echo "doctor: OK"
    exit 0
fi
echo "doctor: ${missing} required tool(s) missing"
exit 1
