load helpers

REPO=https://example.test/o/r.git

setup() {
  setup_env
}

# Run resolve_commit in its own shell, so that die does not end the test.
run_resolve() {
  run bash -c \
    '. "$1/lib/log.sh"; . "$1/lib/validate.sh"; . "$1/lib/git.sh"; resolve_commit "$2" "$3"' \
    _ "$BATS_TEST_DIRNAME/.." "$1" "$2"
}

@test "resolve_commit prints the branch tip SHA" {
  git_fixture main
  run_resolve "$REPO" main
  [ "$status" -eq 0 ]
  [ "$output" = "$(git -C "$FIXTURE_BARE" rev-parse refs/heads/main)" ]
  [[ "$output" =~ ^[0-9a-f]{40}$ ]]
}

@test "resolve_commit accepts a branch name with a slash" {
  git_fixture feature/my-fix
  run_resolve "$REPO" feature/my-fix
  [ "$status" -eq 0 ]
  [ "$output" = "$(git -C "$FIXTURE_BARE" rev-parse refs/heads/feature/my-fix)" ]
}

@test "resolve_commit fails when the branch does not exist" {
  git_fixture main
  run_resolve "$REPO" gone
  [ "$status" -eq 1 ]
  [[ "$output" == *"branch 'gone' not found in $REPO"* ]]
}

@test "resolve_commit does not match a tag with the branch name" {
  git_fixture main
  run_resolve "$REPO" v0.0.1
  [ "$status" -eq 1 ]
  [[ "$output" == *"not found"* ]]
}

@test "resolve_commit reports branch_not_found in JSON mode" {
  git_fixture main
  export DEVNODE_OUTPUT=json
  run_resolve "$REPO" gone
  [ "$status" -eq 1 ]
  [ "$(echo "$output" | jq -r .error.code)" = "branch_not_found" ]
}

@test "resolve_commit fails fast when the repo is unreachable" {
  export DEVNODE_OUTPUT=json
  local start=$SECONDS
  run_resolve https://example.test/o/missing.git main
  [ "$status" -eq 1 ]
  [ $((SECONDS - start)) -lt 10 ]
  [ "$(echo "$output" | jq -r .error.code)" = "repo_unreachable" ]
}

@test "resolve_commit rejects an invalid branch before it calls git" {
  run_resolve "$REPO" "-rf"
  [ "$status" -eq 1 ]
  [[ "$output" == *"invalid branch"* ]]
}

@test "resolve_commit rejects an invalid repo before it calls git" {
  run_resolve "/local/path" main
  [ "$status" -eq 1 ]
  [[ "$output" == *"invalid repo"* ]]
}

@test "resolve_commit does not change the repo" {
  git_fixture main
  local before after
  before=$(git -C "$FIXTURE_BARE" for-each-ref; find "$FIXTURE_BARE/objects" | sort)
  run_resolve "$REPO" main
  [ "$status" -eq 0 ]
  after=$(git -C "$FIXTURE_BARE" for-each-ref; find "$FIXTURE_BARE/objects" | sort)
  [ "$before" = "$after" ]
}
