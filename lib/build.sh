# shellcheck shell=bash

# Usage: build_args_json <registry_host> <image_tag> <chart_version> <commit> <with_secrets: 0|1>
# Print the JSON for build.sh. The Docker Hub token comes from the environment
# inside jq, so it never appears in a command line.
build_args_json() {
  jq -cn --arg registry_host "$1" --arg image_tag "$2" --arg chart_version "$3" \
    --arg commit "$4" --arg with_secrets "$5" \
    '($with_secrets == "1") as $secrets
     | {commit: $commit, image_tag: $image_tag, chart_version: $chart_version, registry_host: $registry_host,
        dockerhub_username: (if $secrets then $ENV.DOCKERHUB_USERNAME // "" else "" end),
        dockerhub_token: (if $secrets then $ENV.DOCKERHUB_TOKEN // "" else "" end),
        dockerhub_namespace: (if $secrets then $ENV.DOCKERHUB_NAMESPACE // "" else "" end)}'
}

# Usage: build_check <name> <ip> <vm_id> <version>
# Print {"step", "commit", "image_tag", "chart_version", "registry_host", "warnings"} on stdout.
# The code runs in a command substitution, where set -e is off. Each failure exits at once.
build_check() {
  local name="$1" ip="$2" vm_id="$3" version="$4"
  local dir="$DEVNODE_SOURCE_DIR" tag chart registry_host args answer dirty has_quick commit
  local file decision status=needed reason warnings='[]' last_version last_tag last_commit message

  tag="$(version_image_tag "$version")" || exit 1
  chart="$(version_chart "$version")" || exit 1
  step_require_clone "$name" "$vm_id" >/dev/null || exit 1
  registry_host="$(env_output "$name" "$(env_provider "$name")" registry_host)" || exit 1

  remote_upload_scripts "$name" "$ip" >&2 ||
    die step_failed "cannot upload the scripts to the VM. Run 'devnode build' again."
  args="$(build_args_json "$registry_host" "$tag" "$chart" "" 0)" || exit 1
  answer="$(remote_run "$name" "$ip" build "$args" --dry-run)" ||
    die step_failed "cannot check the clone on the VM. Fix the error above and run 'devnode build' again."
  dirty="$(jq -r '.dirty_files | arrays | length' <<<"$answer" 2>/dev/null)" || dirty=""
  has_quick="$(jq -r '.has_quick | booleans' <<<"$answer" 2>/dev/null)" || has_quick=""
  commit="$(jq -r '.head | strings' <<<"$answer" 2>/dev/null)" || commit=""
  if [ -z "$dirty" ] || [ -z "$has_quick" ] || [ -z "$commit" ]; then
    die step_failed "the build check on the VM gave no valid answer. Fix the error above and run 'devnode build' again."
  fi

  [ "$dirty" -eq 0 ] ||
    die dirty_tree "$dir has uncommitted changes ($dirty files). Commit them there, then run 'devnode build' again."
  [ "$has_quick" = true ] ||
    die unsupported_branch "$dir has no dev-scripts/quick. This branch is not supported."

  # decide_build treats a file that does not exist as "no build yet".
  file="/nonexistent/last-build.json"
  if record_get "$name" build "$vm_id" >/dev/null; then
    file="$(record_file "$name" build)" || exit 1
  fi
  decision="$(decide_build "$version" "$commit" "$file")" || exit 1

  case "$decision" in
    build)
      reason="build $tag from $dir at ${commit:0:7}"
      ;;
    none | warn-same-code)
      status="done"
      reason="$tag is already built at ${commit:0:7}"
      if [ "$decision" = warn-same-code ]; then
        last_version="$(jq -r .version "$file")" || exit 1
        last_tag="$(version_image_tag "$last_version")" || exit 1
        message="Version changed to $tag, but the clone is still at $commit, the commit already built as $last_tag. No build planned. Did you forget to commit or to run 'devnode clone'?"
        warnings="$(jq -cn --arg message "$message" '[$message]')" || exit 1
      fi
      ;;
    fail-branch-moved)
      last_commit="$(jq -r .commit "$file")" || exit 1
      die version_reused "the commit changed from $last_commit to $commit but --version is still $version. Pass a new --version."
      ;;
    *)
      die internal "decide_build gave the unknown case $(printf '%q' "$decision")"
      ;;
  esac

  jq -cn --argjson step "$(step_json build "$status" "$reason")" --arg commit "$commit" --arg image_tag "$tag" \
    --arg chart_version "$chart" --arg registry_host "$registry_host" --argjson warnings "$warnings" \
    '{step: $step, commit: $commit, image_tag: $image_tag, chart_version: $chart_version,
      registry_host: $registry_host, warnings: $warnings}'
}

# Usage: build_run <name> <ip> <vm_id> <registry_host> <image_tag> <chart_version> <commit>
# Run build.sh, then write the record. A failure leaves the record unchanged.
build_run() {
  local name="$1" ip="$2" vm_id="$3" args
  args="$(build_args_json "$4" "$5" "$6" "$7" 1)"
  framed "build on VM" remote_run "$name" "$ip" build "$args" ||
    die step_failed "build failed. Fix the error above and run 'devnode build' again."
  record_write "$name" build "$vm_id" version "$5" commit "$7"
}

# Usage: cmd_build [--name N] --version V [--dry-run] [--yes]
cmd_build() {
  local name=default version="" dry_run=0 yes=0 flag
  local vm_id provider ip check status steps warnings tag extras dockerhub=true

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
      --name | --version)
        [ $# -ge 2 ] || die missing_value "$1 needs a value"
        flag="${1#--}"
        printf -v "$flag" '%s' "$2"
        shift 2
        ;;
      *) die unknown_flag "unknown flag $(printf '%q' "$1") for build" ;;
    esac
  done

  validate_name "$name"
  [ -n "$version" ] || die missing_value "--version is required"
  validate_version "$version"
  vm_id="$(step_require_vm "$name")"
  provider="$(env_provider "$name")"
  ip="$(env_output "$name" "$provider" ip)"

  [ "$dry_run" -eq 1 ] || lock_environment "$name"
  check="$(build_check "$name" "$ip" "$vm_id" "$version")"
  status="$(jq -r .step.status <<<"$check")"
  steps="$(jq -c '[.step]' <<<"$check")"
  warnings="$(jq -c .warnings <<<"$check")"
  tag="$(jq -r .image_tag <<<"$check")"
  [ -z "$(dockerhub_missing)" ] || dockerhub=false
  extras="$(jq -cn --argjson dockerhub "$dockerhub" '{dockerhub: $dockerhub, terraform: null}')"

  preview_emit "$name" true "$ip" "$steps" "$warnings" "$extras" "$dry_run"
  [ "$dry_run" -eq 0 ] || return 0

  if [ "$status" = "done" ]; then
    result_print "$name" '[]' '["build"]'
    return 0
  fi

  [ "$yes" -eq 1 ] || confirm_or_die "Build $tag from $DEVNODE_SOURCE_DIR?"
  build_run "$name" "$ip" "$vm_id" "$(jq -r .registry_host <<<"$check")" "$tag" \
    "$(jq -r .chart_version <<<"$check")" "$(jq -r .commit <<<"$check")"
  result_print "$name" '["build"]' '[]'
}
