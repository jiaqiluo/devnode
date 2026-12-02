load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  export STUB_LOG="$BATS_TEST_TMPDIR/terraform.log"
  export DEVNODE_DOMAIN=example.com
  export DIGITALOCEAN_TOKEN=dotok-secret
  : >"$STUB_LOG"
  git_fixture main
  COMMIT="$(git -C "$FIXTURE_BARE" rev-parse refs/heads/main)"
  REPO=https://example.test/o/r.git
  ENV_DIR="$DEVNODE_HOME/default"
}

# Put the records of a deploy on VM <vm_id> into environment <name>.
make_records() {
  make_record "$1" clone.json "$2" commit "$COMMIT"
  make_record "$1" last-build.json "$2" version "$3" commit "$COMMIT"
  make_record "$1" deployed.json "$2" version "$3" commit "$COMMIT"
}

# Write the saved settings of the default environment, so that all six infra variables are set.
save_settings() {
  printf 'size=s-4vcpu-8gb\nregion=sfo3\n' >"$ENV_DIR/config"
}

# Run destroy with JSON output and keep stdout and stderr apart.
destroy_json() {
  run --separate-stderr "$DEVNODE" --output json destroy "$@"
}

# Print the entries of the environment directory, to prove that a command changed nothing.
dir_listing() {
  find "$ENV_DIR" | sort
}

@test "destroy --yes calls terraform destroy with the six infra variables and removes the directory" {
  make_vm default
  make_records default vm-1 v2.16.1-rc1
  save_settings
  run "$DEVNODE" destroy --yes
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -v -e '^Time: ' -e '^──')" = "Environment 'default' destroyed." ]
  [ "$(grep -c ' destroy .*-auto-approve' "$STUB_LOG")" -eq 1 ]
  [ "$(grep '^var ' "$STUB_LOG" | sort -u)" = "var TF_VAR_domain
var TF_VAR_name
var TF_VAR_region
var TF_VAR_size
var TF_VAR_ssh_private_key_path
var TF_VAR_ssh_public_key" ]
  [ ! -e "$ENV_DIR" ]
}

@test "destroy --output json prints one JSON object" {
  make_vm default
  destroy_json --yes
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -s length)" -eq 1 ]
  echo "$output" | jq -e '. == {environment: "default", destroyed: true}'
  [ ! -e "$ENV_DIR" ]
}

@test "destroy on an unknown name fails with no_environment and the new text" {
  destroy_json --yes --name nope
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "no_environment" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "environment 'nope' has no VM. Run 'devnode prepare' first." ]
  run ! grep -q ' destroy ' "$STUB_LOG"
}

@test "destroy removes an environment whose prepare failed" {
  make_vm default
  rm "$ENV_DIR/prepare.json"
  run "$DEVNODE" destroy --yes
  [ "$status" -eq 0 ]
  grep -q -- ' destroy .*-auto-approve' "$STUB_LOG"
  [ ! -e "$ENV_DIR" ]
}

@test "destroy without --yes and without a terminal fails and keeps the environment" {
  make_vm default
  destroy_json </dev/null
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "confirmation_required" ]
  [ -d "$ENV_DIR" ]
  run ! grep -q ' destroy ' "$STUB_LOG"
}

@test "a failed destroy keeps the environment directory" {
  make_vm default
  make_records default vm-1 v2.16.1-rc1
  STUB_FAIL=destroy destroy_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -rs '.[-1].error.code')" = "terraform_failed" ]
  [ -f "$ENV_DIR/last-build.json" ]
  [ -f "$ENV_DIR/terraform.tfstate" ]
  [ ! -e "$ENV_DIR/.lock" ]
}

@test "a real destroy needs the cloud token and the domain" {
  make_vm default
  unset DIGITALOCEAN_TOKEN
  destroy_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_env" ]
  DIGITALOCEAN_TOKEN=x DEVNODE_DOMAIN= destroy_json --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "missing_env" ]
  [ -d "$ENV_DIR" ]
  run ! grep -q ' destroy ' "$STUB_LOG"
}

@test "a held lock gives locked for destroy" {
  make_vm default
  mkdir -p "$ENV_DIR/.lock"
  sleep 30 &
  local holder=$!
  echo "$holder" >"$ENV_DIR/.lock/pid"
  destroy_json --yes
  local lock_status="$status" lock_stderr="$stderr"
  kill "$holder"
  [ "$lock_status" -eq 1 ]
  [ "$(echo "$lock_stderr" | jq -r .error.code)" = "locked" ]
  [ -d "$ENV_DIR" ]
  run ! grep -q ' destroy ' "$STUB_LOG"
}

@test "destroy rejects an invalid name and an unknown flag before it reads anything" {
  local value
  for value in 'a b' '$(touch x)' '-x' 'A' '../x'; do
    destroy_json --yes --name "$value"
    [ "$status" -eq 1 ]
    [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_name" ]
  done
  destroy_json --force
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "unknown_flag" ]
  [ ! -s "$STUB_LOG" ]
}

@test "destroy --dry-run lists the steps and the resources and changes nothing" {
  make_vm default
  make_records default vm-1 v2.16.1-rc1
  unset DIGITALOCEAN_TOKEN DEVNODE_DOMAIN
  local before
  before="$(dir_listing)"
  destroy_json --dry-run
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -s length)" -eq 1 ]
  echo "$output" | jq -e '
    .environment == "default" and .exists == true
    and .steps == [{name: "destroy", status: "needed",
      reason: "delete the VM, the DNS record, and the SSH key (1 resources)",
      details: {lines: ["digitalocean_droplet.vm"]}}]'
  [ ! -s "$STUB_LOG" ]
  [ "$(dir_listing)" = "$before" ]
}

@test "destroy --dry-run prints the text preview" {
  make_vm default
  jq '.resources += [{type: "digitalocean_record", name: "registry"}]' "$ENV_DIR/terraform.tfstate" \
    >"$BATS_TEST_TMPDIR/state" && mv "$BATS_TEST_TMPDIR/state" "$ENV_DIR/terraform.tfstate"
  run "$DEVNODE" destroy --dry-run
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -v '^Time: ')" = "Dry run. Nothing changes in the cloud or in the clone.
Environment: default (exists), VM 203.0.113.7
  destroy  needed  delete the VM, the DNS record, and the SSH key (2 resources)
    digitalocean_droplet.vm
    digitalocean_record.registry" ]
}

@test "destroy --dry-run ignores a held lock and needs an existing environment" {
  make_vm default
  mkdir -p "$ENV_DIR/.lock"
  sleep 30 &
  local holder=$!
  echo "$holder" >"$ENV_DIR/.lock/pid"
  destroy_json --dry-run
  local dry_status="$status"
  kill "$holder"
  [ "$dry_status" -eq 0 ]
  destroy_json --dry-run --name nope
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "no_environment" ]
}

@test "status --output json prints the summary" {
  make_vm default
  make_records default vm-1 v2.16.1-rc1
  unset DIGITALOCEAN_TOKEN DEVNODE_DOMAIN
  run --separate-stderr "$DEVNODE" --output json status
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --arg c "$COMMIT" '
    . == {environment: "default", exists: true, ip: "203.0.113.7", registry_host: "reg.example.com",
          source_dir: "/var/lib/devnode/src", clone: {commit: $c},
          built: {version: "v2.16.1-rc1", commit: $c},
          deployed: {version: "v2.16.1-rc1", commit: $c},
          rancher_url: "https://rancher.203.0.113.7.sslip.io"}'
  [ ! -s "$STUB_LOG" ]
}

@test "status prints the text lines" {
  make_vm default
  make_records default vm-1 v2.16.1-rc1
  run "$DEVNODE" status
  [ "$status" -eq 0 ]
  [ "$output" = "Environment: default
VM:          203.0.113.7
Registry:    reg.example.com
Source:      /var/lib/devnode/src
Clone:       ${COMMIT:0:7}
Built:       v2.16.1-rc1 at ${COMMIT:0:7}
Deployed:    v2.16.1-rc1 at ${COMMIT:0:7}
Rancher:     https://rancher.203.0.113.7.sslip.io" ]
}

@test "status shows empty values when the records are missing" {
  make_vm default
  run "$DEVNODE" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"Clone:       none"* ]] || false
  [[ "$output" == *"Built:       nothing"* ]] || false
  [[ "$output" == *"Deployed:    nothing"* ]] || false
  run --separate-stderr "$DEVNODE" --output json status
  echo "$output" | jq -e '.clone == {commit: ""} and .built == {version: "", commit: ""}
    and .deployed == {version: "", commit: ""}'
}

@test "status counts a record of another VM as missing" {
  make_vm default vm-2
  make_records default vm-1 v2.16.1-rc1
  make_record default deployed.json vm-2 version v2.16.1-rc2 commit "$COMMIT"
  run --separate-stderr "$DEVNODE" --output json status
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --arg c "$COMMIT" '.clone == {commit: ""} and .built == {version: "", commit: ""}
    and .deployed == {version: "v2.16.1-rc2", commit: $c}'
}

@test "status on a missing environment fails with no_environment" {
  run --separate-stderr "$DEVNODE" --output json status --name nope
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "no_environment" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "environment 'nope' has no VM. Run 'devnode prepare' first." ]
}

@test "status rejects an invalid name" {
  run --separate-stderr "$DEVNODE" --output json status --name 'a b'
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "invalid_name" ]
}

@test "list with no environments prints an empty list" {
  run "$DEVNODE" list
  [ "$status" -eq 0 ]
  [ "$output" = "No environments." ]
  run --separate-stderr "$DEVNODE" --output json list
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environments: []}'
}

@test "list --output json prints one summary for each environment, sorted by name" {
  make_vm beta vm-b 203.0.113.2
  make_records beta vm-b v2.16.1-rc2
  make_vm alpha vm-a 203.0.113.1
  make_records alpha vm-a v2.16.1-rc1
  run --separate-stderr "$DEVNODE" --output json list
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --arg c "$COMMIT" '
    .environments == [
      {environment: "alpha", ip: "203.0.113.1", registry_host: "reg.example.com",
       source_dir: "/var/lib/devnode/src", clone: {commit: $c},
       built: {version: "v2.16.1-rc1", commit: $c}, deployed: {version: "v2.16.1-rc1", commit: $c},
       rancher_url: "https://rancher.203.0.113.1.sslip.io"},
      {environment: "beta", ip: "203.0.113.2", registry_host: "reg.example.com",
       source_dir: "/var/lib/devnode/src", clone: {commit: $c},
       built: {version: "v2.16.1-rc2", commit: $c}, deployed: {version: "v2.16.1-rc2", commit: $c},
       rancher_url: "https://rancher.203.0.113.2.sslip.io"}]'
}

@test "list prints one text line for each environment" {
  make_vm beta vm-b 203.0.113.2
  make_vm alpha vm-a 203.0.113.1
  make_record alpha clone.json vm-a commit "$COMMIT"
  make_record alpha last-build.json vm-a version v2.16.1-rc1 commit "$COMMIT"
  run "$DEVNODE" list
  [ "$status" -eq 0 ]
  [ "$output" = "alpha  203.0.113.1  clone ${COMMIT:0:7}  built v2.16.1-rc1  deployed none
beta  203.0.113.2  clone none  built none  deployed none" ]
}

@test "list shows empty values for an environment with no records or a stale record" {
  make_vm alpha vm-2
  make_records alpha vm-1 v2.16.1-rc1
  run --separate-stderr "$DEVNODE" --output json list
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.environments[0].clone == {commit: ""}
    and .environments[0].built == {version: "", commit: ""}
    and .environments[0].deployed == {version: "", commit: ""}'
}

@test "list skips directories without resources and with invalid names" {
  make_vm alpha
  mkdir -p "$DEVNODE_HOME/empty"
  echo '{"version":4,"resources":[]}' >"$DEVNODE_HOME/empty/terraform.tfstate"
  mkdir -p "$DEVNODE_HOME/no-state"
  make_vm Bad_Name
  make_vm 'a b'
  run --separate-stderr "$DEVNODE" --output json list
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '[.environments[].environment] == ["alpha"]'
}

@test "list needs no credentials and does not run terraform" {
  make_vm alpha
  unset DIGITALOCEAN_TOKEN DEVNODE_DOMAIN
  run "$DEVNODE" list
  [ "$status" -eq 0 ]
  [ ! -s "$STUB_LOG" ]
}

@test "list shows an empty address when the state has no outputs" {
  mkdir -p "$ENV_DIR"
  echo '{"version":4,"resources":[{"type":"digitalocean_droplet","name":"vm"}]}' \
    >"$ENV_DIR/terraform.tfstate"
  run --separate-stderr "$DEVNODE" --output json list
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.environments[0].ip == "" and .environments[0].rancher_url == ""'
}

@test "list rejects a flag" {
  run --separate-stderr "$DEVNODE" --output json list --name alpha
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "unknown_flag" ]
}

@test "ssh passes the key, the five options, address, and command as separate arguments" {
  make_vm default
  : >"$STUB_LOG"
  run "$DEVNODE" ssh -- uname -a
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG" | grep -v '^terraform \|^TF_DATA_DIR=\|^var ')" = "-i
$ENV_DIR/ssh/id_ed25519
-o
IdentitiesOnly=yes
-o
StrictHostKeyChecking=accept-new
-o
UserKnownHostsFile=$ENV_DIR/known_hosts
-o
ServerAliveInterval=30
-o
ServerAliveCountMax=10
root@203.0.113.7
uname
-a" ]
}

@test "ssh keeps a command argument with spaces as one argument" {
  make_vm default
  run "$DEVNODE" ssh -- echo 'a b' '$HOME'
  [ "$status" -eq 0 ]
  tail -n 3 "$STUB_LOG" | head -n 1 | grep -qx 'echo'
  [ "$(tail -n 2 "$STUB_LOG")" = 'a b
$HOME' ]
}

@test "ssh without a command opens a shell" {
  make_vm default
  run "$DEVNODE" ssh
  [ "$status" -eq 0 ]
  [ "$(tail -n 1 "$STUB_LOG")" = "root@203.0.113.7" ]
}

@test "ssh passes the exit status of ssh through" {
  make_vm default
  STUB_SSH_FAIL=HEAD STUB_SSH_STATUS=7 run "$DEVNODE" ssh -- git rev-parse HEAD
  [ "$status" -eq 7 ]
}

@test "ssh on a missing environment fails with no_environment" {
  run --separate-stderr "$DEVNODE" --output json ssh --name nope -- uname
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "no_environment" ]
}
