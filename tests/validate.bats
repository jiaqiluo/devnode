load helpers

setup() {
  setup_env
  FAKE_ROOT="$BATS_TEST_TMPDIR/root"
  mkdir -p "$FAKE_ROOT/infra/digitalocean"
  HOSTILE=(
    ""
    "a b"
    "a;b"
    'a$(id)'
    'a`id`'
    'a"b'
    "a'b"
    "-rf"
    "a&&b"
    $'a\nb'
    $'a\n'
  )
}

# Run one validator in its own shell, so that die does not end the test.
run_validator() {
  run env DEVNODE_ROOT="$FAKE_ROOT" bash -c \
    '. "$1/lib/log.sh"; . "$1/lib/validate.sh"; "$2" "$3"' \
    _ "$BATS_TEST_DIRNAME/.." "$1" "$2"
}

assert_good() {
  local fn="$1" value
  shift
  for value in "$@"; do
    run_validator "$fn" "$value"
    if [ "$status" -ne 0 ]; then
      echo "$fn rejected good value '$value': $output" >&2
      return 1
    fi
  done
}

# Usage: assert_bad <function> <field> <value>...
assert_bad() {
  local fn="$1" field="$2" value
  shift 2
  for value in "$@"; do
    run_validator "$fn" "$value"
    if [ "$status" -ne 1 ]; then
      echo "$fn accepted bad value '$value'" >&2
      return 1
    fi
    if [[ "$output" != *"invalid $field "* ]]; then
      echo "$fn message for '$value' does not name the field: $output" >&2
      return 1
    fi
  done
}

@test "validate_name accepts good names" {
  assert_good validate_name dev1 a 0a my-env "$(printf 'a%.0s' {1..32})"
}

@test "validate_name rejects bad names" {
  assert_bad validate_name name "${HOSTILE[@]}" Dev -dev dev_1 "$(printf 'a%.0s' {1..33})"
}

@test "validate_repo accepts good URLs" {
  assert_good validate_repo \
    https://github.com/my-user/rancher.git \
    https://github.com/my-user/rancher \
    https://github.com/rancher/rancher.git
}

@test "validate_repo rejects bad URLs" {
  assert_bad validate_repo repo "${HOSTILE[@]}" \
    https://github.com/a \
    https://github.com/a/b/c \
    "https://github.com/a/b;id" \
    $'https://github.com/a/b\n' \
    https://github.com/a/b.git/
}

@test "validate_repo explains that only public https URLs work" {
  local value
  for value in http://github.com/a/b git@github.com:a/b.git ssh://git@github.com/a/b.git; do
    run_validator validate_repo "$value"
    [ "$status" -eq 1 ]
    [[ "$output" == *"invalid repo "* ]] || false
    [[ "$output" == *"only public https URLs are supported"* ]] || false
  done
}

@test "validate_branch accepts good branches" {
  assert_good validate_branch my-fix feature/my-fix release/v2.16 fix_1.2 main
}

@test "validate_branch rejects bad branches" {
  assert_bad validate_branch branch "${HOSTILE[@]}" a..b a//b /a a/ a/..
}

@test "validate_version accepts good versions" {
  assert_good validate_version v2.16.1-rc1 2.16.1-rc1 2.16.1 v2.16.1 v2.16.1-alpha.1
}

@test "validate_version rejects bad versions" {
  assert_bad validate_version version "${HOSTILE[@]}" 2.16 latest v2.16 v2.16.1- 2.16.1-rc_1
}

@test "validate_version explains why build metadata is rejected" {
  run_validator validate_version v2.16.1+abc
  [ "$status" -eq 1 ]
  [[ "$output" == *"invalid version "* ]] || false
  [[ "$output" == *"build metadata is not allowed in image tags"* ]]
}

@test "validate_provider accepts a provider with an infra directory" {
  assert_good validate_provider digitalocean
}

@test "validate_provider rejects bad providers" {
  assert_bad validate_provider provider "${HOSTILE[@]}" nope Digitalocean
}

@test "validate_provider rejects a path-like value" {
  mkdir -p "$FAKE_ROOT/other"
  assert_bad validate_provider provider ../other ./digitalocean digitalocean/
}

@test "validate_size accepts good sizes" {
  assert_good validate_size s-4vcpu-8gb s-2vcpu-4gb
}

@test "validate_size rejects bad sizes" {
  assert_bad validate_size size "${HOSTILE[@]}" S-4vcpu s_4 a.b
}

@test "validate_region accepts good regions" {
  assert_good validate_region sfo3 nyc1
}

@test "validate_region rejects bad regions" {
  assert_bad validate_region region "${HOSTILE[@]}" SFO3 sfo_3 a.b
}

@test "the error value is printed with %q" {
  run_validator validate_name 'a b'
  [[ "$output" == *"invalid name a\\ b: "* ]]
}

@test "json output carries the invalid_<field> code" {
  run env DEVNODE_OUTPUT=json DEVNODE_ROOT="$FAKE_ROOT" bash -c \
    '. "$1/lib/log.sh"; . "$1/lib/validate.sh"; validate_name "a b"' \
    _ "$BATS_TEST_DIRNAME/.."
  [ "$status" -eq 1 ]
  [ "$(echo "$output" | jq -r .error.code)" = "invalid_name" ]
}
