load helpers

bats_require_minimum_version 1.5.0

REPO=https://example.test/o/r.git
GONE_REPO=https://example.test/o/gone.git
SRC=/var/lib/devnode/src
C0=0000000000000000000000000000000000000000
C1=1111111111111111111111111111111111111111
C2=3333333333333333333333333333333333333333
INSTALL='{"action":"deploy"}'
UPGRADE='{"action":"upgrade"}'

setup() {
  setup_env
  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  export DEVNODE_DOMAIN=example.com
  export DIGITALOCEAN_TOKEN=dotok-secret
  : >"$STUB_LOG"
  ENV_DIR="$DEVNODE_HOME/default"
  unset DOCKERHUB_USERNAME DOCKERHUB_TOKEN DOCKERHUB_NAMESPACE
  git_fixture main
  export GIT_CONFIG_COUNT=2
  export GIT_CONFIG_KEY_1="url.$BATS_TEST_TMPDIR/nowhere/.insteadOf"
  export GIT_CONFIG_VALUE_1="$GONE_REPO"
}

# Usage: decision <action> [head] [tip]
# Print the answer of clone.sh --dry-run.
decision() {
  jq -cn --arg action "$1" --arg head "${2:-}" --arg tip "${3:-}" \
    '{action: $action, head: $head, tip: $tip, changed_files: [], local_commits: []}'
}

# Usage: check_out <head> [dirty_files_json]
# Print the answer of build.sh --dry-run.
check_out() {
  jq -cn --arg head "$1" --argjson dirty "${2:-[]}" '{head: $head, dirty_files: $dirty, has_quick: true}'
}

# Write the saved settings of an environment.
make_config() {
  mkdir -p "$ENV_DIR"
  printf 'provider=digitalocean\nsize=s-4vcpu-8gb\nregion=sfo3\ndomain=example.com\nrepo=%s\nbranch=main\n' "$REPO" >"$ENV_DIR/config"
}

# Write a ready environment: the VM, the settings, and the four records for v1.0.0 at C1.
make_ready() {
  make_vm default
  make_config
  make_record default clone.json vm-1 commit "$C1"
  make_record default last-build.json vm-1 version v1.0.0 commit "$C1"
  make_record default deployed.json vm-1 version v1.0.0 commit "$C1"
}

# The VM answers of a ready environment where nothing changed.
stub_current() {
  export STUB_SSH_CLONE="$(decision up-to-date "$C1" "$C1")"
  export STUB_SSH_BUILD="$(check_out "$C1")"
  export STUB_SSH_DEPLOY="$UPGRADE"
  export STUB_SSH_HEAD="$C1"
}

# The VM answers of a new environment.
stub_new() {
  export STUB_SSH_CLONE="$(decision clone)"
  export STUB_SSH_BUILD="$(check_out "$C1")"
  export STUB_SSH_DEPLOY="$INSTALL"
  export STUB_SSH_HEAD="$C1"
}

# Print one word for each terraform plan, terraform apply, and ssh call, in order.
call_order() {
  awk '
    /^terraform / && / plan / { print "plan" }
    /^terraform / && / apply / { print "apply" }
    /tar -xzf/ { print "upload" }
    /clone\.sh/ { print (/--dry-run/ ? "clone-check" : "clone-run") }
    /build\.sh/ { print (/--dry-run/ ? "build-check" : "build-run") }
    /deploy\.sh/ { print (/--dry-run/ ? "deploy-check" : "deploy-run") }
    /^rev-parse$/ { print "head" }
  ' "$STUB_LOG" | tr '\n' ' ' | sed 's/ $//'
}

# Print the number of ssh calls. The terraform stub writes to the same log.
ssh_calls() {
  grep -c '^root@' "$STUB_LOG" || true
}

# Put an ssh in front of the stub. It lists the records that exist at each run call.
spy_ssh() {
  mkdir -p "$BATS_TEST_TMPDIR/spy"
  cat >"$BATS_TEST_TMPDIR/spy/ssh" <<SPY
#!/bin/sh
files="\$(cd "$ENV_DIR" && ls *.json 2>/dev/null | tr '\n' ' ')"
case "\$*" in
  *--dry-run*) ;;
  *clone.sh*) echo "clone-run: \$files" >>"$BATS_TEST_TMPDIR/snap.log" ;;
  *build.sh*) echo "build-run: \$files" >>"$BATS_TEST_TMPDIR/snap.log" ;;
  *deploy.sh*) echo "deploy-run: \$files" >>"$BATS_TEST_TMPDIR/snap.log" ;;
esac
exec "$BATS_TEST_DIRNAME/stubs/ssh" "\$@"
SPY
  chmod +x "$BATS_TEST_TMPDIR/spy/ssh"
  export PATH="$BATS_TEST_TMPDIR/spy:$PATH"
}

apply_json() {
  run --separate-stderr "$DEVNODE" --output json apply "$@" </dev/null
}

first_args=(--repo "$REPO" --branch main --version v1.0.0)

@test "a missing --version gives missing_value" {
  apply_json --repo "$REPO" --branch main --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_value" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "--version is required" ]
  apply_json --repo "$REPO" --branch main --version
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_value" ]
  [ ! -s "$STUB_LOG" ]
}

@test "a first run needs --repo and --branch" {
  apply_json --branch main --version v1.0.0 --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_value" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "--repo is required" ]
  apply_json --repo "$REPO" --version v1.0.0 --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_value" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "--branch is required" ]
  [ ! -s "$STUB_LOG" ]
}

@test "--force is an unknown flag" {
  apply_json "${first_args[@]}" --force
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "unknown_flag" ]
  [ ! -s "$STUB_LOG" ]
}

@test "a missing DEVNODE_DOMAIN or DIGITALOCEAN_TOKEN gives missing_env" {
  DEVNODE_DOMAIN="" apply_json "${first_args[@]}" --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_env" ]
  DIGITALOCEAN_TOKEN="" apply_json "${first_args[@]}" --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_env" ]
  [ ! -s "$STUB_LOG" ]
}

@test "hostile values fail validation before terraform or ssh runs" {
  local value
  cd "$BATS_TEST_TMPDIR"
  for value in 'v1.0.0+x' '$(touch x)' 'a b' '-x' 'v1.0.0;x'; do
    apply_json --repo "$REPO" --branch main --version "$value" --dry-run
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_version" ]
  done
  for value in 'A' '$(touch x)' 'a b' '-x'; do
    apply_json "${first_args[@]}" --name "$value" --dry-run
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_name" ]
  done
  for value in 'http://example.test/o/r' '$(touch x)' 'https://a b/o/r' '-x'; do
    apply_json --repo "$value" --branch main --version v1.0.0 --dry-run
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_repo" ]
  done
  for value in '$(touch x)' 'a b' '-x' 'a..b' 'a`x`'; do
    apply_json --repo "$REPO" --branch "$value" --version v1.0.0 --yes
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_branch" ]
  done
  [ ! -s "$STUB_LOG" ]
  [ ! -e x ]
}

@test "an unreachable repo fails with repo_unreachable before terraform runs" {
  apply_json --repo "$GONE_REPO" --branch main --version v1.0.0 --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "repo_unreachable" ]
  [ ! -s "$STUB_LOG" ]
}

@test "a changed setting on an existing environment gives setting_fixed before terraform runs" {
  make_ready
  apply_json "${first_args[@]}" --size s-2vcpu-4gb --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "setting_fixed" ]
  [ ! -s "$STUB_LOG" ]
}

@test "--dry-run on a new environment shows four needed steps and runs no ssh" {
  apply_json "${first_args[@]}" --dry-run
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -s length)" -eq 1 ]
  echo "$output" | jq -e '.environment == "default" and .exists == false and .warnings == [] and .dockerhub == false and .terraform == {add: 0, change: 0, destroy: 0}'
  echo "$output" | jq -e '[.steps[] | .name] == ["prepare", "clone", "build", "deploy"] and all(.steps[]; .status == "needed")'
  echo "$output" | jq -e '.steps[0].reason == "create VM (digitalocean, sfo3, s-4vcpu-8gb) and DNS record under example.com, install the tools, start the registry"'
  echo "$output" | jq -e --arg r "clone $REPO@main into $SRC on the VM" '.steps[1].reason == $r'
  echo "$output" | jq -e '.steps[2].reason == "build v1.0.0 from the clone"'
  echo "$output" | jq -e '.steps[3].reason == "install Rancher v1.0.0 in k3d"'
  [ "$(ssh_calls)" -eq 0 ]
  [ "$(call_order)" = "plan" ]
  run ! grep -q -- ' apply ' "$STUB_LOG"
  [ ! -e "$ENV_DIR/config" ]
  [ ! -e "$ENV_DIR/prepare.json" ]
  [ ! -e "$ENV_DIR/tfplan" ]
}

@test "--dry-run on a new environment prints the text preview" {
  run "$DEVNODE" apply "${first_args[@]}" --dry-run </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Environment: default (new)"* ]] || false
  [[ "$output" == *"prepare  needed  create VM (digitalocean, sfo3, s-4vcpu-8gb)"* ]] || false
  [[ "$output" == *"clone    needed  clone $REPO@main into $SRC on the VM"* ]] || false
  [[ "$output" == *"build    needed  build v1.0.0 from the clone"* ]] || false
  [[ "$output" == *"deploy   needed  install Rancher v1.0.0 in k3d"* ]] || false
  [[ "$output" == *"Docker Hub: skipped (set DOCKERHUB_USERNAME, DOCKERHUB_TOKEN, and DOCKERHUB_NAMESPACE to push)"* ]] || false
  [[ "$output" == *"Terraform: 0 to add, 0 to change, 0 to destroy"* ]] || false
  [ "$(ssh_calls)" -eq 0 ]
}

@test "the Docker Hub line follows the variables" {
  DOCKERHUB_USERNAME=u DOCKERHUB_TOKEN=t DOCKERHUB_NAMESPACE=n run "$DEVNODE" apply "${first_args[@]}" --dry-run </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Docker Hub: push images"* ]] || false
  DOCKERHUB_USERNAME=u DOCKERHUB_TOKEN=t DOCKERHUB_NAMESPACE=n apply_json "${first_args[@]}" --dry-run
  echo "$output" | jq -e '.dockerhub == true'
}

@test "an existing environment with current records is done, asks nothing, and refreshes the clone record" {
  make_ready
  make_record default clone.json vm-1 commit "$C0"
  stub_current
  apply_json "${first_args[@]}"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "default", ran: [], skipped: []}'
  echo "$stderr" | jq -es 'any(.[]; (.steps // []) | length == 4 and all(.[]; .status == "done"))'
  jq -e --arg c "$C1" '. == {vm_id: "vm-1", commit: $c}' "$ENV_DIR/clone.json"
  [ "$(call_order)" = "plan upload clone-check upload build-check upload deploy-check head" ]
  run ! grep -q -- ' apply ' "$STUB_LOG"
  [ ! -e "$ENV_DIR/tfplan" ]
}

@test "an existing environment with current records prints Nothing to do. in text mode" {
  make_ready
  stub_current
  run "$DEVNODE" apply "${first_args[@]}" </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"prepare  done"* ]] || false
  [[ "$output" == *"Nothing to do."* ]] || false
  [[ "$output" != *"Docker Hub"* ]] || false
}

@test "after an upstream fix the later steps are needed and the preview runs no build check" {
  make_ready
  STUB_SSH_CLONE="$(decision fast-forward "$C1" "$C2")" apply_json --version v1.0.1 --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '[.steps[] | .status] == ["done", "needed", "needed", "needed"]'
  echo "$output" | jq -e --arg r "fast-forward $SRC from 1111111 to 3333333" '.steps[1].reason == $r'
  echo "$output" | jq -e '.steps[2].reason == "build v1.0.1 from the clone"'
  echo "$output" | jq -e '.steps[3].reason == "upgrade Rancher to v1.0.1"'
  echo "$output" | jq -e '.exists == true'
  [ "$(call_order)" = "plan upload clone-check" ]
  run ! grep -q 'build.sh' "$STUB_LOG"
  run ! grep -q 'deploy.sh' "$STUB_LOG"
}

@test "an existing environment where only deploy is needed runs only deploy.sh" {
  make_ready
  rm "$ENV_DIR/deployed.json"
  stub_current
  apply_json "${first_args[@]}" --yes
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "default", ran: ["deploy"], skipped: ["prepare", "clone", "build"]}'
  [ "$(grep -c 'clone.sh' "$STUB_LOG")" -eq 2 ]
  [ "$(grep -c 'build.sh' "$STUB_LOG")" -eq 2 ]
  [ "$(grep -c 'deploy.sh' "$STUB_LOG")" -eq 3 ]
  [ "$(call_order)" = "plan upload clone-check upload build-check upload deploy-check upload clone-check head upload build-check upload deploy-check deploy-run" ]
  jq -e --arg c "$C1" '. == {vm_id: "vm-1", version: "v1.0.0", commit: $c}' "$ENV_DIR/deployed.json"
}

@test "a real run on a new environment runs the four steps in order and re-checks each one" {
  spy_ssh
  stub_new
  apply_json "${first_args[@]}" --yes
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "default", ran: ["prepare", "clone", "build", "deploy"], skipped: []}'
  [ "$(echo "$output" | jq -s length)" -eq 1 ]
  echo "$stderr" | jq -es 'any(.[]; (.steps // []) | length == 4 and all(.[]; .status == "needed"))'
  [ "$(call_order)" = "plan apply upload upload clone-check clone-run head upload build-check build-run upload deploy-check deploy-run" ]
  [ "$(cat "$BATS_TEST_TMPDIR/snap.log")" = "clone-run: prepare.json 
build-run: clone.json prepare.json 
deploy-run: clone.json last-build.json prepare.json " ]
  jq -e '. == {vm_id: "vm-1"}' "$ENV_DIR/prepare.json"
  jq -e --arg c "$C1" '. == {vm_id: "vm-1", commit: $c}' "$ENV_DIR/clone.json"
  jq -e --arg c "$C1" '. == {vm_id: "vm-1", version: "v1.0.0", commit: $c}' "$ENV_DIR/last-build.json"
  jq -e --arg c "$C1" '. == {vm_id: "vm-1", version: "v1.0.0", commit: $c}' "$ENV_DIR/deployed.json"
  [ "$(grep '^provider=' "$ENV_DIR/config")" = "provider=digitalocean" ]
  [ "$(grep '^size=' "$ENV_DIR/config")" = "size=s-4vcpu-8gb" ]
  [ "$(grep '^region=' "$ENV_DIR/config")" = "region=sfo3" ]
  [ "$(grep '^domain=' "$ENV_DIR/config")" = "domain=example.com" ]
  [ "$(grep '^repo=' "$ENV_DIR/config")" = "repo=$REPO" ]
  [ "$(grep '^branch=' "$ENV_DIR/config")" = "branch=main" ]
  [ ! -e "$ENV_DIR/tfplan" ]
}

@test "a real run in text mode prints the preview and the result" {
  stub_new
  run "$DEVNODE" apply "${first_args[@]}" --yes </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Environment: default (new)"* ]] || false
  [[ "$output" == *"Done: ran prepare, clone, build, deploy."* ]] || false
}

@test "a failed build.sh stops the run, keeps the clone record, and writes no later record" {
  stub_new
  STUB_SSH_FAIL=BUILD_RUN apply_json "${first_args[@]}" --yes
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "step_failed" ]
  run ! grep -q 'deploy.sh' "$STUB_LOG"
  [ -e "$ENV_DIR/prepare.json" ]
  [ -e "$ENV_DIR/clone.json" ]
  [ ! -e "$ENV_DIR/last-build.json" ]
  [ ! -e "$ENV_DIR/deployed.json" ]
}

@test "a failed build.sh keeps the old build record" {
  make_ready
  stub_current
  STUB_SSH_CLONE="$(decision fast-forward "$C1" "$C2")" STUB_SSH_BUILD="$(check_out "$C2")" STUB_SSH_FAIL=BUILD_RUN \
    apply_json --version v1.0.1 --yes
  [ "$status" -eq 1 ]
  jq -e --arg c "$C1" '. == {vm_id: "vm-1", version: "v1.0.0", commit: $c}' "$ENV_DIR/last-build.json"
  jq -e --arg c "$C1" '. == {vm_id: "vm-1", version: "v1.0.0", commit: $c}' "$ENV_DIR/deployed.json"
  run ! grep -q 'deploy.sh' "$STUB_LOG"
}

@test "a failed terraform apply stops before any ssh call and writes no record" {
  stub_new
  STUB_FAIL=apply apply_json "${first_args[@]}" --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "apply_failed" ]
  [ "$(ssh_calls)" -eq 0 ]
  [ ! -e "$ENV_DIR/prepare.json" ]
  [ ! -e "$ENV_DIR/tfplan" ]
}

@test "a warning that only the re-check finds is printed once in the real run" {
  make_ready
  stub_current
  STUB_SSH_CLONE="$(decision fast-forward "$C1" "$C2")" run "$DEVNODE" apply --version v1.0.1 --yes </dev/null
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -c 'Did you forget to commit')" -eq 1 ]
  [[ "$output" == *"Done: ran clone. Skipped prepare, build, deploy."* ]] || false
}

@test "a dirty tree gives dirty_tree in the preview" {
  make_ready
  stub_current
  STUB_SSH_BUILD="$(check_out "$C1" '[" M main.go"]')" apply_json "${first_args[@]}" --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "dirty_tree" ]
  [ -z "$output" ]
}

@test "a reused version gives version_reused in the preview" {
  make_ready
  stub_current
  STUB_SSH_BUILD="$(check_out "$C2")" apply_json "${first_args[@]}" --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "version_reused" ]
  [ -z "$output" ]
}

@test "a clone that needs --force stops the run" {
  make_ready
  stub_current
  STUB_SSH_CLONE="$(decision clone_diverged)" apply_json "${first_args[@]}" --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "clone_diverged" ]
  run ! grep -q 'build.sh' "$STUB_LOG"
}

@test "no terminal and no --yes gives confirmation_required when a step is needed" {
  stub_new
  apply_json "${first_args[@]}"
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "confirmation_required" ]
  run ! grep -q -- ' apply ' "$STUB_LOG"
  [ "$(ssh_calls)" -eq 0 ]
  [ ! -e "$ENV_DIR/tfplan" ]
  [ ! -e "$ENV_DIR/config" ]
}

@test "a held lock gives locked and --dry-run ignores the lock" {
  stub_new
  mkdir -p "$ENV_DIR/.lock"
  sleep 30 &
  local holder=$!
  echo "$holder" >"$ENV_DIR/.lock/pid"
  apply_json "${first_args[@]}" --yes
  local lock_status="$status" lock_stderr="$stderr" lock_output="$output"
  apply_json "${first_args[@]}" --dry-run
  local dry_status="$status"
  kill "$holder"
  [ "$lock_status" -eq 1 ]
  [ -z "$lock_output" ]
  [ "$(echo "$lock_stderr" | jq -r .error.code)" = "locked" ]
  [ "$dry_status" -eq 0 ]
}

@test "the lock is released after a run" {
  stub_new
  run "$DEVNODE" apply "${first_args[@]}" --yes </dev/null
  [ "$status" -eq 0 ]
  [ ! -e "$ENV_DIR/.lock" ]
}

@test "--name selects another environment" {
  stub_new
  run "$DEVNODE" apply "${first_args[@]}" --yes --name dev2 </dev/null
  [ "$status" -eq 0 ]
  jq -e '.vm_id == "vm-1"' "$DEVNODE_HOME/dev2/deployed.json"
  [ ! -e "$ENV_DIR" ]
}
