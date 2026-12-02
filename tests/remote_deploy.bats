load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  REMOTE="$BATS_TEST_DIRNAME/../remote"
  export DEVNODE_VAR="$BATS_TEST_TMPDIR/var"
  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  CHART_DIR="$DEVNODE_VAR/charts/2.16.1-rc1"
  mkdir -p "$CHART_DIR"
}

# Usage: write_args [key=value ...]
# Write args.json with defaults. Later pairs replace the defaults.
write_args() {
  ARGS="$BATS_TEST_TMPDIR/args.json"
  jq -n '{repo: "https://example.test/o/r.git", branch: "main", commit: "abc",
          image_tag: "v2.16.1-rc1", chart_version: "2.16.1-rc1",
          registry_host: "reg.example.com"}' >"$ARGS"
  local pair
  for pair in "$@"; do
    jq --arg k "${pair%%=*}" --arg v "${pair#*=}" '.[$k] = $v' "$ARGS" >"$ARGS.tmp"
    mv "$ARGS.tmp" "$ARGS"
  done
}

# Print the arguments of the rancher-deployer call, one for each line.
deployer_args() {
  awk '/^CALL /{on = ($2 == "rancher-deployer"); next} on' "$STUB_LOG"
}

@test "first install runs deploy in k3d mode with the image values" {
  write_args
  STUB_HELM_STATUS=1 run "$REMOTE/deploy.sh" "$ARGS"
  [ "$status" -eq 0 ]
  [ "$(deployer_args)" = "$(printf '%s\n' deploy --mode k3d --channel head \
    --chart-path "$CHART_DIR" --yes \
    --set image.repository=reg.example.com:5443/rancher/rancher \
    --set image.tag=v2.16.1-rc1)" ]
  run ! grep -qx 'upgrade' "$STUB_LOG"
  run ! grep -qx 'k3s' "$STUB_LOG"
}

@test "an existing release runs upgrade with the image values" {
  write_args
  STUB_HELM_STATUS=0 run "$REMOTE/deploy.sh" "$ARGS"
  [ "$status" -eq 0 ]
  [ "$(deployer_args)" = "$(printf '%s\n' upgrade --channel head \
    --chart-path "$CHART_DIR" --force --yes \
    --set image.repository=reg.example.com:5443/rancher/rancher \
    --set image.tag=v2.16.1-rc1)" ]
  run ! grep -qx 'deploy' "$STUB_LOG"
}

@test "the release check is helm status for rancher in cattle-system" {
  write_args
  STUB_HELM_STATUS=0 run "$REMOTE/deploy.sh" "$ARGS"
  [ "$status" -eq 0 ]
  [ "$(awk '/^CALL helm/{on=1; next} /^CALL /{on=0} on' "$STUB_LOG" | tr '\n' ' ')" = "status rancher -n cattle-system " ]
}

@test "a missing chart directory fails before any deployer call" {
  write_args chart_version=9.9.9
  run "$REMOTE/deploy.sh" "$ARGS"
  [ "$status" -eq 1 ]
  [[ "$output" == *"$DEVNODE_VAR/charts/9.9.9"* ]] || false
  run ! grep -q 'rancher-deployer' "$STUB_LOG"
}

@test "a hostile image tag reaches rancher-deployer as one argument" {
  local hostile='v1 --yes;touch pwned $(id) `id`'
  write_args "image_tag=$hostile"
  STUB_HELM_STATUS=1 run "$REMOTE/deploy.sh" "$ARGS"
  [ "$status" -eq 0 ]
  [ "$(deployer_args | grep -cxF "image.tag=$hostile")" -eq 1 ]
  [ "$(deployer_args | wc -l | tr -d ' ')" -eq 12 ]
  [ ! -e pwned ]
}

@test "dry run prints deploy when no release exists and runs no deployer" {
  write_args
  STUB_HELM_STATUS=1 run --separate-stderr "$REMOTE/deploy.sh" "$ARGS" --dry-run
  [ "$status" -eq 0 ]
  [ "$output" = '{"action":"deploy"}' ]
  run ! grep -q 'rancher-deployer' "$STUB_LOG"
}

@test "dry run prints upgrade when a release exists and runs no deployer" {
  write_args
  STUB_HELM_STATUS=0 run --separate-stderr "$REMOTE/deploy.sh" "$ARGS" --dry-run
  [ "$status" -eq 0 ]
  [ "$output" = '{"action":"upgrade"}' ]
  [ "$(awk '/^CALL helm/{on=1; next} /^CALL /{on=0} on' "$STUB_LOG" | tr '\n' ' ')" = "status rancher -n cattle-system " ]
  run ! grep -q 'rancher-deployer' "$STUB_LOG"
}

@test "a missing chart directory fails in a dry run too" {
  write_args chart_version=9.9.9
  run --separate-stderr "$REMOTE/deploy.sh" "$ARGS" --dry-run
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [[ "$stderr" == *"$DEVNODE_VAR/charts/9.9.9"* ]] || false
  run ! grep -q 'rancher-deployer' "$STUB_LOG"
}
