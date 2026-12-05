#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI_BIN="$REPO_ROOT/bin/cloud-sync"

PASS_COUNT=0
FAIL_COUNT=0

TMP_ROOT="$(mktemp -d)"
cleanup() {
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

new_sandbox() {
  local name="$1"
  local sb="$TMP_ROOT/$name"
  rm -rf "$sb"
  mkdir -p "$sb/home/.local/bin" "$sb/home/.config/cloud-sync" "$sb/mock-bin"
  printf '%s' "$sb"
}

run_in_sandbox() {
  local sb="$1"
  shift
  env -i \
    HOME="$sb/home" \
    XDG_CONFIG_HOME="$sb/home/.config" \
    XDG_DATA_HOME="$sb/home/.local/share" \
    XDG_CACHE_HOME="$sb/home/.cache" \
    PATH="$sb/mock-bin:$sb/home/.local/bin:/usr/local/bin:/usr/bin:/bin" \
    "$@"
}

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf 'FAIL: %s\n' "$1" >&2
}

assert_eq() {
  local actual="$1"
  local expected="$2"
  local msg="$3"
  if [[ "$actual" == "$expected" ]]; then
    pass "$msg"
  else
    fail "$msg (expected='$expected', actual='$actual')"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local msg="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$msg"
  else
    fail "$msg (expected substring '$needle' in '$haystack')"
  fi
}

assert_not_contains() {
  local haystack="$1"
  local needle="$2"
  local msg="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    pass "$msg"
  else
    fail "$msg (did not expect substring '$needle' in '$haystack')"
  fi
}

assert_file_exists() {
  local path="$1"
  local msg="$2"
  if [[ -e "$path" ]]; then
    pass "$msg"
  else
    fail "$msg (missing: $path)"
  fi
}

assert_symlink_target() {
  local path="$1"
  local expected="$2"
  local msg="$3"
  if [[ -L "$path" ]] && [[ "$(readlink "$path")" == "$expected" ]]; then
    pass "$msg"
  else
    fail "$msg (path=$path expected_target=$expected actual=$(readlink "$path" 2>/dev/null || echo 'not-a-symlink'))"
  fi
}

# ---------------------------------------------------------------------------
# Task 2.1 / 2.5 Tests: Single-entrypoint dispatch, config/target parsing,
#                       list, add validation, and no sync-* symlinks
# ---------------------------------------------------------------------------
test_task_2_1_dispatch_and_registry() {
  local sb
  sb="$(new_sandbox t21)"

  cp "$REPO_ROOT/config.example.env" "$sb/home/.config/cloud-sync/config.env"
  cat > "$sb/home/.config/cloud-sync/targets.tsv" <<'EOF'
# Comment line
   # Indented comment

alexandria	gdrive:Documents/alexandria	$HOME/Documents/alexandria
notes	onedrive:Notes	~/Notes
EOF

  ln -sfn "$CLI_BIN" "$sb/home/.local/bin/cloud-sync"

  # --help
  local out rc=0
  out="$(run_in_sandbox "$sb" cloud-sync --help)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync --help exits 0"
  assert_contains "$out" "cloud-sync sync" "cloud-sync --help documents sync subcommand"
  assert_contains "$out" "cloud-sync all" "cloud-sync --help documents all subcommand"
  assert_contains "$out" "cloud-sync add" "cloud-sync --help documents add subcommand"
  assert_contains "$out" "clean-backups" "cloud-sync --help documents clean-backups"
  assert_contains "$out" "uninstall" "cloud-sync --help documents uninstall"
  assert_not_contains "$out" "install-links" "cloud-sync --help omits removed install-links subcommand"
  assert_not_contains "$out" "sync-all" "cloud-sync --help omits removed sync-all command"
  assert_not_contains "$out" "sync-<target>" "cloud-sync --help omits removed sync-<target> command"

  # install-links is rejected as an unknown subcommand
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync install-links 2>&1)" || rc=$?
  assert_eq "$rc" "1" "cloud-sync install-links is rejected"
  assert_contains "$out" "Unknown subcommand" "install-links prints unknown subcommand error"

  # list: ignores comments/blanks and expands $HOME and ~ safely
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync list)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync list exits 0"
  assert_contains "$out" "alexandria" "list displays alexandria"
  assert_contains "$out" "$sb/home/Documents/alexandria" "list expands \$HOME in local_path"
  assert_contains "$out" "$sb/home/Notes" "list expands leading ~ in local_path"
  assert_not_contains "$out" "Comment line" "list ignores comment lines"

  # add: valid target appends to targets.tsv without creating any sync-* symlink
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync add docs-2.0 "gdrive:Docs" "~/Docs")" || rc=$?
  assert_eq "$rc" "0" "cloud-sync add valid target exits 0"
  if [[ ! -e "$sb/home/.local/bin/sync-docs-2.0" && ! -L "$sb/home/.local/bin/sync-docs-2.0" ]]; then
    pass "cloud-sync add does not create sync-docs-2.0 symlink"
  else
    fail "cloud-sync add should not create sync-docs-2.0 symlink"
  fi
  assert_contains "$(cat "$sb/home/.config/cloud-sync/targets.tsv")" $'docs-2.0\tgdrive:Docs\t~/Docs' "cloud-sync add appends TSV entry"

  # add: reject reserved name 'all'
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync add all "gdrive:All" "~/All" 2>&1)" || rc=$?
  assert_eq "$rc" "1" "cloud-sync add rejects reserved name 'all'"
  assert_contains "$out" "reserved" "reserved 'all' error message is descriptive"

  # add: reject duplicate target
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync add alexandria "gdrive:Other" "~/Other" 2>&1)" || rc=$?
  assert_eq "$rc" "1" "cloud-sync add rejects duplicate target"
  assert_contains "$out" "already exists" "duplicate target error mentions already exists"

  # add: reject invalid characters (uppercase, slash, space)
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync add BadName "gdrive:Bad" "~/Bad" 2>&1)" || rc=$?
  assert_eq "$rc" "1" "cloud-sync add rejects uppercase target name"
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync add "bad/name" "gdrive:Bad" "~/Bad" 2>&1)" || rc=$?
  assert_eq "$rc" "1" "cloud-sync add rejects slash in target name"
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync add "-leading" "gdrive:Bad" "~/Bad" 2>&1)" || rc=$?
  assert_eq "$rc" "1" "cloud-sync add rejects leading hyphen target name"

  # Single-entrypoint dispatch: unknown target fails with actionable error
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync sync unknown 2>&1)" || rc=$?
  assert_eq "$rc" "1" "cloud-sync sync unknown exits non-zero"
  assert_contains "$out" "unknown" "cloud-sync sync unknown error names unknown target"

  # Single-entrypoint dispatch: cloud-sync sync <target> --help works
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync sync alexandria --help)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync sync alexandria --help exits 0"
  assert_contains "$out" "cloud-sync sync alexandria" "cloud-sync sync alexandria --help shows command usage"

  # Single-entrypoint dispatch: cloud-sync all --help works
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync all --help)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync all --help exits 0"
  assert_contains "$out" "cloud-sync all" "cloud-sync all --help shows cloud-sync all usage"
}

install_mock_rclone() {
  local sb="$1"
  cat > "$sb/mock-bin/rclone" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

LOG_FILE="${MOCK_RCLONE_LOG:?}"
printf '%s\n' "$*" >> "$LOG_FILE"

if [[ -n "${MOCK_PASS_ENV_LOG:-}" ]]; then
  if [[ -n "${RCLONE_CONFIG_PASS:-}" ]]; then
    printf '%s:SET\n' "${1:-}" >> "$MOCK_PASS_ENV_LOG"
  else
    printf '%s:UNSET\n' "${1:-}" >> "$MOCK_PASS_ENV_LOG"
  fi
fi

if [[ -n "${MOCK_REQUIRED_CONFIG_PASS:-}" ]]; then
  effective_pass="${RCLONE_CONFIG_PASS:-}"
  if [[ -z "$effective_pass" ]]; then
    printf 'Enter configuration password:\n' >&2
    if ! IFS= read -r effective_pass; then
      printf 'Failed to read configuration password: EOF\n' >&2
      exit 1
    fi
  fi
  if [[ "$effective_pass" != "$MOCK_REQUIRED_CONFIG_PASS" ]]; then
    printf 'Failed to decrypt configuration: wrong password\n' >&2
    exit 1
  fi
fi

cmd="${1:-}"
shift || true

case "$cmd" in
  copyto)
    pos_args=()
    for arg in "$@"; do
      if [[ "$arg" != -* ]]; then
        pos_args+=("$arg")
      fi
    done
    src="${pos_args[0]:-}"
    dst="${pos_args[1]:-}"
    if [[ -n "${MOCK_COPYTO_LOG:-}" ]]; then
      printf '%s -> %s\n' "$src" "$dst" >> "$MOCK_COPYTO_LOG"
    fi
    ;;
  bisync)
    remote_spec="${1:-}"
    local_path="${2:-}"
    # Simulate failure when MOCK_FAIL_REMOTE matches
    if [[ -n "${MOCK_FAIL_REMOTE:-}" && "$remote_spec" == *"$MOCK_FAIL_REMOTE"* ]]; then
      printf 'mock rclone error for %s\n' "$remote_spec" >&2
      exit 7
    fi
    # Simulate backup write if MOCK_WRITE_BACKUP is set and --backup-dir2 is present
    if [[ -n "${MOCK_WRITE_BACKUP:-}" ]]; then
      prev=""
      for arg in "$@"; do
        if [[ "$prev" == "--backup-dir2" ]]; then
          mkdir -p "$arg"
          printf 'old content\n' > "$arg/replaced.txt"
        fi
        prev="$arg"
      done
    fi
    # Simulate conflict creation when MOCK_CONFLICT_REMOTE matches
    if [[ -n "${MOCK_CONFLICT_REMOTE:-}" && "$remote_spec" == *"$MOCK_CONFLICT_REMOTE"* ]]; then
      mkdir -p "$local_path"
      printf 'conflict copy\n' > "$local_path/paper.conflict1.pdf"
    fi
    ;;
  *)
    printf 'unexpected mock rclone cmd: %s\n' "$cmd" >&2
    exit 2
    ;;
esac
EOF
  chmod +x "$sb/mock-bin/rclone"
}

# ---------------------------------------------------------------------------
# Task 2.2 Tests: Safe rclone bisync, backend flags, init, dry-run, flock,
#                 conflict warnings, and cloud-sync all summary reporting
# ---------------------------------------------------------------------------
test_task_2_2_bisync_execution() {
  local sb
  sb="$(new_sandbox t22)"
  install_mock_rclone "$sb"

  cp "$REPO_ROOT/config.example.env" "$sb/home/.config/cloud-sync/config.env"
  cat > "$sb/home/.config/cloud-sync/targets.tsv" <<'EOF'
alexandria	gdrive:Documents/alexandria	$HOME/Documents/alexandria
notes	onedrive:Notes	$HOME/Documents/notes
research	cernbox:research	$HOME/Documents/research
EOF

  ln -sfn "$CLI_BIN" "$sb/home/.local/bin/cloud-sync"

  mkdir -p "$sb/home/Documents/alexandria" "$sb/home/Documents/notes" "$sb/home/Documents/research"
  local log="$sb/rclone.log"
  local out rc=0

  # 1. Google Drive target omits --drive-skip-gdocs (configured in rclone.conf), makes 1 rclone call, and passes all safety flags
  : > "$log"
  rc=0
  out="$(run_in_sandbox "$sb" env MOCK_RCLONE_LOG="$log" cloud-sync sync alexandria 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync sync alexandria succeeds with mock rclone"
  assert_eq "$(wc -l < "$log")" "1" "normal sync invokes rclone exactly once"
  assert_not_contains "$(cat "$log")" "listremotes" "normal sync never calls rclone listremotes"
  assert_not_contains "$(cat "$log")" "lsf " "normal sync never calls rclone lsf"
  local bisync_line
  bisync_line="$(grep '^bisync ' "$log" || true)"
  assert_not_contains "$bisync_line" "--drive-skip-gdocs" "Drive target omits --drive-skip-gdocs from CLI args"
  assert_contains "$bisync_line" "--check-access" "bisync includes --check-access"
  assert_contains "$bisync_line" "--check-filename RCLONE_TEST" "bisync includes --check-filename RCLONE_TEST"
  assert_contains "$bisync_line" "--max-delete 20" "bisync includes --max-delete 20"
  assert_contains "$bisync_line" "--conflict-resolve newer" "bisync includes --conflict-resolve newer"
  assert_contains "$bisync_line" "--conflict-loser num" "bisync includes --conflict-loser num"
  assert_contains "$bisync_line" "--resilient" "bisync includes --resilient"
  assert_contains "$bisync_line" "--recover" "bisync includes --recover"
  assert_not_contains "$bisync_line" "--resync" "normal sync omits --resync"
  assert_not_contains "$bisync_line" "--dry-run" "normal sync omits --dry-run"

  # 2. Non-Drive target also omits --drive-skip-gdocs and makes 1 rclone call
  : > "$log"
  rc=0
  out="$(run_in_sandbox "$sb" env MOCK_RCLONE_LOG="$log" cloud-sync sync notes 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync sync notes (non-Drive) succeeds"
  assert_eq "$(wc -l < "$log")" "1" "non-Drive sync invokes rclone exactly once"
  bisync_line="$(grep '^bisync ' "$log" || true)"
  assert_not_contains "$bisync_line" "--drive-skip-gdocs" "Non-Drive target omits --drive-skip-gdocs"

  # 3. --dry-run / -n passes --dry-run and keeps --check-access
  : > "$log"
  rc=0
  out="$(run_in_sandbox "$sb" env MOCK_RCLONE_LOG="$log" cloud-sync sync alexandria -n 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync sync alexandria -n succeeds"
  assert_eq "$(wc -l < "$log")" "1" "normal dry-run invokes rclone exactly once"
  bisync_line="$(grep '^bisync ' "$log" || true)"
  assert_contains "$bisync_line" "--dry-run" "-n passes --dry-run to rclone bisync"
  assert_contains "$bisync_line" "--check-access" "normal dry-run enforces --check-access"

  # 4. --init --dry-run skips sentinels, lsf, copyto, and --check-access, passing --resync --dry-run
  rm -rf "$sb/home/Documents/alexandria"
  : > "$log"
  local copy_log="$sb/copyto.log"
  : > "$copy_log"
  rc=0
  out="$(run_in_sandbox "$sb" env MOCK_RCLONE_LOG="$log" MOCK_COPYTO_LOG="$copy_log" cloud-sync sync alexandria --init --dry-run 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync sync alexandria --init --dry-run succeeds"
  assert_eq "$(wc -l < "$log")" "1" "--init --dry-run invokes rclone exactly once"
  assert_not_contains "$(cat "$log")" "listremotes" "--init --dry-run never calls rclone listremotes"
  assert_not_contains "$(cat "$log")" "lsf " "--init --dry-run never calls rclone lsf"
  if [[ ! -e "$sb/home/Documents/alexandria/RCLONE_TEST" ]]; then
    pass "--init --dry-run does not create local sentinel"
  else
    fail "--init --dry-run should not create local sentinel"
  fi
  assert_eq "$(cat "$copy_log")" "" "--init --dry-run does not call rclone copyto"
  assert_contains "$out" "skipping sentinel creation and --check-access preview" "--init --dry-run prints skip notice"
  bisync_line="$(grep '^bisync ' "$log" || true)"
  assert_contains "$bisync_line" "--resync" "--init --dry-run passes --resync"
  assert_contains "$bisync_line" "--dry-run" "--init --dry-run passes --dry-run"
  assert_not_contains "$bisync_line" "--check-access" "--init --dry-run omits --check-access"

  # 5. --init creates local dir, local sentinel, calls rclone copyto --ignore-existing (no lsf), and passes --resync --check-access
  : > "$log"
  : > "$copy_log"
  rc=0
  out="$(run_in_sandbox "$sb" env MOCK_RCLONE_LOG="$log" MOCK_COPYTO_LOG="$copy_log" cloud-sync sync alexandria --init 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync sync alexandria --init succeeds"
  assert_eq "$(wc -l < "$log")" "2" "--init invokes rclone exactly twice (copyto and bisync)"
  assert_not_contains "$(cat "$log")" "listremotes" "--init never calls rclone listremotes"
  assert_not_contains "$(cat "$log")" "lsf " "--init never calls rclone lsf"
  assert_file_exists "$sb/home/Documents/alexandria/RCLONE_TEST" "--init creates local RCLONE_TEST sentinel"
  assert_contains "$(grep '^copyto ' "$log" || true)" "--ignore-existing" "--init passes --ignore-existing to rclone copyto"
  assert_contains "$(cat "$copy_log")" "RCLONE_TEST -> gdrive:Documents/alexandria/RCLONE_TEST" "--init copies sentinel remotely via rclone copyto"
  bisync_line="$(grep '^bisync ' "$log" || true)"
  assert_contains "$bisync_line" "--resync" "--init passes --resync"
  assert_contains "$bisync_line" "--check-access" "--init enforces --check-access after creating sentinels"

  # 6. Concurrent flock rejection
  mkdir -p "$sb/home/.cache/cloud-sync"
  local lock_file="$sb/home/.cache/cloud-sync/alexandria.lock"
  local holder_pid
  (
    exec 9>"$lock_file"
    flock -x 9
    sleep 5
  ) &
  holder_pid=$!
  # Wait briefly for lock acquisition
  sleep 0.2
  rc=0
  out="$(run_in_sandbox "$sb" env MOCK_RCLONE_LOG="$log" cloud-sync sync alexandria 2>&1)" || rc=$?
  kill "$holder_pid" 2>/dev/null || true
  wait "$holder_pid" 2>/dev/null || true
  assert_eq "$rc" "1" "concurrent cloud-sync sync alexandria exits non-zero when locked"
  assert_contains "$out" "already syncing" "concurrent lock rejection reports already syncing"

  # 7. Post-run conflict detection
  : > "$log"
  rc=0
  out="$(run_in_sandbox "$sb" env MOCK_RCLONE_LOG="$log" MOCK_CONFLICT_REMOTE="gdrive:Documents/alexandria" cloud-sync sync alexandria 2>&1)" || rc=$?
  assert_eq "$rc" "0" "sync with conflict completes cleanly"
  assert_contains "$out" "Conflict file(s) detected" "conflict warning header printed"
  assert_contains "$out" "paper.conflict1.pdf" "conflict warning lists conflict file path"

  # 8. cloud-sync all continue-on-error summary table (OK / CONFLICT / ERROR) and non-zero exit
  rm -f "$sb/home/Documents/alexandria/paper.conflict1.pdf"
  : > "$log"
  rc=0
  out="$(run_in_sandbox "$sb" env \
    MOCK_RCLONE_LOG="$log" \
    MOCK_FAIL_REMOTE="onedrive:Notes" \
    MOCK_CONFLICT_REMOTE="cernbox:research" \
    cloud-sync all 2>&1)" || rc=$?
  assert_eq "$rc" "1" "cloud-sync all exits non-zero when one target fails"
  assert_contains "$out" "rclone exited with status 7" "reports real non-zero rclone exit status on failure"
  assert_contains "$out" "Sync Summary:" "cloud-sync all prints Sync Summary header"
  assert_contains "$out" "alexandria" "cloud-sync all summary lists alexandria"
  assert_contains "$out" "OK" "cloud-sync all summary reports OK"
  assert_contains "$out" "ERROR" "cloud-sync all summary reports ERROR"
  assert_contains "$out" "CONFLICT" "cloud-sync all summary reports CONFLICT"
  # Confirm research still ran even though notes failed before it, and exactly 3 rclone calls occurred
  assert_contains "$(cat "$log")" "bisync cernbox:research" "cloud-sync all continues syncing targets after a failure"
  assert_eq "$(wc -l < "$log")" "3" "cloud-sync all invokes rclone once per target (3 total)"
  assert_not_contains "$(cat "$log")" "listremotes" "cloud-sync all never calls rclone listremotes"
}

# ---------------------------------------------------------------------------
# Task 2.3 Tests: Timestamped local backups, empty dir cleanup, 30-day rolling
#                 pruning, manual deletion safety, and cloud-sync clean-backups
# ---------------------------------------------------------------------------
test_task_2_3_backups_and_cleanup() {
  local sb
  sb="$(new_sandbox t23)"
  install_mock_rclone "$sb"

  cp "$REPO_ROOT/config.example.env" "$sb/home/.config/cloud-sync/config.env"
  cat > "$sb/home/.config/cloud-sync/targets.tsv" <<'EOF'
alexandria	gdrive:Documents/alexandria	$HOME/Documents/alexandria
notes	onedrive:Notes	$HOME/Documents/notes
EOF

  ln -sfn "$CLI_BIN" "$sb/home/.local/bin/cloud-sync"

  mkdir -p "$sb/home/Documents/alexandria" "$sb/home/Documents/notes" "$sb/home/.cache/rclone/bisync"
  printf 'keep me\n' > "$sb/home/Documents/alexandria/important.txt"
  printf 'bisync state\n' > "$sb/home/.cache/rclone/bisync/state.lst"

  local backup_root="$sb/home/.local/share/cloud-sync-backups"
  local log="$sb/rclone.log"
  local out rc=0

  # 1. Empty backup directory is removed after sync if nothing backed up
  : > "$log"
  rc=0
  out="$(run_in_sandbox "$sb" env MOCK_RCLONE_LOG="$log" cloud-sync sync alexandria 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync sync alexandria succeeds (no backup written)"
  assert_contains "$(grep '^bisync ' "$log")" "--backup-dir2 $backup_root/alexandria/" "bisync receives per-target --backup-dir2"
  local remaining_dirs
  remaining_dirs="$(find "$backup_root/alexandria" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l || true)"
  assert_eq "$remaining_dirs" "0" "empty timestamped backup dir is removed automatically"

  # 2. Non-empty backup directory is preserved when rclone backs up a file
  : > "$log"
  rc=0
  out="$(run_in_sandbox "$sb" env MOCK_RCLONE_LOG="$log" MOCK_WRITE_BACKUP=1 cloud-sync sync alexandria 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync sync alexandria with backup file succeeds"
  remaining_dirs="$(find "$backup_root/alexandria" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l)"
  assert_eq "$remaining_dirs" "1" "non-empty timestamped backup dir is retained"
  assert_contains "$out" "Local backup files preserved in:" "sync logs preserved backup directory path"

  # 3. 30-day rolling expiration pruning: dry-run does NOT prune, real sync prunes >30d and retains <=30d
  mkdir -p "$backup_root/alexandria/2020-01-01_00-00-00" "$backup_root/alexandria/2026-12-01_00-00-00"
  printf 'ancient\n' > "$backup_root/alexandria/2020-01-01_00-00-00/old.txt"
  printf 'recent\n' > "$backup_root/alexandria/2026-12-01_00-00-00/new.txt"
  touch -d "45 days ago" "$backup_root/alexandria/2020-01-01_00-00-00"
  touch -d "5 days ago" "$backup_root/alexandria/2026-12-01_00-00-00"

  # Dry-run skips pruning and does not leave an empty backup dir
  rc=0
  out="$(run_in_sandbox "$sb" env MOCK_RCLONE_LOG="$log" cloud-sync sync alexandria --dry-run 2>&1)" || rc=$?
  assert_eq "$rc" "0" "dry-run succeeds with existing backups"
  assert_file_exists "$backup_root/alexandria/2020-01-01_00-00-00" "dry-run does not prune expired backups"
  assert_file_exists "$backup_root/alexandria/2026-12-01_00-00-00" "dry-run retains recent backups"

  # Real sync prunes >30-day backup and keeps recent backup + bisync state
  rc=0
  out="$(run_in_sandbox "$sb" env MOCK_RCLONE_LOG="$log" cloud-sync sync alexandria 2>&1)" || rc=$?
  assert_eq "$rc" "0" "real sync with expired backup succeeds"
  if [[ ! -e "$backup_root/alexandria/2020-01-01_00-00-00" ]]; then
    pass "real sync prunes backup older than RETENTION_DAYS"
  else
    fail "real sync should have pruned 45-day-old backup"
  fi
  assert_file_exists "$backup_root/alexandria/2026-12-01_00-00-00" "real sync retains recent backup"
  assert_file_exists "$sb/home/.cache/rclone/bisync/state.lst" "pruning leaves bisync state untouched"

  # 4. Manual backup deletion does not break subsequent syncs (no --resync required)
  rm -rf "$backup_root/alexandria/2026-12-01_00-00-00"
  : > "$log"
  rc=0
  out="$(run_in_sandbox "$sb" env MOCK_RCLONE_LOG="$log" cloud-sync sync alexandria 2>&1)" || rc=$?
  assert_eq "$rc" "0" "sync succeeds normally after manual backup deletion"
  assert_not_contains "$(grep '^bisync ' "$log")" "--resync" "manual backup deletion does not trigger --resync"

  # 5. clean-backups tests
  mkdir -p \
    "$backup_root/alexandria/2026-11-20_10-00-00" \
    "$backup_root/alexandria/2026-11-21_10-00-00" \
    "$backup_root/notes/2026-11-22_10-00-00"
  printf 'a1\n' > "$backup_root/alexandria/2026-11-20_10-00-00/f1.txt"
  printf 'a2\n' > "$backup_root/alexandria/2026-11-21_10-00-00/f2.txt"
  printf 'n1\n' > "$backup_root/notes/2026-11-22_10-00-00/f3.txt"

  # 5a. clean-backups --dry-run previews without deleting
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync clean-backups --dry-run 2>&1)" || rc=$?
  assert_eq "$rc" "0" "clean-backups --dry-run exits 0"
  assert_contains "$out" "Would remove" "clean-backups --dry-run reports preview"
  assert_contains "$out" "alexandria/2026-11-20_10-00-00" "clean-backups --dry-run lists alexandria backup"
  assert_contains "$out" "notes/2026-11-22_10-00-00" "clean-backups --dry-run lists notes backup"
  assert_file_exists "$backup_root/alexandria/2026-11-20_10-00-00/f1.txt" "clean-backups --dry-run does not delete files"

  # 5b. clean-backups interactive decline aborts cleanly
  rc=0
  out="$(printf 'n\n' | run_in_sandbox "$sb" cloud-sync clean-backups 2>&1)" || rc=$?
  assert_eq "$rc" "0" "clean-backups declined prompt exits 0"
  assert_contains "$out" "Aborted" "clean-backups declined prompt prints Aborted"
  assert_file_exists "$backup_root/notes/2026-11-22_10-00-00/f3.txt" "declining prompt preserves backups"

  # 5c. clean-backups --yes <target> cleans only that target
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync clean-backups --yes notes 2>&1)" || rc=$?
  assert_eq "$rc" "0" "clean-backups --yes notes exits 0"
  if [[ ! -e "$backup_root/notes/2026-11-22_10-00-00" ]]; then
    pass "clean-backups --yes notes deletes notes backup"
  else
    fail "clean-backups --yes notes should have deleted notes backup"
  fi
  assert_file_exists "$backup_root/alexandria/2026-11-20_10-00-00/f1.txt" "clean-backups --yes notes leaves alexandria backups untouched"

  # 5d. clean-backups interactive confirmation ('y') cleans remaining backups
  rc=0
  out="$(printf 'y\n' | run_in_sandbox "$sb" cloud-sync clean-backups 2>&1)" || rc=$?
  assert_eq "$rc" "0" "clean-backups confirmed with 'y' exits 0"
  remaining_dirs="$(find "$backup_root" -mindepth 2 -maxdepth 2 -type d 2>/dev/null | wc -l || true)"
  assert_eq "$remaining_dirs" "0" "clean-backups removes all remaining backup directories"
  assert_file_exists "$sb/home/Documents/alexandria/important.txt" "clean-backups leaves synced target files untouched"
  assert_file_exists "$sb/home/.cache/rclone/bisync/state.lst" "clean-backups leaves rclone bisync state untouched"

  # 5e. clean-backups when backup root is empty exits 0 with friendly message
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync clean-backups 2>&1)" || rc=$?
  assert_eq "$rc" "0" "clean-backups on empty backup root exits 0"
  assert_contains "$out" "No backups to clean" "clean-backups on empty backup root prints empty-state message"
}

# ---------------------------------------------------------------------------
# Task 3.1 Tests: Fresh installation, idempotent re-run preserving config,
#                 and missing rclone / PATH warnings
# ---------------------------------------------------------------------------
test_task_3_1_installer() {
  local sb="$TMP_ROOT/t31"
  rm -rf "$sb"
  mkdir -p "$sb/home" "$sb/mock-bin"

  local out rc=0

  # 1. Fresh install without rclone and without ~/.local/bin in PATH
  rc=0
  out="$(env -i \
    HOME="$sb/home" \
    XDG_CONFIG_HOME="$sb/home/.config" \
    XDG_DATA_HOME="$sb/home/.local/share" \
    XDG_CACHE_HOME="$sb/home/.cache" \
    PATH="/usr/local/bin:/usr/bin:/bin" \
    bash "$REPO_ROOT/install.sh" 2>&1)" || rc=$?
  assert_eq "$rc" "0" "fresh install.sh exits 0"
  assert_symlink_target "$sb/home/.local/bin/cloud-sync" "$REPO_ROOT/bin/cloud-sync" "install.sh symlinks ~/.local/bin/cloud-sync to bin/cloud-sync"
  local sync_links_count
  sync_links_count="$(find "$sb/home/.local/bin" -maxdepth 1 -name 'sync-*' | wc -l)"
  assert_eq "$sync_links_count" "0" "install.sh creates no sync-* symlinks on fresh install"
  assert_file_exists "$sb/home/.config/cloud-sync/config.env" "install.sh copies config.example.env"
  assert_file_exists "$sb/home/.config/cloud-sync/targets.tsv" "install.sh copies targets.example.tsv"
  assert_contains "$out" "is not in your PATH" "install.sh warns when ~/.local/bin is not in PATH"
  if ! PATH="/usr/local/bin:/usr/bin:/bin" command -v rclone >/dev/null 2>&1; then
    assert_contains "$out" "rclone is not installed" "install.sh warns when rclone is missing"
  fi

  # 2. Customize user config & targets, then re-run install.sh (with rclone & ~/.local/bin in PATH)
  install_mock_rclone "$sb"
  printf '\nRETENTION_DAYS=14\n' >> "$sb/home/.config/cloud-sync/config.env"
  printf 'custom\tonedrive:Custom\t$HOME/Custom\n' >> "$sb/home/.config/cloud-sync/targets.tsv"

  rc=0
  out="$(env -i \
    HOME="$sb/home" \
    XDG_CONFIG_HOME="$sb/home/.config" \
    XDG_DATA_HOME="$sb/home/.local/share" \
    XDG_CACHE_HOME="$sb/home/.cache" \
    PATH="$sb/mock-bin:$sb/home/.local/bin:/usr/local/bin:/usr/bin:/bin" \
    bash "$REPO_ROOT/install.sh" 2>&1)" || rc=$?
  assert_eq "$rc" "0" "idempotent re-run of install.sh exits 0"
  assert_contains "$(cat "$sb/home/.config/cloud-sync/config.env")" "RETENTION_DAYS=14" "re-running install.sh preserves edited config.env"
  assert_contains "$(cat "$sb/home/.config/cloud-sync/targets.tsv")" "custom" "re-running install.sh preserves edited targets.tsv"
  sync_links_count="$(find "$sb/home/.local/bin" -maxdepth 1 -name 'sync-*' | wc -l)"
  assert_eq "$sync_links_count" "0" "re-running install.sh creates no sync-* symlinks"
  assert_not_contains "$out" "rclone is not installed" "no rclone warning when rclone is in PATH"
  assert_not_contains "$out" "is not in your PATH" "no PATH warning when ~/.local/bin is in PATH"
}

# ---------------------------------------------------------------------------
# Task 3.2 Tests: cloud-sync uninstall & uninstall.sh (default, --purge,
#                 --dry-run, interactive decline/confirm, idempotency,
#                 preservation of unrelated files, synced folders, rclone)
# ---------------------------------------------------------------------------
test_task_3_2_uninstaller() {
  local sb
  sb="$(new_sandbox t32)"
  install_mock_rclone "$sb"

  # Fresh install + add target + create runtime state & unrelated files
  run_in_sandbox "$sb" bash "$REPO_ROOT/install.sh" >/dev/null
  run_in_sandbox "$sb" cloud-sync add alexandria "gdrive:Documents/alexandria" '$HOME/Documents/alexandria' >/dev/null

  mkdir -p \
    "$sb/home/.cache/cloud-sync" \
    "$sb/home/.local/share/cloud-sync-backups/alexandria/2026-12-01_10-00-00" \
    "$sb/home/Documents/alexandria" \
    "$sb/home/.config/rclone" \
    "$sb/home/.cache/rclone/bisync"
  : > "$sb/home/.cache/cloud-sync/alexandria.lock"
  printf 'backup copy\n' > "$sb/home/.local/share/cloud-sync-backups/alexandria/2026-12-01_10-00-00/file.txt"
  printf 'synced doc\n' > "$sb/home/Documents/alexandria/doc.pdf"
  printf '[gdrive]\ntype = drive\n' > "$sb/home/.config/rclone/rclone.conf"
  printf 'bisync state\n' > "$sb/home/.cache/rclone/bisync/state.lst"

  # Unrelated files and symlinks in ~/.local/bin
  printf '#!/usr/bin/env bash\necho other\n' > "$sb/home/.local/bin/other-tool"
  chmod +x "$sb/home/.local/bin/other-tool"
  ln -sfn "other-tool" "$sb/home/.local/bin/sync-other"
  printf '#!/usr/bin/env bash\necho regular\n' > "$sb/home/.local/bin/sync-regular"
  chmod +x "$sb/home/.local/bin/sync-regular"

  local out rc=0

  # 1. --help
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync uninstall --help 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync uninstall --help exits 0"
  assert_contains "$out" "--purge" "uninstall --help documents --purge"

  # 2. --dry-run (default and --purge) previews without deleting anything
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync uninstall --dry-run 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync uninstall --dry-run exits 0"
  assert_contains "$out" "Would remove" "uninstall --dry-run reports preview"
  assert_contains "$out" ".local/bin/cloud-sync" "uninstall --dry-run lists ~/.local/bin/cloud-sync"
  assert_contains "$out" ".cache/cloud-sync" "uninstall --dry-run lists lock dir"
  assert_not_contains "$out" ".config/cloud-sync" "default uninstall --dry-run excludes config dir"
  assert_not_contains "$out" "cloud-sync-backups" "default uninstall --dry-run excludes backup dir"
  assert_not_contains "$out" "sync-other" "uninstall --dry-run excludes unrelated sync-other symlink"
  assert_symlink_target "$sb/home/.local/bin/cloud-sync" "$REPO_ROOT/bin/cloud-sync" "dry-run preserves cloud-sync symlink"
  assert_file_exists "$sb/home/.cache/cloud-sync/alexandria.lock" "dry-run preserves lock dir"

  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync uninstall --purge --dry-run 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync uninstall --purge --dry-run exits 0"
  assert_contains "$out" ".config/cloud-sync" "--purge --dry-run lists config dir"
  assert_contains "$out" "cloud-sync-backups" "--purge --dry-run lists backup dir"
  assert_file_exists "$sb/home/.config/cloud-sync/targets.tsv" "--purge --dry-run preserves config dir"
  assert_file_exists "$sb/home/.local/share/cloud-sync-backups/alexandria/2026-12-01_10-00-00/file.txt" "--purge --dry-run preserves backups"

  # 3. --purge interactive decline aborts without removing anything
  rc=0
  out="$(printf 'n\n' | run_in_sandbox "$sb" cloud-sync uninstall --purge 2>&1)" || rc=$?
  assert_eq "$rc" "0" "uninstall --purge declined prompt exits 0"
  assert_contains "$out" "Aborted" "uninstall --purge decline prints Aborted"
  assert_symlink_target "$sb/home/.local/bin/cloud-sync" "$REPO_ROOT/bin/cloud-sync" "declined --purge preserves cloud-sync symlink"
  assert_file_exists "$sb/home/.config/cloud-sync/targets.tsv" "declined --purge preserves config"
  assert_file_exists "$sb/home/.local/share/cloud-sync-backups/alexandria/2026-12-01_10-00-00/file.txt" "declined --purge preserves backups"

  # 4. Default uninstall removes cloud-sync symlink and lock dir, preserves config, backups, synced files, rclone, unrelated bins
  rc=0
  out="$(run_in_sandbox "$sb" cloud-sync uninstall 2>&1)" || rc=$?
  assert_eq "$rc" "0" "default cloud-sync uninstall exits 0"
  if [[ ! -L "$sb/home/.local/bin/cloud-sync" && ! -e "$sb/home/.local/bin/cloud-sync" ]]; then
    pass "default uninstall removes ~/.local/bin/cloud-sync symlink"
  else
    fail "default uninstall should remove ~/.local/bin/cloud-sync"
  fi
  if [[ ! -e "$sb/home/.cache/cloud-sync" ]]; then
    pass "default uninstall removes LOCK_DIR"
  else
    fail "default uninstall should remove LOCK_DIR"
  fi
  assert_file_exists "$sb/home/.config/cloud-sync/targets.tsv" "default uninstall preserves targets.tsv"
  assert_file_exists "$sb/home/.config/cloud-sync/config.env" "default uninstall preserves config.env"
  assert_file_exists "$sb/home/.local/share/cloud-sync-backups/alexandria/2026-12-01_10-00-00/file.txt" "default uninstall preserves backups"
  assert_file_exists "$sb/home/Documents/alexandria/doc.pdf" "default uninstall preserves synced folder"
  assert_file_exists "$sb/home/.config/rclone/rclone.conf" "default uninstall preserves rclone.conf"
  assert_file_exists "$sb/home/.cache/rclone/bisync/state.lst" "default uninstall preserves rclone bisync state"
  assert_file_exists "$sb/home/.local/bin/other-tool" "default uninstall preserves unrelated executable"
  assert_symlink_target "$sb/home/.local/bin/sync-other" "other-tool" "default uninstall preserves unrelated sync-other symlink"
  assert_file_exists "$sb/home/.local/bin/sync-regular" "default uninstall preserves non-symlink sync-regular file"

  # 5. Idempotent re-run of uninstall.sh when symlinks & lock dir already removed
  rc=0
  out="$(run_in_sandbox "$sb" bash "$REPO_ROOT/uninstall.sh" 2>&1)" || rc=$?
  assert_eq "$rc" "0" "idempotent uninstall.sh exits 0"
  assert_contains "$out" "Nothing to remove" "idempotent uninstall.sh reports nothing to remove"

  # 6. uninstall.sh --purge --yes works even after ~/.local/bin/cloud-sync is already gone
  rc=0
  out="$(run_in_sandbox "$sb" bash "$REPO_ROOT/uninstall.sh" --purge --yes 2>&1)" || rc=$?
  assert_eq "$rc" "0" "uninstall.sh --purge --yes exits 0"
  if [[ ! -e "$sb/home/.config/cloud-sync" && ! -e "$sb/home/.local/share/cloud-sync-backups" ]]; then
    pass "uninstall.sh --purge --yes removes config dir and backup root"
  else
    fail "uninstall.sh --purge --yes should remove config dir and backup root"
  fi
  assert_file_exists "$sb/home/Documents/alexandria/doc.pdf" "--purge preserves synced folder"
  assert_file_exists "$sb/home/.config/rclone/rclone.conf" "--purge preserves rclone.conf"
  assert_file_exists "$sb/home/.cache/rclone/bisync/state.lst" "--purge preserves rclone bisync state"
  assert_symlink_target "$sb/home/.local/bin/sync-other" "other-tool" "--purge preserves unrelated sync-other symlink"

  # 7. Reinstall, then verify interactive 'y' confirmation on --purge and non-symlink cloud-sync safety
  run_in_sandbox "$sb" bash "$REPO_ROOT/install.sh" >/dev/null
  mkdir -p "$sb/home/.cache/cloud-sync" "$sb/home/.local/share/cloud-sync-backups/alexandria/2026-12-02_10-00-00"
  rc=0
  out="$(printf 'y\n' | run_in_sandbox "$sb" cloud-sync uninstall --purge 2>&1)" || rc=$?
  assert_eq "$rc" "0" "uninstall --purge interactive 'y' confirm exits 0"
  if [[ ! -L "$sb/home/.local/bin/cloud-sync" && ! -e "$sb/home/.config/cloud-sync" && ! -e "$sb/home/.local/share/cloud-sync-backups" && ! -e "$sb/home/.cache/cloud-sync" ]]; then
    pass "interactive --purge removes symlinks, lock dir, config dir, and backups"
  else
    fail "interactive --purge should remove all cloud-sync symlinks, lock dir, config dir, and backups"
  fi

  # 8. Idempotent --purge after full purge
  rc=0
  out="$(run_in_sandbox "$sb" bash "$REPO_ROOT/uninstall.sh" --purge --yes 2>&1)" || rc=$?
  assert_eq "$rc" "0" "idempotent uninstall.sh --purge --yes exits 0"
  assert_contains "$out" "Nothing to remove" "idempotent --purge reports nothing to remove"

  # 9. Non-symlink ~/.local/bin/cloud-sync is not deleted
  printf '#!/usr/bin/env bash\necho custom\n' > "$sb/home/.local/bin/cloud-sync"
  chmod +x "$sb/home/.local/bin/cloud-sync"
  rc=0
  out="$(run_in_sandbox "$sb" bash "$REPO_ROOT/uninstall.sh" 2>&1)" || rc=$?
  assert_eq "$rc" "0" "uninstall with non-symlink cloud-sync exits 0"
  assert_file_exists "$sb/home/.local/bin/cloud-sync" "uninstall does not delete non-symlink ~/.local/bin/cloud-sync"
}

# ---------------------------------------------------------------------------
# Direct foreground rclone authentication pass-through tests
# ---------------------------------------------------------------------------
test_direct_rclone_auth_passthrough() {
  local sb
  sb="$(new_sandbox t_enc)"
  install_mock_rclone "$sb"

  cp "$REPO_ROOT/config.example.env" "$sb/home/.config/cloud-sync/config.env"
  cat > "$sb/home/.config/cloud-sync/targets.tsv" <<'EOF'
alexandria	gdrive:Documents/alexandria	$HOME/Documents/alexandria
notes	onedrive:Notes	$HOME/Documents/notes
EOF
  ln -sfn "$CLI_BIN" "$sb/home/.local/bin/cloud-sync"
  mkdir -p "$sb/home/Documents/alexandria" "$sb/home/Documents/notes"

  local log="$sb/rclone.log"
  local env_log="$sb/pass-env.log"
  local secret="s3cr3t-rclone-pass-98765"
  local out rc=0

  # 1. Direct stdin/stderr pass-through on cloud-sync sync without setting RCLONE_CONFIG_PASS
  : > "$log"
  : > "$env_log"
  rc=0
  out="$(printf '%s\n' "$secret" | run_in_sandbox "$sb" env \
    MOCK_RCLONE_LOG="$log" \
    MOCK_PASS_ENV_LOG="$env_log" \
    MOCK_REQUIRED_CONFIG_PASS="$secret" \
    cloud-sync sync alexandria 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync sync alexandria passes stdin directly to rclone and succeeds"
  assert_contains "$out" "Enter configuration password:" "rclone stderr prompt is forwarded directly to user"
  assert_eq "$(wc -l < "$log")" "1" "encrypted sync invokes rclone exactly once"
  assert_eq "$(cat "$env_log")" "bisync:UNSET" "cloud-sync never sets or exports RCLONE_CONFIG_PASS for sync"
  assert_not_contains "$(cat "$log")" "$secret" "password is never passed on rclone CLI arguments"

  # 2. Direct stdin/stderr pass-through on cloud-sync sync --init (2 prompts: copyto + bisync)
  rm -rf "$sb/home/Documents/alexandria"
  : > "$log"
  : > "$env_log"
  rc=0
  out="$(printf '%s\n%s\n' "$secret" "$secret" | run_in_sandbox "$sb" env \
    MOCK_RCLONE_LOG="$log" \
    MOCK_PASS_ENV_LOG="$env_log" \
    MOCK_REQUIRED_CONFIG_PASS="$secret" \
    cloud-sync sync alexandria --init 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync sync alexandria --init succeeds with 2 direct rclone prompts"
  assert_eq "$(wc -l < "$log")" "2" "encrypted --init invokes rclone twice (copyto + bisync)"
  assert_not_contains "$(cat "$env_log")" ":SET" "cloud-sync never sets RCLONE_CONFIG_PASS during --init"
  assert_contains "$(cat "$env_log")" "copyto:UNSET" "copyto runs with RCLONE_CONFIG_PASS unset"
  assert_contains "$(cat "$env_log")" "bisync:UNSET" "bisync runs with RCLONE_CONFIG_PASS unset"

  # 3. Direct stdin/stderr pass-through on cloud-sync all (1 prompt per target)
  : > "$log"
  : > "$env_log"
  rc=0
  out="$(printf '%s\n%s\n' "$secret" "$secret" | run_in_sandbox "$sb" env \
    MOCK_RCLONE_LOG="$log" \
    MOCK_PASS_ENV_LOG="$env_log" \
    MOCK_REQUIRED_CONFIG_PASS="$secret" \
    cloud-sync all 2>&1)" || rc=$?
  assert_eq "$rc" "0" "cloud-sync all passes stdin directly to each target's rclone and succeeds"
  assert_contains "$out" "Sync Summary:" "cloud-sync all finishes all targets"
  assert_eq "$(wc -l < "$log")" "2" "encrypted cloud-sync all invokes rclone once per target"
  assert_contains "$(cat "$log")" "bisync gdrive:Documents/alexandria" "alexandria synced via direct rclone pass-through"
  assert_contains "$(cat "$log")" "bisync onedrive:Notes" "notes synced via direct rclone pass-through"
  assert_not_contains "$(cat "$env_log")" ":SET" "cloud-sync never sets RCLONE_CONFIG_PASS during cloud-sync all"
  assert_not_contains "$(cat "$log")" "$secret" "password is never passed on rclone CLI arguments during all"

  # 4. Wrong password propagates rclone's non-zero failure cleanly
  : > "$log"
  : > "$env_log"
  rc=0
  out="$(printf 'wrongpass\n' | run_in_sandbox "$sb" env \
    MOCK_RCLONE_LOG="$log" \
    MOCK_PASS_ENV_LOG="$env_log" \
    MOCK_REQUIRED_CONFIG_PASS="$secret" \
    cloud-sync sync alexandria 2>&1)" || rc=$?
  assert_eq "$rc" "1" "wrong password exits non-zero"
  assert_contains "$out" "Failed to decrypt configuration: wrong password" "rclone wrong-password error is forwarded"
  assert_contains "$out" "rclone exited with status 1" "cloud-sync reports rclone non-zero exit status on wrong password"
  assert_eq "$(cat "$env_log")" "bisync:UNSET" "RCLONE_CONFIG_PASS remains unset on wrong password"

  # 5. Non-interactive invocation with closed stdin (</dev/null) fails cleanly without hanging
  : > "$log"
  : > "$env_log"
  rc=0
  out="$(run_in_sandbox "$sb" env \
    MOCK_RCLONE_LOG="$log" \
    MOCK_PASS_ENV_LOG="$env_log" \
    MOCK_REQUIRED_CONFIG_PASS="$secret" \
    cloud-sync sync alexandria </dev/null 2>&1)" || rc=$?
  assert_eq "$rc" "1" "non-interactive encrypted sync with </dev/null exits 1 without hanging"
  assert_contains "$out" "Failed to read configuration password: EOF" "rclone EOF error is forwarded"
  assert_contains "$out" "rclone exited with status 1" "cloud-sync reports rclone non-zero exit status on EOF"
  assert_eq "$(cat "$env_log")" "bisync:UNSET" "RCLONE_CONFIG_PASS remains unset on EOF"

  # 6. Caller environment has RCLONE_CONFIG_PASS unset after both success and failure
  : > "$log"
  : > "$env_log"
  local caller_env_state=""
  caller_env_state="$(run_in_sandbox "$sb" bash -c '
    unset RCLONE_CONFIG_PASS
    printf "%s\n" "$1" | env \
      MOCK_RCLONE_LOG="$2" \
      MOCK_PASS_ENV_LOG="$3" \
      MOCK_REQUIRED_CONFIG_PASS="$1" \
      cloud-sync sync alexandria >/dev/null 2>&1
    cmd_rc=$?
    printf "RC=%d PASS=%s\n" "$cmd_rc" "${RCLONE_CONFIG_PASS-UNSET}"
  ' _ "$secret" "$log" "$env_log")"
  assert_eq "$caller_env_state" "RC=0 PASS=UNSET" "RCLONE_CONFIG_PASS remains unset in caller shell after successful sync"
  assert_eq "$(cat "$env_log")" "bisync:UNSET" "child rclone never received RCLONE_CONFIG_PASS from cloud-sync"

  # 7. Password is never persisted to any file under $HOME (config, locks, backups, synced dirs)
  if grep -rnF "$secret" "$sb/home" >/dev/null 2>&1; then
    fail "Password must never be written to any file under HOME"
  else
    pass "Password is never written to any file under HOME"
  fi
}

test_task_2_1_dispatch_and_registry
test_task_2_2_bisync_execution
test_task_2_3_backups_and_cleanup
test_task_3_1_installer
test_task_3_2_uninstaller
test_direct_rclone_auth_passthrough

printf '\nSummary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if (( FAIL_COUNT > 0 )); then
  exit 1
fi
