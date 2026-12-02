load helpers

bats_require_minimum_version 1.5.0

SRC=/var/lib/devnode/src
C1=1111111111111111111111111111111111111111
C2=3333333333333333333333333333333333333333
TOKEN=s3cr3t-docker-token

setup() {
  setup_env
  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  : >"$STUB_LOG"
  ENV_DIR="$DEVNODE_HOME/default"
  unset DOCKERHUB_USERNAME DOCKERHUB_TOKEN DOCKERHUB_NAMESPACE
}

# Usage: check_out <head> [dirty_files_json] [has_quick]
# Print the answer of build.sh --dry-run.
check_out() {
  jq -cn --arg head "$1" --argjson dirty "${2:-[]}" --argjson quick "${3:-true}" \
    '{head: $head, dirty_files: $dirty, has_quick: $quick}'
}

# Write a VM, a clone record, and a build record of the last build.
# Usage: make_built <version> <commit>
make_built() {
  make_vm default
  make_record default clone.json vm-1 commit "$2"
  make_record default last-build.json vm-1 version "$1" commit "$2"
}

# Print the argument objects that build.sh got on standard input. The tar stream comes first.
stdin_args() {
  grep -a -o '{"commit":[^}]*}' "$STUB_LOG.stdin"
}

# Print the command lines of the build.sh calls.
build_calls() {
  grep -F 'build.sh' "$STUB_LOG" || true
}

# Print the number of ssh calls. The terraform stub writes to the same log.
ssh_calls() {
  grep -c '^root@' "$STUB_LOG" || true
}

build_json() {
  run --separate-stderr "$DEVNODE" --output json build "$@" </dev/null
}

@test "no state gives no_environment, also with --dry-run" {
  local flag
  for flag in --yes --dry-run; do
    build_json --version v1.0.0 "$flag"
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "no_environment" ]
    [ "$(echo "$stderr" | jq -r .error.message)" = "environment 'default' has no VM. Run 'devnode prepare' first." ]
  done
  [ ! -s "$STUB_LOG" ]
}

@test "a VM without a clone record gives no_clone, also with --dry-run" {
  local flag
  make_vm default
  for flag in --yes --dry-run; do
    build_json --version v1.0.0 "$flag"
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "no_clone" ]
    [ "$(echo "$stderr" | jq -r .error.message)" = "environment 'default' has no clone at $SRC. Run 'devnode clone' first." ]
  done
  [ "$(ssh_calls)" -eq 0 ]
}

@test "the clone record of a replaced VM gives no_clone, also with --dry-run" {
  local flag
  make_vm default vm-2
  make_record default clone.json vm-1 commit "$C1"
  make_record default last-build.json vm-1 version v1.0.0 commit "$C1"
  for flag in --yes --dry-run; do
    STUB_SSH_BUILD="$(check_out "$C1")" build_json --version v1.0.0 "$flag"
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "no_clone" ]
  done
  [ "$(ssh_calls)" -eq 0 ]
}

@test "a missing --version gives missing_value" {
  make_built v1.0.0 "$C1"
  build_json --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_value" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "--version is required" ]
  build_json --version
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_value" ]
  [ ! -s "$STUB_LOG" ]
}

@test "the version becomes an image tag with v and a chart version without v" {
  local version
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  for version in 2.16.1-rc1 v2.16.1-rc1; do
    : >"$STUB_LOG.stdin"
    STUB_SSH_BUILD="$(check_out "$C1")" build_json --version "$version" --dry-run
    [ "$status" -eq 0 ]
    stdin_args | jq -e '.image_tag == "v2.16.1-rc1" and .chart_version == "2.16.1-rc1" and .registry_host == "abc123.example.com"'
    echo "$output" | jq -e '.steps[0].reason == "build v2.16.1-rc1 from /var/lib/devnode/src at 1111111"'
  done
}

@test "a bad version fails validation before any ssh call" {
  local value
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  cd "$BATS_TEST_TMPDIR"
  for value in 'v2.16.1+abc' '$(touch x)' 'a b' '-x' '2.16' 'v1.0.0;x'; do
    build_json --version "$value" --dry-run
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_version" ]
  done
  build_json --version '$(touch x)' --yes
  [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_version" ]
  [ ! -s "$STUB_LOG" ]
  [ ! -e x ]
}

@test "no build record builds the commit" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  STUB_SSH_BUILD="$(check_out "$C1")" build_json --version v1.0.0 --dry-run
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -s length)" -eq 1 ]
  echo "$output" | jq -e '.environment == "default" and .exists == true and .terraform == null and .warnings == [] and .dockerhub == false'
  echo "$output" | jq -e '.steps == [{name: "build", status: "needed", reason: "build v1.0.0 from /var/lib/devnode/src at 1111111"}]'
}

@test "the same version and commit is done and builds nothing" {
  make_built v1.0.0 "$C1"
  STUB_SSH_BUILD="$(check_out "$C1")" build_json --version 1.0.0 --yes
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "default", ran: [], skipped: ["build"]}'
  echo "$stderr" | jq -es 'any(.[]; (.steps // [])[0].reason == "v1.0.0 is already built at 1111111" and (.steps // [])[0].status == "done")'
  [ "$(build_calls | wc -l | tr -d ' ')" -eq 1 ]
  jq -e --arg c "$C1" '. == {vm_id: "vm-1", version: "v1.0.0", commit: $c}' "$ENV_DIR/last-build.json"
}

@test "a new version and the same commit is done with one warning" {
  local message="Version changed to v1.0.1, but the clone is still at $C1, the commit already built as v1.0.0. No build planned. Did you forget to commit or to run 'devnode clone'?"
  make_built v1.0.0 "$C1"
  STUB_SSH_BUILD="$(check_out "$C1")" build_json --version v1.0.1 --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --arg w "$message" '.steps[0].status == "done" and .steps[0].reason == "v1.0.1 is already built at 1111111" and .warnings == [$w]'
  STUB_SSH_BUILD="$(check_out "$C1")" run --separate-stderr "$DEVNODE" build --version v1.0.1 --dry-run </dev/null
  [ "$status" -eq 0 ]
  [ "$(echo "$stderr" | grep -v '^Time: ')" = "warning: $message" ]
  [[ "$output" == *"build    done    v1.0.1 is already built at 1111111"* ]] || false
  [[ "$output" != *"Docker Hub"* ]] || false
}

@test "a real run with a warning builds nothing and keeps the record" {
  make_built v1.0.0 "$C1"
  STUB_SSH_BUILD="$(check_out "$C1")" build_json --version v1.0.1 --yes
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "default", ran: [], skipped: ["build"]}'
  echo "$stderr" | jq -es 'any(.[]; (.warnings // []) | length == 1)'
  [ "$(build_calls | wc -l | tr -d ' ')" -eq 1 ]
  jq -e '.version == "v1.0.0"' "$ENV_DIR/last-build.json"
}

@test "the same version and a new commit gives version_reused" {
  local flag
  make_built v1.0.0 "$C1"
  for flag in --yes --dry-run; do
    STUB_SSH_BUILD="$(check_out "$C2")" build_json --version 1.0.0 "$flag"
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "version_reused" ]
    [ "$(echo "$stderr" | jq -r .error.message)" = "the commit changed from $C1 to $C2 but --version is still 1.0.0. Pass a new --version." ]
  done
  [ "$(build_calls | wc -l | tr -d ' ')" -eq 2 ]
  jq -e --arg c "$C1" '.commit == $c' "$ENV_DIR/last-build.json"
}

@test "a new version and a new commit is needed" {
  make_built v1.0.0 "$C1"
  STUB_SSH_BUILD="$(check_out "$C2")" build_json --version v1.0.1 --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.warnings == [] and .steps[0].status == "needed" and .steps[0].reason == "build v1.0.1 from /var/lib/devnode/src at 3333333"'
}

@test "a build record of a replaced VM counts as no record" {
  make_vm default vm-2
  make_record default clone.json vm-2 commit "$C2"
  make_record default last-build.json vm-1 version v1.0.0 commit "$C1"
  STUB_SSH_BUILD="$(check_out "$C2")" build_json --version v1.0.0 --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.steps[0].status == "needed"'
}

@test "a build record without a commit gives corrupt_state" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  make_record default last-build.json vm-1 version v1.0.0
  STUB_SSH_BUILD="$(check_out "$C1")" build_json --version v1.0.1 --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "corrupt_state" ]
}

@test "a dirty tree gives dirty_tree even when the version and commit match the last build" {
  local flag
  make_built v1.0.0 "$C1"
  for flag in --yes --dry-run; do
    STUB_SSH_BUILD="$(check_out "$C1" '[" M a.go","?? b.txt"]')" build_json --version v1.0.0 "$flag"
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "dirty_tree" ]
    [ "$(echo "$stderr" | jq -r .error.message)" = "$SRC has uncommitted changes (2 files). Commit them there, then run 'devnode build' again." ]
  done
}

@test "a dirty tree is checked before the version rule" {
  make_built v1.0.0 "$C1"
  STUB_SSH_BUILD="$(check_out "$C2" '[" M a.go"]')" build_json --version v1.0.0 --dry-run
  [ "$(echo "$stderr" | jq -r .error.code)" = "dirty_tree" ]
}

@test "a clone without dev-scripts/quick gives unsupported_branch" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  STUB_SSH_BUILD="$(check_out "$C1" '[]' false)" build_json --version v1.0.0 --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "unsupported_branch" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "$SRC has no dev-scripts/quick. This branch is not supported." ]
}

@test "--dry-run uploads the scripts, runs build.sh --dry-run once, and writes nothing" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  DOCKERHUB_USERNAME=u DOCKERHUB_TOKEN="$TOKEN" DOCKERHUB_NAMESPACE=n \
    STUB_SSH_BUILD="$(check_out "$C1")" build_json --version v1.0.0 --dry-run
  [ "$status" -eq 0 ]
  grep -q 'tar -xzf' "$STUB_LOG"
  [ "$(build_calls | wc -l | tr -d ' ')" -eq 1 ]
  [[ "$(build_calls)" == *"--dry-run"* ]] || false
  stdin_args | jq -e '. == {commit: "", image_tag: "v1.0.0", chart_version: "1.0.0", registry_host: "abc123.example.com", dockerhub_username: "", dockerhub_token: "", dockerhub_namespace: ""}'
  [ "$(echo "$output" | jq -s length)" -eq 1 ]
  [ ! -e "$ENV_DIR/last-build.json" ]
  run ! grep -q "$TOKEN" "$STUB_LOG.stdin"
}

@test "a real run sends the head of the dry run and writes the record" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  STUB_SSH_BUILD="$(check_out "$C2")" build_json --version 2.16.1-rc1 --yes
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "default", ran: ["build"], skipped: []}'
  echo "$stderr" | jq -es 'any(.[]; (.steps // [])[0].status == "needed")'
  [ "$(build_calls | wc -l | tr -d ' ')" -eq 2 ]
  [[ "$(build_calls | sed -n 1p)" == *"--dry-run"* ]] || false
  [[ "$(build_calls | sed -n 2p)" != *"--dry-run"* ]] || false
  stdin_args | sed -n 2p | jq -e --arg c "$C2" \
    '.commit == $c and .image_tag == "v2.16.1-rc1" and .chart_version == "2.16.1-rc1" and .registry_host == "abc123.example.com"'
  jq -e --arg c "$C2" '. == {vm_id: "vm-1", version: "v2.16.1-rc1", commit: $c}' "$ENV_DIR/last-build.json"
}

@test "a real run in text mode prints the preview and the result" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  STUB_SSH_BUILD="$(check_out "$C1")" run "$DEVNODE" build --version v1.0.0 --yes </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"build    needed  build v1.0.0 from $SRC at 1111111"* ]] || false
  [[ "$output" == *"Done: ran build."* ]] || false
}

@test "a dry run of a needed build says which Docker Hub variable is missing" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  STUB_SSH_BUILD="$(check_out "$C1")" run "$DEVNODE" build --version v1.0.0 --dry-run </dev/null
  [[ "$output" == *"Docker Hub: skipped (set DOCKERHUB_USERNAME, DOCKERHUB_TOKEN, and DOCKERHUB_NAMESPACE to push)"* ]] || false
  DOCKERHUB_USERNAME=u DOCKERHUB_NAMESPACE=n \
    STUB_SSH_BUILD="$(check_out "$C1")" run "$DEVNODE" build --version v1.0.0 --dry-run </dev/null
  [[ "$output" == *"Docker Hub: skipped (missing DOCKERHUB_TOKEN)"* ]] || false
  DOCKERHUB_USERNAME=u DOCKERHUB_TOKEN="$TOKEN" DOCKERHUB_NAMESPACE=n \
    STUB_SSH_BUILD="$(check_out "$C1")" run "$DEVNODE" build --version v1.0.0 --dry-run </dev/null
  [[ "$output" == *"Docker Hub: push images"* ]] || false
  [[ "$output" != *"$TOKEN"* ]] || false
}

@test "the Docker Hub token travels on standard input only" {
  local real_jq spy="$BATS_TEST_TMPDIR/spy"
  real_jq="$(command -v jq)"
  mkdir -p "$spy"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" >>"$JQ_SPY_LOG"\nexec "%s" "$@"\n' "$real_jq" >"$spy/jq"
  chmod +x "$spy/jq"
  export JQ_SPY_LOG="$BATS_TEST_TMPDIR/jq-spy.log"
  : >"$JQ_SPY_LOG"
  PATH="$spy:$PATH"
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  export DOCKERHUB_USERNAME=hubuser DOCKERHUB_TOKEN="$TOKEN" DOCKERHUB_NAMESPACE=hubns
  STUB_SSH_BUILD="$(check_out "$C1")" build_json --version v1.0.0 --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.dockerhub == true'
  [[ "$output$stderr" != *"$TOKEN"* ]] || false
  STUB_SSH_BUILD="$(check_out "$C1")" build_json --version v1.0.0 --yes
  [ "$status" -eq 0 ]
  [[ "$output$stderr" != *"$TOKEN"* ]] || false
  [ -s "$JQ_SPY_LOG" ]
  run ! grep -F "$TOKEN" "$JQ_SPY_LOG"
  run ! grep -F "$TOKEN" "$STUB_LOG"
  stdin_args | sed -n 1p | jq -e '.dockerhub_token == ""'
  stdin_args | tail -n 1 | jq -e --arg t "$TOKEN" \
    '.dockerhub_token == $t and .dockerhub_username == "hubuser" and .dockerhub_namespace == "hubns"'
  grep -a -F -q "$TOKEN" "$STUB_LOG.stdin"
}

@test "a failed build.sh keeps the old record and exits 1" {
  make_built v1.0.0 "$C1"
  STUB_SSH_BUILD="$(check_out "$C2")" STUB_SSH_FAIL=BUILD_RUN build_json --version v1.0.1 --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "step_failed" ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.message')" = "build failed. Fix the error above and run 'devnode build' again." ]
  [ -z "$output" ]
  jq -e --arg c "$C1" '. == {vm_id: "vm-1", version: "v1.0.0", commit: $c}' "$ENV_DIR/last-build.json"
}

@test "a failed first build writes no record" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  STUB_SSH_BUILD="$(check_out "$C1")" STUB_SSH_FAIL=BUILD_RUN build_json --version v1.0.0 --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "step_failed" ]
  [ ! -e "$ENV_DIR/last-build.json" ]
}

@test "a failed dry-run ssh call or a bad answer is an error and not a decision" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  STUB_SSH_FAIL=BUILD build_json --version v1.0.0 --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "step_failed" ]
  [ -z "$output" ]
  STUB_SSH_BUILD='not json' build_json --version v1.0.0 --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "step_failed" ]
  STUB_SSH_BUILD='{"head":"","dirty_files":[],"has_quick":true}' build_json --version v1.0.0 --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "step_failed" ]
}

@test "a failed upload is an error" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  STUB_SSH_FAIL=UPLOAD build_json --version v1.0.0 --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "step_failed" ]
  [ "$(build_calls | wc -l | tr -d ' ')" -eq 0 ]
}

@test "no terminal and no --yes gives confirmation_required" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  STUB_SSH_BUILD="$(check_out "$C1")" build_json --version v1.0.0
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "confirmation_required" ]
  [ "$(build_calls | wc -l | tr -d ' ')" -eq 1 ]
  [ ! -e "$ENV_DIR/last-build.json" ]
}

@test "a held lock gives locked and --dry-run ignores the lock" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  mkdir -p "$ENV_DIR/.lock"
  sleep 30 &
  local holder=$!
  echo "$holder" >"$ENV_DIR/.lock/pid"
  build_json --version v1.0.0 --yes
  local lock_status="$status" lock_stderr="$stderr"
  STUB_SSH_BUILD="$(check_out "$C1")" build_json --version v1.0.0 --dry-run
  local dry_status="$status"
  kill "$holder"
  [ "$lock_status" -eq 1 ]
  [ "$(echo "$lock_stderr" | jq -r .error.code)" = "locked" ]
  [ "$dry_status" -eq 0 ]
}

@test "the lock is released after a run" {
  make_vm default
  make_record default clone.json vm-1 commit "$C1"
  STUB_SSH_BUILD="$(check_out "$C1")" run "$DEVNODE" build --version v1.0.0 --yes </dev/null
  [ "$status" -eq 0 ]
  [ ! -e "$ENV_DIR/.lock" ]
}

@test "an unknown flag fails" {
  make_vm default
  build_json --version v1.0.0 --repo x
  [ "$(echo "$stderr" | jq -r .error.code)" = "unknown_flag" ]
  [ ! -s "$STUB_LOG" ]
}

@test "--name selects another environment and rejects a hostile name" {
  make_vm dev2
  make_record dev2 clone.json vm-1 commit "$C1"
  STUB_SSH_BUILD="$(check_out "$C1")" build_json --version v1.0.0 --name dev2 --yes
  [ "$status" -eq 0 ]
  jq -e '.vm_id == "vm-1" and .version == "v1.0.0"' "$DEVNODE_HOME/dev2/last-build.json"
  [ ! -e "$ENV_DIR" ]
  build_json --version v1.0.0 --name '$(x)' --dry-run
  [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_name" ]
}
