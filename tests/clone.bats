load helpers

bats_require_minimum_version 1.5.0

REPO=https://example.test/o/r.git
OTHER_REPO=https://example.test/o/other.git
GONE_REPO=https://example.test/o/gone.git
SRC=/var/lib/devnode/src
HEAD1=1111111111111111111111111111111111111111
TIP1=2222222222222222222222222222222222222222
HEAD2=3333333333333333333333333333333333333333

setup() {
  setup_env
  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  : >"$STUB_LOG"
  ENV_DIR="$DEVNODE_HOME/default"
  git_fixture main
  export GIT_CONFIG_COUNT=3
  export GIT_CONFIG_KEY_1="url.$FIXTURE_BARE/.insteadOf"
  export GIT_CONFIG_VALUE_1="$OTHER_REPO"
  export GIT_CONFIG_KEY_2="url.$BATS_TEST_TMPDIR/nowhere/.insteadOf"
  export GIT_CONFIG_VALUE_2="$GONE_REPO"
}

# Usage: decision <action> [head] [tip] [changed_files_json] [local_commits_json]
decision() {
  jq -cn --arg action "$1" --arg head "${2:-}" --arg tip "${3:-}" \
    --argjson files "${4:-[]}" --argjson commits "${5:-[]}" \
    '{action: $action, head: $head, tip: $tip, changed_files: $files, local_commits: $commits}'
}

# Write the saved repo and branch.
make_config() {
  mkdir -p "$ENV_DIR"
  printf 'repo=%s\nbranch=%s\n' "${1:-$REPO}" "${2:-main}" >"$ENV_DIR/config"
}

# Print the argument objects that clone.sh got on standard input. The tar stream comes first.
stdin_args() {
  grep -a -o '{"repo":[^}]*}' "$STUB_LOG.stdin"
}

# Print the command lines of the clone.sh calls.
clone_calls() {
  grep -F 'clone.sh' "$STUB_LOG" || true
}

# Print the number of ssh calls. The terraform stub writes to the same log.
ssh_calls() {
  grep -c '^root@' "$STUB_LOG" || true
}

clone_json() {
  run --separate-stderr "$DEVNODE" --output json clone "$@" </dev/null
}

first_clone_args=(--repo "$REPO" --branch main)

@test "no state gives no_environment, also with --dry-run" {
  local flag
  for flag in --yes --dry-run; do
    clone_json "${first_clone_args[@]}" "$flag"
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "no_environment" ]
    [ "$(echo "$stderr" | jq -r .error.message)" = "environment 'default' has no VM. Run 'devnode prepare' first." ]
  done
  [ ! -s "$STUB_LOG" ]
}

@test "a state without prepare.json gives prepare_incomplete, also with --dry-run" {
  local flag
  make_vm default
  rm "$ENV_DIR/prepare.json"
  for flag in --yes --dry-run; do
    clone_json "${first_clone_args[@]}" "$flag"
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "prepare_incomplete" ]
  done
  [ ! -s "$STUB_LOG" ]
}

@test "the first clone needs --repo and --branch" {
  make_vm default
  clone_json --branch main --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_value" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "--repo is required for the first clone" ]
  clone_json --repo "$REPO" --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_value" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "--branch is required for the first clone" ]
  [ ! -s "$STUB_LOG" ]
}

@test "a repeat run needs neither --repo nor --branch" {
  make_vm default
  make_config
  make_record default clone.json vm-1 commit "$HEAD1"
  STUB_SSH_CLONE="$(decision up-to-date "$HEAD1" "$HEAD1")" clone_json --dry-run
  [ "$status" -eq 0 ]
  stdin_args | jq -e '. == {repo: "https://example.test/o/r.git", branch: "main", recorded_commit: "1111111111111111111111111111111111111111", force: false, reclone: false}'
}

@test "--dry-run uploads the scripts, runs clone.sh --dry-run, and writes nothing" {
  make_vm default
  STUB_SSH_CLONE="$(decision clone)" clone_json "${first_clone_args[@]}" --dry-run
  [ "$status" -eq 0 ]
  grep -q 'tar -xzf' "$STUB_LOG"
  [ "$(clone_calls | wc -l | tr -d ' ')" -eq 1 ]
  [[ "$(clone_calls)" == *"--dry-run"* ]] || false
  [ "$(echo "$output" | jq -s length)" -eq 1 ]
  echo "$output" | jq -e '.environment == "default" and .exists == true and .dockerhub == false and .terraform == null and (.steps | length) == 1'
  echo "$output" | jq -e '.steps[0] == {name: "clone", status: "needed", reason: "clone https://example.test/o/r.git@main into /var/lib/devnode/src on the VM"}'
  run ! grep -q 'rev-parse' "$STUB_LOG"
  [ ! -e "$ENV_DIR/clone.json" ]
  [ ! -e "$ENV_DIR/config" ]
}

@test "--dry-run prints the text preview" {
  make_vm default
  STUB_SSH_CLONE="$(decision clone)" run "$DEVNODE" clone "${first_clone_args[@]}" --dry-run </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Environment: default (exists), VM 203.0.113.7"* ]] || false
  [[ "$output" == *"clone    needed  clone $REPO@main into $SRC on the VM"* ]] || false
  [[ "$output" != *"Terraform:"* ]] || false
  [[ "$output" != *"Docker Hub"* ]] || false
}

@test "a real run calls clone.sh, writes the record, and saves repo and branch" {
  make_vm default
  STUB_SSH_CLONE="$(decision clone)" STUB_SSH_HEAD="$TIP1" clone_json "${first_clone_args[@]}" --yes
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "default", ran: ["clone"], skipped: []}'
  echo "$stderr" | jq -es 'any(.[]; (.steps // [])[0].status == "needed")'
  [ "$(clone_calls | wc -l | tr -d ' ')" -eq 2 ]
  [[ "$(clone_calls | sed -n 1p)" == *"--dry-run"* ]] || false
  [[ "$(clone_calls | sed -n 2p)" != *"--dry-run"* ]] || false
  jq -e --arg tip "$TIP1" '. == {vm_id: "vm-1", commit: $tip}' "$ENV_DIR/clone.json"
  [ "$(grep '^repo=' "$ENV_DIR/config")" = "repo=$REPO" ]
  [ "$(grep '^branch=' "$ENV_DIR/config")" = "branch=main" ]
}

@test "a real run in text mode prints the preview and the result" {
  make_vm default
  STUB_SSH_CLONE="$(decision clone)" STUB_SSH_HEAD="$TIP1" run "$DEVNODE" clone "${first_clone_args[@]}" --yes </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"clone    needed"* ]] || false
  [[ "$output" == *"Done: ran clone."* ]] || false
}

@test "the clone step takes its reason from the action" {
  local action expected
  make_vm default
  make_config
  make_record default clone.json vm-1 commit "$HEAD1"
  for action in \
    "clone|needed|clone $REPO@main into $SRC on the VM" \
    "up-to-date|done|clone is up to date at 1111111" \
    "fast-forward|needed|fast-forward $SRC from 1111111 to 2222222"; do
    expected="${action#*|}"
    STUB_SSH_CLONE="$(decision "${action%%|*}" "$HEAD1" "$TIP1")" clone_json --dry-run
    [ "$status" -eq 0 ]
    echo "$output" | jq -e --arg s "${expected%%|*}" --arg r "${expected#*|}" '.steps[0].status == $s and .steps[0].reason == $r'
  done
}

@test "the force action lists the files and commits that --force discards" {
  make_vm default
  make_config
  make_record default clone.json vm-1 commit "$HEAD1"
  STUB_SSH_CLONE="$(decision force "$HEAD1" "$TIP1" '[" M main.go","?? notes.txt"]' '["abc1234 local fix"]')" \
    clone_json --force --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --arg r "force: discard 2 changed files and 1 local commits in $SRC, then check out 2222222" \
    '.steps[0].status == "needed" and .steps[0].reason == $r'
  echo "$output" | jq -e '.steps[0].details.lines == [" M main.go", "?? notes.txt", "abc1234 local fix"]'
  STUB_SSH_CLONE="$(decision force "$HEAD1" "$TIP1" '[" M main.go","?? notes.txt"]' '["abc1234 local fix"]')" \
    run "$DEVNODE" clone --force --dry-run </dev/null
  [[ "$output" == *"    ?? notes.txt"* ]] || false
  [[ "$output" == *"    abc1234 local fix"* ]] || false
}

@test "a failure action gives its error code and names the source directory" {
  local code message
  make_vm default
  make_config
  STUB_SSH_CLONE="$(decision clone_unknown)" clone_json --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "clone_unknown" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "$SRC exists, but devnode has no record of a clone there. Use 'devnode clone --force' to replace it." ]
  make_record default clone.json vm-1 commit "$HEAD1"
  STUB_SSH_CLONE="$(decision clone_missing_commit)" clone_json --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "clone_missing_commit" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "$SRC does not contain the recorded commit 1111111. Use 'devnode clone --force' to pull the branch again." ]
  STUB_SSH_CLONE="$(decision clone_diverged)" clone_json --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "clone_diverged" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "$SRC cannot fast-forward to the tip of main (local changes or local commits). Use 'devnode clone --force' to discard them." ]
}

@test "a failure action also stops a real run and changes nothing" {
  make_vm default
  make_config
  make_record default clone.json vm-1 commit "$HEAD1"
  STUB_SSH_CLONE="$(decision clone_diverged)" STUB_SSH_HEAD="$TIP1" clone_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "clone_diverged" ]
  [ "$(clone_calls | wc -l | tr -d ' ')" -eq 1 ]
  jq -e --arg c "$HEAD1" '. == {vm_id: "vm-1", commit: $c}' "$ENV_DIR/clone.json"
}

@test "an up-to-date clone asks nothing, runs nothing, and refreshes the record" {
  make_vm default
  make_config
  make_record default clone.json vm-1 commit "$HEAD1"
  STUB_SSH_CLONE="$(decision up-to-date "$HEAD2" "$HEAD1")" STUB_SSH_HEAD="$HEAD2" clone_json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "default", ran: [], skipped: ["clone"]}'
  [ "$(clone_calls | wc -l | tr -d ' ')" -eq 1 ]
  grep -q 'rev-parse' "$STUB_LOG"
  jq -e --arg c "$HEAD2" '. == {vm_id: "vm-1", commit: $c}' "$ENV_DIR/clone.json"
}

@test "an up-to-date dry run does not refresh the record" {
  make_vm default
  make_config
  make_record default clone.json vm-1 commit "$HEAD1"
  STUB_SSH_CLONE="$(decision up-to-date "$HEAD2" "$HEAD1")" STUB_SSH_HEAD="$HEAD2" clone_json --dry-run
  [ "$status" -eq 0 ]
  run ! grep -q 'rev-parse' "$STUB_LOG"
  jq -e --arg c "$HEAD1" '.commit == $c' "$ENV_DIR/clone.json"
}

@test "a different repo or branch with a valid record gives setting_fixed" {
  make_vm default
  make_config
  make_record default clone.json vm-1 commit "$HEAD1"
  clone_json --repo "$OTHER_REPO" --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "setting_fixed" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "repo and branch are fixed after the first clone (saved $REPO@main). Use 'devnode clone --force' to change them." ]
  clone_json --branch other --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "setting_fixed" ]
  [ "$(ssh_calls)" -eq 0 ]
  jq -e --arg c "$HEAD1" '.commit == $c' "$ENV_DIR/clone.json"
}

@test "--force with a new repo sends reclone true and saves the new values" {
  make_vm default
  make_config
  make_record default clone.json vm-1 commit "$HEAD1"
  STUB_SSH_CLONE="$(decision clone)" STUB_SSH_HEAD="$TIP1" clone_json --repo "$OTHER_REPO" --force --yes
  [ "$status" -eq 0 ]
  stdin_args | jq -e --arg r "$OTHER_REPO" --arg c "$HEAD1" \
    '. == {repo: $r, branch: "main", recorded_commit: $c, force: true, reclone: true}'
  [ "$(grep '^repo=' "$ENV_DIR/config")" = "repo=$OTHER_REPO" ]
  jq -e --arg c "$TIP1" '.commit == $c' "$ENV_DIR/clone.json"
}

@test "--force with a new branch sends reclone false and saves the new branch" {
  make_vm default
  make_config
  make_record default clone.json vm-1 commit "$HEAD1"
  git -C "$BATS_TEST_TMPDIR/work" push -q "$FIXTURE_BARE" HEAD:refs/heads/other
  STUB_SSH_CLONE="$(decision force "$HEAD1" "$TIP1")" STUB_SSH_HEAD="$TIP1" clone_json --branch other --force --yes
  [ "$status" -eq 0 ]
  stdin_args | jq -e --arg c "$HEAD1" \
    '. == {repo: "https://example.test/o/r.git", branch: "other", recorded_commit: $c, force: true, reclone: false}'
  [ "$(grep '^branch=' "$ENV_DIR/config")" = "branch=other" ]
}

@test "a stale clone record accepts any repo and branch and sends no recorded commit" {
  make_vm default vm-2
  make_record default clone.json vm-1 commit "$HEAD1"
  make_config
  git -C "$BATS_TEST_TMPDIR/work" push -q "$FIXTURE_BARE" HEAD:refs/heads/other
  STUB_SSH_CLONE="$(decision clone)" STUB_SSH_HEAD="$TIP1" clone_json --repo "$OTHER_REPO" --branch other --force --yes
  [ "$status" -eq 0 ]
  stdin_args | jq -e --arg r "$OTHER_REPO" \
    '. == {repo: $r, branch: "other", recorded_commit: "", force: true, reclone: false}'
  jq -e --arg c "$TIP1" '. == {vm_id: "vm-2", commit: $c}' "$ENV_DIR/clone.json"
  [ "$(grep '^repo=' "$ENV_DIR/config")" = "repo=$OTHER_REPO" ]
  [ "$(grep '^branch=' "$ENV_DIR/config")" = "branch=other" ]
}

@test "the preflight fails before any ssh call when the repo or the branch is missing" {
  make_vm default
  clone_json --repo "$GONE_REPO" --branch main --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "repo_unreachable" ]
  clone_json --repo "$REPO" --branch missing --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "branch_not_found" ]
  [ "$(ssh_calls)" -eq 0 ]
  [ ! -e "$ENV_DIR/config" ]
}

@test "hostile values fail validation before any ssh call" {
  local value
  make_vm default
  cd "$BATS_TEST_TMPDIR"
  for value in '$(touch x)' 'a b' "a'b" '"a"' '-x' 'a`x`'; do
    clone_json --repo "$value" --branch main --dry-run
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_repo" ]
    clone_json --repo "$REPO" --branch "$value" --dry-run
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_branch" ]
  done
  clone_json --repo "https://example.test/o/r.git;x" --branch main --yes
  [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_repo" ]
  [ ! -s "$STUB_LOG" ]
  [ ! -e x ]
}

@test "a hostile saved branch also fails validation" {
  make_vm default
  make_config "$REPO" '$(touch x)'
  clone_json --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_branch" ]
  [ ! -s "$STUB_LOG" ]
}

@test "a branch with slashes reaches only the standard input of ssh" {
  make_vm default
  git -C "$BATS_TEST_TMPDIR/work" push -q "$FIXTURE_BARE" HEAD:refs/heads/feature/my-fix
  STUB_SSH_CLONE="$(decision clone)" STUB_SSH_HEAD="$TIP1" clone_json --repo "$REPO" --branch feature/my-fix --yes
  [ "$status" -eq 0 ]
  stdin_args | jq -e '.branch == "feature/my-fix"'
  run ! grep -F 'feature/my-fix' "$STUB_LOG"
  run ! grep -F "$REPO" "$STUB_LOG"
  [ "$(grep '^branch=' "$ENV_DIR/config")" = "branch=feature/my-fix" ]
}

@test "a failed clone.sh keeps the old record and the saved settings" {
  make_vm default
  make_config
  make_record default clone.json vm-1 commit "$HEAD1"
  git -C "$BATS_TEST_TMPDIR/work" push -q "$FIXTURE_BARE" HEAD:refs/heads/other
  STUB_SSH_CLONE="$(decision force "$HEAD1" "$TIP1")" STUB_SSH_FAIL=CLONE_RUN STUB_SSH_HEAD="$TIP1" \
    clone_json --branch other --force --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "step_failed" ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.message')" = "clone failed. Fix the error above and run 'devnode clone' again." ]
  jq -e --arg c "$HEAD1" '. == {vm_id: "vm-1", commit: $c}' "$ENV_DIR/clone.json"
  [ "$(cat "$ENV_DIR/config")" = "repo=$REPO
branch=main" ]
}

@test "a failed first clone writes no record and no settings" {
  make_vm default
  STUB_SSH_CLONE="$(decision clone)" STUB_SSH_FAIL=CLONE_RUN clone_json "${first_clone_args[@]}" --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "step_failed" ]
  [ ! -e "$ENV_DIR/clone.json" ]
  [ ! -e "$ENV_DIR/config" ]
}

@test "a failed dry-run ssh call is an error and not a decision" {
  make_vm default
  STUB_SSH_FAIL=CLONE clone_json "${first_clone_args[@]}" --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "step_failed" ]
  [ -z "$output" ]
  STUB_SSH_CLONE='not json' clone_json "${first_clone_args[@]}" --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "step_failed" ]
  STUB_SSH_CLONE='{"action":"mystery"}' clone_json "${first_clone_args[@]}" --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "step_failed" ]
}

@test "a failed upload is an error" {
  make_vm default
  STUB_SSH_FAIL=UPLOAD clone_json "${first_clone_args[@]}" --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "step_failed" ]
  [ "$(clone_calls | wc -l | tr -d ' ')" -eq 0 ]
}

@test "a failed head read after clone.sh writes no record" {
  make_vm default
  STUB_SSH_CLONE="$(decision clone)" STUB_SSH_FAIL=HEAD clone_json "${first_clone_args[@]}" --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "step_failed" ]
  [ ! -e "$ENV_DIR/clone.json" ]
  [ ! -e "$ENV_DIR/config" ]
}

@test "no terminal and no --yes gives confirmation_required" {
  make_vm default
  STUB_SSH_CLONE="$(decision clone)" clone_json "${first_clone_args[@]}"
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "confirmation_required" ]
  [ "$(clone_calls | wc -l | tr -d ' ')" -eq 1 ]
  [ ! -e "$ENV_DIR/clone.json" ]
  [ ! -e "$ENV_DIR/config" ]
}

@test "a held lock gives locked and --dry-run ignores the lock" {
  make_vm default
  mkdir -p "$ENV_DIR/.lock"
  sleep 30 &
  local holder=$!
  echo "$holder" >"$ENV_DIR/.lock/pid"
  clone_json "${first_clone_args[@]}" --yes
  local lock_status="$status" lock_stderr="$stderr"
  STUB_SSH_CLONE="$(decision clone)" clone_json "${first_clone_args[@]}" --dry-run
  local dry_status="$status"
  kill "$holder"
  [ "$lock_status" -eq 1 ]
  [ "$(echo "$lock_stderr" | jq -r .error.code)" = "locked" ]
  [ "$dry_status" -eq 0 ]
}

@test "the lock is released after a run" {
  make_vm default
  STUB_SSH_CLONE="$(decision clone)" STUB_SSH_HEAD="$TIP1" run "$DEVNODE" clone "${first_clone_args[@]}" --yes </dev/null
  [ "$status" -eq 0 ]
  [ ! -e "$ENV_DIR/.lock" ]
}

@test "an unknown flag and a missing flag value fail" {
  make_vm default
  clone_json --size x
  [ "$(echo "$stderr" | jq -r .error.code)" = "unknown_flag" ]
  clone_json --repo
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_value" ]
  [ ! -s "$STUB_LOG" ]
}

@test "--name selects another environment and rejects a hostile name" {
  make_vm dev2
  STUB_SSH_CLONE="$(decision clone)" STUB_SSH_HEAD="$TIP1" clone_json "${first_clone_args[@]}" --name dev2 --yes
  [ "$status" -eq 0 ]
  jq -e '.vm_id == "vm-1"' "$DEVNODE_HOME/dev2/clone.json"
  [ ! -e "$ENV_DIR" ]
  clone_json "${first_clone_args[@]}" --name '$(x)' --dry-run
  [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_name" ]
}
