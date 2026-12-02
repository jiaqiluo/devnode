load helpers

setup() {
  setup_env
}

# Run one version function in its own shell, so that die does not end the test.
run_version() {
  run bash -c \
    '. "$1/lib/log.sh"; . "$1/lib/validate.sh"; . "$1/lib/version.sh"; "$2" "$3"' \
    _ "$BATS_TEST_DIRNAME/.." "$1" "$2"
}

@test "version_image_tag adds one leading v" {
  run_version version_image_tag 2.16.1-rc1
  [ "$status" -eq 0 ]
  [ "$output" = "v2.16.1-rc1" ]
}

@test "version_image_tag keeps an existing leading v" {
  run_version version_image_tag v2.16.1-rc1
  [ "$status" -eq 0 ]
  [ "$output" = "v2.16.1-rc1" ]
}

@test "version_chart removes the leading v" {
  run_version version_chart v2.16.1-rc1
  [ "$status" -eq 0 ]
  [ "$output" = "2.16.1-rc1" ]
}

@test "version_chart keeps a version without v" {
  run_version version_chart 2.16.1-rc1
  [ "$status" -eq 0 ]
  [ "$output" = "2.16.1-rc1" ]
}

@test "version_chart rejects build metadata" {
  run_version version_chart v2.16.1+x
  [ "$status" -eq 1 ]
}

@test "version_image_tag rejects build metadata" {
  run_version version_image_tag v2.16.1+x
  [ "$status" -eq 1 ]
}

@test "version functions reject a double leading v" {
  run_version version_image_tag vv2.16.1
  [ "$status" -eq 1 ]
  run_version version_chart vv2.16.1
  [ "$status" -eq 1 ]
}
