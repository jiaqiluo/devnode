# shellcheck shell=bash

# Print the version with exactly one leading v, as used in image tags.
version_image_tag() {
  validate_version "$1"
  printf 'v%s\n' "${1#v}"
}

# Print the version without the leading v, as used for the chart version.
version_chart() {
  validate_version "$1"
  printf '%s\n' "${1#v}"
}
