# shellcheck shell=bash

# Print the names of the unset Docker Hub variables, separated by a comma.
# Print nothing when all three are set.
dockerhub_missing() {
  local var missing=""
  for var in DOCKERHUB_USERNAME DOCKERHUB_TOKEN DOCKERHUB_NAMESPACE; do
    [ -n "${!var:-}" ] || missing="${missing:+$missing, }$var"
  done
  printf '%s' "$missing"
}

# Print the Docker Hub line of the preview.
dockerhub_line() {
  local missing
  missing="$(dockerhub_missing)"
  case "$missing" in
    "") echo "Docker Hub: push images" ;;
    "DOCKERHUB_USERNAME, DOCKERHUB_TOKEN, DOCKERHUB_NAMESPACE")
      echo "Docker Hub: skipped (set DOCKERHUB_USERNAME, DOCKERHUB_TOKEN, and DOCKERHUB_NAMESPACE to push)"
      ;;
    *) echo "Docker Hub: skipped (missing $missing)" ;;
  esac
}

# Usage: step_json <name> <needed|done> <reason> [<details_json>]
# The details hold "lines", a list of text lines that the preview prints below the step.
step_json() {
  jq -cn --arg name "$1" --arg status "$2" --arg reason "$3" --argjson details "${4:-null}" \
    '{name: $name, status: $status, reason: $reason}
     + (if $details == null then {} else {details: $details} end)'
}

# Usage: preview_print <environment> <exists: true|false> <ip> <steps_json> <warnings_json> <extras_json> <dry_run: 0|1>
# The extras are {"dockerhub": true|false, "terraform": {"add","change","destroy"}|null}.
preview_print() {
  local name="$1" exists="$2" ip="$3" steps="$4" warnings="$5" extras="$6" dry_run="${7:-0}" line

  if [ "$DEVNODE_OUTPUT" = json ]; then
    jq -n --arg environment "$name" --argjson exists "$exists" --argjson steps "$steps" \
      --argjson warnings "$warnings" --argjson extras "$extras" --argjson dry_run "$dry_run" \
      '{environment: $environment, dry_run: ($dry_run == 1), exists: $exists, steps: $steps, warnings: $warnings,
        dockerhub: $extras.dockerhub, terraform: $extras.terraform}'
    return 0
  fi

  [ "$dry_run" -eq 0 ] || echo "Dry run. Nothing changes in the cloud or in the clone."
  if [ "$exists" = true ]; then
    echo "Environment: $name (exists), VM $ip"
  else
    echo "Environment: $name (new)"
  fi
  jq -r 'def pad($n): . + (" " * ($n - length));
    .[] | "  \(.name | pad(8)) \(.status | pad(7)) \(.reason)",
          ((.details.lines // [])[] | "    \(.)")' <<<"$steps"
  while IFS= read -r line; do
    warn "$line"
  done < <(jq -r '.[]' <<<"$warnings")
  if jq -e 'any(.[]; .name == "build" and .status == "needed")' <<<"$steps" >/dev/null; then
    dockerhub_line
  fi
  jq -r '.terraform // empty | "Terraform: \(.add) to add, \(.change) to change, \(.destroy) to destroy"' <<<"$extras"
}

# Usage: preview_emit <environment> <exists: true|false> <ip> <steps_json> <warnings_json> <extras_json> <dry_run: 0|1>
# In JSON mode, stdout holds one object. A real run prints the result there, so the preview goes to stderr.
preview_emit() {
  if [ "$DEVNODE_OUTPUT" = json ] && [ "$7" -eq 0 ]; then
    preview_print "$1" "$2" "$3" "$4" "$5" "$6" "$7" >&2
  else
    preview_print "$1" "$2" "$3" "$4" "$5" "$6" "$7"
  fi
}

# Usage: step_require_vm <name>
# Print the vm_id of a VM that prepare finished.
step_require_vm() {
  local vm_id
  env_exists "$1" ||
    die no_environment "environment '$1' has no VM. Run 'devnode prepare' first."
  if ! vm_id="$(env_vm_id "$1")" || ! record_get "$1" prepare "$vm_id" >/dev/null; then
    die prepare_incomplete "prepare did not finish for '$1'. Run 'devnode prepare' again."
  fi
  echo "$vm_id"
}

# Usage: step_require_clone <name> <vm_id>
# Print the clone record.
step_require_clone() {
  record_get "$1" clone "$2" ||
    die no_clone "environment '$1' has no clone at $DEVNODE_SOURCE_DIR. Run 'devnode clone' first."
}

# Usage: step_require_build <name> <vm_id>
# Print the build record.
step_require_build() {
  record_get "$1" build "$2" ||
    die no_build "environment '$1' has no built images. Run 'devnode build --version <v>' first."
}

# Usage: result_print <environment> <ran_json_array> <skipped_json_array>
result_print() {
  if [ "$DEVNODE_OUTPUT" = json ]; then
    jq -n --arg environment "$1" --argjson ran "$2" --argjson skipped "$3" \
      '{environment: $environment, ran: $ran, skipped: $skipped}'
    return 0
  fi
  jq -nr --argjson ran "$2" --argjson skipped "$3" '
    if ($ran | length) == 0 and ($skipped | length) == 0 then "Nothing to do."
    else "Done:"
      + (if ($ran | length) > 0 then " ran \($ran | join(", "))." else "" end)
      + (if ($skipped | length) > 0
         then (if ($ran | length) > 0 then " Skipped" else " skipped" end) + " \($skipped | join(", "))."
         else "" end)
    end'
}
