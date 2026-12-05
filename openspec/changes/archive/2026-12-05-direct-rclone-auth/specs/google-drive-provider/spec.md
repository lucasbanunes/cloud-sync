# Spec Delta: google-drive-provider

## ADDED Requirements

### Requirement: Cloud-specific rclone configuration documentation
The repository `README.md` SHALL include a dedicated **Cloud-Specific Details & Config** section documenting provider-specific `rclone.conf` settings so backend tuning stays in `rclone.conf` rather than in the `cloud-sync` CLI, starting with Google Drive's `skip_gdocs = true` configuration and verification.

#### Scenario: Configure Google Drive skip_gdocs in rclone.conf
- **WHEN** a user follows the Google Drive subsection under **Cloud-Specific Details & Config** in `README.md`
- **THEN** the guide explains why native Google Docs, Sheets, and Slides should be skipped during `rclone bisync`, instructs running `rclone config update gdrive skip_gdocs=true config_refresh_token=false` (explaining that `config_refresh_token=false` avoids re-triggering browser OAuth), and shows how to verify `skip_gdocs = true` with `rclone config redacted gdrive`

#### Scenario: CLI remains free of provider-specific flag injection
- **WHEN** the user runs `cloud-sync sync <target>` for a Google Drive remote or any other `rclone` backend
- **THEN** the CLI omits `--drive-skip-gdocs` and makes no `rclone listremotes` backend-detection call, relying on the remote's `rclone.conf` configuration

## MODIFIED Requirements

### Requirement: End-to-end rclone onboarding and daily usage documentation
The repository `README.md` SHALL document installing `rclone`, configuring the `gdrive` remote (linking to `docs/google-drive-oauth-setup.md`, `https://rclone.org/drive/#making-your-own-client-id`, and the **Cloud-Specific Details & Config** section for `skip_gdocs = true`), encrypted `rclone.conf` usage via direct `rclone` terminal prompting, installing/uninstalling `cloud-sync`, registering and syncing targets, backup recovery/cleanup, and conflict reconciliation.

#### Scenario: New machine setup from README
- **WHEN** a user sets up `cloud-sync` on a Linux machine where `rclone` is not yet installed
- **THEN** `README.md` provides ordered steps from installing `rclone`, creating the `gdrive` remote with `skip_gdocs = true`, and running `cloud-sync sync alexandria --init` through verifying with `cloud-sync sync alexandria --dry-run`

#### Scenario: Encrypted rclone.conf documentation describes direct prompting
- **WHEN** a user reads the encrypted `rclone.conf` section in `README.md`
- **THEN** the guide explains that `cloud-sync` invokes `rclone` directly in the foreground so `rclone` prompts on the terminal itself without `cloud-sync` reading, storing, or exporting `RCLONE_CONFIG_PASS`, documents expected prompt counts (`1x` for `sync`, `2x` for `--init`, `1x` per target for `all`), and does not introduce keyring integration

## REMOVED Requirements

### Requirement: Backend-aware Google Drive sync flags
**Reason**: Detecting remote backend types via `rclone listremotes --long` introduced an extra `rclone` invocation (causing an extra password prompt with encrypted `rclone.conf`) and coupled the provider-agnostic CLI to Google Drive flags. Storing `skip_gdocs = true` directly in `rclone.conf` keeps provider-specific tuning in `rclone` and scales cleanly across future cloud backends.
**Migration**: Run `rclone config update gdrive skip_gdocs=true config_refresh_token=false` once on existing `gdrive` remotes (and verify with `rclone config redacted gdrive`), then sync normally with `cloud-sync`.
