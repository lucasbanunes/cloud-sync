# cloud-sync-cli Specification

## Purpose

Provides a cloud-agnostic, user-local, single-entrypoint CLI (`cloud-sync`) that runs safe, manual bidirectional `rclone bisync` across declaratively registered cloud-to-local folder targets (`cloud-sync sync <target>`, `cloud-sync all`, and management subcommands).

## Requirements

### Requirement: Subcommand dispatch for single-target and batch sync
The CLI SHALL provide explicit `cloud-sync` subcommands so that `cloud-sync sync <target>` executes bidirectional sync for a registered `<target>`, `cloud-sync all` executes all registered targets sequentially, and management subcommands (`add`, `list`, `clean-backups`, `uninstall`, `--help`) operate directly through `cloud-sync` without creating per-target `sync-<target>` or `sync-all` symlinks.

#### Scenario: Invoke a single target via cloud-sync sync
- **WHEN** the user runs `cloud-sync sync alexandria` and `alexandria` is registered in `targets.tsv`
- **THEN** the CLI runs bidirectional sync for the `alexandria` remote and local paths

#### Scenario: Invoke an unregistered target
- **WHEN** the user runs `cloud-sync sync unknown` and `unknown` is not registered in `targets.tsv`
- **THEN** the CLI exits with a non-zero status and prints an actionable error naming the unknown target

#### Scenario: Invoke cloud-sync all with partial failure
- **WHEN** the user runs `cloud-sync all` with multiple registered targets and one target fails
- **THEN** the CLI continues syncing the remaining targets, prints a final per-target status summary (`OK`, `CONFLICT`, or `ERROR`), and exits with a non-zero status

### Requirement: Cloud-agnostic declarative target and configuration registry
The CLI SHALL read global defaults from `~/.config/cloud-sync/config.env` and target mappings from `~/.config/cloud-sync/targets.tsv` using `<name>\t<remote_spec>\t<local_path>` entries where `<remote_spec>` uses standard `rclone` `remote:path` syntax and `<local_path>` expands `$HOME` or leading `~`.

#### Scenario: Parse targets while ignoring comments and blank lines
- **WHEN** `targets.tsv` contains `#` comment lines, blank lines, and valid tab-separated target entries
- **THEN** the CLI ignores comments and blank lines and resolves each target's remote specification and expanded local directory path

#### Scenario: Register a new target via CLI
- **WHEN** the user runs `cloud-sync add <name> <remote_spec> <local_path>` with a valid target name not already present
- **THEN** the CLI appends the entry to `~/.config/cloud-sync/targets.tsv` without creating any `sync-<name>` symlink in `~/.local/bin`

#### Scenario: Reject duplicate or invalid target names
- **WHEN** the user runs `cloud-sync add` with a name that already exists, is reserved (`all`), or contains characters outside `[a-z0-9._-]`
- **THEN** the CLI rejects the request without modifying `targets.tsv` and exits with a non-zero status

#### Scenario: List configured targets
- **WHEN** the user runs `cloud-sync list`
- **THEN** `list` displays all configured targets with their remote and expanded local paths

### Requirement: First-time initialization and dry-run modes
The CLI SHALL support `--init` to bootstrap first-time bidirectional sync for a target and `--dry-run` (or `-n`) to preview sync operations without modifying files or deleting backups.

#### Scenario: Initialize a new target with sentinel and resync
- **WHEN** the user runs `cloud-sync sync <target> --init`
- **THEN** the CLI ensures the local directory exists, creates the local `RCLONE_TEST` sentinel file if missing, uploads the remote `RCLONE_TEST` sentinel non-destructively via `rclone copyto --ignore-existing` (creating it if absent and leaving any existing remote sentinel untouched without pre-probing via `rclone lsf`), and runs `rclone bisync --resync` with `--check-access` to establish the baseline listing

#### Scenario: Preview first-time initialization with --init --dry-run
- **WHEN** the user runs `cloud-sync sync <target> --init --dry-run`
- **THEN** the CLI does not create local or remote sentinel files, makes no `rclone lsf` probe calls, passes `--resync` and `--dry-run`, omits `--check-access` for the preview, and prints a notice that sentinel creation and `--check-access` were skipped for the dry-run preview

#### Scenario: Dry-run previews without side effects
- **WHEN** the user runs `cloud-sync sync <target> --dry-run` or `cloud-sync all --dry-run`
- **THEN** the CLI passes `--dry-run` to `rclone bisync`, does not retain an empty backup directory, and skips backup-expiration pruning

### Requirement: Data-loss protection for bidirectional sync
Every bidirectional sync execution SHALL enforce concurrency locking, sentinel verification, deletion limits, conflict preservation, and resilient recovery so interrupted or anomalous runs never silently destroy user data.

#### Scenario: Prevent concurrent runs on the same target
- **WHEN** a second `cloud-sync sync <target>` invocation starts while another run holds the lock for `<target>`
- **THEN** the second invocation aborts immediately with a non-zero status and reports that `<target>` is already syncing

#### Scenario: Guard against missing mount or mass deletion
- **WHEN** `rclone bisync` runs for a target
- **THEN** the CLI passes `--max-delete` (default `20`), `--conflict-resolve newer`, `--conflict-loser num`, `--resilient`, and `--recover`, and passes `--check-access` on every sync except `--init --dry-run`

#### Scenario: Report real rclone exit status and first-time init hint on failure
- **WHEN** `rclone bisync` exits with a non-zero status code
- **THEN** the CLI reports `rclone`'s actual non-zero exit code in the error message, and when `--init` was not passed and the local `RCLONE_TEST` sentinel is missing, prints a warning suggesting `cloud-sync sync <target> --init --dry-run && cloud-sync sync <target> --init`

#### Scenario: Surface conflict files after sync
- **WHEN** a sync run completes and one or more `*.conflict*` files exist in the target's local directory
- **THEN** the CLI prints a clear warning listing the conflict file paths so the user can review and reconcile them

### Requirement: Direct foreground rclone authentication pass-through
The CLI SHALL delegate encrypted `rclone.conf` unlocking directly to `rclone` by executing every `rclone` command in the foreground with terminal stdin, stdout, and stderr attached, and SHALL NOT prompt for, store, or export `RCLONE_CONFIG_PASS` or other credentials.

#### Scenario: Delegate encrypted rclone.conf prompting directly to rclone
- **WHEN** `rclone.conf` is encrypted and the user runs `cloud-sync sync <target>` or `cloud-sync all` interactively
- **THEN** the CLI runs each `rclone` command directly in the foreground without capturing stderr or passing `--ask-password=false`, allowing `rclone` to display its own password prompt and read directly from the user's terminal

#### Scenario: Never set or export RCLONE_CONFIG_PASS inside cloud-sync
- **WHEN** the user runs `cloud-sync sync <target>` or `cloud-sync all` without `RCLONE_CONFIG_PASS` set in the caller environment
- **THEN** `cloud-sync` never prompts for a password itself, never sets or exports `RCLONE_CONFIG_PASS` in its own process or child processes, never passes credentials on command-line arguments, and never writes credentials to disk

#### Scenario: Minimize prompt count by avoiding extra rclone helper calls
- **WHEN** the user runs `cloud-sync sync <target>` (normal or `--dry-run`) or `cloud-sync sync <target> --init --dry-run`
- **THEN** the CLI invokes `rclone` exactly once (`rclone bisync`) with no `rclone listremotes` or `rclone lsf` pre-calls, and during `cloud-sync sync <target> --init` invokes `rclone` at most twice (`rclone copyto --ignore-existing` and `rclone bisync`)

#### Scenario: Propagate rclone failure cleanly when non-interactive
- **WHEN** `rclone.conf` is encrypted and `cloud-sync sync <target>` is invoked non-interactively with closed stdin (e.g., `</dev/null`)
- **THEN** `rclone` exits non-zero upon EOF without hanging and the CLI reports `rclone`'s non-zero exit status

### Requirement: Timestamped local backups with automatic rolling retention
The CLI SHALL direct locally overwritten or deleted files during sync into `~/.local/share/cloud-sync-backups/<target>/<timestamp>/` and prune expired backup subdirectories older than `RETENTION_DAYS` (default `30`) after successful non-dry-run syncs.

#### Scenario: Preserve overwritten or removed local files
- **WHEN** `rclone bisync` overwrites or deletes a local file during a non-dry-run sync
- **THEN** the previous local copy is preserved inside `~/.local/share/cloud-sync-backups/<target>/<timestamp>/`

#### Scenario: Clean up empty backup directories
- **WHEN** a sync run completes without moving any local files into the timestamped backup directory
- **THEN** the CLI removes the empty timestamped directory

#### Scenario: Prune expired backups without affecting bisync state
- **WHEN** a non-dry-run sync succeeds and backup subdirectories under `~/.local/share/cloud-sync-backups/<target>/` are older than `RETENTION_DAYS`
- **THEN** the CLI deletes only subdirectories older than `RETENTION_DAYS`, leaving newer backups and `~/.cache/rclone/bisync/` state untouched

#### Scenario: Allow manual backup deletion
- **WHEN** the user manually deletes any subdirectory under `~/.local/share/cloud-sync-backups/<target>/`
- **THEN** subsequent `cloud-sync sync <target>` runs continue operating normally without requiring `--resync`

### Requirement: On-demand backup cleanup command
The CLI SHALL provide a `cloud-sync clean-backups [--yes|-y] [--dry-run|-n] [<target>]` subcommand that removes all local backup subdirectories under `~/.local/share/cloud-sync-backups/` (or only those for `<target>` when specified) without modifying synced target folders or `rclone bisync` state.

#### Scenario: Clean all backups with confirmation or --yes
- **WHEN** the user runs `cloud-sync clean-backups` (confirming the interactive prompt) or `cloud-sync clean-backups --yes`
- **THEN** the CLI removes all backup subdirectories under `~/.local/share/cloud-sync-backups/` and leaves synced folders and `~/.cache/rclone/bisync/` untouched

#### Scenario: Clean backups for a single target
- **WHEN** the user runs `cloud-sync clean-backups --yes <target>`
- **THEN** the CLI removes only backup subdirectories under `~/.local/share/cloud-sync-backups/<target>/` and leaves backups for other targets untouched

#### Scenario: Preview backup cleanup with --dry-run
- **WHEN** the user runs `cloud-sync clean-backups --dry-run`
- **THEN** the CLI lists the backup directories that would be removed without deleting any files

#### Scenario: Handle empty backup root cleanly
- **WHEN** the user runs `cloud-sync clean-backups` and no backup directories exist
- **THEN** the CLI prints a message indicating there are no backups to clean and exits with status `0`

### Requirement: Idempotent user-local installation
The repository SHALL provide an `install.sh` script that installs `~/.local/bin/cloud-sync`, bootstraps example configuration files into `~/.config/cloud-sync` without overwriting existing files, and reports missing prerequisites.

#### Scenario: Fresh installation
- **WHEN** the user runs `./install.sh` on a machine with no prior `~/.config/cloud-sync/` directory
- **THEN** `install.sh` creates `~/.local/bin/cloud-sync` (symlinked to `bin/cloud-sync`) without creating any `sync-*` symlinks, copies `config.example.env` and `targets.example.tsv` to `~/.config/cloud-sync/`, and verifies whether `rclone` and `~/.local/bin` are available in `PATH`

#### Scenario: Re-running installer preserves user configuration
- **WHEN** the user re-runs `./install.sh` after editing `~/.config/cloud-sync/config.env` or `targets.tsv`
- **THEN** `install.sh` updates `~/.local/bin/cloud-sync` without overwriting existing `config.env` or `targets.tsv` files

### Requirement: Safe user-local uninstallation
The CLI SHALL provide `cloud-sync uninstall [--purge] [--yes|-y] [--dry-run|-n]` and the repository SHALL provide a symmetric `uninstall.sh` wrapper that delegates to it, removing `~/.local/bin/cloud-sync` (when it is a symlink) and lock files in `~/.cache/cloud-sync` by default, optionally removing `~/.config/cloud-sync` and local backups under `BACKUP_ROOT` when `--purge` is passed, and never modifying synced target folders or `rclone` configuration/state.

#### Scenario: Default uninstall preserves user configuration and backups
- **WHEN** the user runs `cloud-sync uninstall` or `./uninstall.sh` without `--purge`
- **THEN** the command removes `~/.local/bin/cloud-sync` (when it is a symlink) and `~/.cache/cloud-sync/`, while leaving `~/.config/cloud-sync/`, `~/.local/share/cloud-sync-backups/`, synced target folders, `~/.config/rclone/`, and `~/.cache/rclone/bisync/` untouched

#### Scenario: Purge uninstall removes configuration and backups with confirmation or --yes
- **WHEN** the user runs `cloud-sync uninstall --purge` (confirming the interactive prompt) or `cloud-sync uninstall --purge --yes` (or `./uninstall.sh --purge --yes`)
- **THEN** the command removes `~/.local/bin/cloud-sync` (when it is a symlink), `~/.cache/cloud-sync/`, `~/.config/cloud-sync/`, and `$BACKUP_ROOT` (after validating safe paths), while leaving synced target folders and `rclone` configuration/state untouched

#### Scenario: Dry-run uninstall previews without side effects
- **WHEN** the user runs `cloud-sync uninstall --dry-run` or `cloud-sync uninstall --purge --dry-run`
- **THEN** the command lists every symlink and directory that would be removed without deleting any files

#### Scenario: Idempotent uninstall when already uninstalled
- **WHEN** the user runs `cloud-sync uninstall` or `./uninstall.sh` after the symlink and directories have already been removed
- **THEN** the command reports that nothing needs to be removed and exits with status `0`

#### Scenario: Preserve unrelated binaries and non-symlink cloud-sync in ~/.local/bin
- **WHEN** `~/.local/bin` contains unrelated executables, unrelated symlinks, or a non-symlink regular file named `cloud-sync`
- **THEN** uninstall removes only `~/.local/bin/cloud-sync` when it is a symlink, leaving all unrelated files and non-symlink executables untouched
