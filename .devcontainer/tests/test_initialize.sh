#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>
#
# Tests for initialize.sh. Run them with /bin/bash on macOS too: that is
# the Bash 3.2 the real initializeCommand gets.
# run_tests finds the test_* functions through `declare -F`, probes and
# stubs are single-quoted so they expand in the child, and assertions
# compare captured output, so a masked exit status is the point.
# shellcheck disable=SC2016,SC2249,SC2292,SC2312,SC2329
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

# Builds a sandbox: a private HOME, no system config, and a git repo R
# holding a copy of the script and a mise.toml. Sets HOME and R.
_sandbox() {
    local base
    base="$(make_tmp)"
    HOME="${base}/home"
    R="${base}/repo"
    mkdir -p "${HOME}/.ssh" "${R}/.devcontainer/scripts"
    # The sandbox mise.toml would otherwise trip host mise shims.
    export HOME GIT_CONFIG_NOSYSTEM=1 MISE_TRUSTED_CONFIG_PATHS="${R}"
    unset GIT_CONFIG_GLOBAL XDG_CONFIG_HOME
    git init -q "${R}"
    cp "${SCRIPTS_DIR}/initialize.sh" "${R}/.devcontainer/scripts/" 2>/dev/null
    printf '[env]\nNIM_VERSION = "2.2.10"\n' >"${R}/mise.toml"
}

_run() {
    (cd / && bash "${R}/.devcontainer/scripts/initialize.sh")
}

_get() {
    git config --file "${R}/.devcontainer/host.gitconfig" --get "$1"
}

test_filters_host_only_keys() {
    _sandbox
    cat >"${HOME}/.gitconfig" <<'CFG'
[user]
    name = Host
[alias]
    co = checkout
[credential]
    helper = osxkeychain
[core]
    pager = delta
    hooksPath = /x
    sshCommand = ssh -i k
[gpg]
    format = ssh
[commit]
    gpgsign = true
[safe]
    directory = *
CFG
    _run
    assert_eq "Host" "$(_get user.name)" "user.name kept"
    assert_eq "checkout" "$(_get alias.co)" "alias.co kept"
    local k
    for k in credential.helper core.pager gpg.format commit.gpgsign \
             core.hookspath safe.directory core.sshcommand; do
        if _get "${k}" >/dev/null; then fail "${k} should be dropped"; fi
    done
}

test_resolves_includeif_identity() {
    _sandbox
    printf '[user]\n    email = work@example.com\n' >"${HOME}/work.inc"
    printf '[includeIf "gitdir:%s/"]\n    path = %s/work.inc\n' "${R}" "${HOME}" >"${HOME}/.gitconfig"
    _run
    assert_eq "work@example.com" "$(_get user.email)" "includeIf identity resolved"
    assert_not_contains "$(cat "${R}/.devcontainer/host.gitconfig")" "includeIf" "no includeIf section"
    assert_eq "" "$(git config --file "${R}/.devcontainer/host.gitconfig" --get-regexp '^include' || true)" "no include keys"
}

test_preserves_value_with_spaces_and_equals() {
    _sandbox
    printf '[alias]\n    lg = log --format=%%h %%s\n' >"${HOME}/.gitconfig"
    _run
    assert_eq "log --format=%h %s" "$(_get alias.lg)" "value preserved"
}

test_boolean_key_without_value() {
    _sandbox
    printf '[pull]\n    rebase\n' >"${HOME}/.gitconfig"
    _run
    assert_eq "true" "$(_get pull.rebase)" "bare key is true"
}

test_writes_nim_version_env() {
    _sandbox
    printf '[env]\nNIM_VERSION = "9.9.9"\n' >"${R}/mise.toml"
    : >"${HOME}/.gitconfig"
    _run
    assert_eq "NIM_VERSION=9.9.9" "$(cat "${R}/.devcontainer/.env")" ".env content"
}

test_fails_without_nim_version() {
    _sandbox
    printf '[env]\nOTHER = "1"\n' >"${R}/mise.toml"
    : >"${HOME}/.gitconfig"
    local err rc
    err="$(_run 2>&1 >/dev/null)"
    rc=$?
    if [ "${rc}" -eq 0 ]; then fail "exit code should be non-zero"; fi
    assert_contains "${err}" "NIM_VERSION not found" "stderr names the problem"
}

test_creates_missing_ssh_dir() {
    _sandbox
    rmdir "${HOME}/.ssh"
    : >"${HOME}/.gitconfig"
    _run
    if [ ! -d "${HOME}/.ssh" ]; then fail "HOME/.ssh not created"; fi
    assert_file_mode "${HOME}/.ssh" 700 "HOME/.ssh mode"
}

test_rerun_is_stable() {
    _sandbox
    printf '[user]\n    name = Host\n[alias]\n    co = checkout\n' >"${HOME}/.gitconfig"
    _run
    cp "${R}/.devcontainer/host.gitconfig" "${R}/first"
    _run
    if ! cmp -s "${R}/first" "${R}/.devcontainer/host.gitconfig"; then
        fail "host.gitconfig changed between runs"
    fi
    assert_file_mode "${R}/.devcontainer/host.gitconfig" 644 "host.gitconfig mode"
}

run_tests
finish
