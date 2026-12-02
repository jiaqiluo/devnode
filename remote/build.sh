#!/usr/bin/env bash
set -euo pipefail

# Usage: build.sh <args.json> [--dry-run]
# Build the images and the chart from the clone in DEVNODE_SOURCE_DIR as it is.
# Push the images to the local registry.

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
. "$here/lib/config.sh"
# shellcheck source=/dev/null
. "$here/lib/lock.sh"
# shellcheck source=/dev/null
. "$here/lib/source.sh"
# shellcheck source=/dev/null
. "$here/lib/images.sh"
# shellcheck source=/dev/null
. "$here/lib/chart.sh"

args_file="${1:?usage: build.sh <args.json> [--dry-run]}"
dry_run=0
[ "${2:-}" != "--dry-run" ] || dry_run=1

commit="$(jq -r '.commit' "$args_file")"
image_tag="$(jq -r '.image_tag' "$args_file")"
chart_version="$(jq -r '.chart_version' "$args_file")"
registry_host="$(jq -r '.registry_host' "$args_file")"
dockerhub_username="$(jq -r '.dockerhub_username // ""' "$args_file")"
dockerhub_token="$(jq -r '.dockerhub_token // ""' "$args_file")"
dockerhub_namespace="$(jq -r '.dockerhub_namespace // ""' "$args_file")"

if [ "$dry_run" != 1 ]; then
  mkdir -p "$DEVNODE_VAR"
  lock_acquire "$DEVNODE_VAR/build.lock" || exit 1
  trap 'lock_release "$DEVNODE_VAR/build.lock"' EXIT
fi

check="$(source_check "$DEVNODE_SOURCE_DIR")" || {
  echo "devnode: no_clone: $DEVNODE_SOURCE_DIR is not a git clone. Run clone first." >&2
  exit 1
}
if [ "$dry_run" = 1 ]; then
  printf '%s\n' "$check"
  exit 0
fi

if [ "$(printf '%s' "$check" | jq '.dirty_files | length')" != 0 ]; then
  echo "devnode: dirty_tree: $DEVNODE_SOURCE_DIR has uncommitted changes. Commit them there, then run build again." >&2
  exit 1
fi
if [ "$(printf '%s' "$check" | jq -r .has_quick)" != true ]; then
  echo "devnode: unsupported_branch: $DEVNODE_SOURCE_DIR has no dev-scripts/quick." >&2
  exit 1
fi
head="$(printf '%s' "$check" | jq -r .head)"
if [ "$head" != "$commit" ]; then
  echo "devnode: the clone moved since the preview ($DEVNODE_SOURCE_DIR is at $head, the plan has $commit)" >&2
  exit 1
fi

echo "==> build images"
build_images "$DEVNODE_SOURCE_DIR" "$registry_host" "$image_tag" || exit 1
echo "==> render chart"
render_chart "$DEVNODE_SOURCE_DIR" "$chart_version" "$image_tag" "$DEVNODE_VAR/charts/$chart_version" || exit 1
echo "==> push images"
push_images "$registry_host" "$image_tag" || exit 1
echo "==> push to Docker Hub"
push_dockerhub "$registry_host" "$image_tag" "$dockerhub_username" "$dockerhub_token" "$dockerhub_namespace" || exit 1
