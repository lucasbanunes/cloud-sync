# Proposal

## Why

Exporting `RCLONE_CONFIG_PASS` inside `bin/cloud-sync` exposes the `rclone` configuration password in `/proc/<pid>/environ` to same-UID processes (and propagates it to unrelated child commands like `find`, `rm`, and `flock`) while forcing `cloud-sync` to maintain custom password-prompting and backend-detection code. Letting `rclone` prompt directly on the terminal and moving provider-specific options such as Google Drive's `skip_gdocs = true` into `rclone.conf` removes all secret handling from `cloud-sync`, reduces attack surface and maintenance overhead, and makes the CLI truly multi-cloud agnostic.

## What Changes

- **BREAKING**: Remove `ensure_rclone_unlocked` and all password-prompting or `RCLONE_CONFIG_PASS` / `RCLONE_PASSWORD_COMMAND` handling from `bin/cloud-sync`. Every `rclone` invocation runs directly in the foreground with terminal stdin/stdout/stderr attached so `rclone` handles encrypted `rclone.conf` unlocking natively without `cloud-sync` ever reading, storing, or exporting secrets (and without adding keyring abstractions).
- **BREAKING**: Remove `detect_remote_backend` (`rclone listremotes --long`) and CLI `--drive-skip-gdocs` flag injection from `bin/cloud-sync`. Google Drive's `skip_gdocs = true` option moves into the `[gdrive]` remote in `rclone.conf`.
- Remove captured-output `rclone lsf` helper calls during `--init` and `--init --dry-run`:
  - On `--init`, upload the remote `RCLONE_TEST` sentinel with `rclone copyto --ignore-existing` (creating it if missing and leaving an existing remote sentinel untouched in one call).
  - On `--init --dry-run`, always skip sentinel creation and omit `--check-access` with a clear notice so previewing a first-time sync requires only one foreground `rclone bisync --resync --dry-run` call.
- Update `README.md`:
  - Add a dedicated **Cloud-Specific Details & Config** section documenting Google Drive's `skip_gdocs = true` setup (`rclone config update gdrive skip_gdocs=true config_refresh_token=false`) and verification (`rclone config redacted gdrive`), structured to accommodate future cloud providers.
  - Simplify the **Encrypted `rclone.conf` Support** section to explain direct `rclone` terminal prompting and expected prompt counts (no keyring setup or custom password caching).
- Update `tests/test-cloud-sync.sh` to verify that `cloud-sync` never sets `RCLONE_CONFIG_PASS`, makes no `listremotes` or `lsf` calls, passes `--ignore-existing` to `rclone copyto` during `--init`, omits `--drive-skip-gdocs` from CLI args, and forwards stdin/stdout/stderr directly to `rclone`.

## Capabilities

### New Capabilities
<!-- None; this change refines existing CLI and Google Drive provider contracts. -->

### Modified Capabilities
- `cloud-sync-cli`: Replace `cloud-sync`-managed `RCLONE_CONFIG_PASS` unlocking with direct foreground `rclone` terminal pass-through (zero secret handling or environment-variable export in `cloud-sync`), and update `--init` / `--init --dry-run` sentinel handling to avoid captured-output `rclone lsf` calls.
- `google-drive-provider`: Replace CLI-level `--drive-skip-gdocs` backend detection with per-remote `skip_gdocs = true` configuration in `rclone.conf`, documented in a dedicated cloud-specific configuration section in `README.md`.

## Impact

- **Code:** `bin/cloud-sync` (significant simplification: removes ~95 lines of custom password-prompt and backend-detection logic) and `tests/test-cloud-sync.sh`.
- **Documentation:** `README.md` (new **Cloud-Specific Details & Config** section + updated architecture, setup, and encrypted-config sections).
- **Existing Users:** Users with an existing `gdrive` remote should run `rclone config update gdrive skip_gdocs=true config_refresh_token=false` once so `skip_gdocs = true` is stored directly in `rclone.conf`. Encrypted `rclone.conf` users will be prompted natively by `rclone` (once per `cloud-sync sync`, once per target in `cloud-sync all`, and twice on one-time `--init`).
