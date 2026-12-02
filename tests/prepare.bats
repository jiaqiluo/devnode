load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  export DEVNODE_DOMAIN=example.com
  export DIGITALOCEAN_TOKEN=dotok-secret
  : >"$STUB_LOG"
  ENV_DIR="$DEVNODE_HOME/default"
}

# Write the saved settings of an environment.
make_config() {
  mkdir -p "$ENV_DIR"
  printf 'provider=digitalocean\nsize=s-4vcpu-8gb\nregion=sfo3\ndomain=example.com\n' >"$ENV_DIR/config"
}

# Usage: replace_json <type>
# Print a Terraform plan JSON that deletes and creates one resource of <type>.
replace_json() {
  jq -cn --arg type "$1" \
    '{resource_changes: [{address: ($type + ".x"), type: $type, change: {actions: ["delete", "create"]}}]}'
}

prepare_json() {
  run --separate-stderr "$DEVNODE" --output json prepare "$@"
}

@test "--dry-run on a new environment prints the JSON preview and changes nothing" {
  prepare_json --dry-run
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -s length)" -eq 1 ]
  echo "$output" | jq -e '.environment == "default" and .exists == false and (.steps | length) == 1 and .steps[0].name == "prepare" and .steps[0].status == "needed"'
  echo "$output" | jq -e '.steps[0].reason == "create VM (digitalocean, sfo3, s-4vcpu-8gb) and DNS record under example.com, install the tools, start the registry"'
  echo "$output" | jq -e '.terraform == {add: 0, change: 0, destroy: 0}'
  grep -q -- ' plan .*-out=' "$STUB_LOG"
  run ! grep -q -- ' apply ' "$STUB_LOG"
  run ! grep -q 'tar -xzf' "$STUB_LOG"
  [ ! -e "$ENV_DIR/config" ]
  [ ! -e "$ENV_DIR/prepare.json" ]
  [ ! -e "$ENV_DIR/tfplan" ]
}

@test "--dry-run on a new environment prints the text preview" {
  run "$DEVNODE" prepare --dry-run --size s-2vcpu-4gb --region nyc3
  [ "$status" -eq 0 ]
  [[ "$output" == *"Environment: default (new)"* ]] || false
  [[ "$output" == *"prepare  needed  create VM (digitalocean, nyc3, s-2vcpu-4gb) and DNS record under example.com, install the tools, start the registry"* ]] || false
  [[ "$output" == *"Terraform: 0 to add, 0 to change, 0 to destroy"* ]] || false
  [ ! -e "$ENV_DIR/config" ]
  [ ! -e "$ENV_DIR/tfplan" ]
}

@test "a real run applies the saved plan, uploads the scripts, and writes the record" {
  prepare_json --yes
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "default", ran: ["prepare"], skipped: []}'
  echo "$stderr" | jq -e '.steps[0].status == "needed"'
  [ "$(grep -n -- ' plan .*-out=' "$STUB_LOG" | head -n 1 | cut -d: -f1)" -lt \
    "$(grep -n -- ' apply ' "$STUB_LOG" | head -n 1 | cut -d: -f1)" ]
  grep -q -- ' apply .*'"$ENV_DIR/tfplan" "$STUB_LOG"
  grep -q 'tar -xzf' "$STUB_LOG"
  jq -e '. == {vm_id: "vm-1"}' "$ENV_DIR/prepare.json"
  [ "$(grep '^provider=' "$ENV_DIR/config")" = "provider=digitalocean" ]
  [ "$(grep '^size=' "$ENV_DIR/config")" = "size=s-4vcpu-8gb" ]
  [ "$(grep '^region=' "$ENV_DIR/config")" = "region=sfo3" ]
  [ "$(grep '^domain=' "$ENV_DIR/config")" = "domain=example.com" ]
  [ ! -e "$ENV_DIR/tfplan" ]
}

@test "a real run in text mode prints the preview and the result on stdout" {
  run "$DEVNODE" prepare --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Environment: default (new)"* ]] || false
  [[ "$output" == *"Done: ran prepare."* ]] || false
}

@test "terraform gets the six infra variables and no secret in the log" {
  run "$DEVNODE" prepare --yes --size s-2vcpu-4gb --region nyc3
  [ "$status" -eq 0 ]
  [ "$(grep '^var ' "$STUB_LOG" | sort -u | tr '\n' ' ')" = "var TF_VAR_domain var TF_VAR_name var TF_VAR_region var TF_VAR_size var TF_VAR_ssh_private_key_path var TF_VAR_ssh_public_key " ]
  run ! grep -q 'dotok-secret' "$STUB_LOG"
  [[ "$output" != *dotok-secret* ]] || false
}

@test "a missing DIGITALOCEAN_TOKEN or DEVNODE_DOMAIN gives missing_env" {
  DIGITALOCEAN_TOKEN="" prepare_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_env" ]
  DEVNODE_DOMAIN="" prepare_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_env" ]
  [ ! -s "$STUB_LOG" ]
}

@test "a changed setting on an existing environment gives setting_fixed" {
  local flag
  make_vm default
  make_config
  for flag in "--size s-2vcpu-4gb" "--region nyc3"; do
    # shellcheck disable=SC2086
    prepare_json --yes $flag
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "setting_fixed" ]
  done
  DEVNODE_DOMAIN=other.example.com prepare_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "setting_fixed" ]
  [ ! -s "$STUB_LOG" ]
}

@test "the saved settings apply when a flag is missing" {
  make_vm default
  printf 'provider=digitalocean\nsize=s-8vcpu-16gb\nregion=ams3\ndomain=example.com\n' >"$ENV_DIR/config"
  prepare_json --dry-run
  [ "$status" -eq 0 ]
  prepare_json --dry-run --size s-8vcpu-16gb
  [ "$status" -eq 0 ]
}

@test "a plan that deletes the droplet or the DNS record of an existing environment gives infra_replace" {
  local type dry
  make_vm default
  for type in digitalocean_droplet digitalocean_record; do
    for dry in --dry-run --yes; do
      STUB_SHOW_JSON="$(replace_json "$type")" prepare_json "$dry"
      [ "$status" -eq 1 ]
      [ "$(echo "$stderr" | jq -r .error.code)" = "infra_replace" ]
      echo "$stderr" | jq -e --arg a "$type.x" '.error.message | contains($a) and contains("devnode destroy")'
      [ ! -e "$ENV_DIR/tfplan" ]
    done
  done
  run ! grep -q -- ' apply ' "$STUB_LOG"
  [ ! -e "$ENV_DIR/config" ]
}

@test "a plan that deletes the droplet does not stop a new environment" {
  STUB_SHOW_JSON="$(replace_json digitalocean_droplet)" prepare_json --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.terraform.destroy == 1'
}

@test "a plan that deletes another resource type does not stop an existing environment" {
  make_vm default
  STUB_SHOW_JSON="$(replace_json terraform_data)" prepare_json --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.steps[0].status == "needed"'
}

@test "a failed terraform show removes the plan file" {
  make_vm default
  STUB_SHOW_JSON='not json' prepare_json --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "terraform_failed" ]
  [ ! -e "$ENV_DIR/tfplan" ]
}

@test "a failed terraform plan gives terraform_failed" {
  STUB_FAIL=plan prepare_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "terraform_failed" ]
  [ ! -e "$ENV_DIR/tfplan" ]
  [ ! -e "$ENV_DIR/config" ]
}

@test "a failed ssh-keygen stops a dry run before terraform runs" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho "ssh-keygen: stub failure" >&2\nexit 1\n' >"$BATS_TEST_TMPDIR/bin/ssh-keygen"
  chmod +x "$BATS_TEST_TMPDIR/bin/ssh-keygen"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" prepare_json --dry-run
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | tail -n 1 | jq -r .error.code)" = "apply_failed" ]
  [[ "$(echo "$stderr" | tail -n 1 | jq -r .error.message)" == *"SSH key"* ]] || false
  [[ "$stderr" == *"stub failure"* ]] || false
  [ -z "$output" ]
  run ! grep -q '^terraform ' "$STUB_LOG"
}

@test "a rerun on a ready VM uploads the scripts and asks nothing" {
  make_vm default
  make_config
  run "$DEVNODE" prepare
  [ "$status" -eq 0 ]
  [[ "$output" == *"prepare  done    VM is ready"* ]] || false
  [[ "$output" == *"Environment: default (exists), VM 203.0.113.7"* ]] || false
  [[ "$output" == *"Done: skipped prepare."* ]] || false
  grep -q 'tar -xzf' "$STUB_LOG"
  run ! grep -q -- ' apply ' "$STUB_LOG"
  jq -e '. == {vm_id: "vm-1"}' "$ENV_DIR/prepare.json"
  [ ! -e "$ENV_DIR/tfplan" ]
}

@test "a rerun on a ready VM in JSON mode prints the skipped step" {
  make_vm default
  make_config
  prepare_json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "default", ran: [], skipped: ["prepare"]}'
  echo "$stderr" | jq -e '.exists == true and .steps[0].status == "done" and .steps[0].reason == "VM is ready"'
}

@test "--dry-run on a ready VM does not upload the scripts" {
  make_vm default
  make_config
  prepare_json --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.steps[0].status == "done"'
  run ! grep -q 'tar -xzf' "$STUB_LOG"
  [ ! -e "$ENV_DIR/tfplan" ]
}

@test "a stale prepare.json makes the step needed" {
  make_vm default vm-2
  make_record default prepare.json vm-1
  make_config
  prepare_json --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.steps[0].status == "needed"'
}

@test "a plan with changes on an existing environment makes the step needed" {
  make_vm default
  make_config
  export STUB_SHOW_JSON='{"resource_changes":[{"type":"terraform_data","change":{"actions":["delete","create"]}}]}'
  prepare_json --dry-run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.steps[0].status == "needed" and .terraform == {add: 1, change: 0, destroy: 1}'
}

# A real run prints the preview on stderr before the error object.
@test "a failed apply writes no record and removes the plan file" {
  STUB_FAIL=apply prepare_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "apply_failed" ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.message')" = "prepare failed. Fix the error above and run 'devnode prepare' again." ]
  [ ! -e "$ENV_DIR/prepare.json" ]
  [ ! -e "$ENV_DIR/tfplan" ]
  run ! grep -q 'tar -xzf' "$STUB_LOG"
}

@test "a failed apply keeps the stale record unchanged" {
  make_vm default vm-2
  make_record default prepare.json vm-1
  make_config
  STUB_FAIL=apply prepare_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "apply_failed" ]
  jq -e '. == {vm_id: "vm-1"}' "$ENV_DIR/prepare.json"
}

@test "a failed upload writes no record" {
  STUB_SSH_FAIL=UPLOAD prepare_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "apply_failed" ]
  [ ! -e "$ENV_DIR/prepare.json" ]
  [ ! -e "$ENV_DIR/tfplan" ]
}

@test "no terminal and no --yes gives confirmation_required" {
  prepare_json
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "confirmation_required" ]
  run ! grep -q -- ' apply ' "$STUB_LOG"
  [ ! -e "$ENV_DIR/tfplan" ]
  [ ! -e "$ENV_DIR/config" ]
}

@test "a held lock gives locked and --dry-run ignores the lock" {
  mkdir -p "$ENV_DIR/.lock"
  sleep 30 &
  local holder=$!
  echo "$holder" >"$ENV_DIR/.lock/pid"
  prepare_json --yes
  local lock_status="$status" lock_stderr="$stderr"
  prepare_json --dry-run
  local dry_status="$status"
  kill "$holder"
  [ "$lock_status" -eq 1 ]
  [ "$(echo "$lock_stderr" | jq -r .error.code)" = "locked" ]
  [ "$dry_status" -eq 0 ]
}

@test "the lock is released after a run" {
  run "$DEVNODE" prepare --yes
  [ "$status" -eq 0 ]
  [ ! -e "$ENV_DIR/.lock" ]
}

@test "hostile values fail validation before terraform runs" {
  local value
  for value in 'a b' '$(x)' '-x' 'a;b' 'A'; do
    prepare_json --dry-run --name "$value"
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_name" ]
  done
  for value in 'a b' '$(x)' '-x' 'a`x`'; do
    prepare_json --dry-run --size "$value"
    [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_size" ]
    prepare_json --dry-run --region "$value"
    [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_region" ]
    prepare_json --dry-run --provider "$value"
    [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_provider" ]
  done
  [ ! -s "$STUB_LOG" ]
  [ ! -e "$DEVNODE_HOME/a b" ]
}

@test "an unknown flag and a missing value fail" {
  prepare_json --repo x
  [ "$(echo "$stderr" | jq -r .error.code)" = "unknown_flag" ]
  prepare_json --size
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_value" ]
  [ ! -s "$STUB_LOG" ]
}

@test "--name selects another environment" {
  run "$DEVNODE" prepare --yes --name dev2
  [ "$status" -eq 0 ]
  jq -e '.vm_id == "vm-1"' "$DEVNODE_HOME/dev2/prepare.json"
  [ ! -e "$ENV_DIR" ]
}
