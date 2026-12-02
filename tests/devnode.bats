load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
}

@test "no arguments exits 1 and prints usage" {
  run "$DEVNODE"
  [ "$status" -eq 1 ]
  [[ "${lines[0]}" == Usage:* ]]
}

@test "help exits 0 and prints usage" {
  run "$DEVNODE" help
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == Usage:* ]]
}

@test "help text is the same as the no-argument text" {
  run "$DEVNODE" help
  help_out="$output"
  run "$DEVNODE"
  [ "$output" = "$help_out" ]
}

@test "usage lists the ten commands and the source directory" {
  local source_dir
  source_dir="$(. "$BATS_TEST_DIRNAME/../remote/lib/config.sh" && printf '%s' "$DEVNODE_SOURCE_DIR")"
  [ -n "$source_dir" ]
  run "$DEVNODE" help
  [ "$status" -eq 0 ]
  for command in prepare clone build deploy apply destroy status list ssh help; do
    echo "$output" | grep -qE "^  $command  " || {
      echo "usage has no line for $command"
      false
    }
  done
  [[ "$output" == *"$source_dir"* ]] || false
}

@test "the source directory line follows the clone line" {
  local source_dir next
  source_dir="$(. "$BATS_TEST_DIRNAME/../remote/lib/config.sh" && printf '%s' "$DEVNODE_SOURCE_DIR")"
  run "$DEVNODE" help
  next="$(echo "$output" | grep -A1 '^  clone  ' | tail -n 1)"
  [[ "$next" == *"$source_dir"* ]] || false
}

@test "plan is an unknown command and the message names apply --dry-run" {
  run "$DEVNODE" plan
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown command 'plan'. Use 'devnode apply --dry-run' to preview."* ]] || false
  run "$DEVNODE" --output json plan
  [ "$status" -eq 1 ]
  [ "$(echo "$output" | jq -r .error.code)" = "unknown_command" ]
  [ "$(echo "$output" | jq -r .error.message)" = "unknown command 'plan'. Use 'devnode apply --dry-run' to preview." ]
}

@test "unknown command exits 1" {
  run "$DEVNODE" bogus
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown command 'bogus'"* ]]
}

@test "json output mode prints a JSON error" {
  run "$DEVNODE" --output json bogus
  [ "$status" -eq 1 ]
  echo "$output" | jq -e .error.code
  [ "$(echo "$output" | jq -r .error.code)" = "unknown_command" ]
}

@test "invalid --output value fails" {
  run "$DEVNODE" --output xml help
  [ "$status" -eq 1 ]
  [[ "$output" == *"--output"* ]]
}

@test "works through a symlink" {
  ln -s "$DEVNODE" "$BATS_TEST_TMPDIR/devnode-link"
  run "$BATS_TEST_TMPDIR/devnode-link" help
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == Usage:* ]]
}

@test "--output after -- belongs to the remote command" {
  export STUB_LOG="$BATS_TEST_TMPDIR/ssh.log"
  : >"$STUB_LOG"
  mkdir -p "$DEVNODE_HOME/default/ssh"
  echo '{"version":4,"resources":[{"type":"t","name":"n"}]}' \
    >"$DEVNODE_HOME/default/terraform.tfstate"
  run "$DEVNODE" --output text ssh -- cmd --output x
  [ "$status" -eq 0 ]
  [ "$(tail -n 3 "$STUB_LOG")" = $'cmd\n--output\nx' ]
}

@test "devnode runs when another shell starts it, and keeps its arguments" {
  for shell in sh zsh; do
    command -v "$shell" >/dev/null || continue
    run "$shell" "$DEVNODE" --output json list
    [ "$status" -eq 0 ]
    echo "$output" | jq -e '. == {environments: []}'
    run "$shell" "$DEVNODE" status --name nope
    [ "$status" -eq 1 ]
    [[ "$output" == *"environment 'nope' has no VM"* ]] || false
  done
}

@test "devnode runs when the environment exports SHELLOPTS=posix" {
  run env SHELLOPTS=posix "$DEVNODE" --output json list
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {environments: []}'
}

@test "-h and --help print the usage text of each command and exit 0" {
  local command flag
  for command in prepare clone build deploy apply destroy status list ssh; do
    for flag in -h --help; do
      run "$DEVNODE" "$command" "$flag"
      [ "$status" -eq 0 ]
      [ "${lines[0]}" = "Usage: devnode $command" ] || [[ "${lines[0]}" == "Usage: devnode $command "* ]] || {
        echo "$command $flag: ${lines[0]}"
        false
      }
    done
  done
}

@test "command help needs no environment, no credentials, and ignores other flags" {
  unset DIGITALOCEAN_TOKEN DEVNODE_DOMAIN
  run "$DEVNODE" build --bogus --help
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "Usage: devnode build "* ]] || false
  run "$DEVNODE" --output json clone -h
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "Usage: devnode clone "* ]] || false
}

@test "command help stops at -- so ssh passes -h to the remote command" {
  run "$DEVNODE" ssh -- ls -h
  [ "$status" -ne 0 ]
  [[ "$output" != *"Usage: devnode ssh"* ]] || false
}

@test "command help names the source directory for clone and each flag of the command" {
  local source_dir
  source_dir="$(. "$BATS_TEST_DIRNAME/../remote/lib/config.sh" && printf '%s' "$DEVNODE_SOURCE_DIR")"
  run "$DEVNODE" clone --help
  [[ "$output" == *"$source_dir"* ]] || false
  for flag in --name --repo --branch --force --dry-run --yes; do
    [[ "$output" == *"  $flag"* ]] || {
      echo "clone help has no $flag"
      false
    }
  done
}

@test "command help marks every flag as required or optional" {
  local command line
  for command in prepare clone build deploy apply destroy status list ssh; do
    run "$DEVNODE" "$command" --help
    [ "$status" -eq 0 ]
    while IFS= read -r line; do
      [[ "$line" == *"required"* || "$line" == *"optional"* ]] || {
        echo "$command: no required or optional in: $line"
        false
      }
    done < <(echo "$output" | grep -E '^  -')
  done
}

@test "build and apply help mark --version as required" {
  local command
  for command in build apply; do
    run "$DEVNODE" "$command" --help
    echo "$output" | grep -E '^  --version .* required\.' || {
      echo "$command help does not mark --version as required"
      false
    }
  done
}

@test "command help has examples that use only the flags of the command" {
  local command example flag
  for command in prepare clone build deploy apply destroy status list ssh; do
    run "$DEVNODE" "$command" --help
    [ "$status" -eq 0 ]
    local help="$output" examples
    examples="$(echo "$help" | sed -n '/^Examples:/,$p' | grep -E '^  devnode ')" || {
      echo "$command help has no examples"
      false
    }
    while IFS= read -r example; do
      [[ "$example" == "  devnode "* ]]
      [[ "$example" == *" $command"* ]] || {
        echo "$command example does not run $command: $example"
        false
      }
      for flag in $(echo "${example%% -- *}" | grep -oE -e '--[a-z][a-z-]*'); do
        [ "$flag" = --output ] && continue
        echo "$help" | grep -qE "^  $flag " || {
          echo "$command example uses $flag, which the help does not list: $example"
          false
        }
      done
    done <<<"$examples"
  done
}
