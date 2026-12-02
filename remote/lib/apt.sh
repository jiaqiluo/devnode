# shellcheck shell=bash

# This file runs on the VM, where lib/log.sh does not exist.
# Do not call die here. The caller turns status 1 into an error.
# It needs DEVNODE_APT_LOCK_TIMEOUT from config.sh.

# Usage: apt_get <apt-get arguments>
# apt-get waits for the dpkg lock instead of failing at once.
apt_get() {
  apt-get -o "DPkg::Lock::Timeout=$DEVNODE_APT_LOCK_TIMEOUT" "$@"
}

apt_locks_free() {
  ! fuser /var/lib/dpkg/lock /var/lib/dpkg/lock-frontend /var/lib/apt/lists/lock >/dev/null 2>&1
}

# Wait until no process holds an apt lock.
# Without fuser the check always passes, so a missing fuser is an error.
wait_for_apt() {
  local waited=0
  if ! command -v fuser >/dev/null 2>&1; then
    echo "devnode: fuser is missing. Install the package psmisc." >&2
    return 1
  fi
  while ! apt_locks_free; do
    if [ "$waited" -ge "$DEVNODE_APT_LOCK_TIMEOUT" ]; then
      echo "devnode: an apt lock is still held after $DEVNODE_APT_LOCK_TIMEOUT seconds" >&2
      return 1
    fi
    sleep 5
    waited=$((waited + 5))
  done
}

# The timers start the services again, so stop the timers first.
# A unit that does not exist is not an error.
stop_background_apt() {
  systemctl stop apt-daily.timer apt-daily-upgrade.timer || true
  systemctl stop unattended-upgrades.service apt-daily.service apt-daily-upgrade.service || true
}
