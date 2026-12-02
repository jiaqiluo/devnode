load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  export STUB_LOG="$BATS_TEST_TMPDIR/ssh.log"
  : >"$STUB_LOG"
  export DEVNODE_ROOT="$BATS_TEST_DIRNAME/.."
  make_vm dev1
  KEY="$DEVNODE_HOME/dev1/ssh/id_ed25519"
}

# Run one command in its own shell, so that die does not end the test.
# Standard input is empty, so that the ssh stub does not wait for the terminal.
run_remote() {
  run --separate-stderr bash -c \
    '. "$1/lib/log.sh"; . "$1/lib/validate.sh"; . "$1/lib/env.sh"; . "$1/lib/remote.sh"; shift; "$@"' \
    _ "$DEVNODE_ROOT" "$@" </dev/null
}

@test "remote_ssh passes the key, the five options, and the address in order" {
  run_remote remote_ssh dev1 203.0.113.7 uname -a
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG")" = "-i
$KEY
-o
IdentitiesOnly=yes
-o
StrictHostKeyChecking=accept-new
-o
UserKnownHostsFile=$DEVNODE_HOME/dev1/known_hosts
-o
ServerAliveInterval=30
-o
ServerAliveCountMax=10
root@203.0.113.7
uname
-a" ]
}

@test "remote_ssh without arguments ends with the address" {
  run_remote remote_ssh dev1 203.0.113.7
  [ "$status" -eq 0 ]
  [ "$(tail -n 1 "$STUB_LOG")" = "root@203.0.113.7" ]
}

@test "remote_ssh returns the status of ssh" {
  STUB_SSH_FAIL=HEAD STUB_SSH_STATUS=7 run_remote remote_ssh dev1 203.0.113.7 git rev-parse HEAD
  [ "$status" -eq 7 ]
}

@test "remote_upload_scripts sends a tar stream with the scripts" {
  run_remote remote_upload_scripts dev1 203.0.113.7
  [ "$status" -eq 0 ]
  tar -tzf "$STUB_LOG.stdin" >"$BATS_TEST_TMPDIR/list"
  grep -qx './bootstrap.sh' "$BATS_TEST_TMPDIR/list"
  grep -qx './clone.sh' "$BATS_TEST_TMPDIR/list"
  grep -qx './lib/config.sh' "$BATS_TEST_TMPDIR/list"
}

@test "remote_upload_scripts sends no extended attribute headers" {
  command -v xattr >/dev/null || skip "xattr is not installed"
  local copy="$BATS_TEST_TMPDIR/copy"
  mkdir -p "$copy"
  cp -R "$DEVNODE_ROOT/lib" "$DEVNODE_ROOT/remote" "$copy/"
  xattr -w com.example.devnode test "$copy/remote/bootstrap.sh" || skip "xattr -w does not work here"
  DEVNODE_ROOT="$copy" run_remote remote_upload_scripts dev1 203.0.113.7
  [ "$status" -eq 0 ]
  tar -tzf "$STUB_LOG.stdin" | grep -qx './bootstrap.sh'
  [ "$(gzip -dc "$STUB_LOG.stdin" 2>/dev/null | grep -c 'LIBARCHIVE.xattr' || true)" -eq 0 ]
}

@test "remote_upload_scripts runs one command made of constants" {
  run_remote remote_upload_scripts dev1 203.0.113.7
  [ "$status" -eq 0 ]
  command_line="$(tail -n 1 "$STUB_LOG")"
  [[ "$command_line" == *"tar -xzf"* ]] || false
  [[ "$command_line" == *"/opt/devnode/remote.new"* ]] || false
  [ "$(grep -c . "$STUB_LOG")" -eq 14 ]
  run ! grep -F "$DEVNODE_HOME" <<<"$command_line"
  run ! grep -F "$BATS_TEST_TMPDIR" <<<"$command_line"
}

@test "a DEVNODE_VAR in the local environment does not change the VM paths" {
  export DEVNODE_VAR=/tmp/evil
  run_remote remote_run dev1 203.0.113.7 build '{}'
  [ "$status" -eq 0 ]
  command_line="$(tail -n 1 "$STUB_LOG")"
  [[ "$command_line" == *"/var/lib/devnode/args-build.json"* ]] || false
  run ! grep -F '/tmp/evil' "$STUB_LOG"
  : >"$STUB_LOG"
  STUB_SSH_HEAD=abc123 run_remote remote_head dev1 203.0.113.7
  [ "$status" -eq 0 ]
  grep -qxF '/var/lib/devnode/src' "$STUB_LOG"
  run ! grep -F '/tmp/evil' "$STUB_LOG"
}

@test "remote_upload_scripts returns the status of the remote command" {
  STUB_SSH_FAIL=UPLOAD STUB_SSH_STATUS=5 run_remote remote_upload_scripts dev1 203.0.113.7
  [ "$status" -eq 5 ]
}

@test "remote_run sends the JSON on standard input and not in the arguments" {
  json="$(jq -n --arg token 's3cret-token' --arg repo '$(touch x)' '{token: $token, repo: $repo}')"
  run_remote remote_run dev1 203.0.113.7 clone "$json"
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG.stdin")" = "$json" ]
  run ! grep -F 's3cret-token' "$STUB_LOG"
  run ! grep -F 'touch x' "$STUB_LOG"
  command_line="$(tail -n 1 "$STUB_LOG")"
  [[ "$command_line" == *"bash /opt/devnode/remote/clone.sh "* ]] || false
  [[ "$command_line" == *"/var/lib/devnode"* ]] || false
  [[ "$command_line" == *"umask 077"* ]] || false
  [[ "$command_line" == *"0700"* ]] || false
}

@test "remote_run runs the script of each step" {
  for step in clone build deploy; do
    : >"$STUB_LOG"
    run_remote remote_run dev1 203.0.113.7 "$step" '{}'
    [ "$status" -eq 0 ]
    tail -n 1 "$STUB_LOG" | grep -F "bash /opt/devnode/remote/$step.sh " | grep -F "args-$step.json" >/dev/null
  done
}

@test "remote_run appends --dry-run only when asked" {
  run_remote remote_run dev1 203.0.113.7 build '{}'
  [ "$status" -eq 0 ]
  run ! grep -F -e '--dry-run' "$STUB_LOG"
  run_remote remote_run dev1 203.0.113.7 build '{}' --dry-run
  [ "$status" -eq 0 ]
  tail -n 1 "$STUB_LOG" | grep -qF -e '--dry-run'
}

@test "remote_run rejects a step that is not clone, build, or deploy" {
  run --separate-stderr bash -c \
    '. "$1/lib/log.sh"; . "$1/lib/validate.sh"; . "$1/lib/env.sh"; . "$1/lib/remote.sh"; DEVNODE_OUTPUT=json remote_run dev1 203.0.113.7 x "{}"' \
    _ "$DEVNODE_ROOT" </dev/null
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.code)" = "internal" ]
  [ ! -s "$STUB_LOG" ]
}

@test "remote_run returns the status of the script" {
  STUB_SSH_FAIL=BUILD STUB_SSH_STATUS=3 run_remote remote_run dev1 203.0.113.7 build '{}'
  [ "$status" -eq 3 ]
}

@test "remote_run keeps the script output on stdout" {
  STUB_SSH_CLONE='{"action":"clone"}' run_remote remote_run dev1 203.0.113.7 clone '{}' --dry-run
  [ "$status" -eq 0 ]
  [ "$output" = '{"action":"clone"}' ]
}

@test "remote_head prints the commit from the VM" {
  STUB_SSH_HEAD=abc123 run_remote remote_head dev1 203.0.113.7
  [ "$status" -eq 0 ]
  [ "$output" = "abc123" ]
  [ "$(tail -n 5 "$STUB_LOG")" = "git
-C
/var/lib/devnode/src
rev-parse
HEAD" ]
}

@test "remote_head returns the status of ssh" {
  STUB_SSH_FAIL=HEAD run_remote remote_head dev1 203.0.113.7
  [ "$status" -eq 1 ]
}
