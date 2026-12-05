# Design

## Context

`cloud-sync` is a greenfield personal Linux utility repository designed to manage manual, bidirectional `rclone bisync` workflows across multiple folders and (over time) multiple cloud providers. See [proposal.md](./proposal.md) for motivation and [specs/cloud-sync-cli/spec.md](./specs/cloud-sync-cli/spec.md) and [specs/google-drive-provider/spec.md](./specs/google-drive-provider/spec.md) for behavioral contracts.

Constraints shaping this design:
- Runs manually on Linux (`bash` 4+, `flock`, GNU `find`, `rclone`) with zero background daemons and zero non-standard runtime dependencies (no Python/`jq` required).
- Personal target mappings (`targets.tsv`) and `rclone` credentials (`rclone.conf`) must stay strictly outside Git, while the repo stays clean and portable across machines.
- Google Drive is the only provider actively set up in this change, but the config format and backend flag dispatch must accommodate OneDrive, CERNBox (WebDAV/OwnCloud), and Proton Drive later without breaking existing targets.

## Goals / Non-Goals

**Goals:**
- Single source of truth for all sync safety logic (`bin/cloud-sync`) exposed through one clean `~/.local/bin/cloud-sync` entrypoint with explicit subcommands (`cloud-sync sync <target>`, `cloud-sync all`, `cloud-sync add`, `cloud-sync list`, `cloud-sync clean-backups`, `cloud-sync uninstall`).
- Strong defense-in-depth against accidental data loss in `rclone bisync` (locking, sentinel check, max-delete limit, conflict preservation, resilient recovery, and 30-day rolling local backups).
- Seamless support for password-encrypted `rclone.conf` files without hidden-prompt hangs or leaking credentials outside the active `cloud-sync` process.
- Provider-agnostic target registry (`remote:path`) with backend-aware flag injection (`--drive-skip-gdocs` only for `drive` remotes).
- Clear, self-contained documentation for `rclone` setup and Google Cloud Personal mode OAuth creation + future Client ID lookup with direct Console URLs.

**Non-Goals:**
- Background automation (`systemd --user` timers, `cron`, or desktop notifications).
- Provider-specific onboarding guides or workaround flags for Proton Drive, CERNBox, or OneDrive (deferred to future changes).
- Managing `rclone` OAuth secrets or `rclone.conf` inside this repository.

## Decisions

### 1. Single-entrypoint Bash CLI (`bin/cloud-sync`) installed to `~/.local/bin/cloud-sync`

```
  ~/workspaces/cloud-sync/                 ~/.local/bin/
  |-- bin/cloud-sync  <------------------- +-- cloud-sync (symlink)
  |-- install.sh
  |-- uninstall.sh
  |-- config.example.env
  |-- targets.example.tsv
  |-- docs/google-drive-oauth-setup.md     ~/.config/cloud-sync/
  +-- README.md                            |-- config.env
                                           +-- targets.tsv (outside Git)
```

- **Decision:** Implement one Bash script `bin/cloud-sync` symlinked solely at `~/.local/bin/cloud-sync`, dispatching explicit subcommands:
  - `cloud-sync sync <target> [--init] [--dry-run|-n] [--verbose|-v] [--help|-h]` -> syncs a single registered target.
  - `cloud-sync all [--dry-run|-n] [--verbose|-v] [--help|-h]` -> iterates over all targets in `targets.tsv`, passing through `--dry-run`/`-n` and `--verbose`/`-v`, continuing across failures, printing a final summary (`OK` / `CONFLICT` / `ERROR`), and exiting non-zero if any target failed.
  - `cloud-sync add <name> <remote_spec> <local_path>` -> validates and appends a target to `targets.tsv` (no symlink creation).
  - `cloud-sync list` -> prints configured targets with remote and expanded local paths.
  - `cloud-sync clean-backups [--yes|-y] [--dry-run|-n] [<target>]` -> cleans local backups on demand.
  - `cloud-sync uninstall [--purge] [--yes|-y] [--dry-run|-n]` -> removes `~/.local/bin/cloud-sync` (when symlink) and `$LOCK_DIR` by default, plus `$CONFIG_DIR` and `$BACKUP_ROOT` with `--purge`.
  - `uninstall.sh` -> thin repo-root wrapper (`exec "$REPO_ROOT/bin/cloud-sync" uninstall "$@"`) symmetric with `install.sh`, usable even if `~/.local/bin/cloud-sync` was already removed.
  - **Uninstall safety:** Removes only `$BIN_DIR/cloud-sync` (when it is a symlink) and `$LOCK_DIR` (after safe-path validation). With `--purge`, prompts for confirmation unless `--yes`/`-y` is given (and supports `--dry-run`/`-n` preview) before removing `$CONFIG_DIR` and `$BACKUP_ROOT` (after safe-path validation). Never touches unrelated files in `$BIN_DIR`, non-symlink `$BIN_DIR/cloud-sync`, synced target folders, `~/.config/rclone/`, or `~/.cache/rclone/bisync/`.
- **Rationale:** Zero code duplication across folders; keeps `~/.local/bin` uncluttered with a single predictable command (`cloud-sync`); editing `targets.tsv` manually takes effect immediately without regenerating symlinks.
- **Alternatives considered:**
  - *Multi-call `sync-<target>` / `sync-all` symlinks in `~/.local/bin`*: Rejected — clutters `~/.local/bin` with per-target symlinks and requires extra link-management commands (`install-links`) whenever targets change.
  - *One script per folder*: Rejected — duplicates complex `rclone bisync` flags and creates drift.
  - *Shell aliases/functions in `.bashrc`*: Rejected — brittle across shells (`bash`/`zsh`), unavailable to non-interactive callers, and mixes personal shell dotfiles with the sync repo.

### 2. Cloud-agnostic `targets.tsv` and zero-dependency backend detection

- **Decision:** Store targets in `${XDG_CONFIG_HOME:-$HOME/.config}/cloud-sync/targets.tsv` as tab-separated `<name>\t<remote_spec>\t<local_path>`, where `<remote_spec>` uses native `rclone` `remote:path` syntax (e.g., `gdrive:Documents/alexandria`). Expand leading `~` and `$HOME` in `<local_path>` using safe Bash parameter substitution (never `eval`). Validate `<name>` against `^[a-z0-9][a-z0-9._-]*$` and reject reserved name `all`.
- **Backend detection:** Extract remote name `${remote_spec%%:*}` and detect its backend type using `rclone listremotes --long --ask-password=false` (plain-text `<remote>: <type>` output parsed in pure Bash, requiring no `jq`, and never blocking on a swallowed password prompt). When type equals `drive`, append `--drive-skip-gdocs`.
- **Rationale:** Keeps the core engine cloud-agnostic today while preventing Google Docs/Sheets/Slides from causing false conflicts on Google Drive, and gives a clean extension point for future OneDrive/CERNBox/Proton Drive flags.
- **Alternatives considered:**
  - *Global `REMOTE="gdrive"` in `config.env`*: Rejected — breaks as soon as a second cloud provider is added.
  - *Always passing `--drive-skip-gdocs`*: Rejected — unnecessary noise and couples global invocation to Drive-specific flags.

### 3. `rclone bisync` safety flags, `--init` bootstrap, and per-target locking

- **Decision:** Wrap every target sync in `flock -n` on `${XDG_CACHE_HOME:-$HOME/.cache}/cloud-sync/<name>.lock` and invoke `rclone bisync "$remote_spec" "$local_path"` with:
  - `--check-access --check-filename "${CHECK_FILENAME:-RCLONE_TEST}"` (enforced on all runs except `--init --dry-run` when `$CHECK_FILENAME` is not yet present on both sides)
  - `--max-delete "${MAX_DELETE:-20}"`
  - `--conflict-resolve newer --conflict-loser num`
  - `--resilient --recover`
  - `--backup-dir2 "$backup_dir"` (timestamped per run: `YYYY-MM-DD_HH-MM-SS`)
  - Backend-specific flags (e.g., `--drive-skip-gdocs` for `drive`)
  - `--resync` only when `--init` is explicitly passed
  - `--dry-run` when `--dry-run` or `-n` is passed
- **`--init` bootstrap:** Ensures `$local_path` exists, creates `$local_path/$CHECK_FILENAME` if missing, and checks remote sentinel presence with `rclone lsf --ask-password=false` before copying the sentinel to `$remote_spec/$CHECK_FILENAME` via `rclone copyto` if not already present (using `copyto` rather than `touch` for broader backend compatibility), then runs `rclone bisync --resync`. When combined with `--dry-run`, skips sentinel creation and checks read-only whether `$CHECK_FILENAME` exists locally and remotely (`rclone lsf --ask-password=false`); if not yet present on both sides, omits `--check-access` with an explicit notice so the first-time preview succeeds without creating files.
- **Error reporting:** Capture `rclone`'s actual non-zero exit code (`rc=0; rclone "${bisync_args[@]}" || rc=$?`) instead of negating `$?` via `if ! rclone ...`, report that exit code on failure, and when `--init` was not passed and `$local_path/$CHECK_FILENAME` is missing, print an actionable warning suggesting `cloud-sync sync <target> --init --dry-run && cloud-sync sync <target> --init`.
- **Remote-side backups (`--backup-dir1`):** Intentionally omitted by default for Google Drive because Drive natively moves deletions to Google Drive Trash (30-day retention) and maintains file revision history for overwrites.
- **Post-run conflict scan:** After sync, scan `$local_path` for `*.conflict*` files and print a prominent warning listing each path.

### 4. Dedicated per-target local backup folders with 30-day rolling cleanup

- **Decision:** Store overwritten/deleted local files in `${XDG_DATA_HOME:-$HOME/.local/share}/cloud-sync-backups/<name>/<timestamp>/`. After each run:
  1. Remove `<timestamp>` immediately if empty (also on `--dry-run`).
  2. On a successful non-dry-run sync, prune expired timestamped directories older than `RETENTION_DAYS` (default `30`) via `find "$BACKUP_ROOT/$name" -mindepth 1 -maxdepth 1 -type d -mtime "+${RETENTION_DAYS}" -exec rm -rf {} +`.
- **On-demand purge (`cloud-sync clean-backups`):** Provide `cloud-sync clean-backups [--yes|-y] [--dry-run|-n] [<target>]` to remove all timestamped backup directories under `$BACKUP_ROOT` (or only under `$BACKUP_ROOT/<target>` when `<target>` is passed). Guard against unset or root `$BACKUP_ROOT` before deleting, display the matched backup directories and prompt for confirmation unless `--yes`/`-y` is given, support `--dry-run`/`-n` preview, exit `0` cleanly when no backups exist, and never touch synced folders or `~/.cache/rclone/bisync/`.
- **Rationale:** Keeps backups organized per target, prevents unbounded disk growth without requiring a background cron job, survives accidental desktop "Empty Trash" actions, and remains completely independent of `~/.cache/rclone/bisync/` so users can delete backups manually at any time.
- **Alternatives considered:**
  - *Temp directory + `gio trash`*: Rejected — vulnerable to reflexive "Empty Trash" clearing, requires desktop trash tooling, and "Restore" points back to `/tmp/` rather than the original target directory.

### 5. Structured Google Cloud Personal mode OAuth guide (`docs/google-drive-oauth-setup.md`)

- **Decision:** Distill `Publishing Rclone OAuth.pdf` into a concise, navigable Markdown guide at `docs/google-drive-oauth-setup.md` (linked from `README.md`), written assuming an English Google Cloud Console UI throughout and focused strictly on:
  1. Why **Personal mode** for personal `@gmail.com` accounts (locked to a single Google account, no 7-day refresh token expiry, no publishing/verification or unverified-app warning).
  2. Creating the Personal mode project & `rclone` `Desktop app` OAuth Client ID and Client Secret (`https://console.cloud.google.com/auth/overview/personal`) with `Use this client for an AI-powered agent` unchecked, saving Client ID & Secret immediately (`Download JSON` / password manager), and enabling Google Drive API (`https://console.cloud.google.com/apis/library` / `https://console.cloud.google.com/apis/library/drive.googleapis.com`).
  3. **Finding your Client ID again later (and rotating a lost Client Secret)** with direct links to `https://console.cloud.google.com/auth/clients` and legacy `https://console.cloud.google.com/apis/credentials`, reminding to select the Personal mode project (`personal-mode-app`).
- **Note on `Publishing Rclone OAuth.pdf`:** Leave the user's existing PDF untouched during implementation unless the user later chooses to remove it; `docs/google-drive-oauth-setup.md` serves as the maintained, searchable source of truth.

### 6. Automated offline test coverage via mock `rclone`

- **Decision:** Include a lightweight Bash test script (e.g., `tests/test-cloud-sync.sh`) that runs against an isolated temporary `HOME` / `XDG_*` environment with a mock `rclone` executable on `PATH`, validating subcommand dispatch (`cloud-sync sync`, `cloud-sync all`, `add`, `list`, `clean-backups`, `uninstall`), absence of `sync-*` symlinks, `targets.tsv` parsing, `add` validation, Drive vs non-Drive flag selection, `--dry-run`, `--init` (including `--init --dry-run` sentinel-aware `--check-access` omission vs. real `--init` enforcing `--check-access`), real non-zero `rclone` exit-code reporting, `cloud-sync all` partial-failure summaries, `flock` concurrency rejection, conflict warnings, encrypted `rclone.conf` unlock / retry / non-interactive fast-fail / `RCLONE_CONFIG_PASS` process-lifetime and zero-persistence assertions, 30-day backup pruning, `cloud-sync clean-backups`, and `cloud-sync uninstall` / `./uninstall.sh` without requiring live Google Drive credentials.

### 7. Encrypted `rclone.conf` single-prompt unlocking

- **Decision:** Call `ensure_rclone_unlocked` once before syncing in `cmd_sync` and `cmd_all`:
  1. Probe `rclone listremotes --long --ask-password=false 2>&1`. If it succeeds, return immediately (unencrypted config, or `RCLONE_CONFIG_PASS` / `RCLONE_PASSWORD_COMMAND` already active).
  2. If the error indicates an encrypted config (`unable to decrypt configuration` / `RCLONE_CONFIG_PASS`), verify an interactive terminal is available (otherwise fail fast with an actionable error mentioning `RCLONE_CONFIG_PASS` / `RCLONE_PASSWORD_COMMAND` instead of hanging).
  3. Prompt up to 3 times using silent input (`read -r -s`) on stderr/tty, validate each attempt via `RCLONE_CONFIG_PASS="$pass" rclone listremotes --long --ask-password=false >/dev/null 2>&1`, and on success `export RCLONE_CONFIG_PASS="$pass"` strictly within the running `bin/cloud-sync` process.
- **Rationale:** Prevents internal helper calls (`listremotes`, `lsf`) from swallowing `rclone`'s stderr password prompt and hanging silently, avoids prompting multiple times across a single sync or `cloud-sync all` run, keeps the password out of CLI arguments and disk files, and guarantees `RCLONE_CONFIG_PASS` disappears automatically when the `cloud-sync` process exits.

## Risks / Trade-offs

- **[`rclone` version lacks `bisync` or `--recover`/`--conflict-resolve` flags]** -> Distro packages on older Linux releases occasionally ship outdated `rclone`. Mitigation: `README.md` recommends installing the official `rclone` release (and checking `rclone version`), and `bin/cloud-sync` verifies `rclone` is installed before running.
- **[First `--init` merges both sides; user expects one-way copy]** -> `--resync` copies files missing from either side without deleting. Mitigation: Document `--init --dry-run` in `README.md` so users can preview the initial merge before committing.
- **[Google Cloud Console UI labels or URLs shift over time]** -> Google migrated OAuth screens from *APIs & Services -> OAuth consent screen / Credentials* to *Google Auth Platform -> Audience / Clients*. Mitigation: Include both the current `Google Auth Platform` direct URLs (`.../auth/clients`, `.../auth/overview/personal`) and the legacy `.../apis/credentials` fallback link.
- **[Manual backup cleanup happens only when sync runs]** -> If a target is never synced for months, its old backups remain until the next sync. Mitigation: Acceptable for manual usage; users can clear all backups anytime with `cloud-sync clean-backups` (or delete directories under `~/.local/share/cloud-sync-backups/<name>/` manually).

## Migration Plan

Greenfield setup — no migration from prior scripts is required:
1. Install `rclone` on the host machine.
2. Create (or locate) the Personal mode Google Cloud OAuth Client ID & Secret following `docs/google-drive-oauth-setup.md`.
3. Configure the `gdrive` remote via `rclone config`.
4. Run `./install.sh` from the `cloud-sync` repository.
5. Register your desired folder(s) with `cloud-sync add` (e.g., `cloud-sync add alexandria "gdrive:Documents/alexandria" '$HOME/Documents/alexandria'`), then preview and initialize: `cloud-sync sync alexandria --init --dry-run`, then `cloud-sync sync alexandria --init`.
6. Use `cloud-sync sync <target>` or `cloud-sync all` manually going forward.
