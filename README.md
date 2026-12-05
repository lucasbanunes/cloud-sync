# cloud-sync

Manual, safe, bidirectional cloud-to-local folder synchronization for Linux built on top of `rclone bisync`.

- **One shared Bash engine** ([`bin/cloud-sync`](bin/cloud-sync)) installed into `~/.local/bin/cloud-sync` with explicit subcommands (`cloud-sync sync <target>`, `cloud-sync all`, `cloud-sync add`, `cloud-sync list`, `cloud-sync clean-backups`, `cloud-sync uninstall`) and zero script duplication.
- **Cloud-agnostic target registry** (`~/.config/cloud-sync/targets.tsv`) using standard `rclone` `remote:path` syntax—starting with Google Drive (`gdrive`) and ready for future remotes (OneDrive, CERNBox, Proton Drive).
- **Encrypted `rclone.conf` support**: prompts once interactively per run with hidden input (or honors `RCLONE_CONFIG_PASS` / `RCLONE_PASSWORD_COMMAND`), scopes `RCLONE_CONFIG_PASS` strictly to the active `cloud-sync` process, and fails fast when non-interactive.
- **Defense-in-depth data-loss protection**: per-target `flock` locking, `--check-access` (`RCLONE_TEST` sentinel), `--max-delete` safety breaker (default `20%`), `--conflict-resolve newer --conflict-loser num`, `--resilient --recover`, Google Drive `--drive-skip-gdocs`, post-run `*.conflict*` reporting, and 30-day rolling timestamped local backups.

---

## Architecture Overview

```text
cloud-sync/ (this repository)              ~/.local/bin/
├── bin/cloud-sync  <--------------------- └── cloud-sync (symlink)
├── install.sh
├── uninstall.sh
├── config.example.env
├── targets.example.tsv
├── docs/google-drive-oauth-setup.md       ~/.config/cloud-sync/ (outside Git)
├── tests/test-cloud-sync.sh               ├── config.env
└── README.md                              └── targets.tsv

Runtime directories (outside Git):
  ~/.cache/cloud-sync/<target>.lock                          # per-target flock locks
  ~/.local/share/cloud-sync-backups/<target>/<timestamp>/    # overwritten/deleted local files
  ~/.cache/rclone/bisync/                                    # rclone bisync listing state
```

`cloud-sync` is a single entrypoint installed at `~/.local/bin/cloud-sync`. At runtime, `bin/cloud-sync` looks up `<target>` in `~/.config/cloud-sync/targets.tsv`, unlocks an encrypted `rclone.conf` once if needed, detects the remote backend type via `rclone listremotes --long --ask-password=false` (applying `--drive-skip-gdocs` only when the remote type is `drive`), and executes `rclone bisync` with all safety guards enabled.

---

## First-Time Machine Setup

### 1. Install `rclone`

Install the official current `rclone` release (older Linux distro packages sometimes lack modern `bisync` flags like `--recover` and `--conflict-resolve`):

```bash
sudo -v ; curl https://rclone.org/install.sh | sudo bash
rclone version
```

Make sure `flock` (`util-linux`, pre-installed on standard Linux distros) and `bash` 4+ are available.

### 2. Configure the Google Drive Remote (`gdrive`)

Before running `rclone config`, create (or locate) your personal Google Cloud **Personal mode** OAuth **Client ID** and **Client Secret** and enable the Google Drive API by following:

- **[`docs/google-drive-oauth-setup.md`](docs/google-drive-oauth-setup.md)** — step-by-step Personal mode OAuth setup and direct Console links to find your Client ID again later
- Official reference: [https://rclone.org/drive/#making-your-own-client-id](https://rclone.org/drive/#making-your-own-client-id)

Then configure the `gdrive` remote:

```bash
rclone config
```

Recommended answers during `rclone config`:
- `n` (New remote) -> name: **`gdrive`**
- Storage type: **`drive`** (Google Drive)
- `client_id`: paste your Personal mode OAuth Client ID
- `client_secret`: paste your Personal mode OAuth Client Secret
- `scope`: **`1`** (Full access to all files, excluding Application Data Folder)
- `service_account_file`: leave blank
- Edit advanced config: **`n`**
- Use web browser to automatically authenticate: **`y`** (sign in with your personal `@gmail.com` account)
- Configure as Shared Drive (Team Drive): **`n`**
- Confirm (`y`) and quit (`q`)

Verify the remote works:

```bash
rclone listremotes --long
rclone lsd gdrive:Documents
```

### 3. Install `cloud-sync`

From this repository root, run the idempotent installer:

```bash
./install.sh
```

What `./install.sh` does:
1. Creates `~/.local/bin` and `~/.config/cloud-sync`.
2. Copies [`config.example.env`](config.example.env) -> `~/.config/cloud-sync/config.env` and [`targets.example.tsv`](targets.example.tsv) -> `~/.config/cloud-sync/targets.tsv` **only if they do not already exist** (re-running `./install.sh` preserves your edits; fresh installs start with no active targets because all entries in `targets.example.tsv` are commented examples).
3. Symlinks `~/.local/bin/cloud-sync` -> `<repo>/bin/cloud-sync`.
4. Warns if `rclone` is missing or `~/.local/bin` is not in your `PATH`.

If `~/.local/bin` is not in your `PATH`, add it to `~/.bashrc` or `~/.zshrc`:

```bash
export PATH="$HOME/.local/bin:$PATH"
```

### 4. Register and Initialize Your First Target (e.g., `alexandria`)

Add the folder you want to sync using `cloud-sync add`, then initialize it with `--init`. The `--init` flag creates the `RCLONE_TEST` sentinel on both the local and remote roots (if missing) and runs `rclone bisync --resync` to establish the baseline listing.

> **Important:** `--resync` merges both sides (copying files missing from either side without deleting). Preview with `--dry-run` first!

```bash
# 1. Register the target in ~/.config/cloud-sync/targets.tsv
cloud-sync add alexandria "gdrive:Documents/alexandria" '$HOME/Documents/alexandria'

# 2. Preview what initial sync would do (no files modified)
cloud-sync sync alexandria --init --dry-run

# 3. Run the actual first-time initialization
cloud-sync sync alexandria --init

# 4. Verify normal incremental sync with a dry run
cloud-sync sync alexandria --dry-run
```

---

## Daily Usage

### Sync a Single Folder

```bash
cloud-sync sync alexandria              # bidirectional sync for alexandria
cloud-sync sync alexandria --dry-run    # preview changes without modifying files or backups (-n also works)
cloud-sync sync alexandria --verbose    # verbose rclone output (-v also works)
```

### Sync All Registered Targets

```bash
cloud-sync all                          # sync all targets in targets.tsv sequentially
cloud-sync all --dry-run                # preview all targets (-n also works)
cloud-sync all --verbose                # verbose rclone output (-v also works)
```

If one target fails during `cloud-sync all`, remaining targets still run, a final summary table (`OK`, `CONFLICT`, or `ERROR`) is printed, and `cloud-sync all` exits non-zero.

---

## Encrypted `rclone.conf` Support

If you protect `~/.config/rclone/rclone.conf` with a configuration password (`rclone config` -> `s` **Set configuration password**), `cloud-sync` handles unlocking cleanly without hanging on swallowed prompts:

- **Single interactive prompt per run:** When `RCLONE_CONFIG_PASS` and `RCLONE_PASSWORD_COMMAND` are unset, `cloud-sync sync` and `cloud-sync all` prompt once with hidden input (allowing up to 3 attempts) and reuse that unlocked session across every `rclone` invocation in the run (including all targets in `cloud-sync all`).
- **Process-scoped credentials:** The prompted password is exported as `RCLONE_CONFIG_PASS` strictly for the active `cloud-sync` process and its child `rclone` calls. It is never passed on command-line arguments, never written to disk, and is automatically absent in your shell environment as soon as `cloud-sync` exits (on both success and failure).
- **Pre-set environment variables:** If `RCLONE_CONFIG_PASS` or `RCLONE_PASSWORD_COMMAND` is already set in your environment, `cloud-sync` unlocks `rclone` with zero interactive prompts.
- **Non-interactive safety:** Internal helper calls (`rclone listremotes --long`, `rclone lsf`) pass `--ask-password=false`. If no interactive terminal is available and neither environment variable is set, `cloud-sync` exits immediately with an actionable error instead of hanging.

---

## Managing Targets

### List Configured Targets

```bash
cloud-sync list
```

### Add a New Folder (Google Drive or Another Cloud Provider)

```bash
cloud-sync add <name> <remote_spec> <local_path>
```

Examples:

```bash
# Another Google Drive folder
cloud-sync add papers "gdrive:Documents/papers" '$HOME/Documents/papers'

# Future non-Drive remote (after configuring 'onedrive' in rclone config)
cloud-sync add work "onedrive:Work" '$HOME/Documents/work'
```

`cloud-sync add` validates the target name (`^[a-z0-9][a-z0-9._-]*$`, rejecting `all` and duplicates) and appends the tab-separated entry to `~/.config/cloud-sync/targets.tsv`. Initialize the new target with `cloud-sync sync <name> --init --dry-run` followed by `cloud-sync sync <name> --init`.

Manual edits to `~/.config/cloud-sync/targets.tsv` take effect immediately on the next `cloud-sync` command.

---

## Backups & Recovery

Whenever `rclone bisync` overwrites or deletes a local file during a non-dry-run sync, the previous local copy is preserved in:

```text
~/.local/share/cloud-sync-backups/<target>/<YYYY-MM-DD_HH-MM-SS>/
```

- **Empty run cleanup:** If no local files were overwritten or deleted during a run, its empty timestamped directory is removed immediately.
- **Automatic rolling retention:** After each successful non-dry-run sync, backup directories older than `RETENTION_DAYS` (default `30` days, configurable in `~/.config/cloud-sync/config.env`) are automatically pruned for that target.
- **Safe manual deletion:** Local backups are completely independent of `~/.cache/rclone/bisync/`. You can delete any backup folder manually without affecting future syncs or needing `--resync`.
- **Remote side (Google Drive):** Deleted remote files go to Google Drive Trash (30-day retention) and overwritten files keep Google Drive version history.

### Recover a Local File

Copy the file back from `~/.local/share/cloud-sync-backups/<target>/<timestamp>/` into your target directory and run `cloud-sync sync <target>`.

### Purge Backups On Demand (`cloud-sync clean-backups`)

```bash
cloud-sync clean-backups --dry-run            # preview all backup dirs that would be deleted
cloud-sync clean-backups                      # interactively confirm and delete all backups
cloud-sync clean-backups --yes                # delete all backups without prompting (-y also works)
cloud-sync clean-backups --yes alexandria     # delete backups only for 'alexandria'
```

`clean-backups` never modifies synced target folders or `~/.cache/rclone/bisync/`.

---

## Resolving Conflicts (`*.conflict*`)

If the same file is edited on both sides between syncs, `rclone bisync` keeps the newer copy under the original filename and saves the older copy alongside it as `*.conflict1` (via `--conflict-resolve newer --conflict-loser num`). After each sync, `cloud-sync` scans the local directory and prints a warning listing every `*.conflict*` file.

To resolve a conflict:
1. Inspect the original file and its `*.conflict*` sibling(s).
2. Merge any changes you want to keep into the original file.
3. Delete the `*.conflict*` file(s).
4. Run `cloud-sync sync <target>` again so the cleanup propagates to the remote.

---

## Uninstalling

Remove `cloud-sync` from your user environment with either `cloud-sync uninstall` or the repository wrapper [`uninstall.sh`](uninstall.sh) (which works even after `~/.local/bin/cloud-sync` has already been removed):

```bash
# Preview what would be removed without deleting anything (-n also works)
cloud-sync uninstall --dry-run
./uninstall.sh --purge --dry-run

# Default uninstall: removes ~/.local/bin/cloud-sync (when symlink) and lock dir (~/.cache/cloud-sync)
cloud-sync uninstall
# or from the repository root:
./uninstall.sh

# Full purge: also removes ~/.config/cloud-sync and local backups (~/.local/share/cloud-sync-backups)
./uninstall.sh --purge          # asks for interactive confirmation
./uninstall.sh --purge --yes    # skips confirmation prompt (-y also works)
```

What is removed vs. preserved:
- **Default uninstall** removes `~/.local/bin/cloud-sync` (when it is a symlink) and `~/.cache/cloud-sync/`. It preserves `~/.config/cloud-sync/` and `~/.local/share/cloud-sync-backups/`.
- **`--purge`** additionally removes `~/.config/cloud-sync/` and `BACKUP_ROOT` (`~/.local/share/cloud-sync-backups/` by default) after safe-path checks and confirmation (unless `--yes`/`-y` is passed).
- **Always preserved:** your synced target folders (e.g., `~/Documents/alexandria`), `rclone` configuration (`~/.config/rclone/`), `rclone bisync` state (`~/.cache/rclone/bisync/`), and any unrelated executables or symlinks in `~/.local/bin/`.
- **Idempotent:** re-running `cloud-sync uninstall` or `./uninstall.sh` when already uninstalled prints a message and exits `0`.

---

## Running Automated Tests

An offline test suite verifies installation, uninstallation, single-entrypoint `cloud-sync` subcommand dispatch (with zero `sync-*` symlinks), encrypted `rclone.conf` unlocking and `RCLONE_CONFIG_PASS` process-lifetime isolation, target validation, Google Drive vs non-Drive flags, `--init`, `--dry-run`, `flock` concurrency protection, conflict warnings, `cloud-sync all` reporting, 30-day backup pruning, and `clean-backups` using an isolated temporary `HOME` and a mock `rclone` shim:

```bash
bash tests/test-cloud-sync.sh
```
