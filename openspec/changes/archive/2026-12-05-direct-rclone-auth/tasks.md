# Tasks

## 1. Direct Foreground `rclone` Invocation & Provider-Agnostic Sync (`bin/cloud-sync`)

- [x] 1.1 Remove `ensure_rclone_unlocked` and its call sites in `cmd_sync` and `cmd_all` (including all `RCLONE_CONFIG_PASS`, `RCLONE_PASSWORD_COMMAND`, and `CLOUD_SYNC_ALLOW_NONTTY_PASS` handling) from `bin/cloud-sync`, and verify via `grep -nE 'ensure_rclone_unlocked|RCLONE_CONFIG_PASS|RCLONE_PASSWORD_COMMAND|CLOUD_SYNC_ALLOW_NONTTY_PASS|--ask-password' bin/cloud-sync` that zero matches remain.
- [x] 1.2 Remove `detect_remote_backend`, its `rclone listremotes` call, and `--drive-skip-gdocs` injection from `bin/cloud-sync`, and verify via `grep -nE 'detect_remote_backend|listremotes|--drive-skip-gdocs' bin/cloud-sync` that zero matches remain and `bash -n bin/cloud-sync` exits `0`.
- [x] 1.3 Simplify `--init` and `--init --dry-run` in `run_target_sync` (`bin/cloud-sync`) to remove all `rclone lsf` calls, upload the remote sentinel with `rclone copyto --ignore-existing "$local_sentinel" "$remote_sentinel"` during real `--init`, and always skip sentinel creation and `--check-access` (with an info notice) during `--init --dry-run`; verify `grep -n 'rclone lsf' bin/cloud-sync` returns zero matches and `bash -n bin/cloud-sync` exits `0`.
- [x] 1.4 Update `tests/test-cloud-sync.sh` (`install_mock_rclone`, `test_task_2_2_bisync_execution`, and encrypted-config tests) to assert: zero `listremotes`/`lsf` calls, zero `--drive-skip-gdocs` CLI args, `copyto --ignore-existing` on `--init`, `--check-access` omitted on `--init --dry-run` and enforced on real `--init`/normal sync, `RCLONE_CONFIG_PASS` never set by `cloud-sync`, direct stdin/stderr pass-through to `rclone` on `sync` and `all`, clean non-zero propagation on wrong password or closed stdin (`</dev/null`), and zero password persistence under `$HOME`; verify `bash tests/test-cloud-sync.sh` exits `0` with `0 failed`.

## 2. Documentation Updates (`README.md`)

- [x] 2.1 Add a dedicated **Cloud-Specific Details & Config** section in `README.md` (with a **Google Drive (`gdrive`)** subsection explaining why native Google Docs/Sheets/Slides are skipped, showing `rclone config update gdrive skip_gdocs=true config_refresh_token=false` with explanation of `config_refresh_token=false`, and showing `rclone config redacted gdrive` verification), and link to it from Step 2 ("Configure the Google Drive Remote"); verify with `grep` that both commands and the section heading appear accurately in `README.md`.
- [x] 2.2 Update the introduction, Architecture Overview, **Encrypted `rclone.conf` Support**, and **Running Automated Tests** sections of `README.md` to reflect direct foreground `rclone` terminal prompting (with expected prompt counts: `1x` for `sync`, `2x` for `--init`, `1x` per target for `all`), zero `RCLONE_CONFIG_PASS` handling or keyring tooling in `cloud-sync`, and no CLI `--drive-skip-gdocs` / `listremotes` calls; verify `grep -nE 'RCLONE_CONFIG_PASS|RCLONE_PASSWORD_COMMAND|listremotes --long|--drive-skip-gdocs|keyring' README.md` confirms no stale claims remain.

## 3. End-to-End Verification

- [x] 3.1 Run the full offline test suite (`bash tests/test-cloud-sync.sh`) and syntax checks (`bash -n bin/cloud-sync install.sh uninstall.sh tests/test-cloud-sync.sh`), confirming every test passes with `0 failed`.

## Workflow follow-up

- Archive the `direct-rclone-auth` change after implementation and review are complete, then follow `openspec/config.yaml` archive guidance for staging and drafting Conventional Commit messages.
