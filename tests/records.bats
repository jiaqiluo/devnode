load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  mkdir -p "$DEVNODE_HOME/dev1"
}

# Run one command in its own shell, so that die does not end the test.
run_rec() {
  run bash -c \
    '. "$1/lib/log.sh"; . "$1/lib/validate.sh"; . "$1/lib/env.sh"; . "$1/lib/records.sh"; shift; "$@"' \
    _ "$BATS_TEST_DIRNAME/.." "$@"
}

@test "record_file prints the path for each step" {
  run_rec record_file dev1 prepare
  [ "$output" = "$DEVNODE_HOME/dev1/prepare.json" ]
  run_rec record_file dev1 clone
  [ "$output" = "$DEVNODE_HOME/dev1/clone.json" ]
  run_rec record_file dev1 build
  [ "$output" = "$DEVNODE_HOME/dev1/last-build.json" ]
  run_rec record_file dev1 deploy
  [ "$output" = "$DEVNODE_HOME/dev1/deployed.json" ]
}

@test "record_file rejects an unknown step" {
  run_rec record_file dev1 plan
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown step"* ]] || false
}

@test "record_write then record_get with the same vm_id returns the values" {
  run_rec record_write dev1 clone vm-1 commit abc123 repo https://example.test/o/r.git
  [ "$status" -eq 0 ]
  run_rec record_get dev1 clone vm-1
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {vm_id: "vm-1", commit: "abc123", repo: "https://example.test/o/r.git"}'
}

@test "record_write with only a vm_id writes the vm_id" {
  run_rec record_write dev1 prepare vm-1
  [ "$status" -eq 0 ]
  jq -e '. == {vm_id: "vm-1"}' "$DEVNODE_HOME/dev1/prepare.json"
}

@test "record_write replaces an older record" {
  run_rec record_write dev1 clone vm-1 commit old
  run_rec record_write dev1 clone vm-1 commit new
  jq -e '.commit == "new"' "$DEVNODE_HOME/dev1/clone.json"
}

@test "record_get with another vm_id prints nothing and returns 1" {
  run_rec record_write dev1 clone vm-1 commit abc123
  run_rec record_get dev1 clone vm-2
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "record_get on a missing file returns 1" {
  run_rec record_get dev1 clone vm-1
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "record_get on a corrupt file returns 1" {
  echo '{"vm_id": "vm-1", ' >"$DEVNODE_HOME/dev1/clone.json"
  run_rec record_get dev1 clone vm-1
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "record_get on a file that is not an object returns 1" {
  echo '["vm-1"]' >"$DEVNODE_HOME/dev1/clone.json"
  run_rec record_get dev1 clone vm-1
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "a value with quotes, spaces, and a newline round-trips" {
  value=$'say "hi" \\ and $(touch x)\nsecond line'
  run_rec record_write dev1 clone vm-1 note "$value"
  [ "$status" -eq 0 ]
  [ "$(jq -r .note "$DEVNODE_HOME/dev1/clone.json")" = "$value" ]
  run_rec record_get dev1 clone vm-1
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r .note)" = "$value" ]
}

@test "record_write leaves no temp file" {
  run_rec record_write dev1 clone vm-1 commit abc123
  [ "$status" -eq 0 ]
  [ "$(ls "$DEVNODE_HOME/dev1")" = "clone.json" ]
}

@test "record_write rejects a key without a value" {
  run_rec record_write dev1 clone vm-1 commit
  [ "$status" -eq 1 ]
  [ ! -e "$DEVNODE_HOME/dev1/clone.json" ]
}

# Run env_summary in its own shell with the constants of the remote scripts.
run_summary() {
  run bash -c \
    '. "$1/lib/log.sh"; . "$1/lib/validate.sh"; . "$1/lib/env.sh"; . "$1/lib/records.sh"
     . "$1/remote/lib/config.sh"; shift; env_summary "$@"' \
    _ "$BATS_TEST_DIRNAME/.." "$@"
}

@test "env_summary reads the outputs and the valid records" {
  make_vm dev1 vm-1 203.0.113.9
  make_record dev1 clone.json vm-1 commit c1
  make_record dev1 last-build.json vm-1 version v1.0.0 commit b1
  make_record dev1 deployed.json vm-1 version v0.9.0 commit d1
  run_summary dev1
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -s length)" -eq 1 ]
  echo "$output" | jq -e '
    . == {environment: "dev1", ip: "203.0.113.9", registry_host: "reg.example.com",
          source_dir: "/var/lib/devnode/src", clone: {commit: "c1"},
          built: {version: "v1.0.0", commit: "b1"}, deployed: {version: "v0.9.0", commit: "d1"},
          rancher_url: "https://rancher.203.0.113.9.sslip.io"}'
}

@test "env_summary gives empty strings for a missing or stale record" {
  make_vm dev1 vm-2
  make_record dev1 clone.json vm-1 commit c1
  echo '{"vm_id": "vm-2", ' >"$DEVNODE_HOME/dev1/deployed.json"
  run_summary dev1
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.clone == {commit: ""} and .built == {version: "", commit: ""}
    and .deployed == {version: "", commit: ""}'
}

@test "env_summary ignores every record when the state has no vm_id" {
  mkdir -p "$DEVNODE_HOME/dev1"
  echo '{"version":4,"resources":[{"type":"digitalocean_droplet","name":"vm"}]}' \
    >"$DEVNODE_HOME/dev1/terraform.tfstate"
  make_record dev1 clone.json "" commit c1
  run_summary dev1
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ip == "" and .registry_host == "" and .rancher_url == ""
    and .clone == {commit: ""}'
}

@test "env_summary rejects an invalid name" {
  run_summary '../x'
  [ "$status" -eq 1 ]
  [[ "$output" == *"invalid name"* ]] || false
}
