#!/usr/bin/env bash
set -uo pipefail

# Report, never block: a missing tool should not stop the container
# starting, where it can be fixed.
cd "${JMC_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}" || exit 0
mise exec -- just doctor || echo "doctor reported problems (see above)"
