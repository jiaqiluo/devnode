# shellcheck shell=bash

# This file also runs on the VM, where lib/log.sh does not exist.
# Do not call die here. The caller turns status 1 into an error.
# This file never runs dev-scripts/prepare-chart. That script edits chart/ in place.

# Usage: render_chart <src_dir> <chart_version> <image_tag> <out_dir>
render_chart() {
  local src_dir="$1" chart_version="$2" image_tag="$3" out_dir="$4"
  (
    cd "$src_dir" || exit 1
    GIT_TAG="$image_tag" ./scripts/chart/build chart
  ) || return 1
  rm -rf "$out_dir"
  mkdir -p "$(dirname "$out_dir")" || return 1
  cp -R "$src_dir/build/chart/rancher" "$out_dir" || return 1
  if ! grep -qxF "version: $chart_version" "$out_dir/Chart.yaml"; then
    echo "devnode: chart version mismatch (expected $chart_version)" >&2
    rm -rf "$out_dir"
    return 1
  fi
}
