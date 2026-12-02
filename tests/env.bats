load helpers

setup() {
  setup_env
}

# Run one command in its own shell, so that die does not end the test.
run_env() {
  run bash -c \
    '. "$1/lib/log.sh"; . "$1/lib/validate.sh"; . "$1/lib/env.sh"; shift; "$@"' \
    _ "$BATS_TEST_DIRNAME/.." "$@"
}

@test "env_dir prints the path and creates nothing" {
  run_env env_dir dev1
  [ "$status" -eq 0 ]
  [ "$output" = "$DEVNODE_HOME/dev1" ]
  [ ! -e "$DEVNODE_HOME/dev1" ]
}

@test "env_dir uses HOME/.devnode when DEVNODE_HOME is unset" {
  unset DEVNODE_HOME
  HOME=/h run_env env_dir dev1
  [ "$output" = "/h/.devnode/dev1" ]
}

@test "env_dir rejects a relative DEVNODE_HOME" {
  DEVNODE_HOME=rel/home run_env env_dir dev1
  [ "$status" -eq 1 ]
  [[ "$output" == *"DEVNODE_HOME must be an absolute path"* ]] || false
  unset DEVNODE_HOME
  HOME=rel run_env env_dir dev1
  [ "$status" -eq 1 ]
}

@test "env_dir rejects an invalid name" {
  run_env env_dir ../x
  [ "$status" -eq 1 ]
  [[ "$output" == *"invalid name"* ]]
}

@test "env_init creates the directory with mode 700" {
  run_env env_init dev1
  [ "$status" -eq 0 ]
  [ -d "$DEVNODE_HOME/dev1" ]
  [ "$(stat -f %Lp "$DEVNODE_HOME/dev1" 2>/dev/null || stat -c %a "$DEVNODE_HOME/dev1")" = 700 ]
}

@test "config_set then config_get round trip" {
  run_env env_init dev1
  run_env config_set dev1 size s-4vcpu-8gb
  [ "$status" -eq 0 ]
  run_env config_get dev1 size
  [ "$output" = "s-4vcpu-8gb" ]
}

@test "config_set replaces an existing key and keeps the others" {
  run_env env_init dev1
  run_env config_set dev1 size a
  run_env config_set dev1 region b
  run_env config_set dev1 size c
  run_env config_get dev1 size
  [ "$output" = "c" ]
  run_env config_get dev1 region
  [ "$output" = "b" ]
  [ "$(wc -l <"$DEVNODE_HOME/dev1/config" | tr -d ' ')" = 2 ]
}

@test "config_get prints an empty string for an unknown key and a missing file" {
  run_env config_get dev1 size
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_env env_init dev1
  run_env config_set dev1 size a
  run_env config_get dev1 region
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "config_get does not match a key prefix" {
  run_env env_init dev1
  run_env config_set dev1 size_extra x
  run_env config_get dev1 size
  [ -z "$output" ]
}

@test "a hostile value round trips unchanged and does not run" {
  local value='$(touch '"$BATS_TEST_TMPDIR"'/pwned) "q" '\''s'\'' `id` a=b \n'
  run_env env_init dev1
  run_env config_set dev1 repo "$value"
  [ "$status" -eq 0 ]
  run_env config_get dev1 repo
  [ "$output" = "$value" ]
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
}

@test "config_get does not source the file" {
  run_env env_init dev1
  printf 'size=$(touch %s/pwned)\n' "$BATS_TEST_TMPDIR" >"$DEVNODE_HOME/dev1/config"
  run_env config_get dev1 size
  [ "$output" = "\$(touch $BATS_TEST_TMPDIR/pwned)" ]
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
}

@test "config_set rejects a newline in the value" {
  run_env env_init dev1
  run_env config_set dev1 size $'a\nregion=evil'
  [ "$status" -eq 1 ]
  [[ "$output" == *"newline"* ]] || false
  run_env config_get dev1 region
  [ -z "$output" ]
}

@test "config keys outside [a-z_] are rejected" {
  run_env env_init dev1
  local key
  for key in "" "Size" "a-b" "a1" 'a=b' 'a.*' '../x'; do
    run_env config_set dev1 "$key" v
    [ "$status" -eq 1 ]
    [[ "$output" == *"invalid config key"* ]] || false
    run_env config_get dev1 "$key"
    [ "$status" -eq 1 ]
    [[ "$output" == *"invalid config key"* ]] || false
  done
}

@test "check_fixed_setting passes without a saved value" {
  run_env check_fixed_setting dev1 size s-4vcpu-8gb
  [ "$status" -eq 0 ]
  run_env env_init dev1
  run_env check_fixed_setting dev1 size s-4vcpu-8gb
  [ "$status" -eq 0 ]
}

@test "check_fixed_setting passes for an equal value and ignores other settings" {
  run_env env_init dev1
  run_env config_set dev1 size s-4vcpu-8gb
  run_env check_fixed_setting dev1 size s-4vcpu-8gb
  [ "$status" -eq 0 ]
  run_env check_fixed_setting dev1 region nyc1
  [ "$status" -eq 0 ]
}

@test "check_fixed_setting fails for a changed value and names it" {
  run_env env_init dev1
  run_env config_set dev1 size s-4vcpu-8gb
  run_env check_fixed_setting dev1 size s-8vcpu-16gb
  [ "$status" -eq 1 ]
  [ "$output" = "devnode: size is fixed for environment 'dev1' (saved 's-4vcpu-8gb', got 's-8vcpu-16gb'). Run 'devnode destroy' or use a new --name." ]
}

@test "check_fixed_setting uses the JSON error form with --output json" {
  run_env env_init dev1
  run_env config_set dev1 size a
  DEVNODE_OUTPUT=json run_env check_fixed_setting dev1 size b
  [ "$status" -eq 1 ]
  [ "$(jq -r .error.code <<<"$output")" = setting_fixed ]
}

@test "ssh_key_ensure creates a key with mode 600 and keeps it on the second call" {
  run_env env_init dev1
  run_env ssh_key_ensure dev1
  [ "$status" -eq 0 ]
  local key="$DEVNODE_HOME/dev1/ssh/id_ed25519"
  [ -f "$key" ] && [ -f "$key.pub" ]
  [ "$(stat -f %Lp "$key" 2>/dev/null || stat -c %a "$key")" = 600 ]
  grep -q '^ssh-ed25519 ' "$key.pub"
  local before
  before="$(cat "$key.pub")"
  run_env ssh_key_ensure dev1
  [ "$status" -eq 0 ]
  [ "$(cat "$key.pub")" = "$before" ]
  # The private key matches the public key.
  [ "$(ssh-keygen -y -f "$key" | cut -d' ' -f1,2)" = "$(cut -d' ' -f1,2 "$key.pub")" ]
}

@test "env_exists is true only for a state with a resource" {
  run_env env_exists dev1
  [ "$status" -eq 1 ]
  run_env env_init dev1
  run_env env_exists dev1
  [ "$status" -eq 1 ]
  echo '{"version":4,"resources":[]}' >"$DEVNODE_HOME/dev1/terraform.tfstate"
  run_env env_exists dev1
  [ "$status" -eq 1 ]
  echo 'not json' >"$DEVNODE_HOME/dev1/terraform.tfstate"
  run_env env_exists dev1
  [ "$status" -eq 1 ]
  echo '{"version":4,"resources":[{"type":"t","name":"n"}]}' >"$DEVNODE_HOME/dev1/terraform.tfstate"
  run_env env_exists dev1
  [ "$status" -eq 0 ]
}

@test "env_vm_id prints the vm_id from the state" {
  make_vm dev1 vm-9
  run_env env_vm_id dev1
  [ "$status" -eq 0 ]
  [ "$output" = "vm-9" ]
}

@test "env_vm_id prints a number as text" {
  make_vm dev1
  jq '.outputs.vm_id.value = 123' "$DEVNODE_HOME/dev1/terraform.tfstate" >"$BATS_TEST_TMPDIR/s"
  mv "$BATS_TEST_TMPDIR/s" "$DEVNODE_HOME/dev1/terraform.tfstate"
  run_env env_vm_id dev1
  [ "$status" -eq 0 ]
  [ "$output" = "123" ]
}

@test "env_vm_id returns 1 and prints nothing without a vm_id" {
  make_vm dev1
  jq 'del(.outputs.vm_id)' "$DEVNODE_HOME/dev1/terraform.tfstate" >"$BATS_TEST_TMPDIR/s"
  mv "$BATS_TEST_TMPDIR/s" "$DEVNODE_HOME/dev1/terraform.tfstate"
  run_env env_vm_id dev1
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "env_vm_id returns 1 and prints nothing without a state" {
  run_env env_vm_id dev1
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}
