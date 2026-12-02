load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  export STUB_LOG="$BATS_TEST_TMPDIR/terraform.log"
  : >"$STUB_LOG"
  DEVNODE_ROOT="$BATS_TEST_DIRNAME/.."
  . "$DEVNODE_ROOT/lib/log.sh"
  . "$DEVNODE_ROOT/lib/validate.sh"
  . "$DEVNODE_ROOT/lib/env.sh"
  . "$DEVNODE_ROOT/lib/tf.sh"
  MAIN_TF="$DEVNODE_ROOT/infra/digitalocean/main.tf"
  mkdir -p "$DEVNODE_HOME/default"
  STATE="$DEVNODE_HOME/default/terraform.tfstate"
}

# Record an init for the current state path, so that tf does not run init again.
mark_initialized() {
  printf '%s' "$STATE" >"$DEVNODE_HOME/default/.terraform-init-ok"
}

# Print the subcommands of the terraform calls in the stub log.
logged_subcommands() {
  grep '^terraform ' "$STUB_LOG" | sed -E 's/^terraform (-chdir=[^ ]+ )?//; s/ .*//' | tr '\n' ' '
}

@test "plan, apply, destroy, and init pass -input=false" {
  mark_initialized
  for sub in plan apply destroy init; do
    tf default digitalocean "$sub"
    grep -q -- " $sub -no-color.* -input=false" "$STUB_LOG"
  done
}

@test "output and show do not get -input=false" {
  mark_initialized
  tf default digitalocean output -json ip
  tf default digitalocean show -json
  run ! grep -q -- '-input=false' "$STUB_LOG"
}

@test "no subcommand gets the deprecated -state flag" {
  for sub in plan apply destroy output show init; do
    tf default digitalocean "$sub" ip
  done
  run ! grep -q -- '-state' "$STUB_LOG"
}

@test "init gets -reconfigure and the state path as the local backend path" {
  tf default digitalocean init
  grep -q -- " init -no-color -input=false -reconfigure -backend-config=path=$DEVNODE_HOME/default/terraform.tfstate" "$STUB_LOG"
}

@test "init runs once before the first subcommand and the marker holds the state path" {
  for sub in plan output show apply destroy; do
    rm -f "$DEVNODE_HOME/default/.terraform-init-ok"
    : >"$STUB_LOG"
    tf default digitalocean "$sub" ip
    [ "$(logged_subcommands)" = "init $sub " ]
    [ "$(cat "$DEVNODE_HOME/default/.terraform-init-ok")" = "$STATE" ]
  done
  : >"$STUB_LOG"
  tf default digitalocean plan
  [ "$(logged_subcommands)" = "plan " ]
}

@test "an empty marker from an earlier devnode makes init run again" {
  touch "$DEVNODE_HOME/default/.terraform-init-ok"
  tf default digitalocean output ip
  [ "$(logged_subcommands)" = "init output " ]
  [ "$(cat "$DEVNODE_HOME/default/.terraform-init-ok")" = "$STATE" ]
}

@test "a marker with another state path makes init run again" {
  printf '%s' "/old/home/default/terraform.tfstate" >"$DEVNODE_HOME/default/.terraform-init-ok"
  tf default digitalocean plan
  [ "$(logged_subcommands)" = "init plan " ]
  grep -q -- "-backend-config=path=$STATE" "$STUB_LOG"
  [ "$(cat "$DEVNODE_HOME/default/.terraform-init-ok")" = "$STATE" ]
}

@test "a failed init leaves no marker and stops the subcommand" {
  STUB_FAIL_INIT=1 run tf default digitalocean plan
  [ "$status" -eq 1 ]
  [ ! -e "$DEVNODE_HOME/default/.terraform-init-ok" ]
  [ "$(logged_subcommands)" = "init " ]
}

@test "the module uses the local backend, and the path comes from init" {
  grep -q 'backend "local" {}' "$DEVNODE_ROOT/infra/digitalocean/versions.tf"
}

@test "main.tf has no build resource and no replace trigger" {
  run grep -c 'terraform_data" "build"' "$MAIN_TF"
  [ "$output" = 0 ]
  run grep -c 'replace_triggered_by' "$MAIN_TF"
  [ "$output" = 0 ]
}

@test "the bootstrap provisioners join their commands with &&" {
  run grep -c 'inline = \[' "$MAIN_TF"
  [ "$output" = 2 ]
  # Each inline list holds one string, so a failed command stops the script.
  run grep -c '^      "[^"]*",$' "$MAIN_TF"
  [ "$output" = 2 ]
  grep -q 'bash ${local.remote_dir}/bootstrap.sh ${local.args_path}' "$MAIN_TF"
  run grep -c '&& bash .*bootstrap.sh' "$MAIN_TF"
  [ "$output" = 1 ]
  grep -q 'install -d -m 0700 ${local.state_dir} && install -d -m 0755 ${local.remote_dir}' "$MAIN_TF"
}

@test "args_json holds the registry host only" {
  run bash -c "sed -n '/jsonencode({/,/^  })/p' '$MAIN_TF' | wc -l"
  [ "$(echo $output)" = 3 ]
  sed -n '/jsonencode({/,/^  })/p' "$MAIN_TF" | grep -q 'registry_host = local.registry_host'
}

@test "the module variables are the six infra variables" {
  run bash -c "grep -o '^variable \"[a-z_]*\"' '$DEVNODE_ROOT/infra/digitalocean/variables.tf' | cut -d'\"' -f2 | sort | tr '\n' ' '"
  [ "$output" = "domain name region size ssh_private_key_path ssh_public_key " ]
}

@test "outputs.tf has vm_id as the droplet id" {
  sed -n '/^output "vm_id"/,/^}/p' "$DEVNODE_ROOT/infra/digitalocean/outputs.tf" |
    grep -q 'value *= digitalocean_droplet.vm.id'
}

@test "the remote_dir and state_dir locals match remote/lib/config.sh" {
  local remote_dir state_dir
  remote_dir="$(. "$DEVNODE_ROOT/remote/lib/config.sh" && echo "$DEVNODE_REMOTE_DIR")"
  state_dir="$(unset DEVNODE_VAR; . "$DEVNODE_ROOT/remote/lib/config.sh" && echo "$DEVNODE_VAR")"
  grep -q "remote_dir *= \"$remote_dir\"" "$MAIN_TF"
  grep -q "state_dir *= \"$state_dir\"" "$MAIN_TF"
}

# Run tf_export_infra_vars in a shell that prints the exported TF_VAR_* names and values.
export_infra_vars() {
  run bash -c '
    . "$1/lib/log.sh"; . "$1/lib/validate.sh"; . "$1/lib/env.sh"; . "$1/lib/tf.sh"
    shift
    tf_export_infra_vars "$@"
    env | grep "^TF_VAR_" | sort' _ "$DEVNODE_ROOT" "$@"
}

@test "tf_export_infra_vars exports the six values" {
  mkdir -p "$DEVNODE_HOME/default/ssh"
  echo "ssh-ed25519 AAAA key" >"$DEVNODE_HOME/default/ssh/id_ed25519.pub"
  DEVNODE_DOMAIN=example.com export_infra_vars default digitalocean s-2vcpu-4gb nyc3
  [ "$status" -eq 0 ]
  [ "$output" = "TF_VAR_domain=example.com
TF_VAR_name=default
TF_VAR_region=nyc3
TF_VAR_size=s-2vcpu-4gb
TF_VAR_ssh_private_key_path=$DEVNODE_HOME/default/ssh/id_ed25519
TF_VAR_ssh_public_key=ssh-ed25519 AAAA key" ]
}

@test "tf_export_infra_vars takes size and region from the config" {
  mkdir -p "$DEVNODE_HOME/default/ssh"
  echo pub >"$DEVNODE_HOME/default/ssh/id_ed25519.pub"
  printf 'size=s-8vcpu-16gb\nregion=ams3\nrepo=https://example.test/o/r.git\n' >"$DEVNODE_HOME/default/config"
  DEVNODE_DOMAIN=example.com export_infra_vars default digitalocean
  [ "$status" -eq 0 ]
  [[ "$output" == *"TF_VAR_size=s-8vcpu-16gb"* ]] || false
  [[ "$output" == *"TF_VAR_region=ams3"* ]] || false
  [[ "$output" != *"TF_VAR_repo"* ]] || false
}

@test "tf_export_infra_vars sets no size and region without a value" {
  mkdir -p "$DEVNODE_HOME/default/ssh"
  echo pub >"$DEVNODE_HOME/default/ssh/id_ed25519.pub"
  DEVNODE_DOMAIN=example.com export_infra_vars default digitalocean
  [ "$status" -eq 0 ]
  [[ "$output" == *"TF_VAR_name=default"* ]] || false
  [[ "$output" != *"TF_VAR_size"* ]] || false
  [[ "$output" != *"TF_VAR_region"* ]] || false
}
