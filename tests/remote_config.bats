setup() {
  CONFIG_LIB="$BATS_TEST_DIRNAME/../remote/lib/config.sh"
}

@test "version constants have a version form" {
  . "$CONFIG_LIB"
  local v
  for v in "$DEVNODE_DOCKER_VERSION" "$DEVNODE_HELM_VERSION" \
    "$DEVNODE_KUBECTL_VERSION" "$DEVNODE_RANCHER_DEPLOYER_VERSION" \
    "$DEVNODE_CERTBOT_VERSION"; do
    [[ "$v" =~ ^v?[0-9]+(\.[0-9]+)*$ ]] || false
  done
}

@test "image constants have an image form" {
  . "$CONFIG_LIB"
  local i
  for i in "$DEVNODE_REGISTRY_IMAGE" "$DEVNODE_NGINX_IMAGE"; do
    [[ "$i" =~ ^[a-z]+:[0-9][0-9.]*$ ]] || false
  done
}

@test "registry port is 5443" {
  . "$CONFIG_LIB"
  [ "$DEVNODE_REGISTRY_PORT" = "5443" ]
}

@test "DEVNODE_VAR defaults to /var/lib/devnode" {
  run bash -c 'unset DEVNODE_VAR; . "$1"; echo "$DEVNODE_VAR"' _ "$CONFIG_LIB"
  [ "$status" -eq 0 ]
  [ "$output" = "/var/lib/devnode" ]
}

@test "DEVNODE_VAR set before sourcing is kept" {
  run bash -c 'DEVNODE_VAR=/tmp/x; . "$1"; echo "$DEVNODE_VAR"' _ "$CONFIG_LIB"
  [ "$status" -eq 0 ]
  [ "$output" = "/tmp/x" ]
}

@test "registry_endpoint prints host and port" {
  . "$CONFIG_LIB"
  run registry_endpoint reg.example.com
  [ "$status" -eq 0 ]
  [ "$output" = "reg.example.com:5443" ]
}

@test "sourcing twice leaves the values unchanged" {
  . "$CONFIG_LIB"
  local before="$DEVNODE_VAR $DEVNODE_REGISTRY_PORT $DEVNODE_DOCKER_VERSION $DEVNODE_HELM_VERSION $DEVNODE_KUBECTL_VERSION $DEVNODE_RANCHER_DEPLOYER_VERSION $DEVNODE_CERTBOT_VERSION $DEVNODE_REGISTRY_IMAGE $DEVNODE_NGINX_IMAGE"
  . "$CONFIG_LIB"
  local after="$DEVNODE_VAR $DEVNODE_REGISTRY_PORT $DEVNODE_DOCKER_VERSION $DEVNODE_HELM_VERSION $DEVNODE_KUBECTL_VERSION $DEVNODE_RANCHER_DEPLOYER_VERSION $DEVNODE_CERTBOT_VERSION $DEVNODE_REGISTRY_IMAGE $DEVNODE_NGINX_IMAGE"
  [ "$before" = "$after" ]
}

@test "pinned values match the plan" {
  . "$CONFIG_LIB"
  [ "$DEVNODE_DOCKER_VERSION" = "29.10.1" ]
  [ "$DEVNODE_HELM_VERSION" = "v4.3.2" ]
  [ "$DEVNODE_KUBECTL_VERSION" = "v1.37.3" ]
  [ "$DEVNODE_RANCHER_DEPLOYER_VERSION" = "v0.6.0" ]
  [ "$DEVNODE_CERTBOT_VERSION" = "5.10.0" ]
  [ "$DEVNODE_REGISTRY_IMAGE" = "registry:3.1.2" ]
  [ "$DEVNODE_NGINX_IMAGE" = "nginx:1.30.8" ]
}

@test "source and remote directories are fixed paths" {
  . "$CONFIG_LIB"
  [ "$DEVNODE_SOURCE_DIR" = "$DEVNODE_VAR/src" ]
  [ "$DEVNODE_REMOTE_DIR" = "/opt/devnode/remote" ]
  run bash -c 'DEVNODE_VAR=/tmp/x; . "$1"; echo "$DEVNODE_SOURCE_DIR"' _ "$CONFIG_LIB"
  [ "$output" = "/tmp/x/src" ]
}
