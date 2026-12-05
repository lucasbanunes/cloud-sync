# Proposal

## Why

Synchronizing personal folders between Google Drive and Linux (starting with `Documents/alexandria` <-> `$HOME/Documents/alexandria`, where local tools such as Zotero/ZotMoov also write files) requires bidirectional sync with strong data-loss safeguards, manual on-demand execution, and a scalable single-entrypoint CLI (`cloud-sync`) that can later accommodate additional cloud providers (OneDrive, CERNBox, Proton Drive) without duplicating scripts. In addition, setting up a personal Google Cloud OAuth Client ID in **Personal mode** (to avoid 7-day token expiration and unverified-app warnings) involves non-obvious Google Cloud Console URLs and rules that must be documented alongside `rclone` setup so credentials can be created and located again reliably.

## What Changes

- Introduce a single shared Bash CLI engine (`bin/cloud-sync`) installed to `~/.local/bin/cloud-sync` with explicit subcommands (`cloud-sync sync <target>`, `cloud-sync all`, `cloud-sync add`, `cloud-sync list`, `cloud-sync clean-backups`, `cloud-sync uninstall`, `--help`) and zero script duplication.
- Introduce a cloud-agnostic declarative configuration layout in `~/.config/cloud-sync/` (`config.env` and `targets.tsv` using standard `rclone` `remote:path` syntax, with repo-tracked `config.example.env` and `targets.example.tsv`) plus management subcommands (`cloud-sync add`, `cloud-sync list`, `cloud-sync clean-backups`, `cloud-sync uninstall`).
- Implement data-loss protection for `rclone bisync`: per-target `flock` locking, `--check-access` (`RCLONE_TEST` sentinel), `--max-delete` safety breaker (default `20`), `--conflict-resolve newer --conflict-loser num`, `--resilient --recover`, `--dry-run`, `--init` (first-time sentinel + `--resync`), post-run conflict reporting, and per-target timestamped local backups in `~/.local/share/cloud-sync-backups/<name>/<timestamp>/` with automatic 30-day rolling cleanup plus an on-demand `cloud-sync clean-backups` command to purge backups cleanly.
- Support password-encrypted `rclone.conf` files seamlessly by probing with `--ask-password=false` on internal `rclone` helper calls, prompting interactively at most once per `cloud-sync sync` / `cloud-sync all` invocation (when `RCLONE_CONFIG_PASS` / `RCLONE_PASSWORD_COMMAND` is not already set), scoping `RCLONE_CONFIG_PASS` strictly to the active `cloud-sync` process lifetime, and failing cleanly when non-interactive.
- Add Google Drive backend handling (applying `--drive-skip-gdocs` only for `drive`-type `rclone` remotes) and include commented example targets (including `alexandria` `gdrive:Documents/alexandria` <-> `$HOME/Documents/alexandria`) in `targets.example.tsv` so fresh installs do not auto-register targets before the user adds them explicitly.
- Add an idempotent `install.sh` script to link `~/.local/bin/cloud-sync`, bootstrap `~/.config/cloud-sync/` without overwriting existing user config, and verify `rclone` and `PATH` prerequisites, alongside a symmetric `uninstall.sh` wrapper (delegating to `cloud-sync uninstall`) that removes `~/.local/bin/cloud-sync` (when symlink) and lock files by default and optionally removes config and local backups with `--purge` without touching synced folders or `rclone` config/state.
- Add repository documentation:
  - `README.md` covering architecture, `rclone` installation, `rclone config` for Google Drive, `install.sh`, first-time `cloud-sync sync alexandria --init`, daily `cloud-sync sync <target>` / `cloud-sync all` usage, encrypted `rclone.conf` support, backup recovery and `cloud-sync clean-backups` cleanup, conflict resolution, and uninstalling via `cloud-sync uninstall` / `./uninstall.sh`.
  - `docs/google-drive-oauth-setup.md` capturing the Google Cloud **Personal mode** OAuth workflow (derived from `Publishing Rclone OAuth.pdf` and assuming an English Google Cloud Console UI), including direct Console links to create the Personal mode project and `Desktop app` Client ID/Client Secret, enable the Google Drive API, and **find the Client ID (and rotate/manage Client Secrets) again later in Google Cloud Console**.
- Add `.gitignore` to keep temporary/local artifacts out of Git.

## Capabilities

### New Capabilities
- `cloud-sync-cli`: Cloud-agnostic single-entrypoint `rclone bisync` CLI engine (`cloud-sync sync <target>`, `cloud-sync all`, and management subcommands), declarative target/config management, encrypted `rclone.conf` single-prompt unlocking with process-scoped `RCLONE_CONFIG_PASS`, data-loss protection (locking, sentinels, max-delete, conflict preservation, resilient recovery, 30-day local backup retention, on-demand backup cleanup), and user-local installation and uninstallation.
- `google-drive-provider`: Google Drive backend-specific sync flags (`--drive-skip-gdocs`), initial `alexandria` target mapping, `rclone` Google Drive remote setup workflow, and Google Cloud Personal mode OAuth setup and credential-lookup documentation with direct Console links.

### Modified Capabilities
<!-- None: greenfield repository with no existing capabilities. -->

## Impact

- **New repository files**: `bin/cloud-sync`, `install.sh`, `uninstall.sh`, `config.example.env`, `targets.example.tsv`, `README.md`, `docs/google-drive-oauth-setup.md`, `.gitignore`.
- **User-local filesystem paths created/used at install or runtime** (outside Git): `~/.local/bin/cloud-sync`, `~/.config/cloud-sync/{config.env,targets.tsv}`, `~/.cache/cloud-sync/<name>.lock`, `~/.local/share/cloud-sync-backups/<name>/<timestamp>/`, and `rclone`'s own `~/.cache/rclone/bisync/` and `~/.config/rclone/rclone.conf`.
- **External dependencies**: `bash` (4+), `rclone` (with `bisync` support), `flock` (`util-linux`), `find` (GNU findutils), and a Google Cloud account/project for the Google Drive OAuth Client ID.
- **Explicit non-goals for this change**: Implementing provider-specific setup or quirks for Proton Drive, CERNBox, or OneDrive (though `targets.tsv` and backend detection keep them cleanly extensible); automated background scheduling (`systemd --user` timers / `cron`).
