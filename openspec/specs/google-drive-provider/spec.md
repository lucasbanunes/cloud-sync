# google-drive-provider Specification

## Purpose

Provides Google Drive backend integration for `cloud-sync` (including Google Docs skipping and the initial `alexandria` target template) alongside complete documentation for `rclone` installation, Google Cloud Personal mode OAuth setup, and future Client ID retrieval with direct Console links.

## Requirements

### Requirement: Cloud-specific rclone configuration documentation
The repository `README.md` SHALL include a dedicated **Cloud-Specific Details & Config** section documenting provider-specific `rclone.conf` settings so backend tuning stays in `rclone.conf` rather than in the `cloud-sync` CLI, starting with Google Drive's `skip_gdocs = true` configuration and verification.

#### Scenario: Configure Google Drive skip_gdocs in rclone.conf
- **WHEN** a user follows the Google Drive subsection under **Cloud-Specific Details & Config** in `README.md`
- **THEN** the guide explains why native Google Docs, Sheets, and Slides should be skipped during `rclone bisync`, instructs running `rclone config update gdrive skip_gdocs=true config_refresh_token=false` (explaining that `config_refresh_token=false` avoids re-triggering browser OAuth), and shows how to verify `skip_gdocs = true` with `rclone config redacted gdrive`

#### Scenario: CLI remains free of provider-specific flag injection
- **WHEN** the user runs `cloud-sync sync <target>` for a Google Drive remote or any other `rclone` backend
- **THEN** the CLI omits `--drive-skip-gdocs` and makes no `rclone listremotes` backend-detection call, relying on the remote's `rclone.conf` configuration

### Requirement: Commented Google Drive and multi-cloud target examples
The repository SHALL ship `targets.example.tsv` with commented example entries (including Google Drive `alexandria` mapping `gdrive:Documents/alexandria` to `$HOME/Documents/alexandria` alongside future multi-cloud remotes) so fresh installations start with no auto-registered targets until the user adds them explicitly.

#### Scenario: Clean target registry on fresh install
- **WHEN** a user runs `./install.sh` for the first time
- **THEN** `~/.config/cloud-sync/targets.tsv` contains only commented examples, no targets are active yet, and targets are added explicitly via `cloud-sync add` or by uncommenting entries in `targets.tsv`

### Requirement: Google Cloud Personal mode OAuth setup and credential lookup guide
The repository SHALL include `docs/google-drive-oauth-setup.md` (assuming an English Google Cloud Console UI throughout) documenting how to create a Google Cloud **Personal mode** OAuth Client ID and Client Secret for `rclone` on a personal `@gmail.com` account and how to find the Client ID again later in Google Cloud Console using direct URLs.

#### Scenario: Create a Personal mode OAuth client for rclone
- **WHEN** a user follows `docs/google-drive-oauth-setup.md` from scratch
- **THEN** the guide explains why Personal mode avoids 7-day token expiration and unverified-app warnings on personal `@gmail.com` accounts, links directly to `https://console.cloud.google.com/auth/overview/personal` and `https://console.cloud.google.com/apis/library`, instructs selecting `Desktop app` with `Use this client for an AI-powered agent` unchecked, warns to save both Client ID and Client Secret immediately, and explains enabling the Google Drive API

#### Scenario: Locate the Client ID again in Google Cloud Console
- **WHEN** a user returns to Google Cloud Console later to look up their `rclone` credentials
- **THEN** the guide provides direct links to **Google Auth Platform -> Clients** (`https://console.cloud.google.com/auth/clients`) and the legacy **APIs & Services -> Credentials** view (`https://console.cloud.google.com/apis/credentials`), explains selecting the Personal mode project (default `personal-mode-app`), and explains that the full Client Secret is permanently hidden after creation along with how to rotate/add a new secret if lost

### Requirement: End-to-end rclone onboarding and daily usage documentation
The repository `README.md` SHALL document installing `rclone`, configuring the `gdrive` remote (linking to `docs/google-drive-oauth-setup.md`, `https://rclone.org/drive/#making-your-own-client-id`, and the **Cloud-Specific Details & Config** section for `skip_gdocs = true`), encrypted `rclone.conf` usage via direct `rclone` terminal prompting, installing/uninstalling `cloud-sync`, registering and syncing targets, backup recovery/cleanup, and conflict reconciliation.

#### Scenario: New machine setup from README
- **WHEN** a user sets up `cloud-sync` on a Linux machine where `rclone` is not yet installed
- **THEN** `README.md` provides ordered steps from installing `rclone`, creating the `gdrive` remote with `skip_gdocs = true`, and running `cloud-sync sync alexandria --init` through verifying with `cloud-sync sync alexandria --dry-run`

#### Scenario: Encrypted rclone.conf documentation describes direct prompting
- **WHEN** a user reads the encrypted `rclone.conf` section in `README.md`
- **THEN** the guide explains that `cloud-sync` invokes `rclone` directly in the foreground so `rclone` prompts on the terminal itself without `cloud-sync` reading, storing, or exporting `RCLONE_CONFIG_PASS`, documents expected prompt counts (`1x` for `sync`, `2x` for `--init`, `1x` per target for `all`), and does not introduce keyring integration
