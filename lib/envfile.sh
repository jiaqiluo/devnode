# shellcheck shell=bash

# The names that the env file may set.
DEVNODE_ENV_KEYS="DIGITALOCEAN_TOKEN DEVNODE_DOMAIN DOCKERHUB_USERNAME DOCKERHUB_TOKEN DOCKERHUB_NAMESPACE"

envfile_path() {
  echo "${XDG_CONFIG_HOME:-$HOME/.config}/devnode/env"
}

# Usage: envfile_trim <text>
envfile_trim() {
  local text="$1"
  text="${text#"${text%%[![:space:]]*}"}"
  printf '%s' "${text%"${text##*[![:space:]]}"}"
}

# Read KEY=VALUE lines from the env file. Export the names in DEVNODE_ENV_KEYS.
# Never run the file as a script. A variable that is already set and not empty wins.
envfile_load() {
  local file line key value first last perms
  file="$(envfile_path)"
  [ -f "$file" ] || return 0
  [ -r "$file" ] || {
    warn "cannot read $file"
    return 0
  }

  perms="$(ls -ldL "$file")"
  # Characters 5 to 10 are the permissions of the group and of others.
  if [ "${perms:4:6}" != "------" ] && [ "${DEVNODE_OUTPUT:-text}" = text ]; then
    warn "$file can be read by other users. Run: chmod 600 $file"
  fi

  while IFS= read -r line || [ -n "$line" ]; do
    line="$(envfile_trim "${line%$'\r'}")"
    case "$line" in
      "" | "#"*) continue ;;
      export[[:space:]]*) line="$(envfile_trim "${line#export}")" ;;
    esac
    case "$line" in
      *=*) ;;
      *) continue ;;
    esac
    key="$(envfile_trim "${line%%=*}")"
    value="$(envfile_trim "${line#*=}")"
    case " $DEVNODE_ENV_KEYS " in
      *" $key "*) ;;
      *) continue ;;
    esac
    if [ "${#value}" -ge 2 ]; then
      first="${value:0:1}"
      last="${value: -1}"
      if [ "$first" = "$last" ] && { [ "$first" = '"' ] || [ "$first" = "'" ]; }; then
        value="${value:1:${#value}-2}"
      fi
    fi
    [ -z "${!key:-}" ] || continue
    export "$key=$value"
  done <"$file"
}
