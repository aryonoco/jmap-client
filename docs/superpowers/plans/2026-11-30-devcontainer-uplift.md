# Devcontainer and Tooling Uplift Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Bring jmap-client's devcontainer and local tooling up to the
practices in the owner's other repositories. That means removing Entire, git
hooks and spellchecking; moving Linux artefacts onto volumes; making host
integration robust; keeping a single version registry; making bootstrap thin
and adding a doctor; and installing Claude Code, OpenCode and Pi with Kagi MCP.

**Architecture:** The existing `.devcontainer/` (a compose `dev` service with
docker-outside-of-docker and mise) is upgraded in place, on a branch, one
self-contained commit per task. New behaviour lives in small bash scripts
under `.devcontainer/scripts/`, each covered by plain-bash tests under
`.devcontainer/tests/` and run by a new `just test-devcontainer` recipe.
Lifecycle hooks become thin wrappers over `just setup` and `just doctor`.

**Tech Stack:** devcontainer spec (JSONC), Docker Compose v2, Debian trixie
base image, mise, just, bash (macOS Bash 3.2 on the host side), jq, git.

**Spec:** `docs/superpowers/specs/2026-11-30-devcontainer-uplift-design.md`.
It is gitignored by repo convention and lives only in the main checkout, so
read it from there.

## Global Constraints

- **Scope:** do not touch `.github/`. CI/CD is out of scope, even where a
  comment says "keep in sync with ci.yml".
- **Out of scope:** no container hardening (cap_drop, no-new-privileges,
  firewall) and no documentation about it.
- **Unchanged pins:** the base image stays `mcr.microsoft.com/devcontainers/base:2-trixie`
  by tag; `upgradePackages: true` and github-cli `version: latest` stay. Do not
  add a devcontainer-lock checker.
- **No git hooks of any kind:** no prek, no `.githooks`, no `core.hooksPath`.
- **Skills stay put:** the six project skills stay in `.claude/skills/`. Do not
  move them, and do not add `.agents/skills`.
- **Shell stays:** zsh + antidote + p10k stay as they are.
- **Volumes:** every new named volume is called `jmc-<purpose>-${devcontainerId}`.
  Its mount point is pre-created and chowned to `vscode` in the Dockerfile,
  unless it is inside the workspace, in which case `on-create.sh` chowns it.
- **No hard-coded paths:** scripts must not contain `/workspaces/jmap-client`.
  Use `${JMC_WORKSPACE}` (a new containerEnv set to `${containerWorkspaceFolder}`)
  or the root derived from the script location. The only literal allowed is in
  `workspaceFolder`, compose `volumes`/targets, and `devcontainer.json`
  `mounts` targets.
- **Devcontainer marker:** the new containerEnv `JMC_DEVCONTAINER=1` is the
  only "am I in the devcontainer" signal.
- **Optional components never fail bootstrap:** agents, bun and MCP config are
  optional. Required tools do fail it.
- **Secrets:** no secret is written to any committed file or any agent config
  file. Agent configs store only env references to `KAGI_API_KEY`.
- **Licensing:** every new file gets an inline SPDX header in the repo's
  existing form (`BSD-2-Clause`, `SPDX-FileCopyrightText: 2026 Aryan Ameri
  <github@aryan.ameri.coffee>`), or is covered by a `REUSE.toml` glob.
  `just reuse` must pass after every task.
- **Comments:** British English. Explain *why*, never *what*. JSONC comments
  in `devcontainer.json` stay in the existing style.
- **Commits:** Linux-kernel style. The subject is `subsystem: imperative
  summary` under 75 characters, the body is wrapped at about 75 columns and
  explains why. Every body ends with exactly these lines and no other AI
  attribution:
  ```
  Co-developed-by: Aryan Ameri <github@aryan.ameri.coffee>
  Signed-off-by: Aryan Ameri <github@aryan.ameri.coffee>
  Assisted-by: Claude:claude-5-fable
  ```
- **Branch:** work on `devcontainer/uplift`, created from `main`. Commit only;
  do not push.
- **Behaviour:** do not change any existing `just` recipe except `setup`,
  `update` (unchanged unless it breaks), `versions`, `clean`, `clean-all`,
  `lint-nim-version`, and the removed `install-hooks`.

## Review Focus

1. **Host with no SSH agent** (`SSH_AUTH_SOCK` unset, so the mount source is
   `/dev/null`). The container still starts, and `SSH_AUTH_SOCK` stays unset in
   shells, so ssh falls back to `~/.ssh`. Pinned in Task 6:
   `test_agent_socket_missing_leaves_unset`.
2. **Host git config with `includeIf` and awkward values** (spaces, `=`, keys
   with no value). The identity for this repo is resolved and values are
   preserved byte for byte. Pinned in Task 5:
   `test_resolves_includeif_identity`, `test_preserves_value_with_spaces_and_equals`,
   `test_boolean_key_without_value`.
3. **Re-running post-create or `just setup`** on an existing container. It
   neither duplicates the source line nor duplicates or overwrites MCP
   entries, and a user's edited Kagi entry survives. Pinned in Task 6:
   `test_install_is_idempotent`. Pinned in Task 9:
   `test_existing_entry_is_preserved`.
4. **`.env` absent, or `KAGI_API_KEY` empty.** MCP config is a no-op with exit
   0, and doctor warns but passes. Pinned in Task 9: `test_no_env_file_is_noop`,
   `test_empty_key_is_noop`. Pinned in Task 8:
   `test_missing_kagi_key_warns_only`.
5. **`just setup` run on the macOS host.** No agent installer runs and no host
   agent config changes. Pinned in Task 8:
   `test_agents_skipped_outside_devcontainer`.

---

## File Structure

| Path | Status | Responsibility |
|---|---|---|
| `.devcontainer/tests/lib.sh` | create | Assertion helpers and temp-dir fixtures for bash tests |
| `.devcontainer/tests/run.sh` | create | Runs every `test_*.sh`; non-zero if any fails |
| `.devcontainer/tests/test_initialize.sh` | create | Tests for `initialize.sh` |
| `.devcontainer/tests/test_shell_env.sh` | create | Tests for `shell-env.sh` (bash and zsh) |
| `.devcontainer/tests/test_doctor.sh` | create | Tests for `doctor.sh` |
| `.devcontainer/tests/test_setup_agents.sh` | create | Tests for the in-container guard |
| `.devcontainer/tests/test_configure_mcp.sh` | create | Tests for `configure-mcp.sh` |
| `.devcontainer/scripts/initialize.sh` | create | Host side: `~/.ssh`, filtered `host.gitconfig`, `.devcontainer/.env` |
| `.devcontainer/config/shell-env.sh` | create | Sourced by zsh and bash: PATH, SSH agent choice, `.env`, Node version |
| `.devcontainer/scripts/install-shell-env.sh` | create | Adds the shell-env source line to an rc file, idempotently |
| `.devcontainer/config/github_known_hosts` | create | GitHub's SSH host keys, pinned |
| `.devcontainer/config/ssh_config` | create | Writable `UserKnownHostsFile`, system known-hosts file |
| `.devcontainer/scripts/doctor.sh` | create | Checks required and optional tools, status lines, version banner |
| `.devcontainer/scripts/setup-agents.sh` | create | In-container guard that calls the two scripts below |
| `.devcontainer/scripts/install-agents.sh` | create | Claude Code, OpenCode, bun, Pi, pi-mcp-adapter |
| `.devcontainer/scripts/configure-mcp.sh` | create | Kagi MCP entries using env references |
| `.env.example` | create | Documents `KAGI_API_KEY` |
| `.dockerignore`, `.gitattributes` | create | Build-context hygiene, LF line endings |
| `.devcontainer/devcontainer.json` | modify | Mounts, env, `initializeCommand`, extensions and settings |
| `.devcontainer/docker-compose.yml` | modify | `NIM_VERSION` read from `.devcontainer/.env` |
| `.devcontainer/Dockerfile` | modify | Mount points, git system include, ssh config, `ARG` without a default |
| `.devcontainer/scripts/{on-create,post-create,post-start}.sh` | modify | Thin hooks |
| `mise.toml`, `justfile`, `REUSE.toml`, `.gitignore`, `CLAUDE.md`, `.claude/settings.json` | modify | As each task says |
| `.entire/`, `.githooks/`, `.agents/`, `agent/`, `skills-lock.json`, `cspell.json`, `project-words.txt`, `.devcontainer/scripts/migrate-claude-volume.sh`, 12 symlinks in `.claude/skills/` | delete | Removals |

---

### Task 1: Remove Entire and the spent Claude-volume migration

**Files:**
- Delete: `.entire/`, `.agents/`, `skills-lock.json`, `.devcontainer/scripts/migrate-claude-volume.sh`
- Delete: the 12 symlinks in `.claude/skills/` named `address-findings explain recall replay review search session-crosslink session-handoff session-to-skill teach using-entire what-happened`
- Delete (untracked): `agent/skills/<same 12 names>`; then delete `agent/skills/` and `agent/` if they are empty
- Modify: `.claude/settings.json` (remove the whole `hooks` key, because every hook in it calls `entire`)
- Modify: `REUSE.toml:30` (remove `".entire/.gitignore",`)

**Interfaces:**
- Consumes: nothing.
- Produces: a tree that contains no Entire references. Later tasks assume
  `.agents/` and `skills-lock.json` no longer exist.

- [ ] **Step 1: Create the branch.** Run `git switch -c devcontainer/uplift main`.
  Expected: `Switched to a new branch 'devcontainer/uplift'`.
- [ ] **Step 2: Write the failing check.** Run
  `git grep -n -i -E 'entire (cli|hooks)|entireio|\.entire|docs\.entire' -- . ':!docs/superpowers'`.
  Expected: matches in `.claude/settings.json`, `.githooks/*` (removed in
  Task 2), `skills-lock.json` and `REUSE.toml`.
- [ ] **Step 3: List `agent/` before deleting it.** Run `find agent -maxdepth 2`.
  Expected: only `agent/skills/<the 12 names>`. If anything else appears,
  delete only the 12 and leave the rest.
- [ ] **Step 4: Delete the listed files and directories, and make the two edits.**
  Use `jq 'del(.hooks)' .claude/settings.json` for the settings change, and
  keep the file's 2-space formatting.
- [ ] **Step 5: Re-run the check from Step 2.** Expected: matches only under
  `.githooks/` (Task 2 removes them). Run `ls .claude/skills`. Expected:
  `comment-base comment-nim jmap-protocol nim-ffi-boundary nim-json-serde testament`.
  Run `jq -e . .claude/settings.json`. Expected: exit 0. Run `just reuse`.
  Expected: `REUSE compliance check passed`.
- [ ] **Step 6: Commit.** Subject: `tooling: remove Entire integration`.
  The body says it removes all Entire hooks, skills and state at the owner's
  request, and drops the one-shot Claude volume migration script now that it
  has been run.

### Task 2: Remove git hooks

**Files:**
- Delete: `.githooks/`
- Modify: `justfile:42-54`. Delete the `install-hooks` recipe. `setup` loses
  that dependency, and its first line becomes
  `-git config --unset core.hooksPath` (the leading `-` ignores the
  "not set" exit code 5).
- Modify: `REUSE.toml:19` (remove `".githooks/**",`)
- Modify: `CLAUDE.md:59`. The line becomes
  `` - `just setup` - Install project dependencies (and, inside the devcontainer, agents and MCP config) ``

**Interfaces:**
- Consumes: Task 1.
- Produces: `setup` no longer depends on `install-hooks`. Task 8 extends
  `setup`.

- [ ] **Step 1: Write the failing check.** Run
  `git grep -n -E 'githooks|install-hooks|hooksPath' -- . ':!docs/superpowers' ':!.github'`.
  Expected: matches in `justfile`, `REUSE.toml` and `CLAUDE.md`.
- [ ] **Step 2: Delete `.githooks/` and make the three edits.**
- [ ] **Step 3: Verify.** Re-run the check from Step 1. Expected: only the new
  `--unset core.hooksPath` line in `justfile`. Run `just setup`. Expected: it
  succeeds, and afterwards `git config --get core.hooksPath` prints nothing
  (exit 1). Run it a second time. Expected: it still succeeds (the "not set"
  case is tolerated). Run `just reuse`. Expected: it passes.
- [ ] **Step 4: Commit.** Subject: `tooling: drop git hooks`. The body says
  checks are now run deliberately with `just` before merge, and that `setup`
  unsets `core.hooksPath` so existing clones stop pointing at the deleted
  directory.

### Task 3: Remove spellchecking

**Files:**
- Delete: `cspell.json`, `project-words.txt`
- Modify: `mise.toml:14,18`. Remove `"npm:cspell" = "10.1.1"`. The section
  comment becomes `(build, lint, licence)`. Keep `node = "24"` and add the
  comment `# Pi (see .devcontainer/scripts/install-agents.sh) runs on Node.`
- Modify: `justfile:29` (remove the `cspell:` line from `versions`)
- Modify: `.devcontainer/scripts/post-create.sh` (remove `cspell` from the verify loop)
- Modify: `.devcontainer/devcontainer.json`. Remove the
  `streetsidesoftware.code-spell-checker` extension and every `cSpell.*` key.
- Modify: `REUSE.toml`, only if an annotation exists solely for the deleted
  files. `**/*.txt` and `**/*.json` stay, because other files use them.

**Interfaces:** Consumes Task 2. Produces nothing that later tasks use.

- [ ] **Step 1: Write the failing check.** Run
  `git grep -n -i -E 'cspell|project-words|code-spell-checker' -- . ':!docs/superpowers' ':!.github'`.
  Expected: matches in the files listed above.
- [ ] **Step 2: Make the deletions and edits.**
- [ ] **Step 3: Verify.** Re-run the check from Step 1. Expected: no output.
  Run `just versions`. Expected: no `cspell` line, exit 0. Run `just reuse`.
  Expected: it passes.
- [ ] **Step 4: Commit.** Subject: `tooling: remove spellchecking`.

### Task 4: Test harness, volumes, paths, `clean`, ignore files

**Files:**
- Create: `.devcontainer/tests/lib.sh`, `.devcontainer/tests/run.sh`
- Modify: `justfile` (add the `test-devcontainer` recipe; change `clean`, `clean-all`)
- Modify: `.devcontainer/devcontainer.json` (`mounts`, `containerEnv`)
- Modify: `.devcontainer/Dockerfile` (mount points)
- Modify: `.devcontainer/scripts/on-create.sh`, `post-create.sh`, `post-start.sh` (paths)
- Create: `.dockerignore`, `.gitattributes`

**Interfaces:**
- Produces, in `lib.sh`, sourced by every test file:
  - `assert_eq <expected> <actual> <label>`
  - `assert_contains <haystack> <needle> <label>`
  - `assert_not_contains <haystack> <needle> <label>`
  - `assert_file_mode <path> <octal> <label>`, which must work with both GNU
    and BSD `stat`.
  - `fail <label>`
  - `make_tmp`: echoes a fresh directory and registers it for cleanup on
    EXIT.
  - Each failed assertion prints `FAIL: <test>: <label>` and sets a global
    status. `finish` exits with that status.
  - Tests are functions named `test_*`. `run_tests` calls every one of them in
    a subshell, so a failing test can't leak state into the next.
- Produces, in `run.sh`: runs each `.devcontainer/tests/test_*.sh` with
  `bash`, prints `PASS`/`FAIL` per file, and exits non-zero if any file failed.
- Produces the `just test-devcontainer` recipe, which runs
  `bash .devcontainer/tests/run.sh`. It is not added to `check` or `ci`,
  because `ci` mirrors `.github/workflows/ci.yml`.
- Produces containerEnv `JMC_WORKSPACE=${containerWorkspaceFolder}`,
  `JMC_DEVCONTAINER=1`, `UV_LINK_MODE=copy` and
  `CCACHE_DIR=/home/vscode/.cache/ccache`.
- Produces the volumes in the table below. Task 9 relies on the agent paths.

| Volume | Target |
|---|---|
| `jmc-nimcache-${devcontainerId}` | `/workspaces/jmap-client/nimcache` |
| `jmc-uv-${devcontainerId}` | `/home/vscode/.cache/uv` |
| `jmc-ccache-${devcontainerId}` | `/home/vscode/.cache/ccache` |
| `jmc-local-bin-${devcontainerId}` | `/home/vscode/.local/bin` |
| `jmc-claude-versions-${devcontainerId}` | `/home/vscode/.local/share/claude` |
| `jmc-opencode-${devcontainerId}` | `/home/vscode/.opencode` |
| `jmc-opencode-config-${devcontainerId}` | `/home/vscode/.config/opencode` |
| `jmc-opencode-data-${devcontainerId}` | `/home/vscode/.local/share/opencode` |
| `jmc-bun-${devcontainerId}` | `/home/vscode/.bun` |
| `jmc-pi-${devcontainerId}` | `/home/vscode/.pi` |
| `jmc-agents-${devcontainerId}` | `/home/vscode/.agents` |

- [ ] **Step 1: Write `lib.sh` and `run.sh`, plus a throwaway
  `test_lib_selfcheck.sh`.** The self-check has one passing assertion and one
  deliberately failing assertion. Run `just test-devcontainer`.
  Expected: `FAIL: test_selfcheck_fails: deliberate` and exit 1. Then delete
  the failing case. Expected: exit 0. Remove the self-check file before
  committing.
- [ ] **Step 2: Add the mounts and containerEnv entries.** Add the Dockerfile
  `mkdir -p`/`chown` for every home-directory target above, extending the
  existing `RUN mkdir -p ...` block. `on-create.sh` gets
  `sudo chown vscode:vscode "${JMC_WORKSPACE}/nimcache"`, which is
  non-recursive like the existing `.claude` line.
- [ ] **Step 3: Replace hard-coded paths.** Replace every
  `/workspaces/jmap-client` in `.devcontainer/scripts/*.sh` with
  `${JMC_WORKSPACE}`, falling back to the root derived from the script
  location: `$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)`.
  Verify with `grep -rn '/workspaces/jmap-client' .devcontainer/scripts`.
  Expected: no output.
- [ ] **Step 4: Change `clean`.** Replace `nimcache/` in the `rm -rf` line
  with a separate line, `find nimcache -mindepth 1 -delete 2>/dev/null || true`.
  The reason is that the volume mount point itself cannot be removed.
  `clean-all` is unchanged apart from inheriting this.
- [ ] **Step 5: Create `.dockerignore`.** It lists `.git`, `nimcache`, `bin`,
  `testresults`, `vendor`, `.nim-reference`, `.env`, `.env.*`, `htmldocs`,
  `node_modules`, `.claude`, `.remember`, `.superpowers` and `.chat`, with a
  header comment saying the build context is `..` and the Dockerfile has no
  `COPY`.
- [ ] **Step 6: Create `.gitattributes`.** It contains `* text=auto eol=lf`,
  then `*.png binary`, `*.jpg binary`, `*.so binary`, `*.a binary` and
  `.devcontainer/james-conf/keystore binary`. Run
  `git add --renormalize . && git status --short`. Expected: no changes. If
  any file shows up, note it in the commit body.
- [ ] **Step 7: Rebuild and verify.** Rebuild the container (VS Code
  "Rebuild Container", or `devcontainer up --remove-existing-container`).
  Inside it:
  - `mountpoint -q nimcache && echo vol` prints `vol`.
  - `stat -c %U nimcache ~/.local/bin ~/.bun ~/.pi` prints `vscode` for each.
  - `just test-file tests/unit/tclient.nim` passes.
  - `just clean` exits 0 and leaves `nimcache` empty but present.
  - `echo $JMC_DEVCONTAINER $UV_LINK_MODE` prints `1 copy`.
  - `just reuse` passes.
- [ ] **Step 8: Commit.** Subject:
  `devcontainer: move build artefacts and tool state to volumes`. The body
  mentions the 9.3 GB of testament output on virtiofs.

### Task 5: Host-side `initialize.sh` (filtered git config, `.devcontainer/.env`)

**Files:**
- Create: `.devcontainer/scripts/initialize.sh`, `.devcontainer/tests/test_initialize.sh`
- Modify: `.devcontainer/devcontainer.json` (`"initializeCommand": "bash .devcontainer/scripts/initialize.sh"`)
- Modify: `.devcontainer/Dockerfile`. As root, run
  `git config --system include.path /workspaces/jmap-client/.devcontainer/host.gitconfig`.
  The literal is allowed here because the image is built for that workspace
  path. Add a comment that git ignores a missing include.
- Modify: `.gitignore` (add `.devcontainer/host.gitconfig`; `.devcontainer/.env` is already covered by `.env`)

**Interfaces:**
- Produces `initialize.sh`. It takes no arguments and runs from any working
  directory. It locates the repo root from its own path, and every step `cd`s
  into the root first.
  - **Effects:**
    1. If `$HOME/.ssh` is missing, creates it with mode 700.
    2. Writes `<root>/.devcontainer/host.gitconfig` (mode 644) atomically,
       via `mktemp` in the same directory and then `mv`.
    3. Writes `<root>/.devcontainer/.env` containing exactly
       `NIM_VERSION=<value>\n`. The value is taken from the line
       `^NIM_VERSION = "..."$` in `<root>/mise.toml` using `sed`, not mise.
  - **Exit codes:** non-zero, with `initialize.sh: NIM_VERSION not found in
    mise.toml` on stderr, when that line is missing. If git is absent on the
    host, it writes an empty `host.gitconfig` and still succeeds.
  - **Runtime:** must run under macOS `/bin/bash` 3.2. That means no
    associative arrays, no `mapfile` and no `${var,,}`.
- **Filter:** reads `git config --list --show-scope --includes -z` from the
  root. It keeps `global`-scope entries only. It drops exactly the key
  patterns in the spec's Phase 3 list, the same `case` list as
  `ffm-brick-config/.devcontainer/scripts/initialize.sh`, with key matching
  case-insensitive the way git's lowercased keys already are. It writes each
  kept entry with `git config --file <tmp> --add <key> <value>`. A record with
  no newline means a valueless boolean, written as `true`.

- [ ] **Step 1: Write the failing tests.** Every test builds its own sandbox:
  a temporary `HOME`, `GIT_CONFIG_NOSYSTEM=1`, and a temporary repo `R` that
  is `git init`'d and contains `.devcontainer/scripts/initialize.sh` (copied
  in) and a `mise.toml`. Each test then runs `bash R/.devcontainer/scripts/initialize.sh`
  and reads the output back with `git config --file R/.devcontainer/host.gitconfig --get <key>`.

  | Test | Input in `$HOME/.gitconfig` | Assertion |
  |---|---|---|
  | `test_filters_host_only_keys` | `user.name=Host`, `alias.co=checkout`, `credential.helper=osxkeychain`, `core.pager=delta`, `gpg.format=ssh`, `commit.gpgsign=true`, `core.hooksPath=/x`, `safe.directory=*`, `core.sshCommand=ssh -i k` | `user.name`=`Host` and `alias.co`=`checkout` are present; every other key exits 1 on `--get` |
  | `test_resolves_includeif_identity` | `[includeIf "gitdir:<R>/"] path = <HOME>/work.inc`, where `work.inc` sets `user.email=work@example.com` | `user.email`=`work@example.com`, and no `includeif.*` key appears in the output |
  | `test_preserves_value_with_spaces_and_equals` | `alias.lg = log --format=%h %s` | value equals `log --format=%h %s` exactly |
  | `test_boolean_key_without_value` | a `[pull]` section with a bare `rebase` line | `--get pull.rebase` prints `true` |
  | `test_writes_nim_version_env` | `mise.toml` contains `NIM_VERSION = "9.9.9"` | `R/.devcontainer/.env` content equals `NIM_VERSION=9.9.9` |
  | `test_fails_without_nim_version` | `mise.toml` has no `NIM_VERSION` | exit code non-zero, and stderr contains `NIM_VERSION not found` |
  | `test_creates_missing_ssh_dir` | `$HOME/.ssh` absent | after the run, the directory exists and `assert_file_mode "$HOME/.ssh" 700` passes |
  | `test_rerun_is_stable` | the same input run twice | `host.gitconfig` is byte-identical across both runs |

  The `--show-scope` behaviour with `--includes` is the spec's open point. If
  `test_resolves_includeif_identity` shows included entries reported under a
  scope other than `global`, keep entries whose scope is `global`, plus
  `user.name`/`user.email` taken from `git -C <root> config --get`, and
  record that in a comment.
- [ ] **Step 2: Run the tests and confirm they fail.** Run
  `bash .devcontainer/tests/test_initialize.sh`. Expected: every test fails
  with a missing script or file.
- [ ] **Step 3: Implement `initialize.sh` to the interface above.**
- [ ] **Step 4: Run the tests in the container and on the macOS host.** In the
  container, run `just test-devcontainer`. On the host, run
  `/bin/bash .devcontainer/tests/test_initialize.sh`. Expected: all pass
  both times. The host run is what proves Bash 3.2 compatibility.
- [ ] **Step 5: Wire it in, rebuild and verify.** Add the `initializeCommand`,
  the Dockerfile include and the `.gitignore` line, then rebuild. Inside the
  container, `git config user.email` must equal the value of
  `git -C <host repo> config user.email` on the host, and
  `git config --get credential.helper` must print nothing.
  `git status --short` must not list `host.gitconfig` or `.devcontainer/.env`.
- [ ] **Step 6: Commit.** Subject:
  `devcontainer: carry filtered host git config into the container`.

### Task 6: SSH agent, `shell-env.sh`, GitHub host keys, Docker helper

**Files:**
- Create: `.devcontainer/config/shell-env.sh`, `.devcontainer/tests/test_shell_env.sh`
- Create: `.devcontainer/config/github_known_hosts`. Build it from
  `curl -fsS https://api.github.com/meta | jq -r '.ssh_keys[] | "github.com " + .'`
  and commit the result, with a comment line giving the source URL and the
  date it was fetched.
- Create: `.devcontainer/config/ssh_config`, containing
  `UserKnownHostsFile ~/.local/state/ssh/known_hosts` and
  `GlobalKnownHostsFile /etc/ssh/ssh_known_hosts`.
- Modify: `.devcontainer/Dockerfile`. It copies `github_known_hosts` to
  `/etc/ssh/ssh_known_hosts` and `ssh_config` to `/etc/ssh/ssh_config.d/50-jmap-client.conf`.
  Both files are mode 644. It creates `/home/vscode/.local/state/ssh`, owned
  by vscode with mode 700. Because the build context is `..`, the Dockerfile
  needs `COPY .devcontainer/config/github_known_hosts ...`. Add
  `!.devcontainer/config` handling to `.dockerignore` only if it ends up
  excluded.
- Modify: `.devcontainer/devcontainer.json`, in four places:
  - Add the mount `{"source": "${localEnv:SSH_AUTH_SOCK:/dev/null}", "target": "/ssh-agent", "type": "bind"}`.
  - Change the `~/.ssh` mount to add `"readonly": true`. Its `source` keeps
    `${localEnv:HOME}${localEnv:USERPROFILE}/.ssh`.
  - Add `"dev.containers.dockerCredentialHelper": false` under
    `customizations.vscode.settings`.
  - Change the terminal profile `zsh` args so they stay `-l`.
- Modify: `.devcontainer/scripts/on-create.sh`. Remove the
  `chmod 700 /home/vscode/.ssh` line.
- Modify: `.devcontainer/scripts/post-create.sh`. Replace the
  `profile.d/mise-path.sh` block with the shell-env install described below.

**Interfaces:**
- Produces `shell-env.sh`, which bash and zsh both source. It is written in
  POSIX `sh` syntax and must not `exit`, enable `errexit`, or leave
  non-exported helper variables behind.
  - **PATH:** prepends each of `$HOME/.local/share/mise/shims`,
    `$HOME/nim/bin`, `$HOME/.nimble/bin`, `$HOME/.opencode/bin`,
    `$HOME/.bun/bin` and `$HOME/.local/bin`, but only if that directory is not
    already on PATH.
  - **SSH agent:** if `SSH_AUTH_SOCK` is unset, `${JMC_SSH_AGENT_SOCK:-/ssh-agent}`
    is a socket (`-S`), and `SSH_AUTH_SOCK=<sock> ssh-add -l` exits 0 or 1,
    then it exports `SSH_AUTH_SOCK=<sock>`.
  - **Repo `.env`:** if `${JMC_WORKSPACE}/.env` exists, it sources it with
    `set -a`/`set +a`.
  - **Node version:** exports `MISE_NODE_VERSION` from the `node = "<v>"`
    line in `${JMC_WORKSPACE}/mise.toml`, parsed with `sed`.
- **Install step in `post-create.sh`:** an idempotent function
  `install_shell_env <rcfile>` appends
  `[ -f "<JMC_WORKSPACE>/.devcontainer/config/shell-env.sh" ] && . "<JMC_WORKSPACE>/.devcontainer/config/shell-env.sh"`
  to `~/.zshenv`, `~/.profile` and `~/.bashrc`, but only if that exact line
  is absent. It lives in its own script,
  `.devcontainer/scripts/install-shell-env.sh` (taking the rc file path as
  `$1`), so it can be tested. post-create calls it once per rc file.

- [ ] **Step 1: Write the failing tests.** Each runs with a temporary `HOME`,
  `JMC_WORKSPACE` pointing at a temp directory, and `JMC_SSH_AGENT_SOCK`
  pointing at a temp socket created with
  `python3 -c 'import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])' <path>`.
  An `ssh-add` stub on PATH exits with `$STUB_SSH_ADD_RC`. Run every test
  under `bash` and, when `command -v zsh` succeeds, again under `zsh`, using
  `<shell> -c '. shell-env.sh; <probe>'`.

  | Test | Setup | Assertion |
  |---|---|---|
  | `test_agent_usable_is_selected` | stub rc 0 | `SSH_AUTH_SOCK` equals the socket path |
  | `test_agent_without_keys_is_selected` | stub rc 1 | `SSH_AUTH_SOCK` equals the socket path |
  | `test_agent_unreachable_leaves_unset` | stub rc 2 | `SSH_AUTH_SOCK` is empty |
  | `test_agent_socket_missing_leaves_unset` | no socket (simulates the `/dev/null` mount) | `SSH_AUTH_SOCK` is empty |
  | `test_existing_sock_untouched` | `SSH_AUTH_SOCK=/fwd` preset | value stays `/fwd` |
  | `test_path_is_idempotent` | source the file twice | each listed directory appears exactly once in `$PATH` |
  | `test_env_file_exported` | `.env` contains `KAGI_API_KEY=k1` | `sh -c 'echo $KAGI_API_KEY'` in a child process prints `k1` |
  | `test_missing_env_file_ok` | no `.env` | probe prints `alive`, and the probe's exit code is 0 |
  | `test_node_version_exported` | `mise.toml` contains `node = "24"` | `MISE_NODE_VERSION` is `24` |
  | `test_does_not_enable_errexit` | after sourcing, run `false; echo alive` | output contains `alive` |
  | `test_install_is_idempotent` | run `install-shell-env.sh <rc>` twice | `grep -c shell-env.sh <rc>` is `1` |
- [ ] **Step 2: Run the tests and confirm they fail.** Run
  `bash .devcontainer/tests/test_shell_env.sh`. Expected: they fail.
- [ ] **Step 3: Implement `shell-env.sh` and `install-shell-env.sh`.**
- [ ] **Step 4: Run the tests and confirm they pass.** Run `just test-devcontainer`.
  Expected: all pass, under both bash and zsh.
- [ ] **Step 5: Make the remaining edits, rebuild and verify.** Do the
  Dockerfile, devcontainer.json, on-create and post-create edits, then
  rebuild. Inside the container:
  - `ssh -T git@github.com` prints `Hi <user>! You've successfully
    authenticated`, through either the agent or the fallback. Check which one
    with `echo $SSH_AUTH_SOCK`.
  - `ssh-keygen -F github.com -f /etc/ssh/ssh_known_hosts` finds a key.
  - `touch ~/.ssh/x` fails, because the mount is read-only.
  - In a non-interactive `bash -lc 'command -v just nimalyzer'`, both
    resolve.

  On the host, `stat -f %Lp ~/.ssh` is unchanged (700 or whatever it was
  before).
- [ ] **Step 6: Commit.** Subject:
  `devcontainer: prefer forwarded SSH agent and pin GitHub host keys`.

### Task 7: Version registry in `mise.toml`

**Files:**
- Modify: `mise.toml`
  - `[env]` gains `NIMALYZER_VERSION = "0.12.2"` and
    `NPH_VERSION = "0.7.0"` next to `NIM_VERSION`, each with a one-line
    comment naming its consumer.
  - `[tools]` gains `"pipx:reuse" = "6.2.0"`, after `uv`.
  - The nph comment block moves to sit above `NPH_VERSION`.
- Modify: `.devcontainer/docker-compose.yml:20`. The line becomes
  `NIM_VERSION: ${NIM_VERSION:?NIM_VERSION unset - run .devcontainer/scripts/initialize.sh}`.
- Modify: `.devcontainer/Dockerfile`. `ARG NIM_VERSION=2.2.10` becomes
  `ARG NIM_VERSION` with no default.
- Modify: `.devcontainer/scripts/post-create.sh`. Remove the
  `uv tool install reuse`, `nimble install nimalyzer` and
  `nimble install nph` blocks, because `setup` owns those now.
- Modify: `justfile`, in two recipes:
  - `setup`, after the hooksPath line: `nimble install "nimalyzer@${NIMALYZER_VERSION:?run via mise (mise exec -- just setup)}" "nph@${NPH_VERSION:?run via mise}" --accept`.
    The `:?` guard turns a shell without mise's env, such as a bare host
    shell, into a clear error instead of `nimble install nimalyzer@`. If
    nimble rejects two packages in one call, use two lines.
  - `lint-nim-version`, rewritten as described in Steps 1–4.

**Interfaces:**
- Consumes: the `.devcontainer/.env` that Task 5 writes.
- Produces `lint-nim-version`. It still reports mise.toml as the expected
  value and the nimble floor as a literal site. It also structurally asserts
  that:
  - the Dockerfile has a line matching `^ARG NIM_VERSION$`;
  - the compose file has a line matching `^ *NIM_VERSION: \$\{NIM_VERSION:\?`;
  - `initialize.sh` contains `mise.toml`.

  Each failure prints `ERROR: <file> ...`. On success it prints
  `Nim version drift lint passed (mise.toml and the nimble floor agree on <v>; image build reads the registry)`.

- [ ] **Step 1: Rewrite the lint first.** Rewrite `lint-nim-version` to the
  interface above. Keep the existing explanatory comment block, updated to
  say that two sites now read the registry instead of copying it.
- [ ] **Step 2: Confirm the lint fails.** Run `just lint-nim-version`.
  Expected: FAIL naming `.devcontainer/Dockerfile` and
  `.devcontainer/docker-compose.yml`, because both still hold literals.
- [ ] **Step 3: Edit compose, the Dockerfile, mise.toml, post-create and setup.**
- [ ] **Step 4: Confirm the lint passes, then check it fails on regressions.**
  Run `just lint-nim-version`. Expected: PASS with the message above. As a
  negative check, run `sed -i 's/^ARG NIM_VERSION$/ARG NIM_VERSION=1/' .devcontainer/Dockerfile && just lint-nim-version`.
  Expected: FAIL. Then run `git checkout .devcontainer/Dockerfile`.
- [ ] **Step 5: Verify the build and the new consumers.** Run
  `mise install` and `just setup`. Expected: `reuse --version` prints 6.2.0,
  `nph --version` prints 0.7.0, and `nimble dump nimalyzer | grep version`
  shows 0.12.2. Rebuild the container. Expected: the image builds, and
  `nim --version` shows 2.2.10. Inside the container, run
  `just james-status`. Expected: compose interpolates without the
  `NIM_VERSION unset` error. Run `just reuse` and `just ci`. Expected: both
  pass.
- [ ] **Step 6: Commit.** Subject:
  `tooling: make mise.toml the single version registry`.

### Task 8: Thin lifecycle hooks, `just doctor`, in-container agent guard

**Files:**
- Create: `.devcontainer/scripts/doctor.sh`, `.devcontainer/tests/test_doctor.sh`
- Create: `.devcontainer/scripts/setup-agents.sh`, `.devcontainer/tests/test_setup_agents.sh`
- Modify: `justfile`, in three recipes:
  - Add `doctor`, which runs `bash .devcontainer/scripts/doctor.sh`.
  - `versions` becomes `doctor`'s banner. Its body becomes
    `@bash .devcontainer/scripts/doctor.sh --versions-only`.
  - `setup` gains a final line, `bash .devcontainer/scripts/setup-agents.sh`.
- Modify: `.devcontainer/scripts/post-create.sh`. Its body becomes, in order:
  1. copy the three zsh dotfiles;
  2. install shell-env (Task 6);
  3. `mise install --yes`;
  4. `mise exec -- just setup`;
  5. a three-line next-steps echo (`just doctor`, `just ci`, `just test`).

  The verify loop goes, because `doctor` replaces it.
- Modify: `.devcontainer/scripts/post-start.sh`. The body becomes
  `mise exec -- just doctor || echo "doctor reported problems (see above)"`.
- Modify: `.devcontainer/scripts/on-create.sh`. Keep only the volume chowns,
  the mise state directory and the credential-directory chmods. Drop
  `~/.ssh` from the chmods, which Task 6 already did.
- Modify: `CLAUDE.md`, Commands section. Add
  `` - `just doctor` - Check the dev environment: required tools fail, optional agents warn ``
  and `` - `just test-devcontainer` - Run the devcontainer script tests ``.

**Interfaces:**
- Produces `doctor.sh [--versions-only]`. It exits 0 when every required tool
  is present and 1 otherwise. Optional tools and status lines never affect the
  exit code. It must use bash builtins only (`command -v`, `printf`,
  parameter expansion) outside the tool invocations themselves, so the tests
  can run it with a stub-only PATH.
  - **Required tools:** nim, nimble, nph, nimlangserver, nimalyzer,
    testament, just, reuse, clang-format, gcc, rg, fd, bat, delta, jq, yq,
    sg, shellcheck, shfmt, watchexec, docker, gh, sd, python3, eza, dust,
    hyperfine, tokei, bwrap, socat. `docker compose` is checked as
    `docker compose version`.
  - **Optional tools:** claude, opencode, bun, pi.
  - **Status lines:**
    - `gh: authenticated` or `gh: not authenticated (run 'gh auth login')`.
    - `ssh agent: <n> keys` or `ssh agent: none (using ~/.ssh)`. The key
      count comes from `ssh-add -l` only.
    - `kagi: KAGI_API_KEY set` or `kagi: KAGI_API_KEY not set (see .env.example)`.
    - `docker: daemon reachable` or `docker: daemon unreachable`, from
      `docker info`.
  - **Output:** each missing required tool prints `MISSING (required): <name>`.
    Each missing optional tool prints `WARN (optional): <name> not installed`.
    The last line is `doctor: OK` or `doctor: <n> required tool(s) missing`.
  - **`--versions-only`:** prints only the version banner, in the existing
    `versions` layout, and always exits 0.
- Produces `setup-agents.sh`. When `JMC_DEVCONTAINER` is not `1`, it prints
  `setup: skipping agent install and MCP config (not inside the jmap-client devcontainer)`
  and exits 0. Otherwise it runs `install-agents.sh` and then
  `configure-mcp.sh`, both from its own directory. A failure in either prints
  `WARN: <script> failed` and continues, and the script exits 0. Until Task 9
  lands, the two scripts may not exist: a missing script prints the same WARN.

- [ ] **Step 1: Write the failing tests.** `test_doctor.sh` builds a stub
  directory containing executables named after every required and optional
  tool, plus `ssh-add`. Each stub runs `#!/bin/sh` and `exit ${STUB_RC:-0}`. The `docker` and `gh` stubs read
  per-subcommand return codes from env. Doctor runs as
  `PATH=<stubdir> /bin/bash doctor.sh`.

  | Test | Setup | Assertion |
  |---|---|---|
  | `test_all_present_passes` | every stub present | exit 0, output contains `doctor: OK` |
  | `test_missing_required_fails` | remove the `nph` stub | exit 1, output contains `MISSING (required): nph` and `1 required tool(s) missing` |
  | `test_missing_optional_warns_only` | remove the `pi` and `opencode` stubs | exit 0, output contains `WARN (optional): pi not installed` |
  | `test_compose_checked` | `docker compose version` returns 1 | exit 1, output contains `docker compose` |
  | `test_status_lines_never_fail` | `gh auth status` returns 1, `docker info` returns 1, `ssh-add` returns 2 | exit 0, output contains `gh: not authenticated` and `ssh agent: none` |
  | `test_missing_kagi_key_warns_only` | `KAGI_API_KEY` unset | exit 0, output contains `KAGI_API_KEY not set` |
  | `test_versions_only_never_fails` | remove the `nph` stub, pass `--versions-only` | exit 0, and output has no `MISSING` |

  `test_setup_agents.sh` copies `setup-agents.sh` into a temp directory next
  to stub `install-agents.sh` and `configure-mcp.sh`. Each stub appends its
  name to `$MARKER`.

  | Test | Setup | Assertion |
  |---|---|---|
  | `test_agents_skipped_outside_devcontainer` | `JMC_DEVCONTAINER` unset | exit 0, `$MARKER` absent, output contains `skipping agent install` |
  | `test_agents_run_inside_devcontainer` | `JMC_DEVCONTAINER=1` | `$MARKER` lines are `install-agents.sh` then `configure-mcp.sh` |
  | `test_agent_failure_is_not_fatal` | `JMC_DEVCONTAINER=1`, `install-agents.sh` exits 1 | exit 0, output contains `WARN: install-agents.sh failed`, and `configure-mcp.sh` still ran |
- [ ] **Step 2: Run the tests and confirm they fail.** Run
  `just test-devcontainer`. Expected: the doctor and setup-agents tests fail.
- [ ] **Step 3: Implement `doctor.sh` and `setup-agents.sh`, and update the
  justfile, the hooks and CLAUDE.md.**
- [ ] **Step 4: Run the tests and confirm they pass.** Run `just test-devcontainer`.
  Expected: all pass.
- [ ] **Step 5: Rebuild and verify.** The post-create log ends with the
  next-steps lines, and post-start prints `doctor: OK`. Run `just versions`.
  Expected: the banner only. On the macOS host, run `just setup`. Expected:
  it prints the skipping line and changes nothing under `~/.pi`, `~/.bun`,
  `~/.opencode` or `~/.claude.json`, which you can confirm with `ls -la`
  before and after.
- [ ] **Step 6: Commit.** Subject:
  `devcontainer: delegate bootstrap to just setup and add just doctor`.

### Task 9: Agents and Kagi MCP

**Files:**
- Create: `.devcontainer/scripts/install-agents.sh`, `.devcontainer/scripts/configure-mcp.sh`, `.devcontainer/tests/test_configure_mcp.sh`
- Create: `.env.example`, containing a comment and the line `KAGI_API_KEY=`.
  The comment says to copy the file to `.env`, that `.env` is gitignored,
  that the key is exported into shells, and that agent configs store only a
  reference to it.
- Modify: `CLAUDE.md`, Development Environment section. Add one sentence
  pointing at `.env.example` for MCP keys.

**Interfaces:**
- Consumes: `setup-agents.sh` (Task 8), which calls both scripts. Also uses
  the volumes from Task 4 and the PATH entries from Task 6.
- Produces `install-agents.sh`. Each step runs only if its check fails, and
  failures are collected into `failed=()`. The script always exits 0, printing
  `WARNING: not installed: <names>. Rerun .devcontainer/scripts/install-agents.sh.`
  when anything failed. The steps, as check → action:
  1. `command -v claude` → `curl -fsSL https://claude.ai/install.sh | bash`
  2. `command -v opencode` → `curl -fsSL https://opencode.ai/install | bash`
  3. `command -v bun` → `curl -fsSL https://bun.sh/install | bash`
  4. `command -v pi` → `bun add --global @earendil-works/pi-coding-agent`
  5. `[ -d ~/.pi/agent/npm/node_modules/pi-mcp-adapter ]` → `pi install npm:pi-mcp-adapter`
  6. `~/.pi/agent/AGENTS.md` is neither a file nor a link →
     `ln -s "$CLAUDE_CONFIG_DIR/CLAUDE.md" ~/.pi/agent/AGENTS.md`

  It runs `cd "${JMC_WORKSPACE}"` first, so mise resolves Node for Pi. After
  the first real run, check that each binary's install path is on a Task 4
  volume (`df <path>`). If an installer wrote elsewhere, add or adjust the
  volume in Task 4's table and the Dockerfile, and include that in this
  task's commit.
- Produces `configure-mcp.sh`. It reads `KAGI_API_KEY` from
  `${JMC_WORKSPACE}/.env` in a subshell, and exits 0 silently if the file or
  the key is missing or empty. It uses the URL `https://mcp.kagi.com/mcp`.
  For each agent that is present:
  - **Claude** (`command -v claude`): if `claude mcp get kagi` fails, run
    `claude mcp add-json --scope user kagi '{"type":"http","url":"https://mcp.kagi.com/mcp","headers":{"Authorization":"Bearer ${KAGI_API_KEY}"}}'`.
    The `${KAGI_API_KEY}` there is a literal.
  - **OpenCode** (`command -v opencode`): in `~/.config/opencode/opencode.json`,
    if `.mcp.kagi` is absent, set it to `{"type":"remote","url":...,"headers":{"Authorization":"Bearer {env:KAGI_API_KEY}"},"enabled":true}`.
  - **Pi** (the adapter directory exists): in `~/.agents/mcp.json`, if
    `.mcpServers.kagi` is absent, set it to `{"type":"http","url":...,"headers":{"Authorization":"Bearer ${KAGI_API_KEY}"}}`.
    The `${KAGI_API_KEY}` there is a literal.
  - **Writing JSON files:** each file is created as `{}` if missing. The merge
    is done with `jq` into a temp file, then `install -m 600`. Existing keys
    are preserved.

- [ ] **Step 1: Write the failing tests.** Each test uses a temporary `HOME`,
  `JMC_WORKSPACE`, and a stub directory on PATH. The `claude` stub logs its
  argv to `$CLAUDE_LOG` and exits `${CLAUDE_GET_RC:-1}` for `mcp get`. The
  `opencode` stub is a no-op. Every test sets the secret value to
  `sekret-123`.

  | Test | Setup | Assertion |
  |---|---|---|
  | `test_opencode_entry_uses_env_reference` | `.env` contains the key, the opencode stub is present | `.mcp.kagi.headers.Authorization` equals `Bearer {env:KAGI_API_KEY}`, `.enabled` is `true`, `.url` is the Kagi URL |
  | `test_pi_entry_uses_env_reference` | the adapter directory exists | `.mcpServers.kagi.headers.Authorization` equals the literal `Bearer ${KAGI_API_KEY}` |
  | `test_claude_add_json_uses_env_reference` | the claude stub is present | `$CLAUDE_LOG` contains `mcp add-json --scope user kagi`, and contains the literal `${KAGI_API_KEY}` |
  | `test_secret_never_written` | all three agents present | `grep -r sekret-123 "$HOME"` finds nothing, and neither does a grep of `$CLAUDE_LOG` |
  | `test_config_files_are_mode_600` | all three agents present | `assert_file_mode` 600 passes on both JSON files |
  | `test_existing_entry_is_preserved` | `opencode.json` already has `.mcp.kagi.url="https://custom"` and `.theme="x"` | after the run, `.mcp.kagi.url` is still `https://custom` and `.theme` is still `x` |
  | `test_claude_skipped_when_present` | `CLAUDE_GET_RC=0` | `$CLAUDE_LOG` has no `add-json` |
  | `test_no_env_file_is_noop` | no `.env` | exit 0, and neither JSON file exists |
  | `test_empty_key_is_noop` | `.env` contains `KAGI_API_KEY=` | exit 0, and neither JSON file exists |
  | `test_absent_agents_untouched` | no stubs, no adapter directory | exit 0, and neither JSON file exists |
- [ ] **Step 2: Run the tests and confirm they fail.** Run `just test-devcontainer`.
  Expected: the configure-mcp tests fail.
- [ ] **Step 3: Implement both scripts and add `.env.example`.**
- [ ] **Step 4: Run the tests and confirm they pass.** Run `just test-devcontainer`.
  Expected: all pass. Run `shellcheck -o all .devcontainer/scripts/*.sh .devcontainer/config/shell-env.sh .devcontainer/tests/*.sh`.
  Expected: clean, or only justified inline disables.
- [ ] **Step 5: Rebuild and verify.** With a real `.env` holding the key:
  - `just doctor` shows `claude`, `opencode` and `pi` with no `WARN`.
  - `claude mcp get kagi` shows the entry.
  - `jq .mcp.kagi ~/.config/opencode/opencode.json` shows the entry.
  - `grep -rF "$KAGI_API_KEY" ~/.claude ~/.config/opencode ~/.agents ~/.pi`
    finds nothing.

  Rebuild again. Expected: the agents are still installed (no re-download in
  the post-create log), and the Kagi entries are unchanged.
- [ ] **Step 6: Commit.** Subject:
  `devcontainer: install Claude Code, OpenCode and Pi with Kagi MCP`.

### Task 10: End-to-end verification and host cleanup

**Files:** none, unless a check fails. In that case the fix goes into the task
that owns the file, as a fixup commit.

- [ ] **Step 1: Rebuild cleanly.** Do a clean rebuild with no cache (VS Code
  "Rebuild Without Cache", or
  `devcontainer up --remove-existing-container --build-no-cache`). Expected:
  post-create completes and post-start prints `doctor: OK`.
- [ ] **Step 2: Run the full suite inside the container.** Run
  `just test-devcontainer`, `just ci` and `just test-c`. Expected: all pass.
  Run `just jmap-up && just test-integration`. Expected: the same result as
  on `main`. If it differs, record the failure.
- [ ] **Step 3: Check identity and SSH.** Run `git config user.name`,
  `git config user.email` and `ssh -T git@github.com`. Expected: the host's
  includeIf-resolved identity, and a successful GitHub auth.
- [ ] **Step 4: Confirm the removals.** Run
  `git grep -n -i -E 'entireio|entire hooks|cspell|githooks|hooksPath' -- . ':!docs/superpowers' ':!.github'`.
  Expected: only the `--unset core.hooksPath` line.
- [ ] **Step 5: Delete the old host cache.** Ask the owner before deleting;
  it is not recoverable. On the macOS host, at the repo root, run
  `du -sh nimcache`. That shows the old cache, because the volume only masks
  it inside the container. Once the owner confirms, run `rm -rf nimcache`.
  Expected: about 9.3 GB freed. Do not run this inside the container.
- [ ] **Step 6: Report.** Do not push. Report the branch, the commit list
  (`git log --oneline main..`) and any recorded deviations to the owner.
