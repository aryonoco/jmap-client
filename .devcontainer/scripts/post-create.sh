#!/usr/bin/env bash
set -euo pipefail

echo "=========================================="
echo "  jmap-client DevContainer Setup"
echo "=========================================="
echo ""

echo "Configuring shell..."
WORKSPACE="${JMC_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
DEVCONTAINER_DIR="${WORKSPACE}/.devcontainer"

cp "${DEVCONTAINER_DIR}/config/zshrc" /home/vscode/.zshrc
cp "${DEVCONTAINER_DIR}/config/zsh_plugins.txt" /home/vscode/.zsh_plugins.txt
cp "${DEVCONTAINER_DIR}/config/p10k.zsh" /home/vscode/.p10k.zsh
echo "  Done"

echo ""
echo "Installing tools via mise..."
cd "${WORKSPACE}"
mise install --yes
export PATH="/home/vscode/.local/share/mise/shims:${PATH}"
echo "  Done"

# One environment for every shell, login or not, zsh or bash: PATH that
# Debian's /etc/profile would reset, the SSH agent choice and the repo .env.
echo ""
echo "Configuring shell environment..."
for rc in /home/vscode/.zshenv /home/vscode/.profile /home/vscode/.bashrc; do
    bash "${DEVCONTAINER_DIR}/scripts/install-shell-env.sh" "${rc}"
done
echo "  Done"

echo ""
echo "Running project setup..."
mise exec -- just setup
echo "  Done"

echo ""
echo "Verifying CLI tool availability..."
failed=0
for cmd in nim nimble nph nimlangserver nimalyzer just reuse \
           clang-format rg bat delta shellcheck shfmt sd python3 \
           eza dust hyperfine tokei bwrap socat \
           yq sg watchexec docker; do
    if ! command -v "${cmd}" &>/dev/null; then
        echo "  ERROR: ${cmd} not found after installation" >&2
        failed=1
    fi
done
if [[ "${failed}" -ne 0 ]]; then exit 1; fi
echo "  All CLI tools verified"

echo ""
echo "=========================================="
echo "  Setup Complete!"
echo "=========================================="
echo ""
echo "Available commands:"
echo "  just --list   - Show all available commands"
echo "  just ci       - Run full CI pipeline"
echo "  just build    - Build shared library"
echo "  just test     - Run tests"
echo ""
