setup() {
  LOCK_LIB="$BATS_TEST_DIRNAME/../remote/lib/lock.sh"
  LOCKDIR="$BATS_TEST_TMPDIR/lock"
}

teardown() {
  [ -z "${READONLY_DIR:-}" ] || chmod 755 "$READONLY_DIR"
  [ -z "${HOLDER:-}" ] || kill "$HOLDER" 2>/dev/null || true
  [ -z "${HOLDER:-}" ] || wait "$HOLDER" 2>/dev/null || true
}

# Run lock_acquire in its own shell.
run_acquire() {
  run bash -c '. "$1"; lock_acquire "$2"' _ "$LOCK_LIB" "$LOCKDIR"
}

# Hold the lock in a background process that stays alive.
hold_lock() {
  bash -c '. "$1"; lock_acquire "$2" && exec sleep 60' _ "$LOCK_LIB" "$LOCKDIR" &
  HOLDER=$!
  local i
  for i in $(seq 1 100); do
    [ -s "$LOCKDIR/pid" ] && return 0
    sleep 0.1
  done
  return 1
}

@test "lock_acquire creates the directory and writes its PID" {
  run bash -c '. "$1"; lock_acquire "$2"; cat "$2/pid"; echo $$' _ "$LOCK_LIB" "$LOCKDIR"
  [ "$status" -eq 0 ]
  [ -d "$LOCKDIR" ]
  [ "${lines[0]}" = "${lines[1]}" ]
}

@test "a second lock_acquire from a live process fails with status 1" {
  hold_lock
  run_acquire
  [ "$status" -eq 1 ]
  [ "$output" = "devnode: another devnode run holds $LOCKDIR (pid $HOLDER)" ]
  # The live holder keeps the lock.
  [ "$(cat "$LOCKDIR/pid")" = "$HOLDER" ]
}

@test "lock_acquire does not need die from lib/log.sh" {
  hold_lock
  run bash -c 'set -u; . "$1"; lock_acquire "$2"' _ "$LOCK_LIB" "$LOCKDIR"
  [ "$status" -eq 1 ]
  [[ "$output" == "devnode: another devnode run"* ]]
}

@test "a lock held by a finished process is taken over" {
  sleep 0 &
  local dead=$!
  wait "$dead"
  mkdir "$LOCKDIR"
  echo "$dead" >"$LOCKDIR/pid"
  run_acquire
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -d "$LOCKDIR" ]
  [ "$(cat "$LOCKDIR/pid")" != "$dead" ]
}

@test "a lock directory with a bad PID file is taken over" {
  mkdir "$LOCKDIR"
  echo "not-a-pid" >"$LOCKDIR/pid"
  run_acquire
  [ "$status" -eq 0 ]
  [[ "$(cat "$LOCKDIR/pid")" =~ ^[0-9]+$ ]]
}

@test "lock_release removes the directory" {
  run bash -c '. "$1"; lock_acquire "$2"; lock_release "$2"' _ "$LOCK_LIB" "$LOCKDIR"
  [ "$status" -eq 0 ]
  [ ! -e "$LOCKDIR" ]
}

@test "lock_release succeeds when the directory is missing" {
  run bash -c '. "$1"; lock_release "$2"' _ "$LOCK_LIB" "$LOCKDIR"
  [ "$status" -eq 0 ]
}

@test "the lock can be acquired again after release" {
  hold_lock
  kill "$HOLDER"
  wait "$HOLDER" 2>/dev/null || true
  run_acquire
  [ "$status" -eq 0 ]
}

# Run lock_acquire on <lockdir> in the background. Fail when it takes over 5 s.
acquire_bounded() {
  local out="$BATS_TEST_TMPDIR/bounded.out" pid i
  bash -c '. "$1"; lock_acquire "$2"' _ "$LOCK_LIB" "$1" >"$out" 2>&1 &
  pid=$!
  for i in $(seq 1 50); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill "$pid"
    return 99
  fi
  wait "$pid" || status=$?
  output="$(cat "$out")"
}

@test "lock_acquire fails fast when the parent directory is missing" {
  status=0
  acquire_bounded "$BATS_TEST_TMPDIR/missing/lock" || status=$?
  [ "$status" -eq 1 ]
  [ "$output" = "devnode: cannot create lock $BATS_TEST_TMPDIR/missing/lock" ]
}

@test "lock_acquire fails fast when the parent is a regular file" {
  touch "$BATS_TEST_TMPDIR/file"
  status=0
  acquire_bounded "$BATS_TEST_TMPDIR/file/lock" || status=$?
  [ "$status" -eq 1 ]
  [ "$output" = "devnode: cannot create lock $BATS_TEST_TMPDIR/file/lock" ]
}

@test "lock_acquire fails fast when the lock path is a regular file" {
  touch "$BATS_TEST_TMPDIR/file"
  status=0
  acquire_bounded "$BATS_TEST_TMPDIR/file" || status=$?
  [ "$status" -eq 1 ]
  [ "$output" = "devnode: cannot create lock $BATS_TEST_TMPDIR/file" ]
}

@test "lock_acquire fails fast when it cannot remove a stale lock" {
  [ "$(id -u)" -ne 0 ] || skip "root ignores directory modes"
  READONLY_DIR="$BATS_TEST_TMPDIR/ro"
  mkdir -p "$READONLY_DIR/lock"
  sleep 0 &
  local dead=$!
  wait "$dead"
  echo "$dead" >"$READONLY_DIR/lock/pid"
  chmod 555 "$READONLY_DIR"
  status=0
  acquire_bounded "$READONLY_DIR/lock" || status=$?
  [ "$status" -eq 1 ]
  [ "$output" = "devnode: cannot remove stale lock $READONLY_DIR/lock" ]
}
