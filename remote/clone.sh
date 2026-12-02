#!/usr/bin/env bash
set -euo pipefail

# Usage: clone.sh <args.json> [--dry-run]
# Clone or update the Rancher source in DEVNODE_SOURCE_DIR.

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
. "$here/lib/config.sh"
# shellcheck source=/dev/null
. "$here/lib/lock.sh"
# shellcheck source=/dev/null
. "$here/lib/source.sh"

args_file="${1:?usage: clone.sh <args.json> [--dry-run]}"
dry_run=0
[ "${2:-}" != "--dry-run" ] || dry_run=1

repo="$(jq -r '.repo // ""' "$args_file")"
branch="$(jq -r '.branch // ""' "$args_file")"
recorded="$(jq -r '.recorded_commit // ""' "$args_file")"
force="$(jq -r 'if .force == true then 1 else 0 end' "$args_file")"
reclone="$(jq -r 'if .reclone == true then 1 else 0 end' "$args_file")"

source_validate_args "$repo" "$branch" || exit 1

if [ "$dry_run" = 1 ]; then
  source_decide "$DEVNODE_SOURCE_DIR" "$repo" "$branch" "$recorded" "$force" "$reclone" || exit 1
  exit 0
fi

mkdir -p "$DEVNODE_VAR"
lock_acquire "$DEVNODE_VAR/build.lock" || exit 1
trap 'lock_release "$DEVNODE_VAR/build.lock"' EXIT

echo "==> clone"
decision="$(source_decide "$DEVNODE_SOURCE_DIR" "$repo" "$branch" "$recorded" "$force" "$reclone")" || exit 1
action="$(printf '%s' "$decision" | jq -r .action)"
case "$action" in
clone_unknown)
  echo "devnode: $action: devnode has no record of the clone in $DEVNODE_SOURCE_DIR. Use devnode clone --force to replace it." >&2
  exit 1
  ;;
clone_missing_commit)
  echo "devnode: $action: the recorded commit is not in $DEVNODE_SOURCE_DIR. Use devnode clone --force to replace it." >&2
  exit 1
  ;;
clone_diverged)
  echo "devnode: $action: $DEVNODE_SOURCE_DIR has local changes or commits and the branch moved. Use devnode clone --force to discard them." >&2
  exit 1
  ;;
up-to-date)
  echo "up-to-date: no change in $DEVNODE_SOURCE_DIR"
  exit 0
  ;;
esac
source_apply "$DEVNODE_SOURCE_DIR" "$repo" "$branch" "$action" || exit 1
