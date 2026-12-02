load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  REMOTE="$BATS_TEST_DIRNAME/../remote"
  REPO="https://example.test/o/r.git"
  BRANCH="feature/clone"
  export DEVNODE_VAR="$BATS_TEST_TMPDIR/var"
  SRC="$DEVNODE_VAR/src"
  mkdir -p "$DEVNODE_VAR"
  git_fixture "$BRANCH"
  COMMIT="$(git -C "$FIXTURE_BARE" rev-parse "refs/heads/$BRANCH")"
}

teardown() {
  [ -z "${HOLDER:-}" ] || kill "$HOLDER" 2>/dev/null || true
  [ -z "${HOLDER:-}" ] || wait "$HOLDER" 2>/dev/null || true
}

# Usage: write_args <recorded_commit> [force] [reclone]
write_args() {
  ARGS="$BATS_TEST_TMPDIR/args.json"
  jq -n --arg repo "$REPO" --arg branch "$BRANCH" --arg commit "$1" \
    --argjson force "${2:-false}" --argjson reclone "${3:-false}" \
    '{repo: $repo, branch: $branch, recorded_commit: $commit, force: $force, reclone: $reclone}' >"$ARGS"
}

hold_lock() {
  bash -c '. "$1"; lock_acquire "$2" && exec sleep 60' _ "$REMOTE/lib/lock.sh" "$DEVNODE_VAR/build.lock" &
  HOLDER=$!
  local i
  for i in $(seq 1 100); do
    [ -s "$DEVNODE_VAR/build.lock/pid" ] && break
    sleep 0.1
  done
}

run_clone() {
  run bash "$REMOTE/clone.sh" "$ARGS" "$@"
}

@test "dry run prints one JSON object and takes no lock" {
  write_args ""
  run --separate-stderr bash "$REMOTE/clone.sh" "$ARGS" --dry-run
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r .action)" = "clone" ]
  printf '%s' "$output" | jq -e 'has("head", "tip", "changed_files", "local_commits")' >/dev/null
  [ ! -e "$DEVNODE_VAR/build.lock" ]
  [ ! -e "$SRC" ]
}

@test "dry run works while another run holds the lock" {
  write_args ""
  hold_lock
  run bash "$REMOTE/clone.sh" "$ARGS" --dry-run
  [ "$status" -eq 0 ]
}

@test "dry run exits 0 for a failure action" {
  write_args ""
  bash "$REMOTE/clone.sh" "$ARGS" >/dev/null
  write_args "0000000000000000000000000000000000000000"
  run --separate-stderr bash "$REMOTE/clone.sh" "$ARGS" --dry-run
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r .action)" = "clone_missing_commit" ]
}

@test "a real run clones into the source directory with a detached HEAD" {
  write_args ""
  run_clone
  [ "$status" -eq 0 ]
  [[ "$output" == *"==> clone"* ]] || false
  [ "$(git -C "$SRC" rev-parse HEAD)" = "$COMMIT" ]
  run ! git -C "$SRC" symbolic-ref -q HEAD
  [ ! -e "$DEVNODE_VAR/build.lock" ]
}

@test "a real run reports up-to-date and exits 0" {
  write_args ""
  bash "$REMOTE/clone.sh" "$ARGS" >/dev/null
  write_args "$COMMIT"
  run_clone
  [ "$status" -eq 0 ]
  [[ "$output" == *"up-to-date"* ]] || false
}

@test "a real run fast-forwards" {
  write_args ""
  bash "$REMOTE/clone.sh" "$ARGS" >/dev/null
  local new
  new="$(git_fixture_commit "$BRANCH" go.mod "module one")"
  write_args "$COMMIT"
  run_clone
  [ "$status" -eq 0 ]
  [ "$(git -C "$SRC" rev-parse HEAD)" = "$new" ]
}

@test "force discards a user change" {
  write_args ""
  bash "$REMOTE/clone.sh" "$ARGS" >/dev/null
  touch "$SRC/mine.txt"
  write_args "$COMMIT" true
  run_clone
  [ "$status" -eq 0 ]
  [ ! -e "$SRC/mine.txt" ]
}

@test "reclone replaces the directory" {
  write_args ""
  bash "$REMOTE/clone.sh" "$ARGS" >/dev/null
  touch "$SRC/mine.txt"
  write_args "$COMMIT" true true
  run_clone
  [ "$status" -eq 0 ]
  [ ! -e "$SRC/mine.txt" ]
  [ "$(git -C "$SRC" rev-parse HEAD)" = "$COMMIT" ]
}

@test "clone_diverged keeps the user change and names the directory and --force" {
  write_args ""
  bash "$REMOTE/clone.sh" "$ARGS" >/dev/null
  touch "$SRC/mine.txt"
  git_fixture_commit "$BRANCH" go.mod "module one" >/dev/null
  write_args "$COMMIT"
  run_clone
  [ "$status" -eq 1 ]
  [[ "$output" == *"devnode: clone_diverged:"* ]] || false
  [[ "$output" == *"$SRC"* ]] || false
  [[ "$output" == *"devnode clone --force"* ]] || false
  [ -e "$SRC/mine.txt" ]
  [ "$(git -C "$SRC" rev-parse HEAD)" = "$COMMIT" ]
}

@test "clone_missing_commit exits 1 and names the directory and --force" {
  write_args ""
  bash "$REMOTE/clone.sh" "$ARGS" >/dev/null
  write_args "0000000000000000000000000000000000000000"
  run_clone
  [ "$status" -eq 1 ]
  [[ "$output" == *"devnode: clone_missing_commit:"* ]] || false
  [[ "$output" == *"$SRC"* ]] || false
  [[ "$output" == *"devnode clone --force"* ]] || false
}

@test "clone_unknown exits 1 and names the directory" {
  write_args ""
  bash "$REMOTE/clone.sh" "$ARGS" >/dev/null
  run_clone
  [ "$status" -eq 1 ]
  [[ "$output" == *"devnode: clone_unknown:"* ]] || false
  [[ "$output" == *"$SRC"* ]] || false
}

@test "a missing branch exits 1" {
  write_args ""
  bash "$REMOTE/clone.sh" "$ARGS" >/dev/null
  BRANCH="no-such-branch"
  write_args "$COMMIT"
  run_clone
  [ "$status" -eq 1 ]
  run_clone --dry-run
  [ "$status" -eq 1 ]
}

@test "a hostile value exits 1 before any git call" {
  local stubs="$BATS_TEST_TMPDIR/gitstub" b
  mkdir -p "$stubs"
  printf '#!/bin/sh\necho "$@" >>"%s/git.log"\nexit 1\n' "$BATS_TEST_TMPDIR" >"$stubs/git"
  chmod +x "$stubs/git"
  for b in "-x" "a b" "\$(touch $BATS_TEST_TMPDIR/pwned)" "a;touch $BATS_TEST_TMPDIR/pwned"; do
    BRANCH="$b"
    write_args ""
    PATH="$stubs:$PATH" run_clone
    [ "$status" -eq 1 ]
    PATH="$stubs:$PATH" run_clone --dry-run
    [ "$status" -eq 1 ]
  done
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
  [ ! -e "$BATS_TEST_TMPDIR/git.log" ]
  [ ! -e "$SRC" ]
}

@test "a hostile repo exits 1 before any git call" {
  REPO="http://example.test/o/r.git"
  write_args ""
  run_clone
  [ "$status" -eq 1 ]
  [ ! -e "$SRC" ]
}

@test "a second run while the first holds the lock exits 1" {
  write_args ""
  hold_lock
  run_clone
  [ "$status" -eq 1 ]
  [[ "$output" == *"another devnode run"* ]] || false
  [ "$(cat "$DEVNODE_VAR/build.lock/pid")" = "$HOLDER" ]
  [ ! -e "$SRC" ]
}
