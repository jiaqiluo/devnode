load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  REMOTE="$BATS_TEST_DIRNAME/../remote"
  BRANCH="feature/build"
  export DEVNODE_VAR="$BATS_TEST_TMPDIR/var"
  SRC="$DEVNODE_VAR/src"
  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  export QUICK_LOG="$BATS_TEST_TMPDIR/quick.log"
  mkdir -p "$DEVNODE_VAR"
  git_fixture "$BRANCH"
}

teardown() {
  [ -z "${HOLDER:-}" ] || kill "$HOLDER" 2>/dev/null || true
  [ -z "${HOLDER:-}" ] || wait "$HOLDER" 2>/dev/null || true
}

# Usage: fake_rancher [skip_quick]
# Add the fake Rancher scripts to the fixture branch and clone it into SRC. Set COMMIT.
fake_rancher() {
  local work="$BATS_TEST_TMPDIR/work"
  mkdir -p "$work/scripts/chart"
  printf '/build\n' >"$work/.gitignore"
  cat >"$work/scripts/chart/build" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
mkdir -p build/chart/rancher
echo "version: ${STUB_CHART_VERSION:-${GIT_TAG#v}}" >build/chart/rancher/Chart.yaml
STUB
  chmod +x "$work/scripts/chart/build"
  if [ "${1:-}" != skip_quick ]; then
    mkdir -p "$work/dev-scripts"
    cat >"$work/dev-scripts/quick" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
echo "TAG=$TAG REPO=$REPO ARCH=$ARCH GIT_TAG=$GIT_TAG" >"${QUICK_LOG:?}"
STUB
    chmod +x "$work/dev-scripts/quick"
  fi
  git -C "$work" add -A
  git -C "$work" -c user.name=test -c user.email=test@example.test \
    commit -q -m "fake rancher"
  git -C "$work" push -q "$FIXTURE_BARE" "HEAD:refs/heads/$BRANCH"
  COMMIT="$(git -C "$work" rev-parse HEAD)"
  git clone -q --no-tags -b "$BRANCH" "$FIXTURE_BARE" "$SRC"
}

# Usage: write_args [key=value ...]
# Write args.json with defaults. Later pairs replace the defaults.
write_args() {
  ARGS="$BATS_TEST_TMPDIR/args.json"
  jq -n \
    --arg commit "$COMMIT" \
    '{commit: $commit, image_tag: "v2.16.1-rc1",
      chart_version: "2.16.1-rc1", registry_host: "reg.example.com",
      dockerhub_username: "", dockerhub_token: "", dockerhub_namespace: ""}' >"$ARGS"
  local pair
  for pair in "$@"; do
    jq --arg k "${pair%%=*}" --arg v "${pair#*=}" '.[$k] = $v' "$ARGS" >"$ARGS.tmp"
    mv "$ARGS.tmp" "$ARGS"
  done
}

run_build() {
  run "$REMOTE/build.sh" "$ARGS" "$@"
}

hold_lock() {
  bash -c '. "$1"; lock_acquire "$2" && exec sleep 60' _ "$REMOTE/lib/lock.sh" "$DEVNODE_VAR/build.lock" &
  HOLDER=$!
  local i
  for i in $(seq 1 100); do
    [ -s "$DEVNODE_VAR/build.lock/pid" ] && break
    sleep 0.1
  done
}

# Run a function from the libraries in a clean shell.
run_lib() {
  run bash -c '. "$1/lib/config.sh"; . "$1/lib/images.sh"; . "$1/lib/chart.sh"; shift; "$@"' \
    _ "$REMOTE" "$@"
}

@test "build.sh runs quick with the registry port in REPO" {
  fake_rancher
  write_args
  run_build
  [ "$status" -eq 0 ]
  [ "$(cat "$QUICK_LOG")" = "TAG=v2.16.1-rc1 REPO=reg.example.com:5443/rancher ARCH=amd64 GIT_TAG=v2.16.1-rc1" ]
}

@test "build.sh renders the chart and keeps the source tree clean" {
  fake_rancher
  write_args
  run_build
  [ "$status" -eq 0 ]
  grep -q '^version: 2.16.1-rc1$' "$DEVNODE_VAR/charts/2.16.1-rc1/Chart.yaml"
  [ -z "$(git -C "$SRC" status --porcelain)" ]
}

@test "build.sh tags and pushes both images through localhost:5000" {
  fake_rancher
  write_args
  run_build
  [ "$status" -eq 0 ]
  local img
  for img in rancher rancher-agent; do
    grep -qxF "tag reg.example.com:5443/rancher/$img:v2.16.1-rc1 localhost:5000/rancher/$img:v2.16.1-rc1" "$STUB_LOG"
    grep -qxF "push localhost:5000/rancher/$img:v2.16.1-rc1" "$STUB_LOG"
  done
}

@test "build.sh prints one step line before each step" {
  fake_rancher
  write_args
  run_build
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -c '^==> ')" -eq 4 ]
}

@test "build.sh can run twice and replaces the chart directory" {
  fake_rancher
  write_args
  run_build
  [ "$status" -eq 0 ]
  touch "$DEVNODE_VAR/charts/2.16.1-rc1/stale"
  run_build
  [ "$status" -eq 0 ]
  [ ! -e "$DEVNODE_VAR/charts/2.16.1-rc1/stale" ]
  [ ! -e "$DEVNODE_VAR/build.lock" ]
}

@test "render_chart fails when the chart version differs" {
  fake_rancher
  git clone -q -b "$BRANCH" "$FIXTURE_BARE" "$BATS_TEST_TMPDIR/src"
  STUB_CHART_VERSION=9.9.9 run_lib render_chart "$BATS_TEST_TMPDIR/src" 2.16.1-rc1 v2.16.1-rc1 "$BATS_TEST_TMPDIR/out"
  [ "$status" -eq 1 ]
  [[ "$output" == *"chart version mismatch"* ]]
}

@test "no Docker Hub keys skips the login" {
  fake_rancher
  write_args
  run_build
  [ "$status" -eq 0 ]
  [[ "$output" == *"Docker Hub push skipped"* ]] || false
  run ! grep -q '^login' "$STUB_LOG"
}

@test "one empty Docker Hub key skips the push" {
  fake_rancher
  write_args dockerhub_username=u dockerhub_namespace=ns
  run_build
  [ "$status" -eq 0 ]
  [[ "$output" == *"Docker Hub push skipped"* ]] || false
  run ! grep -q '^login' "$STUB_LOG"
}

@test "Docker Hub keys log in with the token on stdin and push both images" {
  fake_rancher
  write_args dockerhub_username=u dockerhub_token=s3cret dockerhub_namespace=ns
  run_build
  [ "$status" -eq 0 ]
  grep -qxF "login --username u --password-stdin" "$STUB_LOG"
  [ "$(cat "$STUB_LOG.stdin")" = "s3cret" ]
  [[ "$output" != *s3cret* ]] || false
  grep -qxF "tag reg.example.com:5443/rancher/rancher:v2.16.1-rc1 ns/rancher:v2.16.1-rc1" "$STUB_LOG"
  grep -qxF "push ns/rancher:v2.16.1-rc1" "$STUB_LOG"
  grep -qxF "tag reg.example.com:5443/rancher/rancher-agent:v2.16.1-rc1 ns/rancher-agent:v2.16.1-rc1" "$STUB_LOG"
  grep -qxF "push ns/rancher-agent:v2.16.1-rc1" "$STUB_LOG"
  run ! grep -q s3cret "$STUB_LOG"
}

@test "a tree without dev-scripts/quick is not supported" {
  fake_rancher skip_quick
  write_args
  run_build
  [ "$status" -eq 1 ]
  [[ "$output" == *"devnode: unsupported_branch: $SRC has no dev-scripts/quick."* ]] || false
  [ ! -e "$STUB_LOG" ]
}

@test "a second overlapping run stops with a clear message" {
  fake_rancher
  write_args
  hold_lock
  run_build
  [ "$status" -eq 1 ]
  [[ "$output" == *"another devnode run"* ]] || false
  # The failed run must not remove the lock of the live holder.
  [ "$(cat "$DEVNODE_VAR/build.lock/pid")" = "$HOLDER" ]
  [ ! -e "$QUICK_LOG" ]
}

@test "build.sh stops when HEAD differs from the commit" {
  fake_rancher
  write_args commit=0000000000000000000000000000000000000000
  run_build
  [ "$status" -eq 1 ]
  [[ "$output" == *"the clone moved since the preview"* ]] || false
  [ ! -e "$QUICK_LOG" ]
}

@test "a dirty tree stops the build with dirty_tree" {
  fake_rancher
  write_args
  touch "$SRC/mine.txt"
  run_build
  [ "$status" -eq 1 ]
  [[ "$output" == *"devnode: dirty_tree: $SRC has uncommitted changes. Commit them there, then run build again."* ]] || false
  [ ! -e "$QUICK_LOG" ]
  [ ! -e "$STUB_LOG" ]
  [ -e "$SRC/mine.txt" ]
}

@test "a modified tracked file stops the build with dirty_tree" {
  fake_rancher
  write_args
  echo "local change" >>"$SRC/.gitignore"
  run_build
  [ "$status" -eq 1 ]
  [[ "$output" == *"dirty_tree"* ]] || false
  [ ! -e "$QUICK_LOG" ]
}

@test "a missing clone stops the build with no_clone" {
  fake_rancher
  write_args
  rm -rf "$SRC"
  run_build
  [ "$status" -eq 1 ]
  [[ "$output" == *"no_clone"* ]] || false
  [ ! -e "$QUICK_LOG" ]
}

@test "the build keeps local commits and does not fetch or clean" {
  fake_rancher
  git -C "$SRC" -c user.name=test -c user.email=test@example.test \
    commit -q --allow-empty -m "local work"
  COMMIT="$(git -C "$SRC" rev-parse HEAD)"
  write_args
  git -C "$SRC" remote set-url origin "$BATS_TEST_TMPDIR/missing.git"
  echo "ignored.txt" >>"$SRC/.git/info/exclude"
  touch "$SRC/ignored.txt"
  run_build
  [ "$status" -eq 0 ]
  [ "$(git -C "$SRC" rev-parse HEAD)" = "$COMMIT" ]
  [ -e "$SRC/ignored.txt" ]
}

@test "dry run prints the source check as one JSON object and builds nothing" {
  fake_rancher
  write_args
  run --separate-stderr "$REMOTE/build.sh" "$ARGS" --dry-run
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e --arg head "$COMMIT" \
    '(keys | sort) == ["dirty_files", "has_quick", "head"] and .head == $head and .dirty_files == [] and .has_quick == true' >/dev/null
  [ ! -e "$QUICK_LOG" ]
  [ ! -e "$STUB_LOG" ]
  [ ! -e "$DEVNODE_VAR/charts" ]
}

@test "dry run reports a dirty tree and a missing quick script and exits 0" {
  fake_rancher skip_quick
  write_args
  touch "$SRC/mine.txt"
  run --separate-stderr "$REMOTE/build.sh" "$ARGS" --dry-run
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.has_quick == false and (.dirty_files | length) == 1' >/dev/null
}

@test "dry run takes no lock and works while another run holds it" {
  fake_rancher
  write_args
  hold_lock
  run --separate-stderr "$REMOTE/build.sh" "$ARGS" --dry-run
  [ "$status" -eq 0 ]
  [ "$(cat "$DEVNODE_VAR/build.lock/pid")" = "$HOLDER" ]
}

@test "dry run without a clone exits 1 and prints nothing on stdout" {
  fake_rancher
  write_args
  rm -rf "$SRC"
  run --separate-stderr "$REMOTE/build.sh" "$ARGS" --dry-run
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [[ "$stderr" == *"no_clone"* ]] || false
}
