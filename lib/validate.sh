# shellcheck shell=bash

# Usage: invalid <field> <value> <reason>
invalid() {
  die "invalid_$1" "invalid $1 $(printf '%q' "$2"): $3"
}

validate_name() {
  local re='^[a-z0-9][a-z0-9-]{0,31}$'
  [[ "$1" =~ $re ]] ||
    invalid name "$1" "use 1 to 32 characters from a-z, 0-9, and -, and start with a letter or digit"
}

validate_repo() {
  local re='^https://[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'
  case "$1" in
    http://* | ssh://* | git@*)
      invalid repo "$1" "only public https URLs are supported"
      ;;
  esac
  # Remove the optional .git suffix before the check.
  [[ "${1%.git}" =~ $re ]] ||
    invalid repo "$1" "use the form https://<host>/<owner>/<repo>[.git]"
}

validate_branch() {
  local re='^[A-Za-z0-9._/-]+$'
  [[ "$1" =~ $re ]] ||
    invalid branch "$1" "use only A-Z, a-z, 0-9, ., _, /, and -"
  case "$1" in
    -* | /* | */ | *..* | *//*)
      invalid branch "$1" "do not start with - or /, end with /, or use .. or //"
      ;;
  esac
}

validate_version() {
  local re='^v?[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
  case "$1" in
    *+*) invalid version "$1" "build metadata is not allowed in image tags" ;;
  esac
  [[ "$1" =~ $re ]] ||
    invalid version "$1" "use the form v<major>.<minor>.<patch>[-<pre-release>]"
}

# A leading - could look like a flag to a later command.
validate_provider() {
  local re='^[a-z0-9][a-z0-9-]*$'
  [[ "$1" =~ $re ]] ||
    invalid provider "$1" "use only a-z, 0-9, and -, and start with a letter or digit"
  [ -d "$DEVNODE_ROOT/infra/$1" ] ||
    invalid provider "$1" "no directory infra/$1"
}

validate_size() {
  local re='^[a-z0-9][a-z0-9-]*$'
  [[ "$1" =~ $re ]] ||
    invalid size "$1" "use only a-z, 0-9, and -, and start with a letter or digit"
}

validate_region() {
  local re='^[a-z0-9][a-z0-9-]*$'
  [[ "$1" =~ $re ]] ||
    invalid region "$1" "use only a-z, 0-9, and -, and start with a letter or digit"
}
