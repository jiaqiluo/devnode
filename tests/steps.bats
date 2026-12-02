load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  export DEVNODE_ROOT="$BATS_TEST_DIRNAME/.."
  unset DOCKERHUB_USERNAME DOCKERHUB_TOKEN DOCKERHUB_NAMESPACE
}

# Run one command in its own shell, so that die does not end the test.
run_steps() {
  run --separate-stderr bash -c \
    '. "$1/lib/log.sh"; . "$1/lib/validate.sh"; . "$1/lib/env.sh"; . "$1/lib/records.sh"; . "$1/lib/remote.sh"; . "$1/lib/steps.sh"; shift; "$@"' \
    _ "$DEVNODE_ROOT" "$@"
}

# Usage: run_preview <text|json> <args for preview_print>
run_preview() {
  local mode="$1"
  shift
  DEVNODE_OUTPUT="$mode" run_steps preview_print "$@"
}

NEEDED_STEPS='[{"name":"prepare","status":"needed","reason":"create VM"},{"name":"build","status":"needed","reason":"build v1"}]'

@test "dockerhub_missing prints the unset variables" {
  run_steps dockerhub_missing
  [ "$output" = "DOCKERHUB_USERNAME, DOCKERHUB_TOKEN, DOCKERHUB_NAMESPACE" ]
  DOCKERHUB_USERNAME=u DOCKERHUB_NAMESPACE=n run_steps dockerhub_missing
  [ "$output" = "DOCKERHUB_TOKEN" ]
  DOCKERHUB_USERNAME=u DOCKERHUB_TOKEN=t DOCKERHUB_NAMESPACE=n run_steps dockerhub_missing
  [ -z "$output" ]
}

@test "step_json prints a compact object without details" {
  run_steps step_json clone needed "clone it"
  [ "$status" -eq 0 ]
  [ "$output" = '{"name":"clone","status":"needed","reason":"clone it"}' ]
}

@test "step_json adds the details when given" {
  run_steps step_json clone needed "clone it" '{"lines":["a","b"]}'
  [ "$status" -eq 0 ]
  [ "$output" = '{"name":"clone","status":"needed","reason":"clone it","details":{"lines":["a","b"]}}' ]
}

@test "step_json keeps quotes in the reason" {
  run_steps step_json clone done 'say "hi" $(x)'
  [ "$(echo "$output" | jq -r .reason)" = 'say "hi" $(x)' ]
}

@test "preview_print in text mode for a new environment" {
  run_preview text default false "" \
    '[{"name":"prepare","status":"needed","reason":"create VM"},{"name":"clone","status":"needed","reason":"clone r@b"},{"name":"build","status":"needed","reason":"build v1"},{"name":"deploy","status":"needed","reason":"install v1"}]' \
    '[]' '{"dockerhub":false,"terraform":{"add":6,"change":0,"destroy":0}}'
  [ "$status" -eq 0 ]
  [ "$output" = "Environment: default (new)
  prepare  needed  create VM
  clone    needed  clone r@b
  build    needed  build v1
  deploy   needed  install v1
Docker Hub: skipped (set DOCKERHUB_USERNAME, DOCKERHUB_TOKEN, and DOCKERHUB_NAMESPACE to push)
Terraform: 6 to add, 0 to change, 0 to destroy" ]
}

@test "preview_print in text mode for an existing environment" {
  run_preview text default true 203.0.113.7 \
    '[{"name":"prepare","status":"done","reason":"VM is ready"},{"name":"clone","status":"done","reason":"up to date"}]' \
    '[]' '{"dockerhub":false,"terraform":null}'
  [ "$status" -eq 0 ]
  [ "$output" = "Environment: default (exists), VM 203.0.113.7
  prepare  done    VM is ready
  clone    done    up to date" ]
}

@test "preview_print shows the details lines below their step" {
  run_preview text default true 203.0.113.7 \
    '[{"name":"clone","status":"needed","reason":"force","details":{"lines":["discard a.txt","discard 1 local commit"]}},{"name":"build","status":"done","reason":"same"}]' \
    '[]' '{"dockerhub":false,"terraform":null}'
  [ "$status" -eq 0 ]
  [ "$output" = "Environment: default (exists), VM 203.0.113.7
  clone    needed  force
    discard a.txt
    discard 1 local commit
  build    done    same" ]
}

@test "preview_print sends each warning to stderr with the warning prefix" {
  run_preview text default true 203.0.113.7 \
    '[{"name":"build","status":"done","reason":"same"}]' \
    '["clone is unchanged","second"]' '{"dockerhub":false,"terraform":null}'
  [ "$status" -eq 0 ]
  [ "$stderr" = "warning: clone is unchanged
warning: second" ]
  [ "$output" = "Environment: default (exists), VM 203.0.113.7
  build    done    same" ]
}

@test "preview_print shows the Docker Hub line only when a build is needed" {
  run_preview text default true 203.0.113.7 \
    '[{"name":"build","status":"done","reason":"same"}]' '[]' '{"dockerhub":false,"terraform":null}'
  [ "$status" -eq 0 ]
  [ "$output" = "Environment: default (exists), VM 203.0.113.7
  build    done    same" ]
  DOCKERHUB_USERNAME=u DOCKERHUB_TOKEN=t DOCKERHUB_NAMESPACE=n run_preview text default true 203.0.113.7 \
    "$NEEDED_STEPS" '[]' '{"dockerhub":true,"terraform":null}'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Docker Hub: push images" ]] || false
  DOCKERHUB_USERNAME=u run_preview text default true 203.0.113.7 \
    "$NEEDED_STEPS" '[]' '{"dockerhub":false,"terraform":null}'
  [[ "$output" == *"Docker Hub: skipped (missing DOCKERHUB_TOKEN, DOCKERHUB_NAMESPACE)" ]] || false
}

@test "preview_print omits the Terraform line when the counts are null" {
  run_preview text default true 203.0.113.7 \
    '[{"name":"clone","status":"done","reason":"ok"}]' '[]' '{"dockerhub":false,"terraform":null}'
  [ "$status" -eq 0 ]
  [ "$output" = "Environment: default (exists), VM 203.0.113.7
  clone    done    ok" ]
}

@test "preview_print in JSON mode prints exactly one object with all seven keys" {
  run_preview json default false "" "$NEEDED_STEPS" '["careful"]' \
    '{"dockerhub":true,"terraform":{"add":6,"change":0,"destroy":0}}'
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -s length)" = "1" ]
  echo "$output" | jq -e '. == {
    environment: "default", dry_run: false, exists: false,
    steps: [{name: "prepare", status: "needed", reason: "create VM"},
            {name: "build", status: "needed", reason: "build v1"}],
    warnings: ["careful"], dockerhub: true,
    terraform: {add: 6, change: 0, destroy: 0}}'
  [ -z "$stderr" ]
}

@test "preview_print in JSON mode keeps a null terraform" {
  run_preview json default true 203.0.113.7 '[]' '[]' '{"dockerhub":false,"terraform":null}'
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '(keys | length) == 7 and .terraform == null and .exists == true'
}

# Usage: run_emit <text|json> <dry_run: 0|1>
run_emit() {
  local mode="$1" dry_run="$2"
  DEVNODE_OUTPUT="$mode" run_steps preview_emit default true 203.0.113.7 "$NEEDED_STEPS" '[]' \
    '{"dockerhub":false,"terraform":null}' "$dry_run"
}

@test "preview_emit in text mode prints the preview to stdout for a dry run and a real run" {
  local dry_run
  for dry_run in 0 1; do
    run_emit text "$dry_run"
    [ "$status" -eq 0 ]
    if [ "$dry_run" -eq 1 ]; then
      [[ "$output" == "Dry run. Nothing changes in the cloud or in the clone."$'\n'"Environment: default (exists), VM 203.0.113.7"* ]] || false
    else
      [[ "$output" == "Environment: default (exists), VM 203.0.113.7"* ]] || false
    fi
    [[ "$output" == *"build    needed  build v1"* ]] || false
    [ -z "$stderr" ]
  done
}

@test "preview_emit in JSON mode prints the preview to stdout for a dry run" {
  run_emit json 1
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.environment == "default" and .exists == true and (.steps | length) == 2'
  [ -z "$stderr" ]
}

@test "preview_emit in JSON mode prints the preview to stderr for a real run" {
  run_emit json 0
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  echo "$stderr" | jq -e '.environment == "default" and .exists == true and (.steps | length) == 2'
}

@test "step_require_vm fails with no_environment when there is no state" {
  DEVNODE_OUTPUT=json run_steps step_require_vm dev1
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "no_environment" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "environment 'dev1' has no VM. Run 'devnode prepare' first." ]
}

@test "step_require_vm fails with prepare_incomplete when the record is missing" {
  make_vm dev1
  rm "$DEVNODE_HOME/dev1/prepare.json"
  DEVNODE_OUTPUT=json run_steps step_require_vm dev1
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "prepare_incomplete" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "prepare did not finish for 'dev1'. Run 'devnode prepare' again." ]
}

@test "step_require_vm fails with prepare_incomplete when the vm_id is stale" {
  make_vm dev1 vm-2
  make_record dev1 prepare.json vm-1
  DEVNODE_OUTPUT=json run_steps step_require_vm dev1
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "prepare_incomplete" ]
}

@test "step_require_vm fails with prepare_incomplete when the state has no vm_id" {
  make_vm dev1
  jq 'del(.outputs.vm_id)' "$DEVNODE_HOME/dev1/terraform.tfstate" >"$BATS_TEST_TMPDIR/s"
  mv "$BATS_TEST_TMPDIR/s" "$DEVNODE_HOME/dev1/terraform.tfstate"
  DEVNODE_OUTPUT=json run_steps step_require_vm dev1
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "prepare_incomplete" ]
}

@test "step_require_vm prints the vm_id for a valid state" {
  make_vm dev1 vm-9
  run_steps step_require_vm dev1
  [ "$status" -eq 0 ]
  [ "$output" = "vm-9" ]
}

@test "step_require_clone fails with no_clone when the record is missing" {
  make_vm dev1
  DEVNODE_OUTPUT=json run_steps step_require_clone dev1 vm-1
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "no_clone" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "environment 'dev1' has no clone at /var/lib/devnode/src. Run 'devnode clone' first." ]
}

@test "step_require_clone prints the record" {
  make_vm dev1
  make_record dev1 clone.json vm-1 commit abc123
  run_steps step_require_clone dev1 vm-1
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {vm_id: "vm-1", commit: "abc123"}'
}

@test "step_require_clone ignores the record of a replaced VM" {
  make_vm dev1 vm-2
  make_record dev1 clone.json vm-1 commit abc123
  DEVNODE_OUTPUT=json run_steps step_require_clone dev1 vm-2
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "no_clone" ]
}

@test "step_require_build fails with no_build when the record is missing" {
  make_vm dev1
  DEVNODE_OUTPUT=json run_steps step_require_build dev1 vm-1
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "no_build" ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "environment 'dev1' has no built images. Run 'devnode build --version <v>' first." ]
}

@test "step_require_build prints the record" {
  make_vm dev1
  make_record dev1 last-build.json vm-1 version v1 commit abc123
  run_steps step_require_build dev1 vm-1
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {vm_id: "vm-1", version: "v1", commit: "abc123"}'
}

@test "step_require_build ignores the record of a replaced VM" {
  make_vm dev1 vm-2
  make_record dev1 last-build.json vm-1 version v1 commit abc123
  DEVNODE_OUTPUT=json run_steps step_require_build dev1 vm-2
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "no_build" ]
}

@test "result_print in JSON mode prints the ran and skipped steps" {
  DEVNODE_OUTPUT=json run_steps result_print dev1 '["prepare","clone"]' '["build"]'
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environment: "dev1", ran: ["prepare","clone"], skipped: ["build"]}'
}

@test "result_print in text mode lists the ran and skipped steps" {
  run_steps result_print dev1 '["prepare","clone"]' '["build","deploy"]'
  [ "$output" = "Done: ran prepare, clone. Skipped build, deploy." ]
}

@test "result_print in text mode omits an empty part" {
  run_steps result_print dev1 '["prepare"]' '[]'
  [ "$output" = "Done: ran prepare." ]
  run_steps result_print dev1 '[]' '["prepare"]'
  [ "$output" = "Done: skipped prepare." ]
}

@test "result_print in text mode says when there is nothing to do" {
  run_steps result_print dev1 '[]' '[]'
  [ "$output" = "Nothing to do." ]
}
