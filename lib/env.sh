# shellcheck shell=bash
# shellcheck disable=SC2034  # Other files read the defaults.

# Same defaults as the variables of the Terraform modules.
DEVNODE_DEFAULT_PROVIDER=digitalocean
DEVNODE_DEFAULT_SIZE=s-4vcpu-8gb
DEVNODE_DEFAULT_REGION=sfo3

env_home() {
  local home="${DEVNODE_HOME:-$HOME/.devnode}"
  # Terraform runs in another directory, so a relative path would point into the repository.
  case "$home" in
    /*) ;;
    *) die invalid_home "DEVNODE_HOME must be an absolute path (got $(printf '%q' "$home"))" ;;
  esac
  echo "$home"
}

env_dir() {
  local home
  validate_name "$1"
  home="$(env_home)" || return 1
  echo "$home/$1"
}

env_init() {
  local dir
  dir="$(env_dir "$1")" || return 1
  mkdir -p "$dir"
  chmod 700 "$dir"
}

# An environment exists when its state lists at least one resource.
env_exists() {
  local dir
  dir="$(env_dir "$1")" || return 1
  jq -e '(.resources // []) | length > 0' "$dir/terraform.tfstate" >/dev/null 2>&1 || return 1
}

# Usage: env_vm_id <name>
# Print the VM id from the Terraform state. Return 1 when there is none.
env_vm_id() {
  local dir vm_id
  dir="$(env_dir "$1")" || return 1
  vm_id="$(jq -r '(.outputs.vm_id.value // "") | tostring' "$dir/terraform.tfstate" 2>/dev/null)" || vm_id=""
  printf '%s' "$vm_id"
  [ -n "$vm_id" ]
}

# The config file holds key=value lines. Never source it.
# Usage: config_check_key <key>
config_check_key() {
  local re='^[a-z_]+$'
  [[ "$1" =~ $re ]] ||
    die invalid_config_key "invalid config key $(printf '%q' "$1"): use only a-z and _"
}

# Usage: config_set <name> <key> <value>
config_set() {
  local name="$1" key="$2" value="$3" dir file tmp
  config_check_key "$key"
  case "$value" in
    *$'\n'*) die invalid_config_value "invalid value for $key: a newline is not allowed" ;;
  esac
  dir="$(env_dir "$name")" || return 1
  file="$dir/config"
  tmp="$(mktemp "$file.XXXXXX")"
  {
    # grep -v exits 1 when no line is left.
    [ ! -e "$file" ] || grep -v "^$key=" "$file" || true
    printf '%s=%s\n' "$key" "$value"
  } >"$tmp"
  mv "$tmp" "$file"
}

# Usage: config_get <name> <key>
# Print an empty string when the key or the file is missing.
config_get() {
  local key="$2" dir file
  config_check_key "$key"
  dir="$(env_dir "$1")" || return 1
  file="$dir/config"
  [ -e "$file" ] || return 0
  grep -m1 "^$key=" "$file" | cut -d= -f2- || true
}

# Usage: check_fixed_setting <name> <setting> <new>
check_fixed_setting() {
  local name="$1" setting="$2" new="$3" old
  old="$(config_get "$name" "$setting")"
  [ -z "$old" ] || [ "$old" = "$new" ] ||
    die setting_fixed "$setting is fixed for environment '$name' (saved '$old', got '$new'). Run 'devnode destroy' or use a new --name."
}

ssh_key_ensure() {
  local dir key
  dir="$(env_dir "$1")" || return 1
  key="$dir/ssh/id_ed25519"
  [ ! -e "$key" ] || return 0
  mkdir -p "$dir/ssh"
  chmod 700 "$dir/ssh"
  ssh-keygen -q -t ed25519 -N "" -C "devnode-$1" -f "$key"
}
