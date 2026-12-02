# shellcheck shell=bash

# This file also runs on the VM, where lib/log.sh does not exist.
# Do not call die here. The caller turns status 1 into an error.
# This file never runs git pull, git push, or git tag.

# Usage: source_validate_args <repo> <branch>
source_validate_args() {
  local repo="$1" branch="$2"
  if [[ "$repo" != https://* ]] || [[ "$repo" =~ [[:space:]] ]]; then
    echo "devnode: the repo must start with https:// and hold no whitespace" >&2
    return 1
  fi
  if [[ ! "$branch" =~ ^[A-Za-z0-9._/-]+$ ]] || [[ "$branch" == -* ]]; then
    echo "devnode: the branch has a character that devnode does not accept" >&2
    return 1
  fi
}

# Usage: source_decide <dir> <repo> <branch> <recorded_commit> <force: 0|1> <reclone: 0|1>
# Print one JSON object. This function never changes the working tree.
source_decide() {
  local dir="$1" repo="$2" branch="$3" recorded="$4" force="$5" reclone="$6"
  local ref="refs/remotes/origin/$branch" action="" head="" tip="" changed="" local_commits=""
  if [ -e "$dir/.git" ]; then
    head="$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)"
    changed="$(git -C "$dir" status --porcelain)" || return 1
    changed="$(printf '%s\n' "$changed" | sed -n "1,50p")"
    # Without a valid clone record the wrapper cannot tell that --repo changed.
    if [ "$force" = 1 ] && [ "$(git -C "$dir" config --get remote.origin.url || true)" != "$repo" ]; then
      reclone=1
    fi
  fi
  if [ "$reclone" = 1 ] || [ ! -e "$dir" ] || { [ ! -e "$dir/.git" ] && [ "$force" = 1 ]; }; then
    action=clone
  elif [ ! -e "$dir/.git" ]; then
    action=clone_unknown
  else
    GIT_TERMINAL_PROMPT=0 git -C "$dir" fetch --no-tags origin \
      "+refs/heads/$branch:$ref" >&2 || {
      echo "devnode: cannot fetch $branch in $dir" >&2
      return 1
    }
    tip="$(git -C "$dir" rev-parse --verify "$ref")" || return 1
    local_commits="$(git -C "$dir" log --format='%h %s' "$tip..HEAD" | sed -n "1,20p")"
    if [ "$force" = 1 ]; then
      action=force
    elif [ -z "$recorded" ]; then
      action=clone_unknown
    elif ! git -C "$dir" cat-file -e "$recorded^{commit}" 2>/dev/null; then
      action=clone_missing_commit
    elif git -C "$dir" merge-base --is-ancestor "$tip" HEAD; then
      action=up-to-date
    elif [ -z "$(git -C "$dir" status --porcelain)" ] &&
      git -C "$dir" merge-base --is-ancestor HEAD "$tip"; then
      action=fast-forward
    else
      action=clone_diverged
    fi
  fi
  jq -n --arg action "$action" --arg head "$head" --arg tip "$tip" \
    --arg changed "$changed" --arg commits "$local_commits" \
    '{action: $action, head: $head, tip: $tip,
      changed_files: ($changed | split("\n") | map(select(. != ""))),
      local_commits: ($commits | split("\n") | map(select(. != "")))}'
}

# Usage: source_apply <dir> <repo> <branch> <action>
# The action is clone, fast-forward, or force. source_decide fetched the tip before.
source_apply() {
  local dir="$1" repo="$2" branch="$3" action="$4"
  local ref="refs/remotes/origin/$branch"
  case "$action" in
  clone)
    rm -rf "$dir.new"
    if ! source_clone_into "$dir.new" "$repo" "$branch"; then
      rm -rf "$dir.new"
      return 1
    fi
    rm -rf "$dir" || return 1
    mv "$dir.new" "$dir" || return 1
    ;;
  fast-forward)
    git -C "$dir" checkout --detach "$ref" || return 1
    ;;
  force)
    git -C "$dir" checkout --force --detach "$ref" || return 1
    git -C "$dir" clean -fdx || return 1
    ;;
  *)
    echo "devnode: unknown source action $action" >&2
    return 1
    ;;
  esac
}

# Usage: source_clone_into <dir> <repo> <branch>
source_clone_into() {
  local dir="$1" repo="$2" branch="$3"
  GIT_TERMINAL_PROMPT=0 git clone --no-tags -- "$repo" "$dir" || return 1
  GIT_TERMINAL_PROMPT=0 git -C "$dir" fetch --no-tags origin \
    "+refs/heads/$branch:refs/remotes/origin/$branch" || return 1
  git -C "$dir" checkout --detach "refs/remotes/origin/$branch" || return 1
}

# Usage: source_check <dir>
# Print {"head","dirty_files":[],"has_quick"}. Return 1 when <dir> is not a git repo.
source_check() {
  local dir="$1" head dirty has_quick=false
  [ -e "$dir/.git" ] || return 1
  head="$(git -C "$dir" rev-parse HEAD)" || return 1
  dirty="$(git -C "$dir" status --porcelain)" || return 1
  dirty="$(printf '%s\n' "$dirty" | sed -n "1,50p")"
  [ ! -f "$dir/dev-scripts/quick" ] || has_quick=true
  jq -n --arg head "$head" --arg dirty "$dirty" --argjson quick "$has_quick" \
    '{head: $head, dirty_files: ($dirty | split("\n") | map(select(. != ""))), has_quick: $quick}'
}
