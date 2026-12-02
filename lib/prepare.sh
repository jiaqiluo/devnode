# shellcheck shell=bash

# Resource types that hold the VM and the DNS name. A plan that deletes one of them is refused.
DEVNODE_GUARDED_TYPES="digitalocean_droplet digitalocean_record"

# Usage: prepare_check <name> <provider> <size> <region>
# Run terraform plan and print {"step", "terraform", "ip"} on stdout.
# Leave the plan file at <dir>/tfplan for prepare_run.
prepare_check() {
  local name="$1" provider="$2" size="$3" region="$4" dir exists=false
  local show_json replaced counts ip="" status="done" reason="VM is ready" vm_id

  dir="$(env_dir "$name")" || return 1
  ! env_exists "$name" || exists=true
  # This code runs in a command substitution, where set -e is off.
  env_init "$name" || die apply_failed "cannot create the environment directory $dir."
  ssh_key_ensure "$name" || die apply_failed "cannot create the SSH key pair in $dir/ssh."
  tf_export_infra_vars "$name" "$provider" "$size" "$region" ||
    die apply_failed "cannot read the SSH public key in $dir/ssh."
  if ! framed "terraform plan" tf "$name" "$provider" plan "-out=$dir/tfplan"; then
    rm -f "$dir/tfplan"
    die terraform_failed "terraform plan failed. Fix the error above and run 'devnode prepare' again."
  fi

  if ! show_json="$(tf "$name" "$provider" show -json "$dir/tfplan")"; then
    rm -f "$dir/tfplan"
    die terraform_failed "terraform show failed. Fix the error above and run 'devnode prepare' again."
  fi
  if [ "$exists" = true ]; then
    if ! replaced="$(jq -r --arg types "$DEVNODE_GUARDED_TYPES" '
      [.resource_changes[]?
       | select(any(.change.actions[]; . == "delete") and (.type | IN($types | split(" ")[])))
       | .address] | join(", ")' <<<"$show_json" 2>/dev/null)"; then
      rm -f "$dir/tfplan"
      die terraform_failed "cannot read the terraform plan."
    fi
    if [ -n "$replaced" ]; then
      rm -f "$dir/tfplan"
      die infra_replace "the plan would destroy the VM or the DNS record ($replaced). Run 'devnode destroy' first, or restore the changed setting or key."
    fi
  fi
  if ! counts="$(jq -c '
    [.resource_changes[]?.change.actions] as $a
    | {add: ($a | map(select(any(.[]; . == "create"))) | length),
       change: ($a | map(select(any(.[]; . == "update"))) | length),
       destroy: ($a | map(select(any(.[]; . == "delete"))) | length)}' <<<"$show_json" 2>/dev/null)"; then
    rm -f "$dir/tfplan"
    die terraform_failed "cannot read the terraform plan."
  fi

  if [ "$exists" = false ]; then
    status=needed
    reason="create VM ($provider, $region, $size) and DNS record under $DEVNODE_DOMAIN, install the tools, start the registry"
  else
    ip="$(tf "$name" "$provider" output -raw ip 2>/dev/null)" || ip=""
    if jq -e '.add + .change + .destroy > 0' <<<"$counts" >/dev/null; then
      status=needed
      reason="apply the Terraform changes and install the tools"
    elif ! vm_id="$(env_vm_id "$name")" || ! record_get "$name" prepare "$vm_id" >/dev/null; then
      status=needed
      reason="prepare did not finish for this VM, run it again"
    fi
  fi

  jq -cn --argjson step "$(step_json prepare "$status" "$reason")" --argjson terraform "$counts" --arg ip "$ip" \
    '{step: $step, terraform: $terraform, ip: $ip}'
}

# Usage: prepare_upload <name> <ip>
prepare_upload() {
  remote_upload_scripts "$1" "$2" >&2 ||
    die apply_failed "cannot upload the scripts to the VM. Run 'devnode prepare' again."
}

# Usage: prepare_run <name> <provider>
# Apply the plan file of prepare_check, upload the scripts, and write the record.
prepare_run() {
  local name="$1" provider="$2" dir vm_id ip
  dir="$(env_dir "$name")" || return 1

  if ! framed "terraform apply" tf "$name" "$provider" apply "$dir/tfplan"; then
    rm -f "$dir/tfplan"
    die apply_failed "prepare failed. Fix the error above and run 'devnode prepare' again."
  fi
  rm -f "$dir/tfplan"
  vm_id="$(env_vm_id "$name")" ||
    die terraform_failed "cannot read the VM id from the terraform state."
  ip="$(env_output "$name" "$provider" ip)"
  prepare_upload "$name" "$ip"
  record_write "$name" prepare "$vm_id"
}

# Usage: cmd_prepare [--name N] [--provider P] [--size S] [--region R] [--dry-run] [--yes]
cmd_prepare() {
  local name=default provider="" size="" region="" dry_run=0 yes=0 flag dir
  local exists=false check status ip steps extras dockerhub=true

  while [ $# -gt 0 ]; do
    case "$1" in
      --yes)
        yes=1
        shift
        ;;
      --dry-run)
        dry_run=1
        shift
        ;;
      --name | --provider | --size | --region)
        [ $# -ge 2 ] || die missing_value "$1 needs a value"
        flag="${1#--}"
        printf -v "$flag" '%s' "$2"
        shift 2
        ;;
      *) die unknown_flag "unknown flag $(printf '%q' "$1") for prepare" ;;
    esac
  done

  validate_name "$name"
  dir="$(env_dir "$name")"
  provider="${provider:-$(config_get "$name" provider)}"
  provider="${provider:-$DEVNODE_DEFAULT_PROVIDER}"
  size="${size:-$(config_get "$name" size)}"
  size="${size:-$DEVNODE_DEFAULT_SIZE}"
  region="${region:-$(config_get "$name" region)}"
  region="${region:-$DEVNODE_DEFAULT_REGION}"
  validate_provider "$provider"
  validate_size "$size"
  validate_region "$region"
  tf_require_env "$provider"

  if env_exists "$name"; then
    exists=true
    check_fixed_setting "$name" provider "$provider"
    check_fixed_setting "$name" size "$size"
    check_fixed_setting "$name" region "$region"
    check_fixed_setting "$name" domain "$DEVNODE_DOMAIN"
  fi

  if [ "$dry_run" -eq 0 ]; then
    lock_environment "$name"
    # command_exit removes the plan file on every exit.
    # shellcheck disable=SC2034
    DEVNODE_APPLY_DIR="$dir"
  fi
  check="$(prepare_check "$name" "$provider" "$size" "$region")"
  status="$(jq -r .step.status <<<"$check")"
  ip="$(jq -r .ip <<<"$check")"
  steps="$(jq -c '[.step]' <<<"$check")"
  [ -z "$(dockerhub_missing)" ] || dockerhub=false
  extras="$(jq -c --argjson dockerhub "$dockerhub" '{dockerhub: $dockerhub, terraform: .terraform}' <<<"$check")"

  preview_emit "$name" "$exists" "$ip" "$steps" '[]' "$extras" "$dry_run"

  if [ "$dry_run" -eq 1 ]; then
    rm -f "$dir/tfplan"
    return 0
  fi

  if [ "$status" = "done" ]; then
    rm -f "$dir/tfplan"
    prepare_upload "$name" "$ip"
    result_print "$name" '[]' '["prepare"]'
    return 0
  fi

  [ "$yes" -eq 1 ] || confirm_or_die "Prepare environment '$name'?"
  config_set "$name" provider "$provider"
  config_set "$name" size "$size"
  config_set "$name" region "$region"
  config_set "$name" domain "$DEVNODE_DOMAIN"
  prepare_run "$name" "$provider"
  result_print "$name" '["prepare"]' '[]'
}
