# shellcheck shell=bash
# shellcheck disable=SC2034  # The test files use DEVNODE and FIXTURE_BARE.

DEVNODE="$BATS_TEST_DIRNAME/../devnode"

# Ignore the git config of the user. A global commit.gpgsign=true signs every
# fixture commit and breaks parallel runs.
setup_env() {
  export GIT_CONFIG_GLOBAL=/dev/null
  export GIT_CONFIG_NOSYSTEM=1
  export DEVNODE_HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$DEVNODE_HOME"
  # Hide the env file of the user.
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
  PATH="$BATS_TEST_DIRNAME/stubs:$PATH"
  export PATH
}

# Usage: git_fixture <branch>
# Make https://example.test/o/r.git reach a local bare repo with one commit
# on <branch> and one tag.
git_fixture() {
  local bare="$BATS_TEST_TMPDIR/bare.git" work="$BATS_TEST_TMPDIR/work"
  git init -q --bare "$bare"
  git init -q "$work"
  git -C "$work" -c user.name=test -c user.email=test@example.test \
    commit -q --allow-empty -m init
  git -C "$work" tag v0.0.1
  git -C "$work" push -q "$bare" "HEAD:refs/heads/$1" refs/tags/v0.0.1
  FIXTURE_BARE="$bare"
  export GIT_CONFIG_COUNT=1
  export GIT_CONFIG_KEY_0="url.$bare/.insteadOf"
  export GIT_CONFIG_VALUE_0="https://example.test/o/r.git"
}

# Usage: git_fixture_amend <branch>
# Rewrite the commit on <branch> in the bare repo (force push).
# Print the new commit.
git_fixture_amend() {
  local work="$BATS_TEST_TMPDIR/work"
  git -C "$work" -c user.name=test -c user.email=test@example.test \
    commit -q --amend --allow-empty -m "amended"
  git -C "$work" push -q --force "$FIXTURE_BARE" "HEAD:refs/heads/$1"
  git -C "$work" rev-parse HEAD
}

# Usage: git_fixture_commit <branch> <file> <content>
# Commit <file> with <content> on <branch> in the bare repo.
# Print the new commit.
git_fixture_commit() {
  local work="$BATS_TEST_TMPDIR/work"
  printf '%s\n' "$3" >"$work/$2"
  git -C "$work" add "$2"
  git -C "$work" -c user.name=test -c user.email=test@example.test \
    commit -q -m "change $2"
  git -C "$work" push -q "$FIXTURE_BARE" "HEAD:refs/heads/$1"
  git -C "$work" rev-parse HEAD
}

# Usage: make_record <name> <file> <vm_id> [<key> <value> ...]
# Write $DEVNODE_HOME/<name>/<file> with the vm_id and the key and value pairs.
make_record() {
  local name="$1" file="$2" vm_id="$3" json
  shift 3
  json="$(jq -n --arg vm_id "$vm_id" '{vm_id: $vm_id}')"
  while [ $# -ge 2 ]; do
    json="$(jq -c --arg k "$1" --arg v "$2" '.[$k] = $v' <<<"$json")"
    shift 2
  done
  mkdir -p "$DEVNODE_HOME/$name"
  printf '%s\n' "$json" >"$DEVNODE_HOME/$name/$file"
}

# Usage: make_vm <name> [vm_id=vm-1] [ip=203.0.113.7]
# Write a state with one droplet and the outputs, a prepare record, and a key pair.
make_vm() {
  local name="$1" vm_id="${2:-vm-1}" ip="${3:-203.0.113.7}" dir="$DEVNODE_HOME/$1"
  mkdir -p "$dir/ssh"
  jq -n --arg ip "$ip" --arg vm_id "$vm_id" '
    {version: 4,
     resources: [{type: "digitalocean_droplet", name: "vm"}],
     outputs: {ip: {value: $ip}, registry_host: {value: "reg.example.com"},
               ssh_user: {value: "root"}, vm_id: {value: $vm_id}}}' \
    >"$dir/terraform.tfstate"
  echo key >"$dir/ssh/id_ed25519"
  echo pub >"$dir/ssh/id_ed25519.pub"
  make_record "$name" prepare.json "$vm_id"
}
