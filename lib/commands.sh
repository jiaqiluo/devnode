# shellcheck shell=bash

# Usage: confirm_or_die <question>
# Read the answer from the terminal. Without a terminal, the caller must pass --yes.
confirm_or_die() {
  local answer=""
  [ -t 0 ] || die confirmation_required "confirmation is needed and there is no terminal. Pass --yes."
  printf '%s [y/N] ' "$1" >&2
  read -r answer </dev/tty || true
  case "$answer" in
    y | Y | yes | YES) ;;
    *) die cancelled "cancelled by the user" ;;
  esac
}

# Runs on every exit of a command that holds the lock.
# A stop during terraform apply leaves a plan that is partly used. Remove it.
command_exit() {
  local rc=$?
  lock_release "$DEVNODE_LOCK_DIR"
  [ -z "${DEVNODE_APPLY_DIR:-}" ] || rm -f "$DEVNODE_APPLY_DIR/tfplan"
  elapsed_footer "$rc"
}

# Usage: lock_environment <name>
# Call this in the main shell. lock_acquire stores the PID of the calling shell.
lock_environment() {
  local lockdir
  env_init "$1"
  lockdir="$(env_dir "$1")/.lock"
  # In JSON mode, stderr holds the JSON error only. Hide the text line of lock_acquire.
  if [ "$DEVNODE_OUTPUT" = json ]; then
    lock_acquire "$lockdir" 2>/dev/null ||
      die locked "another devnode run holds the lock for environment '$1'"
  else
    lock_acquire "$lockdir" ||
      die locked "another devnode run holds the lock for environment '$1'"
  fi
  DEVNODE_LOCK_DIR="$lockdir"
  trap command_exit EXIT
  trap 'exit 1' INT TERM HUP
}

# Usage: require_environment <name>
require_environment() {
  env_exists "$1" ||
    die no_environment "environment '$1' has no VM. Run 'devnode prepare' first."
}

# Usage: env_provider <name>
env_provider() {
  local provider
  provider="$(config_get "$1" provider)"
  echo "${provider:-$DEVNODE_DEFAULT_PROVIDER}"
}

# Usage: env_output <name> <provider> <output name>
env_output() {
  tf "$1" "$2" output -json "$3" | jq -r . ||
    die terraform_failed "cannot read the terraform output '$3'."
}

# Usage: cmd_apply [--name N] [--provider P] [--size S] [--region R] [--repo U] [--branch B] --version V [--dry-run] [--yes]
# Run prepare, clone, build, and deploy in order. A step that is needed makes every later step needed.
# The later steps then skip the checks that need the VM.
cmd_apply() {
  local name=default repo="" branch="" version="" provider="" size="" region="" dry_run=0 yes=0 flag dir
  local exists=false chained=0 vm_id="" ip="" tag check line dockerhub=true
  local prepare_out prepare_status clone_step build_step deploy_step steps extras
  local warnings='[]' args registry_host chart commit
  local ran=() skipped=() ran_json skipped_json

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
      --name | --repo | --branch | --version | --provider | --size | --region)
        [ $# -ge 2 ] || die missing_value "$1 needs a value"
        flag="${1#--}"
        printf -v "$flag" '%s' "$2"
        shift 2
        ;;
      *) die unknown_flag "unknown flag $(printf '%q' "$1") for apply" ;;
    esac
  done

  validate_name "$name"
  dir="$(env_dir "$name")"
  [ -n "$version" ] || die missing_value "--version is required"
  validate_version "$version"
  repo="${repo:-$(config_get "$name" repo)}"
  [ -n "$repo" ] || die missing_value "--repo is required"
  branch="${branch:-$(config_get "$name" branch)}"
  [ -n "$branch" ] || die missing_value "--branch is required"
  provider="${provider:-$(config_get "$name" provider)}"
  provider="${provider:-$DEVNODE_DEFAULT_PROVIDER}"
  size="${size:-$(config_get "$name" size)}"
  size="${size:-$DEVNODE_DEFAULT_SIZE}"
  region="${region:-$(config_get "$name" region)}"
  region="${region:-$DEVNODE_DEFAULT_REGION}"
  validate_repo "$repo"
  validate_branch "$branch"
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

  # This check must fail before Terraform runs. A chained clone step has no other check.
  resolve_commit "$repo" "$branch" >/dev/null
  tag="$(version_image_tag "$version")"

  prepare_out="$(prepare_check "$name" "$provider" "$size" "$region")"
  prepare_status="$(jq -r .step.status <<<"$prepare_out")"
  if [ "$prepare_status" = needed ]; then
    chained=1
    ip="$(jq -r .ip <<<"$prepare_out")"
  else
    rm -f "$dir/tfplan"
    vm_id="$(step_require_vm "$name")"
    ip="$(env_output "$name" "$provider" ip)"
  fi

  if [ "$chained" -eq 1 ]; then
    clone_step="$(step_json clone needed "clone $repo@$branch into $DEVNODE_SOURCE_DIR on the VM")"
  else
    check="$(clone_check "$name" "$ip" "$vm_id" "$repo" "$branch" 0)"
    clone_step="$(jq -c .step <<<"$check")"
    [ "$(jq -r .status <<<"$clone_step")" != needed ] || chained=1
  fi
  if [ "$chained" -eq 1 ]; then
    build_step="$(step_json build needed "build $tag from the clone")"
  else
    check="$(build_check "$name" "$ip" "$vm_id" "$version")"
    build_step="$(jq -c .step <<<"$check")"
    warnings="$(jq -c .warnings <<<"$check")"
    [ "$(jq -r .status <<<"$build_step")" != needed ] || chained=1
  fi
  if [ "$chained" -eq 1 ]; then
    if [ "$exists" = true ]; then
      deploy_step="$(step_json deploy needed "upgrade Rancher to $tag")"
    else
      deploy_step="$(step_json deploy needed "install Rancher $tag in k3d")"
    fi
  else
    check="$(deploy_check "$name" "$ip" "$vm_id")"
    deploy_step="$(jq -c .step <<<"$check")"
  fi

  steps="$(jq -cn --argjson prepare "$(jq -c .step <<<"$prepare_out")" --argjson clone "$clone_step" \
    --argjson build "$build_step" --argjson deploy "$deploy_step" '[$prepare, $clone, $build, $deploy]')"
  [ -z "$(dockerhub_missing)" ] || dockerhub=false
  extras="$(jq -c --argjson dockerhub "$dockerhub" '{dockerhub: $dockerhub, terraform: .terraform}' <<<"$prepare_out")"
  preview_emit "$name" "$exists" "$ip" "$steps" "$warnings" "$extras" "$dry_run"

  if [ "$dry_run" -eq 1 ]; then
    rm -f "$dir/tfplan"
    return 0
  fi

  if jq -e 'all(.[]; .status == "done")' <<<"$steps" >/dev/null; then
    clone_record "$name" "$ip" "$vm_id"
    result_print "$name" '[]' '[]'
    return 0
  fi

  [ "$yes" -eq 1 ] || confirm_or_die "Run these steps?"

  if [ "$prepare_status" = needed ]; then
    config_set "$name" provider "$provider"
    config_set "$name" size "$size"
    config_set "$name" region "$region"
    config_set "$name" domain "$DEVNODE_DOMAIN"
    prepare_run "$name" "$provider"
    vm_id="$(step_require_vm "$name")"
    ip="$(env_output "$name" "$provider" ip)"
    ran+=(prepare)
  else
    skipped+=(prepare)
  fi

  # The VM or an earlier record can be new now, so each step checks again.
  check="$(clone_check "$name" "$ip" "$vm_id" "$repo" "$branch" 0)"
  if [ "$(jq -r .step.status <<<"$check")" = needed ]; then
    clone_run "$name" "$ip" "$vm_id" "$(jq -c .args <<<"$check")"
    ran+=(clone)
  else
    clone_record "$name" "$ip" "$vm_id"
    skipped+=(clone)
  fi

  check="$(build_check "$name" "$ip" "$vm_id" "$version")"
  if [ "$(jq -r .step.status <<<"$check")" = needed ]; then
    registry_host="$(jq -r .registry_host <<<"$check")"
    chart="$(jq -r .chart_version <<<"$check")"
    commit="$(jq -r .commit <<<"$check")"
    build_run "$name" "$ip" "$vm_id" "$registry_host" "$tag" "$chart" "$commit"
    ran+=(build)
  else
    # The preview showed the warnings of a build check that ran before. Show only new ones.
    if [ "$(jq -c .warnings <<<"$check")" != "$warnings" ]; then
      while IFS= read -r line; do
        warn "$line"
      done < <(jq -r '.warnings[]' <<<"$check")
    fi
    skipped+=(build)
  fi

  check="$(deploy_check "$name" "$ip" "$vm_id")"
  if [ "$(jq -r .step.status <<<"$check")" = needed ]; then
    args="$(jq -c .args <<<"$check")"
    deploy_run "$name" "$ip" "$vm_id" "$args"
    ran+=(deploy)
  else
    skipped+=(deploy)
  fi

  ran_json="$(jq -cn '$ARGS.positional' --args ${ran[@]+"${ran[@]}"})"
  skipped_json="$(jq -cn '$ARGS.positional' --args ${skipped[@]+"${skipped[@]}"})"
  result_print "$name" "$ran_json" "$skipped_json"
}

# Usage: cmd_destroy [--name N] [--dry-run] [--yes]
cmd_destroy() {
  local name=default dry_run=0 yes=0 dir provider state ip lines count steps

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
      --name)
        [ $# -ge 2 ] || die missing_value "$1 needs a value"
        name="$2"
        shift 2
        ;;
      *) die unknown_flag "unknown flag $(printf '%q' "$1") for destroy" ;;
    esac
  done

  validate_name "$name"
  # A failed prepare leaves resources and no prepare record. destroy must still clean up.
  require_environment "$name"
  dir="$(env_dir "$name")"

  if [ "$dry_run" -eq 1 ]; then
    state="$dir/terraform.tfstate"
    ip="$(jq -r '(.outputs.ip.value // "") | tostring' "$state")"
    lines="$(jq -c '[.resources[] | "\(.type).\(.name)"]' "$state")"
    count="$(jq -r length <<<"$lines")"
    steps="$(step_json destroy needed "delete the VM, the DNS record, and the SSH key ($count resources)" \
      "$(jq -cn --argjson lines "$lines" '{lines: $lines}')" | jq -sc .)"
    preview_emit "$name" true "$ip" "$steps" '[]' '{"dockerhub": false, "terraform": null}' 1
    return 0
  fi

  provider="$(env_provider "$name")"
  tf_require_env "$provider"
  lock_environment "$name"
  [ "$yes" -eq 1 ] || confirm_or_die "Destroy environment '$name' and its VM?"

  # Destroy ignores the key, but the variables must pass validation.
  ssh_key_ensure "$name"
  tf_export_infra_vars "$name" "$provider"
  framed "terraform destroy" tf "$name" "$provider" destroy -auto-approve ||
    die terraform_failed "terraform destroy failed. The environment stays. Fix the error above and run destroy again."
  rm -rf "${dir:?}"
  if [ "$DEVNODE_OUTPUT" = json ]; then
    jq -n --arg environment "$name" '{environment: $environment, destroyed: true}'
  else
    echo "Environment '$name' destroyed."
  fi
}

# Usage: cmd_status [--name N]
# Read the local state and the records. Do not call terraform or the cloud.
cmd_status() {
  local name=default

  while [ $# -gt 0 ]; do
    case "$1" in
      --name)
        [ $# -ge 2 ] || die missing_value "$1 needs a value"
        name="$2"
        shift 2
        ;;
      *) die unknown_flag "unknown flag $(printf '%q' "$1") for status" ;;
    esac
  done

  validate_name "$name"
  require_environment "$name"

  if [ "$DEVNODE_OUTPUT" = json ]; then
    env_summary "$name" | jq '. + {exists: true}'
    return 0
  fi
  env_summary "$name" | jq -r '
    def at: if .version == "" then "nothing" else "\(.version) at \(.commit[0:7])" end;
    "Environment: \(.environment)",
    "VM:          \(.ip)",
    "Registry:    \(.registry_host)",
    "Source:      \(.source_dir)",
    "Clone:       \(if .clone.commit == "" then "none" else .clone.commit[0:7] end)",
    "Built:       \(.built | at)",
    "Deployed:    \(.deployed | at)",
    "Rancher:     \(.rancher_url)"'
}

# Usage: cmd_list
# Read the local state and the records. Do not call terraform or the cloud.
cmd_list() {
  local home dir name entries="" rows

  [ $# -eq 0 ] || die unknown_flag "unknown flag $(printf '%q' "$1") for list"
  home="$(env_home)" || return 1
  for dir in "$home"/*/; do
    [ -d "$dir" ] || continue
    name="$(basename "$dir")"
    (validate_name "$name") >/dev/null 2>&1 || continue
    env_exists "$name" || continue
    entries="$entries$(env_summary "$name")"$'\n'
  done
  rows="$(printf '%s' "$entries" | jq -sc 'sort_by(.environment)')"

  if [ "$DEVNODE_OUTPUT" = json ]; then
    jq --argjson rows "$rows" -n '{environments: $rows}'
    return 0
  fi
  if [ "$rows" = '[]' ]; then
    echo "No environments."
    return 0
  fi
  jq -r '.[] | "\(.environment)  \(.ip)  clone \(.clone.commit[0:7] | if . == "" then "none" else . end)"
    + "  built \(.built.version | if . == "" then "none" else . end)"
    + "  deployed \(.deployed.version | if . == "" then "none" else . end)"' <<<"$rows"
}

# Usage: cmd_ssh [--name N] [-- command...]
cmd_ssh() {
  local name=default provider ip

  while [ $# -gt 0 ]; do
    case "$1" in
      --name)
        [ $# -ge 2 ] || die missing_value "$1 needs a value"
        name="$2"
        shift 2
        ;;
      --)
        shift
        break
        ;;
      *) die unknown_flag "unknown flag $(printf '%q' "$1") for ssh" ;;
    esac
  done

  validate_name "$name"
  require_environment "$name"
  provider="$(env_provider "$name")"
  ip="$(env_output "$name" "$provider" ip)"
  remote_ssh "$name" "$ip" "$@"
}
