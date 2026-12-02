# shellcheck shell=bash

# This file also runs on the VM, where lib/log.sh does not exist.
# Do not call die here. The caller turns status 1 into an error.

# Usage: validate_registry_host <registry_host>
# The pattern has no leading dash, so no tool reads the host as an option.
validate_registry_host() {
  local pattern='^[a-z0-9.][a-z0-9.-]*$'
  if ! [[ $1 =~ $pattern ]]; then
    printf "devnode: invalid registry host '%q'\n" "$1" >&2
    return 1
  fi
}

# Usage: render_nginx_conf <template> <registry_host> <out_file>
render_nginx_conf() {
  local template="$1" registry_host="$2" out_file="$3" content
  validate_registry_host "$registry_host" || return 1
  # The host has only [a-z0-9.-], so sed needs no escaping.
  content="$(sed "s/REGISTRY_HOST/$registry_host/g" "$template")" || return 1
  printf '%s\n' "$content" >"$out_file"
}
