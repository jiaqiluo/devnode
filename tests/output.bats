load helpers

bats_require_minimum_version 1.5.0

# Usage: dashes <count>
# Print the line character <count> times. sed keeps this independent of the locale.
dashes() {
  printf '%*s' "$1" '' | sed 's/ /─/g'
}

C1=1111111111111111111111111111111111111111
C2=3333333333333333333333333333333333333333
REPO=https://example.test/o/r.git

setup() {
  setup_env
  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  export DEVNODE_DOMAIN=example.com
  export DIGITALOCEAN_TOKEN=dotok-secret
  : >"$STUB_LOG"
  ENV_DIR="$DEVNODE_HOME/default"
}

# Print the title and closing lines of $stderr. A title keeps its text and a closing line becomes END.
frame_lines() {
  printf '%s\n' "$stderr" | grep '^──' | sed -E 's/ (─)+$//; s/^(─)+$/END/'
}

# Write a VM, a clone record, and a build record. The init marker stops the first init.
make_built() {
  make_vm default
  printf '%s' "$ENV_DIR/terraform.tfstate" >"$ENV_DIR/.terraform-init-ok"
  make_record default clone.json vm-1 commit "$C2"
  make_record default last-build.json vm-1 version v1.0.0 commit "$C1"
}

# Usage: in_log <bash code>
# Run the code in a shell that has lib/log.sh.
in_log() {
  bash -c '. "$1/lib/log.sh"; shift; eval "$1"' _ "$BATS_TEST_DIRNAME/.." "$1"
}

@test "frame_line prints a title line of 72 characters" {
  run --separate-stderr in_log 'frame_line "terraform plan"'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$stderr" = "── terraform plan $(dashes 54)" ]
}

@test "frame_line prints a bare line of 72 characters" {
  run --separate-stderr in_log 'frame_line'
  [ "$stderr" = "$(dashes 72)" ]
}

@test "frame_line prints nothing in json mode" {
  DEVNODE_OUTPUT=json run --separate-stderr in_log 'frame_line "x"; frame_line'
  [ -z "$stderr" ]
}

@test "framed prints both lines, sends the output to stderr, and keeps the exit status" {
  run --separate-stderr in_log 'framed "build on VM" sh -c "echo out; exit 3"'
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$stderr" = "── build on VM $(dashes 57)
out
$(dashes 72)" ]
}

@test "framed prints the closing line when the command fails under set -e" {
  run --separate-stderr in_log 'set -e; framed "x" false; echo not-reached'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(printf '%s\n' "$stderr" | tail -1)" = "$(dashes 72)" ]
}

@test "a framed command inside a frame prints no second pair of lines" {
  run --separate-stderr in_log 'framed outer framed inner echo out; echo after >&2'
  [ "$status" -eq 0 ]
  [ "$stderr" = "── outer $(dashes 63)
out
$(dashes 72)
after" ]
}

@test "framed prints no line in json mode and still sends the output to stderr" {
  DEVNODE_OUTPUT=json run --separate-stderr in_log 'framed "x" echo out'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$stderr" = "out" ]
}

@test "a real prepare frames terraform plan and apply, and the first init stays inside the plan frame" {
  run --separate-stderr "$DEVNODE" prepare --yes </dev/null
  [ "$status" -eq 0 ]
  [ "$(frame_lines)" = "── terraform plan
END
── terraform apply
END" ]
}

@test "an init that no frame holds gets its own frame" {
  make_built
  rm "$ENV_DIR/.terraform-init-ok"
  STUB_SSH_DEPLOY='{"action":"deploy"}' run --separate-stderr "$DEVNODE" deploy --dry-run </dev/null
  [ "$status" -eq 0 ]
  [ "$(frame_lines)" = "── terraform init
END" ]
}

@test "a real destroy frames terraform destroy" {
  make_vm default
  printf 'size=s-4vcpu-8gb\nregion=sfo3\n' >"$ENV_DIR/config"
  printf '%s' "$ENV_DIR/terraform.tfstate" >"$ENV_DIR/.terraform-init-ok"
  run --separate-stderr "$DEVNODE" destroy --yes </dev/null
  [ "$status" -eq 0 ]
  [ "$(frame_lines)" = "── terraform destroy
END" ]
}

@test "a real clone frames the step on the VM" {
  make_vm default
  printf '%s' "$ENV_DIR/terraform.tfstate" >"$ENV_DIR/.terraform-init-ok"
  git_fixture main
  STUB_SSH_CLONE='{"action":"clone","head":"","tip":"","changed_files":[],"local_commits":[]}' STUB_SSH_HEAD="$C1" \
    run --separate-stderr "$DEVNODE" clone --repo "$REPO" --branch main --yes </dev/null
  [ "$status" -eq 0 ]
  [ "$(frame_lines)" = "── clone on VM
END" ]
}

@test "a real build frames the step on the VM" {
  make_built
  STUB_SSH_BUILD='{"head":"'$C2'","dirty_files":[],"has_quick":true}' \
    run --separate-stderr "$DEVNODE" build --version v1.0.1 --yes </dev/null
  [ "$status" -eq 0 ]
  [ "$(frame_lines)" = "── build on VM
END" ]
}

@test "a real deploy frames the step on the VM" {
  make_built
  STUB_SSH_DEPLOY='{"action":"deploy"}' run --separate-stderr "$DEVNODE" deploy --yes </dev/null
  [ "$status" -eq 0 ]
  [ "$(frame_lines)" = "── deploy on VM
END" ]
}

@test "a failed build prints the closing line before the error" {
  make_built
  STUB_SSH_BUILD='{"head":"'$C2'","dirty_files":[],"has_quick":true}' STUB_SSH_FAIL=BUILD_RUN \
    run --separate-stderr "$DEVNODE" build --version v1.0.1 --yes </dev/null
  [ "$status" -eq 1 ]
  [ "$(frame_lines)" = "── build on VM
END" ]
  [ "$(printf '%s\n' "$stderr" | grep -n -E '^(─)+$|^devnode: build failed' | cut -d: -f2- | sed -E 's/^(─)+$/END/')" = "END
devnode: build failed. Fix the error above and run 'devnode build' again." ]
}

@test "json mode prints no title and no closing line" {
  run --separate-stderr "$DEVNODE" --output json prepare --yes </dev/null
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"──"* ]] || false
  make_built
  STUB_SSH_BUILD='{"head":"'$C2'","dirty_files":[],"has_quick":true}' \
    run --separate-stderr "$DEVNODE" --output json build --version v1.0.1 --yes </dev/null
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"──"* ]] || false
}

@test "a dry run of clone, build, and deploy frames no step on the VM" {
  make_built
  git_fixture main
  STUB_SSH_BUILD='{"head":"'$C2'","dirty_files":[],"has_quick":true}' STUB_SSH_DEPLOY='{"action":"deploy"}' \
    STUB_SSH_CLONE='{"action":"clone","head":"","tip":"","changed_files":[],"local_commits":[]}' \
    run --separate-stderr "$DEVNODE" build --version v1.0.1 --dry-run </dev/null
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"on VM"* ]] || false
  STUB_SSH_DEPLOY='{"action":"deploy"}' run --separate-stderr "$DEVNODE" deploy --dry-run </dev/null
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"on VM"* ]] || false
  STUB_SSH_CLONE='{"action":"clone","head":"","tip":"","changed_files":[],"local_commits":[]}' \
    run --separate-stderr "$DEVNODE" clone --repo "$REPO" --branch main --dry-run </dev/null
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"on VM"* ]] || false
}
