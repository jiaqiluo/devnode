# shellcheck shell=bash

# Usage: clone_record <name> <ip> <vm_id>
# Write the clone record with the commit that HEAD has on the VM.
clone_record() {
  local head
  head="$(remote_head "$1" "$2")" ||
    die step_failed "cannot read the commit in $DEVNODE_SOURCE_DIR on the VM. Run 'devnode clone' again."
  record_write "$1" clone "$3" commit "$head"
}

# Usage: clone_check <name> <ip> <vm_id> <repo> <branch> <force: 0|1>
# Print {"step", "args", "tip"} on stdout. The args are the JSON for clone.sh.
# The tip comes from the VM when clone.sh read it. Else it comes from the local ls-remote.
# The code runs in a command substitution, where set -e is off. Each failure exits at once.
clone_check() {
  local name="$1" ip="$2" vm_id="$3" repo="$4" branch="$5" force="$6"
  local dir="$DEVNODE_SOURCE_DIR" record recorded="" saved_repo="" saved_branch="" reclone=0
  local local_tip decision action head tip status=needed reason details=null args

  if record="$(record_get "$name" clone "$vm_id")"; then
    recorded="$(jq -r '.commit // ""' <<<"$record")" || exit 1
    saved_repo="$(config_get "$name" repo)" || exit 1
    saved_branch="$(config_get "$name" branch)" || exit 1
    if [ "$force" -eq 1 ]; then
      [ "$saved_repo" = "$repo" ] || reclone=1
    elif { [ -n "$saved_repo" ] && [ "$saved_repo" != "$repo" ]; } ||
      { [ -n "$saved_branch" ] && [ "$saved_branch" != "$branch" ]; }; then
      die setting_fixed "repo and branch are fixed after the first clone (saved $saved_repo@$saved_branch). Use 'devnode clone --force' to change them."
    fi
  fi

  local_tip="$(resolve_commit "$repo" "$branch")" || exit 1
  args="$(jq -cn --arg repo "$repo" --arg branch "$branch" --arg recorded "$recorded" \
    --argjson force "$force" --argjson reclone "$reclone" \
    '{repo: $repo, branch: $branch, recorded_commit: $recorded, force: ($force == 1), reclone: ($reclone == 1)}')" || exit 1

  remote_upload_scripts "$name" "$ip" >&2 ||
    die step_failed "cannot upload the scripts to the VM. Run 'devnode clone' again."
  decision="$(remote_run "$name" "$ip" clone "$args" --dry-run)" ||
    die step_failed "cannot check the clone on the VM. Fix the error above and run 'devnode clone' again."
  action="$(jq -r '.action // ""' <<<"$decision" 2>/dev/null)" || action=""
  head="$(jq -r '.head // ""' <<<"$decision" 2>/dev/null)" || head=""
  tip="$(jq -r '.tip // ""' <<<"$decision" 2>/dev/null)" || tip=""

  case "$action" in
    clone)
      reason="clone $repo@$branch into $dir on the VM"
      ;;
    up-to-date)
      status="done"
      reason="clone is up to date at ${head:0:7}"
      ;;
    fast-forward)
      reason="fast-forward $dir from ${head:0:7} to ${tip:0:7}"
      ;;
    force)
      details="$(jq -c '{lines: (.changed_files + .local_commits)}' <<<"$decision")" || exit 1
      reason="$(jq -r --arg dir "$dir" \
        '"force: discard \(.changed_files | length) changed files and \(.local_commits | length) local commits in \($dir), then check out \(.tip[0:7])"' \
        <<<"$decision")" || exit 1
      ;;
    clone_unknown)
      die clone_unknown "$dir exists, but devnode has no record of a clone there. Use 'devnode clone --force' to replace it."
      ;;
    clone_missing_commit)
      die clone_missing_commit "$dir does not contain the recorded commit ${recorded:0:7}. Use 'devnode clone --force' to pull the branch again."
      ;;
    clone_diverged)
      die clone_diverged "$dir cannot fast-forward to the tip of $branch (local changes or local commits). Use 'devnode clone --force' to discard them."
      ;;
    *)
      die step_failed "the clone check on the VM gave no valid answer. Fix the error above and run 'devnode clone' again."
      ;;
  esac

  jq -cn --argjson step "$(step_json clone "$status" "$reason" "$details")" --argjson args "$args" \
    --arg tip "${tip:-$local_tip}" '{step: $step, args: $args, tip: $tip}'
}

# Usage: clone_run <name> <ip> <vm_id> <args_json>
# Run clone.sh, then write the record and the settings. A failure leaves both unchanged.
clone_run() {
  local name="$1" ip="$2" vm_id="$3" args="$4"
  framed "clone on VM" remote_run "$name" "$ip" clone "$args" ||
    die step_failed "clone failed. Fix the error above and run 'devnode clone' again."
  clone_record "$name" "$ip" "$vm_id"
  config_set "$name" repo "$(jq -r .repo <<<"$args")"
  config_set "$name" branch "$(jq -r .branch <<<"$args")"
}

# Usage: cmd_clone [--name N] [--repo U] [--branch B] [--force] [--dry-run] [--yes]
cmd_clone() {
  local name=default repo="" branch="" force=0 dry_run=0 yes=0 flag
  local vm_id provider ip check status steps args question extras='{"dockerhub": false, "terraform": null}'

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
      --force)
        force=1
        shift
        ;;
      --name | --repo | --branch)
        [ $# -ge 2 ] || die missing_value "$1 needs a value"
        flag="${1#--}"
        printf -v "$flag" '%s' "$2"
        shift 2
        ;;
      *) die unknown_flag "unknown flag $(printf '%q' "$1") for clone" ;;
    esac
  done

  validate_name "$name"
  vm_id="$(step_require_vm "$name")"
  repo="${repo:-$(config_get "$name" repo)}"
  branch="${branch:-$(config_get "$name" branch)}"
  [ -n "$repo" ] || die missing_value "--repo is required for the first clone"
  [ -n "$branch" ] || die missing_value "--branch is required for the first clone"
  validate_repo "$repo"
  validate_branch "$branch"
  provider="$(env_provider "$name")"
  ip="$(env_output "$name" "$provider" ip)"

  [ "$dry_run" -eq 1 ] || lock_environment "$name"
  check="$(clone_check "$name" "$ip" "$vm_id" "$repo" "$branch" "$force")"
  status="$(jq -r .step.status <<<"$check")"
  steps="$(jq -c '[.step]' <<<"$check")"
  args="$(jq -c .args <<<"$check")"

  preview_emit "$name" true "$ip" "$steps" '[]' "$extras" "$dry_run"
  [ "$dry_run" -eq 0 ] || return 0

  if [ "$status" = "done" ]; then
    clone_record "$name" "$ip" "$vm_id"
    result_print "$name" '[]' '["clone"]'
    return 0
  fi

  if [ "$yes" -eq 0 ]; then
    case "$(jq -r .step.reason <<<"$check")" in
      force:*) question="Discard local changes in $DEVNODE_SOURCE_DIR and check out the tip of $branch?" ;;
      fast-forward*) question="Fast-forward $DEVNODE_SOURCE_DIR to the tip of $branch?" ;;
      *) question="Clone $repo@$branch into $DEVNODE_SOURCE_DIR on the VM?" ;;
    esac
    confirm_or_die "$question"
  fi
  clone_run "$name" "$ip" "$vm_id" "$args"
  result_print "$name" '["clone"]' '[]'
}
