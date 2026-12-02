# shellcheck shell=bash

# Usage: command_usage <command>
# Print the help text of one command. Each flag starts a line with two spaces.
# Each flag line says "required" or "optional". Each text has an Examples section.
command_usage() {
  case "$1" in
    prepare)
      cat <<USAGE
Usage: devnode prepare [flags]

Create or refresh the VM. Install the tools and start the registry.

Flags:
  --name <n>      optional. Environment name (default: default).
  --provider <p>  optional. Cloud provider (default: $DEVNODE_DEFAULT_PROVIDER).
  --size <s>      optional. VM size (default: $DEVNODE_DEFAULT_SIZE).
  --region <r>    optional. VM region (default: $DEVNODE_DEFAULT_REGION).
  --dry-run       optional. Show the plan and change nothing.
  --yes           optional. Do not ask for confirmation.
  -h, --help      optional. Show this text.

Examples:
  devnode prepare --dry-run
  devnode prepare --name dev1 --size s-8vcpu-16gb --yes
USAGE
      ;;
    clone)
      cat <<USAGE
Usage: devnode clone [flags]

Clone the repo into $DEVNODE_SOURCE_DIR on the VM, or update that clone.
The first clone saves --repo and --branch. A different value later needs --force.

Flags:
  --name <n>      optional. Environment name (default: default).
  --repo <url>    required for the first clone, optional later. Public repo to clone.
  --branch <b>    required for the first clone, optional later. Branch to clone.
  --force         optional. Discard local changes and clone again.
  --dry-run       optional. Show the plan and change nothing.
  --yes           optional. Do not ask for confirmation.
  -h, --help      optional. Show this text.

Examples:
  devnode clone --repo https://github.com/rancher/rancher --branch main
  devnode clone
  devnode clone --force --dry-run
USAGE
      ;;
    build)
      cat <<USAGE
Usage: devnode build --version <v> [flags]

Build the images from the clone in $DEVNODE_SOURCE_DIR. Push them to the registry on the VM.

Flags:
  --version <v>   required. Version of the build.
  --name <n>      optional. Environment name (default: default).
  --dry-run       optional. Show the plan and change nothing.
  --yes           optional. Do not ask for confirmation.
  -h, --help      optional. Show this text.

Examples:
  devnode build --version v2.16.1-rc1
  devnode build --version v2.16.1-rc2 --name dev1 --dry-run
USAGE
      ;;
    deploy)
      cat <<USAGE
Usage: devnode deploy [flags]

Install Rancher or upgrade it. Deploy the last built version.

Flags:
  --name <n>      optional. Environment name (default: default).
  --dry-run       optional. Show the plan and change nothing.
  --yes           optional. Do not ask for confirmation.
  -h, --help      optional. Show this text.

Examples:
  devnode deploy
  devnode deploy --name dev1 --yes
USAGE
      ;;
    apply)
      cat <<USAGE
Usage: devnode apply --version <v> [flags]

Run prepare, clone, build, and deploy in order. Skip the steps that are done.

Flags:
  --version <v>   required. Version of the build.
  --name <n>      optional. Environment name (default: default).
  --provider <p>  optional. Cloud provider (default: $DEVNODE_DEFAULT_PROVIDER).
  --size <s>      optional. VM size (default: $DEVNODE_DEFAULT_SIZE).
  --region <r>    optional. VM region (default: $DEVNODE_DEFAULT_REGION).
  --repo <url>    required for the first run, optional later. Public repo to clone.
  --branch <b>    required for the first run, optional later. Branch to clone.
  --dry-run       optional. Show the plan and change nothing.
  --yes           optional. Do not ask for confirmation.
  -h, --help      optional. Show this text.

Examples:
  devnode apply --version v2.16.1-rc1 --repo https://github.com/rancher/rancher --branch main
  devnode apply --version v2.16.1-rc2 --dry-run
USAGE
      ;;
    destroy)
      cat <<USAGE
Usage: devnode destroy [flags]

Delete the VM, the DNS record, the SSH key, and the local directory.

Flags:
  --name <n>      optional. Environment name (default: default).
  --dry-run       optional. List the resources and change nothing.
  --yes           optional. Do not ask for confirmation.
  -h, --help      optional. Show this text.

Examples:
  devnode destroy --dry-run
  devnode destroy --name dev1 --yes
USAGE
      ;;
    status)
      cat <<USAGE
Usage: devnode status [flags]

Show the state of the environment from the local records. Make no cloud call.

Flags:
  --name <n>      optional. Environment name (default: default).
  -h, --help      optional. Show this text.

Examples:
  devnode status
  devnode --output json status --name dev1
USAGE
      ;;
    list)
      cat <<USAGE
Usage: devnode list

List the environments from the local records. Make no cloud call.

Flags:
  -h, --help      optional. Show this text.

Examples:
  devnode list
  devnode --output json list
USAGE
      ;;
    ssh)
      cat <<USAGE
Usage: devnode ssh [flags] [-- <command>]

Open a shell on the VM, or run one command there.

Flags:
  --name <n>      optional. Environment name (default: default).
  -h, --help      optional. Show this text.

Examples:
  devnode ssh
  devnode ssh --name dev1 -- docker ps
USAGE
      ;;
  esac
}
