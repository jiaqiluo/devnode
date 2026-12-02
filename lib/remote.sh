# shellcheck shell=bash

# The paths are for the VM. A DEVNODE_VAR on this computer must not change them.
unset DEVNODE_VAR
# shellcheck source=/dev/null
. "$DEVNODE_ROOT/remote/lib/config.sh"

# Usage: remote_ssh <name> <ip> [args...]
# The known-hosts file belongs to the environment, so a reused IP address
# does not cause a host key error in another environment.
remote_ssh() {
  local dir ip="$2"
  dir="$(env_dir "$1")" || return 1
  shift 2
  ssh -i "$dir/ssh/id_ed25519" \
    -o IdentitiesOnly=yes \
    -o StrictHostKeyChecking=accept-new \
    -o "UserKnownHostsFile=$dir/known_hosts" \
    -o ServerAliveInterval=30 \
    -o ServerAliveCountMax=10 \
    "root@$ip" "$@"
}

# Usage: remote_upload_scripts <name> <ip>
# COPYFILE_DISABLE stops macOS tar from adding ._ files.
# --no-xattrs stops it from adding extended attribute headers that GNU tar prints a warning for.
remote_upload_scripts() {
  local new="$DEVNODE_REMOTE_DIR.new"
  COPYFILE_DISABLE=1 tar --no-xattrs -C "$DEVNODE_ROOT/remote" -czf - . |
    remote_ssh "$1" "$2" "set -e; rm -rf $new; mkdir -p $new; tar -xzf - --no-same-owner -C $new; rm -rf $DEVNODE_REMOTE_DIR; mv $new $DEVNODE_REMOTE_DIR"
}

# Usage: remote_run <name> <ip> <clone|build|deploy> <args_json> [--dry-run]
# Send <args_json> on standard input. It can hold a secret, so it never goes
# in a command line. The remote shell removes the file on every exit.
remote_run() {
  local name="$1" ip="$2" step="$3" args_json="$4" dry_run="" file
  case "$step" in
    clone | build | deploy) ;;
    *) die internal "unknown step $(printf '%q' "$step")" ;;
  esac
  [ "${5:-}" != "--dry-run" ] || dry_run=" --dry-run"
  file="$DEVNODE_VAR/args-$step.json"
  printf '%s' "$args_json" |
    remote_ssh "$name" "$ip" "set -e; umask 077; mkdir -p -m 0700 $DEVNODE_VAR; trap 'rm -f $file' EXIT; cat >$file; bash $DEVNODE_REMOTE_DIR/$step.sh $file$dry_run"
}

# Usage: remote_head <name> <ip>
remote_head() {
  remote_ssh "$1" "$2" git -C "$DEVNODE_SOURCE_DIR" rev-parse HEAD </dev/null
}
