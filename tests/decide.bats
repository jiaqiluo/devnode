load helpers

SHA_A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
SHA_B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

setup() {
  setup_env
  LAST="$BATS_TEST_TMPDIR/last-build.json"
}

write_last() {
  printf '{"version":"%s","commit":"%s"}\n' "$1" "$2" >"$LAST"
}

# Run decide_build in its own shell, so that die does not end the test.
run_decide() {
  run bash -c \
    '. "$1/lib/log.sh"; . "$1/lib/validate.sh"; . "$1/lib/version.sh"; . "$1/lib/decide.sh"; decide_build "$2" "$3" "$4"' \
    _ "$BATS_TEST_DIRNAME/.." "$1" "$2" "$3"
}

@test "decide_build prints build when the file is missing" {
  run_decide v2.16.1-rc1 "$SHA_A" "$LAST"
  [ "$status" -eq 0 ]
  [ "$output" = "build" ]
}

@test "decide_build prints build when version and commit differ" {
  write_last v2.16.0 "$SHA_A"
  run_decide v2.16.1-rc1 "$SHA_B" "$LAST"
  [ "$status" -eq 0 ]
  [ "$output" = "build" ]
}

@test "decide_build prints none when version and commit are equal" {
  write_last v2.16.1-rc1 "$SHA_A"
  run_decide v2.16.1-rc1 "$SHA_A" "$LAST"
  [ "$status" -eq 0 ]
  [ "$output" = "none" ]
}

@test "decide_build prints warn-same-code when only the version differs" {
  write_last v2.16.0 "$SHA_A"
  run_decide v2.16.1-rc1 "$SHA_A" "$LAST"
  [ "$status" -eq 0 ]
  [ "$output" = "warn-same-code" ]
}

@test "decide_build prints fail-branch-moved when only the commit differs" {
  write_last v2.16.1-rc1 "$SHA_A"
  run_decide v2.16.1-rc1 "$SHA_B" "$LAST"
  [ "$status" -eq 0 ]
  [ "$output" = "fail-branch-moved" ]
}

@test "decide_build compares versions in image-tag form" {
  write_last v2.16.1-rc1 "$SHA_A"
  run_decide 2.16.1-rc1 "$SHA_A" "$LAST"
  [ "$status" -eq 0 ]
  [ "$output" = "none" ]
}

@test "decide_build accepts a stored version without v" {
  write_last 2.16.1-rc1 "$SHA_A"
  run_decide v2.16.1-rc1 "$SHA_A" "$LAST"
  [ "$status" -eq 0 ]
  [ "$output" = "none" ]
}

@test "decide_build dies with the path when the file is not JSON" {
  echo "not json" >"$LAST"
  run_decide v2.16.1-rc1 "$SHA_A" "$LAST"
  [ "$status" -eq 1 ]
  [[ "$output" == *"$LAST"* ]] || false
  [[ "$output" == *"delete"* ]]
}

@test "decide_build dies when the file lacks version" {
  echo "{\"commit\":\"$SHA_A\"}" >"$LAST"
  run_decide v2.16.1-rc1 "$SHA_A" "$LAST"
  [ "$status" -eq 1 ]
  [[ "$output" == *"$LAST"* ]]
}

@test "decide_build dies when the file lacks commit" {
  echo '{"version":"v2.16.1-rc1"}' >"$LAST"
  run_decide v2.16.1-rc1 "$SHA_A" "$LAST"
  [ "$status" -eq 1 ]
  [[ "$output" == *"$LAST"* ]]
}

@test "decide_build dies when a field is not a string" {
  echo "{\"version\":null,\"commit\":\"$SHA_A\"}" >"$LAST"
  run_decide v2.16.1-rc1 "$SHA_A" "$LAST"
  [ "$status" -eq 1 ]
  [[ "$output" == *"$LAST"* ]]
}
