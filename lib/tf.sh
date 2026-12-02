# shellcheck shell=bash

# Usage: tf_require_env <provider>
tf_require_env() {
  local var
  [ -n "${DEVNODE_DOMAIN:-}" ] ||
    die missing_env "DEVNODE_DOMAIN is not set. Set it to a DNS zone in your cloud account."
  case "$1" in
    digitalocean) var=DIGITALOCEAN_TOKEN ;;
    *) return 0 ;;
  esac
  [ -n "${!var:-}" ] || die missing_env "$var is not set."
}

# Usage: tf <name> <provider> <subcommand> [args...]
tf() {
  local name="$1" provider="$2" sub="$3" dir state marker
  local extra=()
  shift 3
  validate_provider "$provider"
  dir="$(env_dir "$name")" || return 1
  state="$dir/terraform.tfstate"
  marker="$dir/.terraform-init-ok"

  # -input=false makes a missing variable fail. Terraform rejects -input for output and show.
  # The local backend path replaces the deprecated -state flag.
  case "$sub" in
    plan | apply | destroy) extra=("-input=false") ;;
    init) extra=("-input=false" "-reconfigure" "-backend-config=path=$state") ;;
  esac

  # Terraform creates .terraform early, so a failed init leaves it. Use a marker instead.
  # Terraform keeps the backend path in .terraform. The marker holds that path.
  # An empty marker from an earlier devnode or a moved directory makes init run again.
  if [ "$sub" != init ] && [ "$(cat "$marker" 2>/dev/null || true)" != "$state" ]; then
    framed "terraform init" tf "$name" "$provider" init || return 1
    printf '%s' "$state" >"$marker"
  fi

  TF_DATA_DIR="$dir/.terraform" TF_IN_AUTOMATION=1 \
    terraform -chdir="$DEVNODE_ROOT/infra/$provider" "$sub" -no-color \
    ${extra[@]+"${extra[@]}"} "$@"
}

# Usage: tf_export_infra_vars <name> <provider> [size region]
# Export the variables of the infra modules only. Read size and region from the
# saved config unless the caller passes them.
tf_export_infra_vars() {
  local name="$1" dir size region
  dir="$(env_dir "$name")" || return 1
  size="${3:-$(config_get "$name" size)}"
  region="${4:-$(config_get "$name" region)}"

  export TF_VAR_name="$name"
  export TF_VAR_domain="${DEVNODE_DOMAIN:-}"
  export TF_VAR_ssh_public_key
  TF_VAR_ssh_public_key="$(cat "$dir/ssh/id_ed25519.pub")"
  export TF_VAR_ssh_private_key_path="$dir/ssh/id_ed25519"
  # Without a value, Terraform uses the default of the module.
  [ -z "$size" ] || export TF_VAR_size="$size"
  [ -z "$region" ] || export TF_VAR_region="$region"
}
