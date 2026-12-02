# shellcheck shell=bash

# A record holds the vm_id of the VM that its step ran on.
# The wrapper ignores a record whose vm_id differs from the VM in the state.

# Usage: record_file <name> <step>
# The steps are prepare, clone, build, and deploy.
record_file() {
  local dir file
  case "$2" in
    prepare) file=prepare.json ;;
    clone) file=clone.json ;;
    build) file=last-build.json ;;
    deploy) file=deployed.json ;;
    *) die internal "unknown step $(printf '%q' "$2")" ;;
  esac
  dir="$(env_dir "$1")" || return 1
  echo "$dir/$file"
}

# Usage: record_write <name> <step> <vm_id> [<key> <value> ...]
record_write() {
  local file tmp json
  file="$(record_file "$1" "$2")" || return 1
  json="$(jq -cn --arg vm_id "$3" '{vm_id: $vm_id}')"
  shift 3
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || die internal "record_write needs a value for the key $(printf '%q' "$1")"
    json="$(jq -c --arg key "$1" --arg value "$2" '.[$key] = $value' <<<"$json")"
    shift 2
  done
  tmp="$(mktemp "$file.XXXXXX")"
  printf '%s\n' "$json" >"$tmp"
  mv "$tmp" "$file"
}

# Usage: record_get <name> <step> <vm_id>
# Print the record when it is valid and belongs to <vm_id>. Else print nothing and return 1.
record_get() {
  local file json
  file="$(record_file "$1" "$2")" || return 1
  [ -f "$file" ] || return 1
  json="$(jq -c --arg vm_id "$3" 'select(type == "object" and .vm_id == $vm_id)' "$file" 2>/dev/null)" || return 1
  [ -n "$json" ] || return 1
  printf '%s\n' "$json"
}

# Usage: env_summary <name>
# Read the local state and the records only. Print one JSON object.
# A missing record or a record of another VM gives empty strings.
env_summary() {
  local dir state vm_id="" ip registry_host rancher_url=""
  local clone='{}' build='{}' deploy='{}'
  dir="$(env_dir "$1")" || return 1
  state="$dir/terraform.tfstate"
  ip="$(jq -r '(.outputs.ip.value // "") | tostring' "$state" 2>/dev/null)" || ip=""
  registry_host="$(jq -r '(.outputs.registry_host.value // "") | tostring' "$state" 2>/dev/null)" || registry_host=""
  [ -z "$ip" ] || rancher_url="https://rancher.$ip.sslip.io"
  # An empty vm_id would match a record that has an empty vm_id.
  if vm_id="$(env_vm_id "$1")"; then
    clone="$(record_get "$1" clone "$vm_id")" || clone='{}'
    build="$(record_get "$1" build "$vm_id")" || build='{}'
    deploy="$(record_get "$1" deploy "$vm_id")" || deploy='{}'
  fi

  jq -cn --arg environment "$1" --arg ip "$ip" --arg registry_host "$registry_host" \
    --arg source_dir "$DEVNODE_SOURCE_DIR" --arg rancher_url "$rancher_url" \
    --argjson clone "$clone" --argjson build "$build" --argjson deploy "$deploy" '
    def str: (. // "") | tostring;
    {environment: $environment, ip: $ip, registry_host: $registry_host, source_dir: $source_dir,
     clone: {commit: ($clone.commit | str)},
     built: {version: ($build.version | str), commit: ($build.commit | str)},
     deployed: {version: ($deploy.version | str), commit: ($deploy.commit | str)},
     rancher_url: $rancher_url}'
}
