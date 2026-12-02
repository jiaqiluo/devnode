# shellcheck shell=bash

# This file also runs on the VM, where lib/log.sh does not exist.
# Do not call die here. The caller turns status 1 into an error.
# It needs registry_endpoint from config.sh.

DEVNODE_IMAGES=(rancher rancher-agent)

# Usage: build_images <src_dir> <registry_host> <image_tag>
build_images() {
  local src_dir="$1" registry_host="$2" image_tag="$3" endpoint
  if [ ! -f "$src_dir/dev-scripts/quick" ]; then
    echo "devnode: dev-scripts/quick not found; this branch is not supported" >&2
    return 1
  fi
  endpoint="$(registry_endpoint "$registry_host")"
  # Rancher bakes the agent image name into the server image. REPO needs the port.
  (
    cd "$src_dir" || exit 1
    TAG="$image_tag" REPO="$endpoint/rancher" ARCH=amd64 GIT_TAG="$image_tag" \
      ./dev-scripts/quick
  )
}

# Usage: push_images <registry_host> <image_tag>
push_images() {
  local registry_host="$1" image_tag="$2" endpoint img
  endpoint="$(registry_endpoint "$registry_host")"
  for img in "${DEVNODE_IMAGES[@]}"; do
    docker tag "$endpoint/rancher/$img:$image_tag" "localhost:5000/rancher/$img:$image_tag" || return 1
    docker push "localhost:5000/rancher/$img:$image_tag" || return 1
  done
}

# Usage: push_dockerhub <registry_host> <image_tag> <username> <token> <namespace>
push_dockerhub() {
  local registry_host="$1" image_tag="$2" username="$3" token="$4" namespace="$5"
  local endpoint img
  if [ -z "$username" ] || [ -z "$token" ] || [ -z "$namespace" ]; then
    echo "Docker Hub push skipped"
    return 0
  fi
  endpoint="$(registry_endpoint "$registry_host")"
  # The token goes through stdin only. It never appears in a command line.
  printf '%s' "$token" | docker login --username "$username" --password-stdin || return 1
  for img in "${DEVNODE_IMAGES[@]}"; do
    docker tag "$endpoint/rancher/$img:$image_tag" "$namespace/$img:$image_tag" || return 1
    docker push "$namespace/$img:$image_tag" || return 1
  done
}
