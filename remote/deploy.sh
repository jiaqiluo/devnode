#!/usr/bin/env bash
set -euo pipefail

# Usage: deploy.sh <args.json> [--dry-run]
# Install Rancher on the first run. Upgrade it on later runs.

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
. "$here/lib/config.sh"

args_file="${1:?usage: deploy.sh <args.json> [--dry-run]}"
dry_run=0
[ "${2:-}" != "--dry-run" ] || dry_run=1

image_tag="$(jq -r '.image_tag' "$args_file")"
chart_version="$(jq -r '.chart_version' "$args_file")"
registry_host="$(jq -r '.registry_host' "$args_file")"

chart_dir="$DEVNODE_VAR/charts/$chart_version"
if [ ! -d "$chart_dir" ]; then
  echo "chart directory not found: $chart_dir" >&2
  exit 1
fi

# The k3d cluster writes /root/.kube/config. helm reads it without KUBECONFIG.
if helm status rancher -n cattle-system >/dev/null 2>&1; then
  [ "$dry_run" != 1 ] || { echo '{"action":"upgrade"}'; exit 0; }
  echo "==> upgrade Rancher"
  cmd=(rancher-deployer upgrade --channel head --chart-path "$chart_dir" --force --yes)
else
  [ "$dry_run" != 1 ] || { echo '{"action":"deploy"}'; exit 0; }
  echo "==> deploy Rancher"
  cmd=(rancher-deployer deploy --mode k3d --channel head --chart-path "$chart_dir" --yes)
fi
cmd+=(--set "image.repository=$(registry_endpoint "$registry_host")/rancher/rancher")
cmd+=(--set "image.tag=$image_tag")

"${cmd[@]}"
