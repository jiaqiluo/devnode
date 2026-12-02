---
name: devnode
description: Use when the user wants to build Rancher from a public repo branch on a cloud VM, deploy it to a k3d cluster, update it after a new push or an edit on the VM, check it, or delete it with the devnode command.
---

# devnode

devnode builds Rancher from a public repo branch on a VM. It deploys the result to k3d.
The user sets the version. devnode never picks one.

devnode has four steps. Each step is a command: `devnode prepare`, `devnode clone`, `devnode build`, and `devnode deploy`. `devnode apply` runs all four and skips the steps that are done.
Every command that changes something has `--dry-run` and asks for confirmation. `--yes` skips the question.

## Rules

1. Ask the user for the repo URL, the branch, and the version. Never invent a version. The version looks like `v2.16.1-rc1`. The repo must be public.
2. Run the preview first and show all of it to the user, with every warning:
   `devnode apply --dry-run --output json --repo https://github.com/my-user/rancher --branch <branch> --version <version>`
   - Later runs need only `devnode apply --dry-run --output json --version <version>`. devnode remembers the repo, the branch, the provider, the size, and the region.
   - To preview one step, add `--dry-run` to `devnode prepare`, `devnode clone`, `devnode build --version <version>`, or `devnode deploy`.
   - Read `steps`, `warnings`, `dockerhub`, and `terraform` in the JSON. Each step has a `status` (`needed` or `done`) and a `reason`.
   - `dockerhub` is `false` when the images do not go to Docker Hub. Tell the user.
   - A step that is `done` has nothing to do. For a `build` that is `done` with a warning, the version changed and the clone did not. Ask the user if they forgot to commit or to run `devnode clone`.
3. Run the same command with `--yes` and without `--dry-run` only after the user agrees to the preview. A first build takes about 21 minutes. The VM setup and the deploy take more time. Pass `--output json` to get `{"environment","ran":[],"skipped":[]}` on stdout. The preview goes to stderr.
4. Run `devnode status --output json`. Report `rancher_url` to the user.
5. Run `devnode destroy --yes` only when the user asks. The VM costs about $0.07 an hour until then.
6. Never run `git push` or `git tag`. devnode never needs them.
7. Never print `DIGITALOCEAN_TOKEN`, `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN`, or `DOCKERHUB_NAMESPACE`. If `DIGITALOCEAN_TOKEN` or `DEVNODE_DOMAIN` is not set, ask the user to set it.

## The source directory

The clone lives in `/var/lib/devnode/src` on the VM. `devnode status` shows it. `devnode build` builds only this directory.
- The user can edit the code there with `devnode ssh`. The user must commit there before `devnode build`. A tree with uncommitted changes fails with `dirty_tree`.
- Ask the user before you run `devnode clone --force`. It discards uncommitted changes, untracked files, and local commits in the source directory. Run `devnode clone --force --dry-run` first and show the files and commits that it lists.
- `devnode apply` has no `--force`. A clone that needs `--force` stops the run.
- A different `--repo` or `--branch` after the first clone needs `devnode clone --force`.

## Errors

With `--output json`, errors go to stderr as `{"error":{"code":"...","message":"..."}}`. The exit code is 1. The message names the next command.

| Code | What to do |
|---|---|
| `no_environment` | The VM does not exist. Ask the user to run `devnode prepare`, or `devnode apply`. |
| `prepare_incomplete` | `prepare` did not finish. Run `devnode prepare` again. |
| `no_clone` | Run `devnode clone` first. |
| `no_build` | Run `devnode build --version <version>` first. |
| `clone_unknown` | A clone exists and devnode has no record of it. Ask the user. `devnode clone --force` replaces it. |
| `clone_missing_commit` | Someone replaced the clone. Ask the user. `devnode clone --force` pulls the branch again. |
| `clone_diverged` | The branch moved and the clone has local changes or commits. Ask the user. `devnode clone --force` discards them. |
| `dirty_tree` | The clone has uncommitted changes. Ask the user to commit them in the source directory. |
| `unsupported_branch` | The clone has no `dev-scripts/quick`. Stop. Tell the user that this branch is not supported. |
| `version_reused` | The version was built for other code. Ask the user for a new version. |
| `setting_fixed` | `--provider`, `--size`, `--region`, or `DEVNODE_DOMAIN` changed. Ask the user to run `devnode destroy` or to use a new `--name`. |
| `infra_replace` | The Terraform plan would delete the VM or the DNS record. Stop. Ask the user to restore the setting or the SSH key, or to run `devnode destroy`. |
| `confirmation_required` | Pass `--yes` after the user agrees. |
| `missing_env` | `DIGITALOCEAN_TOKEN` or `DEVNODE_DOMAIN` is not set in the shell or in `~/.config/devnode/env`. Ask the user to set it. |
| `locked` | Another devnode run changes this environment. Wait. |

## Tool versions

`remote/lib/config.sh` in the devnode repo sets the versions of Docker, Helm, kubectl, rancher-deployer, certbot, and the registry and nginx images.
Do not set them with a flag, a shell variable, or the env file. To change one, edit that file. The README section "Change a pinned version" lists the steps.
A new pin reaches new VMs only. Ask the user before you run `devnode destroy` to use a new pin on an existing environment.

## Other commands

- Use `--name <name>` on any command for a second environment. The default is `default`.
- Run `devnode list --output json` to find the environments. It prints `{"environments":[...]}` and makes no cloud call.
- Run one command on the VM: `devnode ssh -- <command>`. Run `devnode ssh` for a shell.
- Run `devnode help` for the usage text. Run `devnode <command> --help` for the flags of a command.
