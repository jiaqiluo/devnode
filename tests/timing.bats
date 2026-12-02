load helpers

bats_require_minimum_version 1.5.0

C1=1111111111111111111111111111111111111111
UPGRADE='{"action":"upgrade"}'

setup() {
  setup_env
  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  : >"$STUB_LOG"
  make_vm default
  make_record default last-build.json vm-1 version v2.16.1-rc1 commit "$C1"
}

format_duration() {
  bash -c '. "$1/lib/log.sh"; shift; format_duration "$@"' _ "$BATS_TEST_DIRNAME/.." "$@"
}

@test "format_duration prints seconds, minutes, and hours" {
  [ "$(format_duration 0)" = "0s" ]
  [ "$(format_duration 59)" = "59s" ]
  [ "$(format_duration 60)" = "1m00s" ]
  [ "$(format_duration 225)" = "3m45s" ]
  [ "$(format_duration 3599)" = "59m59s" ]
  [ "$(format_duration 3600)" = "1h00m00s" ]
  [ "$(format_duration 7384)" = "2h03m04s" ]
}

@test "a text dry run starts with the dry run header" {
  STUB_SSH_DEPLOY="$UPGRADE" run --separate-stderr "$DEVNODE" deploy --dry-run </dev/null
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Dry run. Nothing changes in the cloud or in the clone." ]
  [[ "${lines[1]}" == "Environment: default"* ]] || false
}

@test "the dry run header comes with destroy --dry-run" {
  run --separate-stderr "$DEVNODE" destroy --dry-run
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Dry run. Nothing changes in the cloud or in the clone." ]
}

@test "a real run prints no dry run header" {
  STUB_SSH_DEPLOY="$UPGRADE" run --separate-stderr "$DEVNODE" deploy --yes </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" != *"Dry run"* ]] || false
  [[ "$stderr" != *"Dry run"* ]] || false
}

@test "the JSON preview says whether it is a dry run" {
  STUB_SSH_DEPLOY="$UPGRADE" run --separate-stderr "$DEVNODE" --output json deploy --dry-run </dev/null
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.dry_run == true'
  STUB_SSH_DEPLOY="$UPGRADE" run --separate-stderr "$DEVNODE" --output json deploy --yes </dev/null
  [ "$status" -eq 0 ]
  echo "$stderr" | jq -se '.[0].dry_run == false'
}

@test "a text run ends with the time on standard error" {
  STUB_SSH_DEPLOY="$UPGRADE" run --separate-stderr "$DEVNODE" deploy --yes </dev/null
  [ "$status" -eq 0 ]
  [[ "$stderr" =~ (^|$'\n')Time:\ [0-9]+s$ ]] || {
    echo "stderr: $stderr"
    false
  }
  [[ "$output" != *"Time:"* ]] || false
}

@test "a dry run also ends with the time" {
  STUB_SSH_DEPLOY="$UPGRADE" run --separate-stderr "$DEVNODE" deploy --dry-run </dev/null
  [ "$status" -eq 0 ]
  [[ "$stderr" =~ (^|$'\n')Time:\ [0-9]+s$ ]] || false
}

@test "a failed run ends with the time and the word failed" {
  run --separate-stderr "$DEVNODE" deploy --name nothing --yes </dev/null
  [ "$status" -eq 1 ]
  [[ "$stderr" =~ (^|$'\n')Time:\ [0-9]+s\ \(failed\)$ ]] || {
    echo "stderr: $stderr"
    false
  }
}

@test "JSON mode prints no time line" {
  STUB_SSH_DEPLOY="$UPGRADE" run --separate-stderr "$DEVNODE" --output json deploy --yes </dev/null
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"Time:"* ]] || false
  run --separate-stderr "$DEVNODE" --output json deploy --name nothing --yes </dev/null
  [ "$status" -eq 1 ]
  echo "$stderr" | jq -e .error.code
}

@test "status, list, and help print no time line" {
  run --separate-stderr "$DEVNODE" status
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"Time:"* ]] || false
  run --separate-stderr "$DEVNODE" list
  [[ "$stderr" != *"Time:"* ]] || false
  run --separate-stderr "$DEVNODE" help
  [[ "$stderr" != *"Time:"* ]] || false
  run --separate-stderr "$DEVNODE" deploy --help
  [[ "$stderr" != *"Time:"* ]] || false
}

@test "a run that fails after it took the lock ends with the time and the word failed" {
  DIGITALOCEAN_TOKEN=t DEVNODE_DOMAIN=example.com run --separate-stderr "$DEVNODE" destroy </dev/null
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"confirmation is needed"* ]] || false
  [[ "$stderr" =~ (^|$'\n')Time:\ [0-9]+s\ \(failed\)$ ]] || {
    echo "stderr: $stderr"
    false
  }
}
