# shellcheck shell=bash
# shellcheck disable=SC2034  # The scripts that source this file use the values.

# Pinned versions and fixed settings. Define each value here once.
# The certbot snap tracks the stable channel, so the bootstrap only warns on a mismatch.
DEVNODE_VAR="${DEVNODE_VAR:-/var/lib/devnode}"
DEVNODE_SOURCE_DIR="$DEVNODE_VAR/src"
DEVNODE_REMOTE_DIR=/opt/devnode/remote
# Every upload replaces DEVNODE_REMOTE_DIR, so run-time files live outside it.
DEVNODE_NGINX_CONF="$DEVNODE_VAR/nginx/default.conf"
DEVNODE_REGISTRY_PORT=5443
# A new VM runs unattended-upgrades for several minutes. Wait this long for the apt locks.
DEVNODE_APT_LOCK_TIMEOUT=600
DEVNODE_DOCKER_VERSION=29.10.1
DEVNODE_HELM_VERSION=v4.3.2
DEVNODE_KUBECTL_VERSION=v1.37.3
DEVNODE_RANCHER_DEPLOYER_VERSION=v0.6.0
DEVNODE_CERTBOT_VERSION=5.10.0
DEVNODE_REGISTRY_IMAGE=registry:3.1.2
DEVNODE_NGINX_IMAGE=nginx:1.30.8

# Usage: registry_endpoint <registry_host>
registry_endpoint() {
  echo "$1:$DEVNODE_REGISTRY_PORT"
}
