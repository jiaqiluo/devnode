load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  REMOTE="$BATS_TEST_DIRNAME/../remote"
  # shellcheck source=/dev/null
  . "$REMOTE/lib/registry.sh"
  OUT="$BATS_TEST_TMPDIR/default.conf"
}

@test "render_nginx_conf writes the host and no placeholder" {
  run render_nginx_conf "$REMOTE/registry/nginx.conf.tmpl" reg-1.example.com "$OUT"
  [ "$status" -eq 0 ]
  grep -q 'server_name reg-1.example.com;' "$OUT"
  run ! grep -q REGISTRY_HOST "$OUT"
}

@test "render_nginx_conf keeps the GET and HEAD limit" {
  render_nginx_conf "$REMOTE/registry/nginx.conf.tmpl" reg.example.com "$OUT"
  grep -q 'limit_except GET HEAD' "$OUT"
  grep -q 'client_max_body_size 0;' "$OUT"
  grep -q 'proxy_pass http://registry:5000;' "$OUT"
}

@test "render_nginx_conf rejects a bad host and writes nothing" {
  local host
  for host in 'a;b' 'a b' '' 'A.example.com' 'a/b' 'a&b' '$(id)' "a
b"; do
    run render_nginx_conf "$REMOTE/registry/nginx.conf.tmpl" "$host" "$OUT"
    [ "$status" -eq 1 ]
    [ ! -e "$OUT" ]
  done
}

@test "render_nginx_conf fails when the template is missing" {
  run render_nginx_conf "$BATS_TEST_TMPDIR/none.tmpl" reg.example.com "$OUT"
  [ "$status" -eq 1 ]
  [ ! -e "$OUT" ]
}

@test "compose file reads every pinned value from the environment" {
  local file="$REMOTE/registry/docker-compose.yml"
  grep -qF '127.0.0.1:5000:5000' "$file"
  grep -qF '${DEVNODE_REGISTRY_PORT}:443' "$file"
  grep -qF '${DEVNODE_REGISTRY_IMAGE}' "$file"
  grep -qF '${DEVNODE_NGINX_IMAGE}' "$file"
  run ! grep -q 5443 "$file"
  run ! grep -qE 'image: *[^$ ]' "$file"
  run ! grep -qE '(registry|nginx):[0-9]' "$file"
}

@test "compose file mounts nothing from the uploaded scripts directory" {
  local file="$REMOTE/registry/docker-compose.yml" source
  grep -qF '${DEVNODE_NGINX_CONF}:/etc/nginx/conf.d/default.conf:ro' "$file"
  while read -r source; do
    [[ $source == /* || $source == '${'* ]] || {
      echo "relative mount: $source"
      false
    }
    [[ $source != /opt/devnode/remote* ]] || {
      echo "mount under the scripts directory: $source"
      false
    }
  done < <(sed -n 's/^ *- \([^:]*\):.*/\1/p' "$file" | grep -E '^[./$]')
}

@test "config.sh puts the nginx config under DEVNODE_VAR and outside the scripts directory" {
  (
    unset DEVNODE_VAR
    # shellcheck source=/dev/null
    . "$REMOTE/lib/config.sh"
    [ -n "$DEVNODE_NGINX_CONF" ]
    [[ $DEVNODE_NGINX_CONF == "$DEVNODE_VAR"/* ]]
    [[ $DEVNODE_NGINX_CONF != "$DEVNODE_REMOTE_DIR"/* ]]
  )
}

@test "bootstrap.sh writes the nginx config to the path that the compose file mounts" {
  local file="$REMOTE/bootstrap.sh"
  grep -qE '^render_nginx_conf .* "\$DEVNODE_NGINX_CONF" \|\| exit 1$' "$file"
  grep -qE '^export .*DEVNODE_NGINX_CONF' "$file"
  run ! grep -qF 'registry/default.conf' "$file"
}

@test "the nginx config that bootstrap.sh writes survives a script upload" {
  local root="$BATS_TEST_TMPDIR/vm" dest
  mkdir -p "$root/remote/registry" "$root/new"
  # Take the destination of render_nginx_conf from bootstrap.sh and expand it like bootstrap.sh does.
  dest="$(
    here="$root/remote"
    DEVNODE_VAR="$root/var"
    # shellcheck source=/dev/null
    . "$REMOTE/lib/config.sh"
    expr="$(sed -n 's/^render_nginx_conf [^ ]* [^ ]* \(.*\) || exit 1$/\1/p' "$REMOTE/bootstrap.sh")"
    [ -n "$expr" ]
    eval "printf '%s' $expr"
  )"
  [ -n "$dest" ]
  mkdir -p "$(dirname "$dest")"
  printf 'server {}\n' >"$dest"
  # The same steps as remote_upload_scripts: remove the directory, move a new one in.
  rm -rf "${root:?}/remote"
  mv "$root/new" "$root/remote"
  [ -f "$dest" ]
}

@test "compose file parses as YAML" {
  command -v yq >/dev/null || skip "yq is not installed"
  run yq e . "$REMOTE/registry/docker-compose.yml"
  [ "$status" -eq 0 ]
}

@test "bootstrap.sh installs no Go, build tools, or yq and never traces" {
  local file="$REMOTE/bootstrap.sh"
  run ! grep -qE 'golang|build-essential|yq|set -x|snap install[^#]* go' "$file"
  head -n 1 "$file" | grep -qx '#!/usr/bin/env bash'
  grep -qx 'set -euo pipefail' "$file"
}

@test "bootstrap.sh takes the pinned values from config.sh" {
  local file="$REMOTE/bootstrap.sh"
  grep -q 'lib/config.sh' "$file"
  grep -qF '$DEVNODE_DOCKER_VERSION' "$file"
  grep -qF '$DEVNODE_HELM_VERSION' "$file"
  grep -qF '$DEVNODE_KUBECTL_VERSION' "$file"
  grep -qF '$DEVNODE_RANCHER_DEPLOYER_VERSION' "$file"
  grep -qF '$DEVNODE_CERTBOT_VERSION' "$file"
  run ! grep -qE '29\.10\.1|v4\.3\.2|v1\.37\.3|v0\.6\.0|5\.10\.0|5443' "$file"
}

@test "registry.sh and bootstrap.sh do not call die" {
  local code
  code="$(grep -hv '^ *#' "$REMOTE/lib/registry.sh" "$REMOTE/bootstrap.sh")"
  run ! grep -qE '\bdie\b|lib/log.sh' <<<"$code"
}

@test "validate_registry_host accepts a good host" {
  local host
  for host in reg.example.com a1b2c3.registry.example.com; do
    run validate_registry_host "$host"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "validate_registry_host rejects a bad host with a message" {
  local host
  for host in '' 'a b' 'a;b' '$(id)' '`id`' "a'b" 'a"b' "a
b" "a.com
" '-x.com' 'A.example.com'; do
    run validate_registry_host "$host"
    [ "$status" -eq 1 ]
    [[ $output == "devnode: invalid registry host "* ]] || false
  done
}

@test "bootstrap.sh validates the host before any install step" {
  local file="$REMOTE/bootstrap.sh" check first
  check="$(grep -n '^[^#]*validate_registry_host' "$file" | head -n 1 | cut -d: -f1)"
  first="$(grep -nE '^[^#]*\b(apt-get|curl|snap|certbot)\b' "$file" | head -n 1 | cut -d: -f1)"
  [ -n "$check" ]
  [ -n "$first" ]
  [ "$check" -lt "$first" ]
}

@test "bootstrap.sh stops on a bad host before it installs anything" {
  write_bootstrap_args() { jq -n --arg h "$1" '{registry_host: $h}' >"$BATS_TEST_TMPDIR/args.json"; }
  local host
  for host in 'a;b' '-x.com' 'null' ''; do
    write_bootstrap_args "$host"
    run bash "$REMOTE/bootstrap.sh" "$BATS_TEST_TMPDIR/args.json"
    [ "$status" -eq 1 ]
    [[ $output != *"==> "* ]] || false
  done
}
