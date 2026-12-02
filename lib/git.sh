# shellcheck shell=bash

# Usage: resolve_commit <repo> <branch>
# Print the SHA of refs/heads/<branch>. Read only. Fetch no tags.
resolve_commit() {
  local repo="$1" branch="$2" out err err_file sha
  validate_repo "$repo"
  validate_branch "$branch"
  err_file=$(mktemp)
  if ! out=$(GIT_TERMINAL_PROMPT=0 git ls-remote -- "$repo" "refs/heads/$branch" 2>"$err_file"); then
    err=$(head -n 1 "$err_file")
    rm -f "$err_file"
    die repo_unreachable "cannot reach $repo: $err"
  fi
  rm -f "$err_file"
  # The ls-remote pattern also matches longer ref names, so match the name exactly.
  sha=$(printf '%s\n' "$out" | awk -v ref="refs/heads/$branch" '$2 == ref { print $1; exit }')
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] ||
    die branch_not_found "branch '$branch' not found in $repo"
  printf '%s\n' "$sha"
}
