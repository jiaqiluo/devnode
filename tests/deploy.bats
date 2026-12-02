load helpers

bats_require_minimum_version 1.5.0

C1=1111111111111111111111111111111111111111
C2=3333333333333333333333333333333333333333
INSTALL='{"action":"deploy"}'
UPGRADE='{"action":"upgrade"}'

setup() {
  setup_env
  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  : >"$STUB_LOG"
  ENV_DIR="$DEVNODE_HOME/default"
}

# Write a VM and a build record.
# Usage: make_built <version> <commit>
make_built() {
  make_vm default
  make_record default last-build.json vm-1 version "$1" commit "$2"
}

# Print the argument objects that deploy.sh got on standard input. The tar stream comes first.
stdin_args() {
  grep -a -o '{"image_tag":[^}]*}' "$STUB_LOG.stdin"
}

# Print the command lines of the deploy.sh calls.
deploy_calls() {
  grep -F 'deploy.sh' "$STUB_LOG" || true
}

# Print the number of ssh calls. The terraform stub writes to the same log.
ssh_calls() {
  grep -c '^root@' "$STUB_LOG" || true
}

deploy_json() {
  run --separate-stderr "$DEVNODE" --output json deploy "$@" </dev/null
}

@test "no state gives no_environment, also with --dry-run" {
  local flag
  for flag in --yes --dry-run; do
    deploy_json "$flag"
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "no_environment" ]
    [ "$(echo "$stderr" | jq -r .error.message)" = "environment 'default' has no VM. Run 'devnode prepare' first." ]
  done
  [ ! -s "$STUB_LOG" ]
}

@test "a VM without a build record gives no_build, also with --dry-run" {
  local flag
  make_vm default
  for flag in --yes --dry-run; do
    STUB_SSH_DEPLOY="$INSTALL" deploy_json "$flag"
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "no_build" ]
    [ "$(echo "$stderr" | jq -r .error.message)" = "environment 'default' has no built images. Run 'devnode build --version <v>' first." ]
  done
  [ "$(ssh_calls)" -eq 0 ]
}

@test "the build record of a replaced VM gives no_build, also with --dry-run" {
  local flag
  make_vm default vm-2
  make_record default last-build.json vm-1 version v1.0.0 commit "$C1"
  for flag in --yes --dry-run; do
    STUB_SSH_DEPLOY="$INSTALL" deploy_json "$flag"
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "no_build" ]
  done
  [ "$(ssh_calls)" -eq 0 ]
}

@test "a --version flag gives unknown_flag" {
  make_built v2.16.1-rc1 "$C1"
  deploy_json --version v1.0.0
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "unknown_flag" ]
  [ ! -s "$STUB_LOG" ]
}

@test "an unknown flag fails" {
  make_built v2.16.1-rc1 "$C1"
  deploy_json --repo x
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "unknown_flag" ]
  [ ! -s "$STUB_LOG" ]
}

@test "a first deploy is needed and installs Rancher" {
  make_built v2.16.1-rc1 "$C1"
  STUB_SSH_DEPLOY="$INSTALL" deploy_json --dry-run
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -s length)" -eq 1 ]
  echo "$output" | jq -e '.environment == "default" and .exists == true and .terraform == null and .warnings == [] and .dockerhub == false'
  echo "$output" | jq -e '.steps == [{name: "deploy", status: "needed", reason: "install Rancher v2.16.1-rc1 in k3d"}]'
}

@test "an existing release is needed and upgrades Rancher" {
  make_built v2.16.1-rc1 "$C1"
  make_record default deployed.json vm-1 version v2.16.0 commit "$C2"
  STUB_SSH_DEPLOY="$UPGRADE" deploy_json --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.steps == [{name: "deploy", status: "needed", reason: "upgrade Rancher to v2.16.1-rc1"}]'
}

@test "the text preview shows the step" {
  make_built v2.16.1-rc1 "$C1"
  STUB_SSH_DEPLOY="$UPGRADE" run "$DEVNODE" deploy --dry-run </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"deploy   needed  upgrade Rancher to v2.16.1-rc1"* ]] || false
  [[ "$output" != *"Docker Hub"* ]] || false
}

@test "the same version and commit is done and deploys nothing" {
  make_built v2.16.1-rc1 "$C1"
  make_record default deployed.json vm-1 version v2.16.1-rc1 commit "$C1"
  STUB_SSH_DEPLOY="$UPGRADE" deploy_json --yes
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "default", ran: [], skipped: ["deploy"]}'
  echo "$stderr" | jq -es 'any(.[]; (.steps // [])[0].reason == "Rancher v2.16.1-rc1 is already deployed at 1111111" and (.steps // [])[0].status == "done")'
  [ "$(deploy_calls | wc -l | tr -d ' ')" -eq 1 ]
  jq -e --arg c "$C1" '. == {vm_id: "vm-1", version: "v2.16.1-rc1", commit: $c}' "$ENV_DIR/deployed.json"
}

@test "a deploy record with another commit is needed" {
  make_built v2.16.1-rc1 "$C2"
  make_record default deployed.json vm-1 version v2.16.1-rc1 commit "$C1"
  STUB_SSH_DEPLOY="$UPGRADE" deploy_json --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.steps[0].status == "needed" and .steps[0].reason == "upgrade Rancher to v2.16.1-rc1"'
}

@test "a deploy record with another version is needed" {
  make_built v2.16.1-rc2 "$C1"
  make_record default deployed.json vm-1 version v2.16.1-rc1 commit "$C1"
  STUB_SSH_DEPLOY="$UPGRADE" deploy_json --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.steps[0].status == "needed"'
}

@test "a deploy record of a replaced VM is needed" {
  make_vm default vm-2
  make_record default last-build.json vm-2 version v2.16.1-rc1 commit "$C1"
  make_record default deployed.json vm-1 version v2.16.1-rc1 commit "$C1"
  STUB_SSH_DEPLOY="$INSTALL" deploy_json --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.steps[0].status == "needed" and .steps[0].reason == "install Rancher v2.16.1-rc1 in k3d"'
}

@test "a build record without a commit gives corrupt_state" {
  make_vm default
  make_record default last-build.json vm-1 version v2.16.1-rc1
  STUB_SSH_DEPLOY="$INSTALL" deploy_json --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "corrupt_state" ]
}

@test "--dry-run uploads the scripts, runs deploy.sh --dry-run once, and writes nothing" {
  make_built v2.16.1-rc1 "$C1"
  STUB_SSH_DEPLOY="$INSTALL" deploy_json --dry-run
  [ "$status" -eq 0 ]
  grep -q 'tar -xzf' "$STUB_LOG"
  [ "$(deploy_calls | wc -l | tr -d ' ')" -eq 1 ]
  [[ "$(deploy_calls)" == *"--dry-run"* ]] || false
  stdin_args | jq -e '. == {image_tag: "v2.16.1-rc1", chart_version: "2.16.1-rc1", registry_host: "abc123.example.com"}'
  [ ! -e "$ENV_DIR/deployed.json" ]
}

@test "a real run sends the arguments on standard input and writes the record" {
  make_built v2.16.1-rc1 "$C1"
  STUB_SSH_DEPLOY="$INSTALL" deploy_json --yes
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "default", ran: ["deploy"], skipped: []}'
  echo "$stderr" | jq -es 'any(.[]; (.steps // [])[0].status == "needed")'
  [ "$(deploy_calls | wc -l | tr -d ' ')" -eq 2 ]
  [[ "$(deploy_calls | sed -n 1p)" == *"--dry-run"* ]] || false
  [[ "$(deploy_calls | sed -n 2p)" != *"--dry-run"* ]] || false
  stdin_args | sed -n 2p | jq -e '. == {image_tag: "v2.16.1-rc1", chart_version: "2.16.1-rc1", registry_host: "abc123.example.com"}'
  jq -e --arg c "$C1" '. == {vm_id: "vm-1", version: "v2.16.1-rc1", commit: $c}' "$ENV_DIR/deployed.json"
}

@test "a real run in text mode prints the preview and the result" {
  make_built v2.16.1-rc1 "$C1"
  STUB_SSH_DEPLOY="$INSTALL" run "$DEVNODE" deploy --yes </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"deploy   needed  install Rancher v2.16.1-rc1 in k3d"* ]] || false
  [[ "$output" == *"Done: ran deploy."* ]] || false
}

@test "a failed deploy.sh keeps the old record and exits 1" {
  make_built v2.16.1-rc2 "$C2"
  make_record default deployed.json vm-1 version v2.16.1-rc1 commit "$C1"
  STUB_SSH_DEPLOY="$UPGRADE" STUB_SSH_FAIL=DEPLOY_RUN deploy_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "step_failed" ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.message')" = "deploy failed. Fix the error above and run 'devnode deploy' again." ]
  [ -z "$output" ]
  jq -e --arg c "$C1" '. == {vm_id: "vm-1", version: "v2.16.1-rc1", commit: $c}' "$ENV_DIR/deployed.json"
}

@test "a failed first deploy writes no record" {
  make_built v2.16.1-rc1 "$C1"
  STUB_SSH_DEPLOY="$INSTALL" STUB_SSH_FAIL=DEPLOY_RUN deploy_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "step_failed" ]
  [ ! -e "$ENV_DIR/deployed.json" ]
}

@test "a failed dry-run ssh call or a bad answer is an error and not a decision" {
  make_built v2.16.1-rc1 "$C1"
  STUB_SSH_FAIL=DEPLOY deploy_json --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "step_failed" ]
  [ -z "$output" ]
  STUB_SSH_DEPLOY='not json' deploy_json --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "step_failed" ]
  STUB_SSH_DEPLOY='{"action":"destroy"}' deploy_json --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "step_failed" ]
}

@test "a failed upload is an error" {
  make_built v2.16.1-rc1 "$C1"
  STUB_SSH_DEPLOY="$INSTALL" STUB_SSH_FAIL=UPLOAD deploy_json --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "step_failed" ]
  [ "$(deploy_calls | wc -l | tr -d ' ')" -eq 0 ]
}

@test "no terminal and no --yes gives confirmation_required" {
  make_built v2.16.1-rc1 "$C1"
  STUB_SSH_DEPLOY="$INSTALL" deploy_json
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "confirmation_required" ]
  [ "$(deploy_calls | wc -l | tr -d ' ')" -eq 1 ]
  [ ! -e "$ENV_DIR/deployed.json" ]
}

@test "a held lock gives locked and --dry-run ignores the lock" {
  make_built v2.16.1-rc1 "$C1"
  mkdir -p "$ENV_DIR/.lock"
  sleep 30 &
  local holder=$!
  echo "$holder" >"$ENV_DIR/.lock/pid"
  STUB_SSH_DEPLOY="$INSTALL" deploy_json --yes
  local lock_status="$status" lock_stderr="$stderr"
  STUB_SSH_DEPLOY="$INSTALL" deploy_json --dry-run
  local dry_status="$status"
  kill "$holder"
  [ "$lock_status" -eq 1 ]
  [ "$(echo "$lock_stderr" | jq -r .error.code)" = "locked" ]
  [ "$dry_status" -eq 0 ]
}

@test "the lock is released after a run" {
  make_built v2.16.1-rc1 "$C1"
  STUB_SSH_DEPLOY="$INSTALL" run "$DEVNODE" deploy --yes </dev/null
  [ "$status" -eq 0 ]
  [ ! -e "$ENV_DIR/.lock" ]
}

@test "--name selects another environment and rejects a hostile name" {
  make_vm dev2
  make_record dev2 last-build.json vm-1 version v2.16.1-rc1 commit "$C1"
  STUB_SSH_DEPLOY="$INSTALL" deploy_json --name dev2 --yes
  [ "$status" -eq 0 ]
  jq -e '. == {vm_id: "vm-1", version: "v2.16.1-rc1", commit: "'"$C1"'"}' "$DEVNODE_HOME/dev2/deployed.json"
  [ ! -e "$ENV_DIR" ]
  deploy_json --name '$(x)' --dry-run
  [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_name" ]
}
