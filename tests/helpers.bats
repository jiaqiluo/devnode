load helpers

bats_require_minimum_version 1.5.0

# Set signing in a global config file before setup_env runs.
# A fixture commit fails when it reads this file.
set_signing_config() {
  local cfg="$BATS_TEST_TMPDIR/outer.gitconfig"
  printf '[commit]\n\tgpgsign = true\n[user]\n\tsigningkey = nonexistent\n' >"$cfg"
  export GIT_CONFIG_GLOBAL="$cfg"
  printf '[probe]\n\tvalue = system\n' >"$BATS_TEST_TMPDIR/system.gitconfig"
  export GIT_CONFIG_SYSTEM="$BATS_TEST_TMPDIR/system.gitconfig"
}

setup() {
  set_signing_config
  setup_env
}

@test "git_fixture succeeds and makes an unsigned commit when the outer config signs" {
  git_fixture main
  run git -C "$BATS_TEST_TMPDIR/work" log -1 --format=%G?
  [ "$status" -eq 0 ]
  [ "$output" = "N" ]
}

@test "setup_env hides the global git config" {
  run git config --global --list
  [ "$status" -ne 0 ] || [ -z "$output" ]
  run ! git config --get commit.gpgsign
}

@test "setup_env hides the system git config" {
  run ! git config --get probe.value
}

@test "git config --system --list is empty after setup_env" {
  unset GIT_CONFIG_SYSTEM
  run git config --system --list
  [ "$status" -ne 0 ] || [ -z "$output" ]
}

@test "setup_env exports the hermetic git variables" {
  [ "$GIT_CONFIG_GLOBAL" = "/dev/null" ]
  [ "$GIT_CONFIG_NOSYSTEM" = "1" ]
}

@test "git_fixture still maps the example URL to the bare repo" {
  git_fixture main
  run git ls-remote https://example.test/o/r.git
  [ "$status" -eq 0 ]
  [[ "$output" == *"refs/heads/main"* ]] || false
}

@test "git_fixture_amend works when the outer config signs" {
  git_fixture main
  old="$(git -C "$FIXTURE_BARE" rev-parse refs/heads/main)"
  run git_fixture_amend main
  [ "$status" -eq 0 ]
  [ "$output" != "$old" ]
  [ "$(git -C "$FIXTURE_BARE" rev-parse refs/heads/main)" = "$output" ]
}

@test "git_fixture_commit works when the outer config signs" {
  git_fixture main
  run git_fixture_commit main f.txt hello
  [ "$status" -eq 0 ]
  [ "$(git -C "$FIXTURE_BARE" rev-parse refs/heads/main)" = "$output" ]
  run git -C "$BATS_TEST_TMPDIR/work" log -1 --format=%G?
  [ "$output" = "N" ]
}
