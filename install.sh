#!/usr/bin/env bash
set -euo pipefail

# Idempotent user-local installer for cloud-sync.
# - Creates ~/.local/bin and ~/.config/cloud-sync
# - Bootstraps config.env and targets.tsv only when absent
# - Symlinks ~/.local/bin/cloud-sync -> <repo>/bin/cloud-sync
# - Checks rclone and PATH prerequisites

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${CLOUD_SYNC_BIN_DIR:-$HOME/.local/bin}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/cloud-sync"
CONFIG_FILE="$CONFIG_DIR/config.env"
TARGETS_FILE="$CONFIG_DIR/targets.tsv"

mkdir -p "$BIN_DIR" "$CONFIG_DIR"

if [[ ! -f "$CONFIG_FILE" ]]; then
  cp "$REPO_ROOT/config.example.env" "$CONFIG_FILE"
  printf 'Created %s\n' "$CONFIG_FILE"
else
  printf 'Preserving existing %s\n' "$CONFIG_FILE"
fi

if [[ ! -f "$TARGETS_FILE" ]]; then
  cp "$REPO_ROOT/targets.example.tsv" "$TARGETS_FILE"
  printf 'Created %s\n' "$TARGETS_FILE"
else
  printf 'Preserving existing %s\n' "$TARGETS_FILE"
fi

ln -sfn "$REPO_ROOT/bin/cloud-sync" "$BIN_DIR/cloud-sync"
printf 'Linked %s -> %s\n' "$BIN_DIR/cloud-sync" "$REPO_ROOT/bin/cloud-sync"

if ! command -v rclone >/dev/null 2>&1; then
  printf 'Warning: rclone is not installed or not in PATH. Install rclone before running sync commands.\n' >&2
fi

case ":$PATH:" in
  *":$BIN_DIR:"*)
    ;;
  *)
    printf 'Warning: %s is not in your PATH. Add `export PATH="%s:$PATH"` to your shell profile (~/.bashrc or ~/.zshrc).\n' "$BIN_DIR" "$BIN_DIR" >&2
    ;;
esac

printf '\nInstallation complete.\n'
