load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  SOURCE_LIB="$BATS_TEST_DIRNAME/../remote/lib/source.sh"
  REPO="https://example.test/o/r.git"
  BRANCH="feature/my-fix"
  DIR="$BATS_TEST_TMPDIR/src"
  git_fixture "$BRANCH"
  COMMIT="$(git -C "$FIXTURE_BARE" rev-parse "refs/heads/$BRANCH")"
  . "$SOURCE_LIB"
}

# Usage: decide <recorded_commit> [force] [reclone]
decide() {
  source_decide "$DIR" "$REPO" "$BRANCH" "$1" "${2:-0}" "${3:-0}" 2>/dev/null
}

# Usage: field <json> <jq filter>
field() {
  printf '%s' "$1" | jq -r "$2"
}

# Usage: local_commit <message>
local_commit() {
  git -C "$DIR" -c user.name=test -c user.email=test@example.test \
    commit -q --allow-empty -m "$1"
}

# Usage: snapshot
snapshot() {
  git -C "$DIR" rev-parse HEAD
  git -C "$DIR" status --porcelain
}

clone_first() {
  source_apply "$DIR" "$REPO" "$BRANCH" clone
}

@test "source_validate_args accepts a normal repo and branch" {
  run source_validate_args "$REPO" "feature/my-fix"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run source_validate_args "https://github.com/rancher/rancher.git" "release/v2.16"
  [ "$status" -eq 0 ]
}

@test "source_validate_args rejects bad values" {
  run source_validate_args "http://x/y/z" "main"
  [ "$status" -eq 1 ]
  [ -n "$output" ]
  run source_validate_args "$REPO" "-x"
  [ "$status" -eq 1 ]
  run source_validate_args "$REPO" "a b"
  [ "$status" -eq 1 ]
  run source_validate_args "$REPO" ""
  [ "$status" -eq 1 ]
  run source_validate_args "$(printf 'https://x/y\nz')" "main"
  [ "$status" -eq 1 ]
  run source_validate_args "https://x/y z" "main"
  [ "$status" -eq 1 ]
  run source_validate_args "$REPO" 'a$(touch x)'
  [ "$status" -eq 1 ]
}

@test "source_decide says clone when no directory exists" {
  run decide ""
  [ "$status" -eq 0 ]
  [ "$(field "$output" .action)" = "clone" ]
  [ "$(field "$output" .head)" = "" ]
  [ "$(field "$output" .tip)" = "" ]
  [ "$(field "$output" '.changed_files | length')" = "0" ]
  [ "$(field "$output" '.local_commits | length')" = "0" ]
  [ ! -e "$DIR" ]
}

@test "source_decide says up-to-date when the tip equals HEAD" {
  clone_first
  run decide "$COMMIT"
  [ "$status" -eq 0 ]
  [ "$(field "$output" .action)" = "up-to-date" ]
  [ "$(field "$output" .head)" = "$COMMIT" ]
  [ "$(field "$output" .tip)" = "$COMMIT" ]
}

@test "source_decide says up-to-date with a dirty tree" {
  clone_first
  touch "$DIR/mine.txt"
  run decide "$COMMIT"
  [ "$(field "$output" .action)" = "up-to-date" ]
}

@test "source_decide says up-to-date with a local commit on top" {
  clone_first
  local_commit "mine"
  run decide "$COMMIT"
  [ "$(field "$output" .action)" = "up-to-date" ]
  [ "$(field "$output" .head)" != "$COMMIT" ]
}

@test "source_decide says fast-forward for a new upstream commit and a clean tree" {
  clone_first
  local new
  new="$(git_fixture_commit "$BRANCH" go.mod "module one")"
  run decide "$COMMIT"
  [ "$(field "$output" .action)" = "fast-forward" ]
  [ "$(field "$output" .head)" = "$COMMIT" ]
  [ "$(field "$output" .tip)" = "$new" ]
}

@test "source_decide says clone_diverged for a new upstream commit and a dirty tree" {
  clone_first
  git_fixture_commit "$BRANCH" go.mod "module one" >/dev/null
  touch "$DIR/mine.txt"
  run decide "$COMMIT"
  [ "$(field "$output" .action)" = "clone_diverged" ]
}

@test "source_decide says clone_diverged after a local rebase and an upstream move" {
  clone_first
  git -C "$DIR" -c user.name=test -c user.email=test@example.test \
    commit -q --amend --allow-empty -m "rebased"
  git_fixture_commit "$BRANCH" go.mod "module one" >/dev/null
  run decide "$COMMIT"
  [ "$(field "$output" .action)" = "clone_diverged" ]
}

@test "source_decide says clone_missing_commit when the recorded commit is absent" {
  clone_first
  run decide "0000000000000000000000000000000000000000"
  [ "$status" -eq 0 ]
  [ "$(field "$output" .action)" = "clone_missing_commit" ]
}

@test "source_decide says clone_unknown without a recorded commit" {
  clone_first
  run decide ""
  [ "$status" -eq 0 ]
  [ "$(field "$output" .action)" = "clone_unknown" ]
}

@test "source_decide says clone_unknown for a directory without .git" {
  mkdir -p "$DIR"
  run decide "$COMMIT"
  [ "$status" -eq 0 ]
  [ "$(field "$output" .action)" = "clone_unknown" ]
}

@test "source_decide with force on a directory without .git says clone" {
  mkdir -p "$DIR"
  run decide "$COMMIT" 1
  [ "$(field "$output" .action)" = "clone" ]
}

@test "source_decide with force lists the changed file and the local commit" {
  clone_first
  touch "$DIR/mine.txt"
  local_commit "my work"
  run decide "$COMMIT" 1
  [ "$status" -eq 0 ]
  [ "$(field "$output" .action)" = "force" ]
  [ "$(field "$output" '.changed_files | length')" = "1" ]
  [[ "$(field "$output" '.changed_files[0]')" == *"mine.txt" ]] || false
  [ "$(field "$output" '.local_commits | length')" = "1" ]
  [[ "$(field "$output" '.local_commits[0]')" == *"my work" ]] || false
}

# Usage: use_other_repo
# Make a second URL reach the same bare repo and request it.
use_other_repo() {
  REPO="https://example.test/o/other.git"
  export GIT_CONFIG_COUNT=2
  export GIT_CONFIG_KEY_1="url.$FIXTURE_BARE/.insteadOf"
  export GIT_CONFIG_VALUE_1="$REPO"
}

@test "source_decide with force and a different repo says clone" {
  clone_first
  use_other_repo
  run decide "" 1
  [ "$status" -eq 0 ]
  [ "$(field "$output" .action)" = "clone" ]
}

@test "source_decide with force and the same repo and no recorded commit says force" {
  clone_first
  run decide "" 1
  [ "$status" -eq 0 ]
  [ "$(field "$output" .action)" = "force" ]
}

@test "source_decide with force and a clone without origin says clone" {
  clone_first
  git -C "$DIR" remote remove origin
  run decide "" 1
  [ "$status" -eq 0 ]
  [ "$(field "$output" .action)" = "clone" ]
}

@test "source_apply after a force decision with a different repo sets origin to that repo" {
  clone_first
  use_other_repo
  action="$(field "$(decide "" 1)" .action)"
  [ "$action" = "clone" ]
  run source_apply "$DIR" "$REPO" "$BRANCH" "$action"
  [ "$status" -eq 0 ]
  [ "$(git -C "$DIR" config --get remote.origin.url)" = "$REPO" ]
}

@test "source_decide with reclone says clone" {
  clone_first
  run decide "$COMMIT" 0 1
  [ "$(field "$output" .action)" = "clone" ]
}

@test "source_decide limits the lists" {
  clone_first
  local i
  for i in $(seq 1 60); do touch "$DIR/f$i"; done
  for i in $(seq 1 25); do local_commit "c$i"; done
  run decide "$COMMIT" 1
  [ "$(field "$output" '.changed_files | length')" = "50" ]
  [ "$(field "$output" '.local_commits | length')" = "20" ]
}

@test "source_decide fails when the fetch fails" {
  clone_first
  run source_decide "$DIR" "$REPO" "no-such-branch" "$COMMIT" 0 0
  [ "$status" -eq 1 ]
  [ -n "$output" ]
}

@test "source_decide never changes the working tree" {
  clone_first
  git_fixture_commit "$BRANCH" go.mod "module one" >/dev/null
  touch "$DIR/mine.txt"
  local before after
  before="$(snapshot)"
  decide "$COMMIT" >/dev/null
  decide "$COMMIT" 1 >/dev/null
  decide "" >/dev/null
  after="$(snapshot)"
  [ "$before" = "$after" ]
  [ -e "$DIR/mine.txt" ]
}

@test "source_apply clone makes a detached clone with no tags" {
  run source_apply "$DIR" "$REPO" "$BRANCH" clone
  [ "$status" -eq 0 ]
  [ "$(git -C "$DIR" rev-parse HEAD)" = "$COMMIT" ]
  run ! git -C "$DIR" symbolic-ref -q HEAD
  [ -z "$(git -C "$DIR" tag -l)" ]
  [ ! -e "$DIR.new" ]
}

@test "source_apply clone replaces an existing directory" {
  mkdir -p "$DIR"
  touch "$DIR/old.txt"
  run source_apply "$DIR" "$REPO" "$BRANCH" clone
  [ "$status" -eq 0 ]
  [ ! -e "$DIR/old.txt" ]
  [ "$(git -C "$DIR" rev-parse HEAD)" = "$COMMIT" ]
  [ ! -e "$DIR.new" ]
}

@test "source_apply clone removes an old .new directory" {
  mkdir -p "$DIR.new"
  touch "$DIR.new/stale"
  run source_apply "$DIR" "$REPO" "$BRANCH" clone
  [ "$status" -eq 0 ]
  [ ! -e "$DIR.new" ]
  [ ! -e "$DIR/stale" ]
}

@test "source_apply clone from an unreachable repo keeps the directory" {
  clone_first
  touch "$DIR/mine.txt"
  run source_apply "$DIR" "https://example.test/o/missing.git" "$BRANCH" clone
  [ "$status" -eq 1 ]
  [ -e "$DIR/mine.txt" ]
  [ "$(git -C "$DIR" rev-parse HEAD)" = "$COMMIT" ]
  [ ! -e "$DIR.new" ]
}

@test "source_apply clone with a missing branch keeps the directory" {
  clone_first
  run source_apply "$DIR" "$REPO" "no-such-branch" clone
  [ "$status" -eq 1 ]
  [ "$(git -C "$DIR" rev-parse HEAD)" = "$COMMIT" ]
  [ ! -e "$DIR.new" ]
}

@test "source_apply fast-forward moves HEAD to the tip" {
  clone_first
  local new
  new="$(git_fixture_commit "$BRANCH" go.mod "module one")"
  decide "$COMMIT" >/dev/null
  run source_apply "$DIR" "$REPO" "$BRANCH" fast-forward
  [ "$status" -eq 0 ]
  [ "$(git -C "$DIR" rev-parse HEAD)" = "$new" ]
  run ! git -C "$DIR" symbolic-ref -q HEAD
}

@test "source_apply force discards untracked files and local commits" {
  clone_first
  echo mine >"$DIR/mine.txt"
  git -C "$DIR" add mine.txt
  local_commit "my work"
  touch "$DIR/untracked.txt"
  decide "$COMMIT" 1 >/dev/null
  run source_apply "$DIR" "$REPO" "$BRANCH" force
  [ "$status" -eq 0 ]
  [ "$(git -C "$DIR" rev-parse HEAD)" = "$COMMIT" ]
  [ ! -e "$DIR/untracked.txt" ]
  [ ! -e "$DIR/mine.txt" ]
  [ -z "$(git -C "$DIR" status --porcelain)" ]
}

@test "source_apply fails on a git failure" {
  clone_first
  run source_apply "$DIR" "$REPO" "no-such-branch" fast-forward
  [ "$status" -eq 1 ]
  run source_apply "$DIR" "$REPO" "$BRANCH" bogus
  [ "$status" -eq 1 ]
}

@test "source_check reports a clean clone" {
  clone_first
  mkdir -p "$DIR/dev-scripts"
  touch "$DIR/dev-scripts/quick"
  git -C "$DIR" add dev-scripts/quick
  git -C "$DIR" -c user.name=test -c user.email=test@example.test \
    commit -q -m "add quick"
  run --separate-stderr source_check "$DIR"
  [ "$status" -eq 0 ]
  [ "$(field "$output" .head)" = "$(git -C "$DIR" rev-parse HEAD)" ]
  [ "$(field "$output" '.dirty_files | length')" = "0" ]
  [ "$(field "$output" .has_quick)" = "true" ]
}

@test "source_check says has_quick is false without dev-scripts/quick" {
  clone_first
  run source_check "$DIR"
  [ "$status" -eq 0 ]
  [ "$(field "$output" .has_quick)" = "false" ]
}

@test "source_check says has_quick is false when dev-scripts/quick is a directory" {
  clone_first
  mkdir -p "$DIR/dev-scripts/quick"
  run source_check "$DIR"
  [ "$(field "$output" .has_quick)" = "false" ]
}

@test "source_check lists a modified tracked file" {
  local c1
  c1="$(git_fixture_commit "$BRANCH" go.mod "module one")"
  clone_first
  echo "local change" >"$DIR/go.mod"
  run source_check "$DIR"
  [ "$status" -eq 0 ]
  [ "$(field "$output" '.dirty_files | length')" = "1" ]
  [[ "$(field "$output" '.dirty_files[0]')" == *"go.mod" ]] || false
  [ "$(field "$output" .head)" = "$c1" ]
}

@test "source_check lists an untracked file" {
  clone_first
  touch "$DIR/mine.txt"
  run source_check "$DIR"
  [ "$status" -eq 0 ]
  [ "$(field "$output" '.dirty_files | length')" = "1" ]
  [[ "$(field "$output" '.dirty_files[0]')" == *"mine.txt" ]] || false
}

@test "source_check treats a git-ignored file as clean" {
  clone_first
  echo "ignored.txt" >>"$DIR/.git/info/exclude"
  touch "$DIR/ignored.txt"
  run source_check "$DIR"
  [ "$status" -eq 0 ]
  [ "$(field "$output" '.dirty_files | length')" = "0" ]
}

@test "source_check limits the dirty files to 50" {
  clone_first
  local i
  for i in $(seq 1 60); do touch "$DIR/f$i"; done
  run source_check "$DIR"
  [ "$(field "$output" '.dirty_files | length')" = "50" ]
}

@test "source_check fails for a directory that is not a git repo" {
  mkdir -p "$DIR"
  run source_check "$DIR"
  [ "$status" -eq 1 ]
  run source_check "$BATS_TEST_TMPDIR/missing"
  [ "$status" -eq 1 ]
}

@test "source_check fails when git status fails" {
  clone_first
  git -C "$DIR" status --porcelain >/dev/null
  printf 'broken index' >"$DIR/.git/index"
  run ! git -C "$DIR" status --porcelain
  run source_check "$DIR"
  [ "$status" -eq 1 ]
  [ -z "$(printf '%s' "$output" | jq -r '.head // empty' 2>/dev/null)" ]
}

@test "source_decide fails when only git status fails" {
  clone_first
  git() {
    [[ " $* " != *" status "* ]] || return 128
    command git "$@"
  }
  run decide "$COMMIT"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}
