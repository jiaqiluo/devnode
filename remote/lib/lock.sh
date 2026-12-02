# shellcheck shell=bash

# This file also runs on the VM, where lib/log.sh does not exist.
# Do not call die here. The caller turns status 1 into an error.

# Usage: lock_acquire <lockdir>
lock_acquire() {
  local lockdir="$1" pid re='^[0-9]+$'
  local tries=0
  while ! mkdir "$lockdir" 2>/dev/null; do
    # mkdir failed and no lock directory exists, so retries cannot help.
    if [ ! -d "$lockdir" ]; then
      echo "devnode: cannot create lock $lockdir" >&2
      return 1
    fi
    pid="$(cat "$lockdir/pid" 2>/dev/null || true)"
    # The holder writes the PID right after mkdir. Wait a short time for it.
    if [ -z "$pid" ] && [ -d "$lockdir" ] && [ "$tries" -lt 20 ]; then
      tries=$((tries + 1))
      sleep 0.1
      continue
    fi
    if [[ "$pid" =~ $re ]] && kill -0 "$pid" 2>/dev/null; then
      echo "devnode: another devnode run holds $lockdir (pid $pid)" >&2
      return 1
    fi
    # Rename first. Only one process wins the rename of a stale lock.
    if mv "$lockdir" "$lockdir.stale.$$" 2>/dev/null; then
      rm -rf "$lockdir.stale.$$"
    elif [ -d "$lockdir" ]; then
      # Another process that won the rename removes the directory. Retry only then.
      echo "devnode: cannot remove stale lock $lockdir" >&2
      return 1
    fi
  done
  echo "$$" >"$lockdir/pid"
}

# Usage: lock_release <lockdir>
lock_release() {
  rm -rf "$1"
}
