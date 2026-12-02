# shellcheck shell=bash

# Usage: decide_build <version> <commit> <last_build_file>
# Print one of: build, none, warn-same-code, fail-branch-moved.
decide_build() {
  local version="$1" commit="$2" file="$3"
  local tag last_version last_commit last_tag

  tag="$(version_image_tag "$version")"
  [ -e "$file" ] || {
    echo build
    return 0
  }

  # "strings" makes jq -e fail when a field is missing, null, or not a string.
  if ! last_version="$(jq -er '.version | strings' "$file" 2>/dev/null)" ||
    ! last_commit="$(jq -er '.commit | strings' "$file" 2>/dev/null)" ||
    ! last_tag="$(version_image_tag "$last_version" 2>/dev/null)"; then
    die corrupt_state "cannot read version and commit from $file: delete the file and run again"
  fi

  if [ "$tag" = "$last_tag" ] && [ "$commit" = "$last_commit" ]; then
    echo none
  elif [ "$commit" = "$last_commit" ]; then
    echo warn-same-code
  elif [ "$tag" = "$last_tag" ]; then
    echo fail-branch-moved
  else
    echo build
  fi
}
