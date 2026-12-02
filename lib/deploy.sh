# shellcheck shell=bash

# Usage: deploy_check <name> <ip> <vm_id>
# Print {"step", "args": {"image_tag", "chart_version", "registry_host"}} on stdout.
# The code runs in a command substitution, where set -e is off. Each failure exits at once.
deploy_check() {
  local name="$1" ip="$2" vm_id="$3"
  local built tag commit chart registry_host args answer action status=needed reason

  built="$(step_require_build "$name" "$vm_id")" || exit 1
  tag="$(jq -r '.version | strings' <<<"$built" 2>/dev/null)" || tag=""
  commit="$(jq -r '.commit | strings' <<<"$built" 2>/dev/null)" || commit=""
  if [ -z "$tag" ] || [ -z "$commit" ]; then
    die corrupt_state "cannot read version and commit from $(record_file "$name" build): delete the file and run 'devnode build' again"
  fi
  tag="$(version_image_tag "$tag")" || exit 1
  chart="$(version_chart "$tag")" || exit 1
  registry_host="$(env_output "$name" "$(env_provider "$name")" registry_host)" || exit 1
  args="$(jq -cn --arg image_tag "$tag" --arg chart_version "$chart" --arg registry_host "$registry_host" \
    '{image_tag: $image_tag, chart_version: $chart_version, registry_host: $registry_host}')" || exit 1

  remote_upload_scripts "$name" "$ip" >&2 ||
    die step_failed "cannot upload the scripts to the VM. Run 'devnode deploy' again."
  answer="$(remote_run "$name" "$ip" deploy "$args" --dry-run)" ||
    die step_failed "cannot check Rancher on the VM. Fix the error above and run 'devnode deploy' again."
  action="$(jq -r '.action | strings' <<<"$answer" 2>/dev/null)" || action=""
  case "$action" in
    deploy | upgrade) ;;
    *) die step_failed "the deploy check on the VM gave no valid answer. Fix the error above and run 'devnode deploy' again." ;;
  esac

  if record_get "$name" deploy "$vm_id" |
    jq -e --arg version "$tag" --arg commit "$commit" '.version == $version and .commit == $commit' >/dev/null; then
    status="done"
    reason="Rancher $tag is already deployed at ${commit:0:7}"
  elif [ "$action" = deploy ]; then
    reason="install Rancher $tag in k3d"
  else
    reason="upgrade Rancher to $tag"
  fi

  jq -cn --argjson step "$(step_json deploy "$status" "$reason")" --argjson args "$args" \
    '{step: $step, args: $args}'
}

# Usage: deploy_run <name> <ip> <vm_id> <args_json>
# Run deploy.sh, then write the record. A failure leaves the record unchanged.
deploy_run() {
  local name="$1" ip="$2" vm_id="$3" built
  built="$(step_require_build "$name" "$vm_id")"
  framed "deploy on VM" remote_run "$name" "$ip" deploy "$4" ||
    die step_failed "deploy failed. Fix the error above and run 'devnode deploy' again."
  record_write "$name" deploy "$vm_id" \
    version "$(jq -r .version <<<"$built")" commit "$(jq -r .commit <<<"$built")"
}

# Usage: cmd_deploy [--name N] [--dry-run] [--yes]
cmd_deploy() {
  local name=default dry_run=0 yes=0
  local vm_id provider ip check status steps args extras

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
      *) die unknown_flag "unknown flag $(printf '%q' "$1") for deploy" ;;
    esac
  done

  validate_name "$name"
  vm_id="$(step_require_vm "$name")"
  provider="$(env_provider "$name")"
  ip="$(env_output "$name" "$provider" ip)"

  [ "$dry_run" -eq 1 ] || lock_environment "$name"
  check="$(deploy_check "$name" "$ip" "$vm_id")"
  status="$(jq -r .step.status <<<"$check")"
  steps="$(jq -c '[.step]' <<<"$check")"
  args="$(jq -c .args <<<"$check")"
  extras='{"dockerhub":false,"terraform":null}'

  preview_emit "$name" true "$ip" "$steps" '[]' "$extras" "$dry_run"
  [ "$dry_run" -eq 0 ] || return 0

  if [ "$status" = "done" ]; then
    result_print "$name" '[]' '["deploy"]'
    return 0
  fi

  [ "$yes" -eq 1 ] || confirm_or_die "Deploy $(jq -r .image_tag <<<"$args")?"
  deploy_run "$name" "$ip" "$vm_id" "$args"
  result_print "$name" '["deploy"]' '[]'
}
