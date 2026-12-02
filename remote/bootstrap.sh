#!/usr/bin/env bash
set -euo pipefail

# Usage: bootstrap.sh <args.json>
# Install the tools and start the image registry. Run once for each VM.
# Run it again to repair a VM. Each step skips work that is already done.

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
. "$here/lib/config.sh"
# shellcheck source=/dev/null
. "$here/lib/apt.sh"
# shellcheck source=/dev/null
. "$here/lib/registry.sh"

args_file="${1:?usage: bootstrap.sh <args.json>}"

registry_host="$(jq -r '.registry_host' "$args_file")"
if [ -z "$registry_host" ] || [ "$registry_host" = "null" ]; then
  echo "devnode: registry_host is missing in $args_file" >&2
  exit 1
fi
validate_registry_host "$registry_host" || exit 1

export DEBIAN_FRONTEND=noninteractive
# The certbot snap installs here. A non-login SSH session does not have this path.
export PATH="$PATH:/snap/bin"

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

certs_dir=/etc/nginx/certs

# Usage: retry_command <command> [args...]
# Network and package calls fail at random on a new VM. Try up to 10 times.
retry_command() {
  local attempt
  for attempt in 1 2 3 4 5 6 7 8 9 10; do
    if "$@"; then
      return 0
    fi
    echo "devnode: attempt $attempt of 10 failed: $1" >&2
    sleep 5
  done
  return 1
}

# Usage: fail_version <tool> <expected> <found>
fail_version() {
  echo "devnode: $1 version is $3, expected $2" >&2
  exit 1
}

docker_version() {
  docker version --format '{{.Server.Version}}' 2>/dev/null || true
}

kubectl_version() {
  kubectl version --client -o json 2>/dev/null | jq -r '.clientVersion.gitVersion' || true
}

helm_version() {
  local out
  out="$(helm version --short 2>/dev/null)" || return 0
  echo "${out%%+*}"
}

deployer_version() {
  rancher-deployer version 2>&1 || true
}

certbot_version() {
  certbot --version 2>&1 | awk '/^certbot / {print $2}' || true
}

# Usage: public_ip
# Print the public IPv4 address of this VM.
public_ip() {
  curl -fsS --max-time 10 http://169.254.169.254/metadata/v1/interfaces/public/0/ipv4/address 2>/dev/null ||
    curl -fsS --max-time 10 https://api.ipify.org
}

echo "==> install packages"
# A new VM runs unattended-upgrades and apt-daily. Stop them, then wait for the locks.
stop_background_apt
wait_for_apt
retry_command apt_get -qq update
wait_for_apt
retry_command apt_get -qq install -y git jq curl

echo "==> install Docker"
if [ "$(docker_version)" != "$DEVNODE_DOCKER_VERSION" ]; then
  # The Docker script runs apt-get itself and cannot take the lock timeout option.
  wait_for_apt
  curl -fsSL https://get.docker.com -o "$work_dir/get-docker.sh"
  retry_command env VERSION="$DEVNODE_DOCKER_VERSION" sh "$work_dir/get-docker.sh"
  systemctl enable --now docker
fi
found="$(docker_version)"
[ "$found" = "$DEVNODE_DOCKER_VERSION" ] || fail_version docker "$DEVNODE_DOCKER_VERSION" "$found"

echo "==> install kubectl"
if [ "$(kubectl_version)" != "$DEVNODE_KUBECTL_VERSION" ]; then
  kubectl_url="https://dl.k8s.io/release/$DEVNODE_KUBECTL_VERSION/bin/linux/amd64/kubectl"
  curl -fsSL -o "$work_dir/kubectl" "$kubectl_url"
  echo "$(curl -fsSL "$kubectl_url.sha256")  $work_dir/kubectl" | sha256sum -c - >/dev/null
  install -m 0755 "$work_dir/kubectl" /usr/local/bin/kubectl
fi
found="$(kubectl_version)"
[ "$found" = "$DEVNODE_KUBECTL_VERSION" ] || fail_version kubectl "$DEVNODE_KUBECTL_VERSION" "$found"

echo "==> install Helm"
if [ "$(helm_version)" != "$DEVNODE_HELM_VERSION" ]; then
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-4 -o "$work_dir/get-helm-4"
  DESIRED_VERSION="$DEVNODE_HELM_VERSION" bash "$work_dir/get-helm-4"
fi
found="$(helm_version)"
[ "$found" = "$DEVNODE_HELM_VERSION" ] || fail_version helm "$DEVNODE_HELM_VERSION" "$found"

echo "==> install rancher-deployer"
deployer_number="${DEVNODE_RANCHER_DEPLOYER_VERSION#v}"
if ! deployer_version | grep -qF "$deployer_number"; then
  deployer_tarball="rancher-deployer_${deployer_number}_linux_amd64.tar.gz"
  curl -fsSL -o "$work_dir/$deployer_tarball" \
    "https://github.com/mallardduck/rancher-deployer/releases/download/$DEVNODE_RANCHER_DEPLOYER_VERSION/$deployer_tarball"
  tar -xzf "$work_dir/$deployer_tarball" -C "$work_dir" rancher-deployer
  install -m 0755 "$work_dir/rancher-deployer" /usr/local/bin/rancher-deployer
fi
if ! deployer_version | grep -qF "$deployer_number"; then
  fail_version rancher-deployer "$DEVNODE_RANCHER_DEPLOYER_VERSION" "$(deployer_version)"
fi

echo "==> install certbot"
if ! command -v certbot >/dev/null 2>&1; then
  # snap install fails until the first-boot seeding is done.
  snap wait system seed.loaded
  retry_command snap install --classic certbot
fi
found="$(certbot_version)"
if [ "$found" != "$DEVNODE_CERTBOT_VERSION" ]; then
  echo "devnode: warning: certbot version is $found, expected $DEVNODE_CERTBOT_VERSION" >&2
fi

echo "==> get the registry certificate"
live_dir="/etc/letsencrypt/live/$registry_host"
if [ ! -f "$live_dir/fullchain.pem" ]; then
  # Let's Encrypt checks the name from the outside. Wait for the DNS record to reach this VM.
  vm_ip="$(retry_command public_ip)"
  resolved=""
  for _ in $(seq 1 60); do
    resolved="$(getent ahostsv4 "$registry_host" | awk 'NR == 1 {print $1}' || true)"
    [ "$resolved" = "$vm_ip" ] && break
    sleep 10
  done
  if [ "$resolved" != "$vm_ip" ]; then
    echo "devnode: $registry_host does not resolve to $vm_ip" >&2
    exit 1
  fi
  # Port 80 is free here, because k3d does not exist yet.
  retry_command certbot certonly --standalone -d "$registry_host" \
    --register-unsafely-without-email --non-interactive --agree-tos
fi
install -d -m 0755 "$certs_dir"
install -m 0644 "$live_dir/fullchain.pem" "$certs_dir/fullchain.pem"
install -m 0600 "$live_dir/privkey.pem" "$certs_dir/privkey.pem"

echo "==> start the registry"
install -d -m 0700 "$DEVNODE_VAR"
install -d -m 0755 "$DEVNODE_VAR/registry" "$(dirname "$DEVNODE_NGINX_CONF")"
render_nginx_conf "$here/registry/nginx.conf.tmpl" "$registry_host" "$DEVNODE_NGINX_CONF" || exit 1
export DEVNODE_REGISTRY_IMAGE DEVNODE_NGINX_IMAGE DEVNODE_REGISTRY_PORT DEVNODE_NGINX_CONF
retry_command docker compose -f "$here/registry/docker-compose.yml" up -d

echo "==> check the tools"
# The checks warn about k3d and the kubeconfig. Both come later.
rancher-deployer doctor --skip-network
