#!/usr/bin/env bash
set -euo pipefail

# Thin wrapper delegating user-local uninstallation to bin/cloud-sync uninstall.
# Symmetric with install.sh and usable even after ~/.local/bin/cloud-sync is removed.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "$REPO_ROOT/bin/cloud-sync" uninstall "$@"
