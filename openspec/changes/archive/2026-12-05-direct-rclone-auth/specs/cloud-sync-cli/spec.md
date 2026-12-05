# Spec Delta: cloud-sync-cli

## MODIFIED Requirements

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

## ADDED Requirements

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

## REMOVED Requirements

### Requirement: Encrypted rclone configuration support
**Reason**: Prompting inside `cloud-sync` and exporting `RCLONE_CONFIG_PASS` exposed the `rclone` configuration password in `/proc/<pid>/environ` to same-UID processes (including unrelated child commands like `find`, `rm`, and `flock`) and required custom password-handling code. Delegating prompting directly to foreground `rclone` eliminates credential handling and environment-variable exposure in `cloud-sync`.
**Migration**: Run `cloud-sync sync <target>` or `cloud-sync all` interactively and enter the configuration password directly at `rclone`'s native prompt (`1x` for `sync`, `2x` for one-time `--init`, `1x` per target for `all`).
