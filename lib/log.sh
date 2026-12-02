# shellcheck shell=bash

die() {
  local code="$1" message="$2"
  if [ "${DEVNODE_OUTPUT:-text}" = "json" ]; then
    jq -cn --arg code "$code" --arg message "$message" \
      '{error: {code: $code, message: $message}}' >&2
  else
    echo "devnode: $message" >&2
  fi
  exit 1
}

warn() {
  echo "warning: $1" >&2
}

# Usage: format_duration <seconds>
format_duration() {
  local s="$1"
  if [ "$s" -lt 60 ]; then
    printf '%ds' "$s"
  elif [ "$s" -lt 3600 ]; then
    printf '%dm%02ds' $((s / 60)) $((s % 60))
  else
    printf '%dh%02dm%02ds' $((s / 3600)) $((s % 3600 / 60)) $((s % 60))
  fi
}

# Usage: elapsed_footer [exit_status]
# Print the run time on standard error. SECONDS counts from the start of the script.
# JSON mode prints nothing, because standard error holds only the JSON error there.
elapsed_footer() {
  local rc="${1:-$?}"
  [ "${DEVNODE_OUTPUT:-text}" = text ] || return 0
  if [ "$rc" -eq 0 ]; then
    echo "Time: $(format_duration "$SECONDS")" >&2
  else
    echo "Time: $(format_duration "$SECONDS") (failed)" >&2
  fi
}

# Usage: frame_line [title]
# Print one line of 72 characters on standard error. With a title, the line starts with it.
# JSON mode prints nothing, because standard error holds only JSON there.
frame_line() {
  local head="" pad used=0
  [ "${DEVNODE_OUTPUT:-text}" = text ] || return 0
  if [ -n "${1:-}" ]; then
    head="── $1 "
    # The head is the title plus four characters.
    used=$((${#1} + 4))
  fi
  printf -v pad '%*s' $((72 - used)) ''
  echo "$head${pad// /─}" >&2
}

# Usage: framed <title> <command> [args...]
# Run the command between a title line and a closing line. Send its output to
# standard error. Print the closing line also when the command fails.
# A frame inside a frame adds no lines. The outer frame holds that output.
framed() {
  local title="$1" rc=0
  shift
  if [ -n "${DEVNODE_IN_FRAME:-}" ]; then
    "$@" >&2
    return
  fi
  DEVNODE_IN_FRAME=1
  frame_line "$title"
  "$@" >&2 || rc=$?
  frame_line
  unset DEVNODE_IN_FRAME
  return "$rc"
}
