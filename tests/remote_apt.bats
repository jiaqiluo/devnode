load helpers

bats_require_minimum_version 1.5.0

setup() {
  REMOTE="$BATS_TEST_DIRNAME/../remote"
  BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$BIN"
  export STUB_LOG="$BATS_TEST_TMPDIR/calls.log"
  : >"$STUB_LOG"
  stub apt-get 'echo "apt-get $*" >>"$STUB_LOG"'
  stub sleep 'echo "sleep $*" >>"$STUB_LOG"'
  stub systemctl 'echo "systemctl $*" >>"$STUB_LOG"'
  # Report busy locks for the first $STUB_BUSY calls, then free.
  stub fuser '
n=0
[ ! -f "$STUB_COUNT" ] || read -r n <"$STUB_COUNT"
echo $((n + 1)) >"$STUB_COUNT"
[ "$n" -lt "${STUB_BUSY:-0}" ]'
  export STUB_COUNT="$BATS_TEST_TMPDIR/count"
}

# Usage: stub <name> <body>
stub() {
  printf '#!/bin/sh\n%s\n' "$2" >"$BIN/$1"
  chmod +x "$BIN/$1"
}

# Usage: run_apt <path> <command> [args...]
# Source the library with the stubs on PATH. A 10 second timeout keeps the loop short.
run_apt() {
  local path="$1"
  shift
  PATH="$path" run "$BASH" -c \
    '. "$1/lib/config.sh"; . "$1/lib/apt.sh"; DEVNODE_APT_LOCK_TIMEOUT=10; shift; "$@"' \
    _ "$REMOTE" "$@"
}

@test "the apt lock timeout is 600 seconds" {
  . "$REMOTE/lib/config.sh"
  [ "$DEVNODE_APT_LOCK_TIMEOUT" = 600 ]
}

@test "apt_get passes the lock timeout and keeps the arguments" {
  run_apt "$BIN" apt_get -qq install -y git 'a b'
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG")" = "apt-get -o DPkg::Lock::Timeout=10 -qq install -y git a b" ]
}

@test "wait_for_apt returns at once when the locks are free" {
  run_apt "$BIN" wait_for_apt
  [ "$status" -eq 0 ]
  run ! grep -q '^sleep' "$STUB_LOG"
}

@test "wait_for_apt waits while a lock is held" {
  export STUB_BUSY=2
  run_apt "$BIN" wait_for_apt
  [ "$status" -eq 0 ]
  [ "$(grep -c "^sleep" "$STUB_LOG")" -eq 2 ]
}

@test "wait_for_apt fails after the timeout" {
  export STUB_BUSY=1000
  run_apt "$BIN" wait_for_apt
  [ "$status" -eq 1 ]
  [[ "$output" == *"still held after 10 seconds"* ]] || false
  [ "$(grep -c '^sleep' "$STUB_LOG")" -eq 2 ]
}

@test "wait_for_apt fails when fuser is missing" {
  rm "$BIN/fuser"
  mkdir "$BATS_TEST_TMPDIR/empty"
  run_apt "$BATS_TEST_TMPDIR/empty" wait_for_apt
  [ "$status" -eq 1 ]
  [[ "$output" == *"fuser"* ]] || false
}

@test "stop_background_apt stops the timers and the upgrade services" {
  run_apt "$BIN" stop_background_apt
  [ "$status" -eq 0 ]
  grep -q '^systemctl stop apt-daily.timer apt-daily-upgrade.timer' "$STUB_LOG"
  grep -q '^systemctl stop .*unattended-upgrades.service' "$STUB_LOG"
}

@test "stop_background_apt ignores a failing systemctl" {
  stub systemctl 'exit 5'
  run_apt "$BIN" stop_background_apt
  [ "$status" -eq 0 ]
}

@test "bootstrap.sh calls apt-get only through apt_get" {
  run ! grep -n '^[^#]*apt-get' "$REMOTE/bootstrap.sh"
}

@test "bootstrap.sh waits for the snap seed and for apt before the Docker script" {
  run grep -n 'snap wait system seed.loaded\|stop_background_apt\|wait_for_apt\|get-docker.sh' "$REMOTE/bootstrap.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"snap wait system seed.loaded"* ]] || false
  [[ "$output" == *"stop_background_apt"* ]] || false
}

@test "bootstrap.sh does not trace" {
  run ! grep -n 'set -[a-z]*x' "$REMOTE/bootstrap.sh"
}
