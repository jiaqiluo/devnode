load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  unset DIGITALOCEAN_TOKEN DEVNODE_DOMAIN DOCKERHUB_USERNAME DOCKERHUB_TOKEN DOCKERHUB_NAMESPACE
  ENVFILE="$XDG_CONFIG_HOME/devnode/env"
  mkdir -p "$(dirname "$ENVFILE")"
}

# Usage: write_envfile <line>...
# Write the lines to the env file with mode 600.
write_envfile() {
  printf '%s\n' "$@" >"$ENVFILE"
  chmod 600 "$ENVFILE"
}

# Usage: load_and_print <variable>...
# Load the env file in a new shell. Print each variable as name=value.
load_and_print() {
  bash -c '. "$1/lib/log.sh"; . "$1/lib/envfile.sh"; shift; envfile_load; for v in "$@"; do printf "%s=%s\n" "$v" "${!v-<unset>}"; done' \
    _ "$BATS_TEST_DIRNAME/.." "$@"
}

@test "the path follows XDG_CONFIG_HOME and falls back to ~/.config" {
  run bash -c '. "$1/lib/envfile.sh"; envfile_path' _ "$BATS_TEST_DIRNAME/.."
  [ "$output" = "$XDG_CONFIG_HOME/devnode/env" ]
  run env -u XDG_CONFIG_HOME HOME=/home/u bash -c '. "$1/lib/envfile.sh"; envfile_path' _ "$BATS_TEST_DIRNAME/.."
  [ "$output" = "/home/u/.config/devnode/env" ]
}

@test "a missing file is fine and sets nothing" {
  run load_and_print DIGITALOCEAN_TOKEN
  [ "$status" -eq 0 ]
  [ "$output" = "DIGITALOCEAN_TOKEN=<unset>" ]
}

@test "the file sets the five known variables" {
  write_envfile DIGITALOCEAN_TOKEN=tok DEVNODE_DOMAIN=example.com DOCKERHUB_USERNAME=u DOCKERHUB_TOKEN=t DOCKERHUB_NAMESPACE=ns
  run load_and_print DIGITALOCEAN_TOKEN DEVNODE_DOMAIN DOCKERHUB_USERNAME DOCKERHUB_TOKEN DOCKERHUB_NAMESPACE
  [ "$status" -eq 0 ]
  [ "$output" = "DIGITALOCEAN_TOKEN=tok
DEVNODE_DOMAIN=example.com
DOCKERHUB_USERNAME=u
DOCKERHUB_TOKEN=t
DOCKERHUB_NAMESPACE=ns" ]
}

@test "a variable that is already set wins over the file" {
  write_envfile DIGITALOCEAN_TOKEN=from-file DEVNODE_DOMAIN=file.example.com
  DIGITALOCEAN_TOKEN=from-shell run load_and_print DIGITALOCEAN_TOKEN DEVNODE_DOMAIN
  [ "$output" = "DIGITALOCEAN_TOKEN=from-shell
DEVNODE_DOMAIN=file.example.com" ]
}

@test "the file fills a variable that is set and empty" {
  write_envfile DEVNODE_DOMAIN=file.example.com
  DEVNODE_DOMAIN= run load_and_print DEVNODE_DOMAIN
  [ "$output" = "DEVNODE_DOMAIN=file.example.com" ]
}

@test "comments, blank lines, export, quotes, spaces, and CRLF are handled" {
  printf '%s\r\n' '# a comment' '' '  export DIGITALOCEAN_TOKEN="tok en"' "DEVNODE_DOMAIN = 'example.com'" 'DOCKERHUB_TOKEN=a#b=c' >"$ENVFILE"
  chmod 600 "$ENVFILE"
  run load_and_print DIGITALOCEAN_TOKEN DEVNODE_DOMAIN DOCKERHUB_TOKEN
  [ "$output" = "DIGITALOCEAN_TOKEN=tok en
DEVNODE_DOMAIN=example.com
DOCKERHUB_TOKEN=a#b=c" ]
}

@test "the file runs no code and expands nothing" {
  write_envfile 'DIGITALOCEAN_TOKEN=$(touch '"$BATS_TEST_TMPDIR"'/pwned)`touch '"$BATS_TEST_TMPDIR"'/pwned2`$HOME' 'DEVNODE_DOMAIN=a;touch '"$BATS_TEST_TMPDIR"'/pwned3'
  run load_and_print DIGITALOCEAN_TOKEN DEVNODE_DOMAIN
  [ "$status" -eq 0 ]
  [[ "$output" == *'DIGITALOCEAN_TOKEN=$(touch '* ]] || false
  [[ "$output" == *'$HOME' ]] || [[ "$output" == *'$HOME'$'\n'* ]] || false
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
  [ ! -e "$BATS_TEST_TMPDIR/pwned2" ]
  [ ! -e "$BATS_TEST_TMPDIR/pwned3" ]
}

@test "unknown names and lines without an equals sign are ignored" {
  write_envfile PATH=/nowhere SOMETHING=1 'no equals here' DEVNODE_DOMAIN=example.com
  run bash -c '. "$1/lib/log.sh"; . "$1/lib/envfile.sh"; envfile_load; echo "$PATH"; echo "${SOMETHING-<unset>}"; echo "$DEVNODE_DOMAIN"' _ "$BATS_TEST_DIRNAME/.."
  [ "${lines[0]}" = "$PATH" ]
  [ "${lines[1]}" = "<unset>" ]
  [ "${lines[2]}" = "example.com" ]
}

@test "a file that group or others can read gives a warning and still loads" {
  write_envfile DEVNODE_DOMAIN=example.com
  chmod 640 "$ENVFILE"
  run --separate-stderr load_and_print DEVNODE_DOMAIN
  [ "$status" -eq 0 ]
  [ "$output" = "DEVNODE_DOMAIN=example.com" ]
  [[ "$stderr" == *"warning: $ENVFILE can be read by other users. Run: chmod 600 $ENVFILE"* ]] || false
}

@test "a file with mode 600 gives no warning, and the warning never has a value" {
  write_envfile DIGITALOCEAN_TOKEN=secret-value
  run --separate-stderr load_and_print DIGITALOCEAN_TOKEN
  [ -z "$stderr" ]
  chmod 644 "$ENVFILE"
  run --separate-stderr load_and_print DIGITALOCEAN_TOKEN
  [[ "$stderr" != *secret-value* ]] || false
}

@test "devnode reads the file before the checks of a command" {
  make_vm default
  write_envfile DEVNODE_DOMAIN=example.com
  run --separate-stderr "$DEVNODE" --output json destroy --yes
  [ "$status" -eq 1 ]
  [ "$(echo "$stderr" | jq -r .error.message)" = "DIGITALOCEAN_TOKEN is not set." ]
}

@test "the shell variable beats the file in devnode" {
  make_vm default
  write_envfile DEVNODE_DOMAIN=example.com
  DEVNODE_DOMAIN= run --separate-stderr "$DEVNODE" --output json destroy --yes
  [ "$(echo "$stderr" | jq -r .error.message)" = "DIGITALOCEAN_TOKEN is not set." ]
}

@test "JSON mode keeps standard error free of the permission warning" {
  make_vm default
  write_envfile DEVNODE_DOMAIN=example.com
  chmod 644 "$ENVFILE"
  run --separate-stderr "$DEVNODE" --output json destroy --yes
  echo "$stderr" | jq -e .error.code
}

@test "help does not read the file" {
  write_envfile DEVNODE_DOMAIN=example.com
  chmod 644 "$ENVFILE"
  run --separate-stderr "$DEVNODE" help
  [ -z "$stderr" ]
  run --separate-stderr "$DEVNODE" build --help
  [ -z "$stderr" ]
}
