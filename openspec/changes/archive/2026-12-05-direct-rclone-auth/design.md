# Design

## Context

`bin/cloud-sync` currently handles encrypted `rclone.conf` files by prompting interactively inside `ensure_rclone_unlocked` and running `export RCLONE_CONFIG_PASS="$pass"` for the lifetime of the `cloud-sync` process, while also invoking two captured-output `rclone` helper commands (`rclone listremotes --long --ask-password=false` in `detect_remote_backend`, and `rclone lsf --ask-password=false` during `--init` / `--init --dry-run`). See [proposal.md](./proposal.md) for security and maintenance motivation, and [specs/cloud-sync-cli/spec.md](./specs/cloud-sync-cli/spec.md) and [specs/google-drive-provider/spec.md](./specs/google-drive-provider/spec.md) for behavioral contracts.

Constraints shaping this design:
- Keep `bin/cloud-sync` strictly zero-secret: never read, store, pass, or export `rclone` credentials, and add zero extra auth/keyring abstractions to maintain.
- Ensure every `rclone` call runs directly in the foreground with stdin, stdout, and stderr attached to the user's terminal so `rclone`'s native password prompt is never swallowed or hung.
- Preserve all `rclone bisync` data-loss protections (`flock`, `--check-access`, `--max-delete`, conflict preservation, `--resilient --recover`, and 30-day rolling local backups).

## Goals / Non-Goals

**Goals:**
- Remove all password-prompting and `RCLONE_CONFIG_PASS` / `RCLONE_PASSWORD_COMMAND` handling from `bin/cloud-sync`, reducing attack surface (eliminating `/proc/<pid>/environ` exposure caused by `cloud-sync`).
- Remove `rclone listremotes` and `rclone lsf` helper calls so normal `cloud-sync sync` and `cloud-sync sync --init --dry-run` each execute exactly **1** foreground `rclone` call (`bisync`), and one-time `--init` executes **2** foreground `rclone` calls (`copyto --ignore-existing` and `bisync`).
- Keep `bin/cloud-sync` 100% provider-agnostic by moving Google Drive's `skip_gdocs = true` setting into `rclone.conf` and documenting it in a dedicated **Cloud-Specific Details & Config** section in `README.md`.
- Keep offline test coverage (`tests/test-cloud-sync.sh`) comprehensive without requiring live Google Drive credentials.

**Non-Goals:**
- Integrating with OS keyrings (`secret-tool`, GNOME Keyring, KWallet), password managers (`pass`, Bitwarden, 1Password), or adding any credential-caching layer.
- Changing `targets.tsv` schema or adding per-target backend/flag columns.
- Changing `rclone bisync` safety flags, backup retention, `clean-backups`, or `uninstall` behavior.

## Decisions

### 1. Direct foreground `rclone` pass-through (remove `ensure_rclone_unlocked`)

```
Before:
  cloud-sync -> read -s pass -> export RCLONE_CONFIG_PASS="$pass"
             -> rclone / find / rm / flock (all inherit RCLONE_CONFIG_PASS in /proc/<pid>/environ)

After:
  cloud-sync -> (zero password code; no RCLONE_CONFIG_PASS exported)
             -> rclone bisync (foreground stdin/stdout/stderr attached directly to terminal)
```

- **Decision:** Delete `ensure_rclone_unlocked` (and its `cmd_sync` / `cmd_all` call sites and `CLOUD_SYNC_ALLOW_NONTTY_PASS` test hook). Every remaining `rclone` invocation runs directly in the foreground without `$(...)` output capture, without stderr redirection, and without `--ask-password=false`.
- **Rationale:** The user's password travels straight from the terminal (`tty`) into `rclone`'s own memory without ever entering `/proc/<pid>/environ` or Bash variables, and deletes ~75 lines of custom auth code. Non-interactive invocations with closed stdin (`</dev/null`) receive EOF in `rclone` and exit non-zero cleanly without hanging.
- **Alternatives considered:**
  - *Keep `RCLONE_CONFIG_PASS` scoped per-command (`RCLONE_CONFIG_PASS="$pass" rclone ...`)*: Rejected — still exposes the password in `/proc/<rclone_pid>/environ` for the entire duration of the sync and retains custom prompting code in Bash.
  - *Document/integrate OS keyring via `RCLONE_PASSWORD_COMMAND`*: Rejected — adds extra setup/maintenance surface that the user explicitly wants to avoid.

### 2. Move provider-specific tuning into `rclone.conf` (remove `detect_remote_backend`)

- **Decision:** Delete `detect_remote_backend` (`rclone listremotes --long --ask-password=false`) and remove `if [[ "$backend" == "drive" ]]; then bisync_args+=(--drive-skip-gdocs); fi` from `run_target_sync`. Move `skip_gdocs = true` into the `[gdrive]` section of `rclone.conf`, configured via:
  ```bash
  rclone config update gdrive skip_gdocs=true config_refresh_token=false
  ```
  and verified via `rclone config redacted gdrive`.
- **Rationale:** `detect_remote_backend` existed solely for `--drive-skip-gdocs`. Removing it eliminates an extra `rclone` call (halving password prompts on normal syncs and `cloud-sync all`) and keeps `bin/cloud-sync` completely cloud-agnostic as OneDrive, CERNBox, or Proton Drive remotes are added later—each backend carries its own native options in `rclone.conf`.
- **Alternatives considered:**
  - *Add a 4th backend/flags column to `targets.tsv`*: Rejected — duplicates configuration that `rclone.conf` already models natively per remote.
  - *Keep `rclone listremotes --long`*: Rejected — forces a second password prompt on every `cloud-sync sync` and `2x` prompts per target on `cloud-sync all`.

### 3. Eliminate captured `rclone lsf` calls on `--init` and `--init --dry-run`

- **Decision:**
  - **On `--init` (non-dry-run):** Replace `rclone lsf` + conditional `rclone copyto` with a single foreground call:
    ```bash
    rclone copyto --ignore-existing "$local_sentinel" "$remote_sentinel"
    ```
    If the remote sentinel does not exist, `rclone` uploads it (creating remote parent directories as needed); if it already exists (e.g., initializing a second machine against an existing remote folder), `rclone` skips it and exits `0` without overwriting.
  - **On `--init --dry-run`:** Always skip local/remote sentinel creation and omit `--check-access` with a clear notice (`[dry-run] Init mode: skipping sentinel creation and --check-access preview.`), avoiding any `rclone lsf` probe. Real `--init` and all normal syncs (including normal `--dry-run`) continue to enforce `--check-access`.
- **Prompt-count matrix with encrypted `rclone.conf`:**

```
Command                             rclone invocations (= prompts)   Captured output?
-------------------------------------------------------------------------------------
cloud-sync sync <target>            1x (bisync)                      No
cloud-sync sync <target> --dry-run  1x (bisync --dry-run)            No
cloud-sync sync <target> --init -n  1x (bisync --resync --dry-run)   No
cloud-sync sync <target> --init     2x (copyto --ignore-existing,    No
                                        bisync --resync)
cloud-sync all (N targets)          Nx (1x bisync per target)        No
```

- **Rationale:** Removes the last remaining captured-output `rclone` calls, guarantees zero swallowed password prompts, and cuts `--init` prompts from 4 to 2 (and `--init --dry-run` from 3 to 1).
- **Alternatives considered:**
  - *Keep `rclone lsf` without `2>/dev/null`*: Rejected — causes an extra password prompt during `--init`, prints noisy `directory not found` errors to stderr on the normal first-time path, and `|| true` would silently swallow wrong-password or Ctrl+C failures on `lsf`.

### 4. Dedicated **Cloud-Specific Details & Config** section in `README.md`

- **Decision:** Add a top-level **Cloud-Specific Details & Config** section to `README.md` with a **Google Drive (`gdrive`)** subsection explaining why native Google Docs/Sheets/Slides should be skipped during `rclone bisync`, showing `rclone config update gdrive skip_gdocs=true config_refresh_token=false` (noting why `config_refresh_token=false` prevents browser OAuth re-authentication), and showing `rclone config redacted gdrive` to verify. Reference this section from Step 2 ("Configure the Google Drive Remote"), and rewrite the **Encrypted `rclone.conf` Support** section to describe direct `rclone` terminal prompting without env-var caching or keyring integration.
- **Rationale:** Provides a clean, extensible home for future provider notes (OneDrive, CERNBox, Proton Drive) and prevents users from forgetting `skip_gdocs = true` on new machines.

### 5. Offline test suite alignment (`tests/test-cloud-sync.sh`)

- **Decision:** Update the mock `rclone` shim and tests in `tests/test-cloud-sync.sh`:
  - Verify `cloud-sync sync`, `cloud-sync all`, and `cloud-sync sync --init --dry-run` make zero `listremotes` or `lsf` calls and never inject `--drive-skip-gdocs`.
  - Verify `cloud-sync sync --init` calls `rclone copyto --ignore-existing` and enforces `--check-access`, while `--init --dry-run` omits `copyto` and `--check-access`.
  - Replace the `ensure_rclone_unlocked` tests with direct pass-through tests verifying: (a) `cloud-sync` never sets or exports `RCLONE_CONFIG_PASS` in itself or child `rclone` processes; (b) `rclone` receives stdin directly from the caller (simulated interactive prompt reading from stdin and succeeding on `sync` and `all`); (c) wrong password / non-interactive EOF (`</dev/null`) propagates `rclone`'s non-zero exit status cleanly without hanging; and (d) no password appears in CLI arguments or any file under `$HOME`.

## Risks / Trade-offs

- **[User forgets `skip_gdocs = true` in `rclone.conf` on a new machine]** -> Native Google Docs/Sheets/Slides could trigger `rclone bisync` errors or spurious conflicts. Mitigation: Document `rclone config update gdrive skip_gdocs=true config_refresh_token=false` both inline in Step 2 of `README.md` and in the dedicated **Cloud-Specific Details & Config** section, with `rclone config redacted gdrive` as a quick verification step.
- **[Multiple password prompts during `cloud-sync all` with encrypted `rclone.conf`]** -> Each target invokes `rclone bisync` once, so `N` targets prompt `N` times. Mitigation: Accepted explicit trade-off for stronger security (zero `RCLONE_CONFIG_PASS` exposure and zero credential-handling code in `cloud-sync`); prompt count is already minimized to the theoretical minimum of 1 per `rclone bisync` process.
- **[`--init --dry-run` omits `--check-access` even if sentinels already exist]** -> A mistyped remote path during `--init --dry-run` would preview copying all files rather than failing on a missing sentinel. Mitigation: Acceptable because `--init --dry-run` is strictly read-only and inspecting the preview output is its purpose; real `--init` and all subsequent syncs enforce `--check-access`.

## Migration Plan

1. For existing `gdrive` remotes, run once on each machine:
   ```bash
   rclone config update gdrive skip_gdocs=true config_refresh_token=false
   rclone config redacted gdrive
   ```
   Confirm `skip_gdocs = true` appears under `[gdrive]`.
2. Pull the updated `cloud-sync` repository (`~/.local/bin/cloud-sync` is symlinked to `bin/cloud-sync`, so no reinstall is needed).
3. Run `cloud-sync sync <target> --dry-run` to confirm a single direct `rclone` prompt and clean preview.
4. **Rollback:** Reverting the Git commit restores `ensure_rclone_unlocked` and `detect_remote_backend` immediately; leaving `skip_gdocs = true` in `rclone.conf` is harmless if rolled back.
