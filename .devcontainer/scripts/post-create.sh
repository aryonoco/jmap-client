#!/usr/bin/env bash
set -euo pipefail

# Thin on purpose: everything reproducible lives in `just setup`, which
# runs the same way here, after a rebuild, or by hand. `just doctor`
# (post-start) reports what is missing.

WORKSPACE="${JMC_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
DEVCONTAINER_DIR="${WORKSPACE}/.devcontainer"
cd "${WORKSPACE}"

echo "Configuring shell..."
cp "${DEVCONTAINER_DIR}/config/zshrc" /home/vscode/.zshrc
cp "${DEVCONTAINER_DIR}/config/zsh_plugins.txt" /home/vscode/.zsh_plugins.txt
cp "${DEVCONTAINER_DIR}/config/p10k.zsh" /home/vscode/.p10k.zsh

# One environment for every shell, login or not, zsh or bash: PATH that
# Debian's /etc/profile would reset, the SSH agent choice and the repo .env.
for rc in /home/vscode/.zshenv /home/vscode/.profile /home/vscode/.bashrc; do
    bash "${DEVCONTAINER_DIR}/scripts/install-shell-env.sh" "${rc}"
done

echo "Installing tools via mise..."
mise install --yes

# Under mise so the version registry in mise.toml [env] is in scope.
echo "Running project setup..."
mise exec -- just setup

echo ""
echo "Next steps:"
echo "  just doctor   - Check the dev environment"
echo "  just ci       - Run the full CI pipeline"
echo "  just test     - Run tests"
