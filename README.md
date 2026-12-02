![image.jpeg](image.jpeg)

# devnode
devnode builds Rancher from a branch of a public repo on a cloud VM. It then deploys Rancher to a k3d cluster on that VM.

devnode has four steps. Each step is a command:

1. `devnode prepare` creates the VM. It installs the tools and starts a registry.
2. `devnode clone` clones a public repo and branch into a fixed directory on the VM.
3. `devnode build` builds the server and agent images and the chart from that clone.
4. `devnode deploy` installs Rancher in a k3d cluster, or upgrades it.

`devnode apply` runs the four steps in order. It skips the steps that have nothing to do.
Every command that changes something has `--dry-run` to preview and asks for confirmation.

After a fix, run `clone` to fetch the new commits, or edit the code on the VM. Then run `build` and `deploy` with a new version. devnode rebuilds from the Docker cache and upgrades Rancher in place.

The VM also runs a registry. The registry holds the server and agent images. Test clusters pull them without Docker Hub rate limits. Pull is open to everyone. Push works only from the VM.

## Requirements

- `terraform` 1.6 or later (OpenTofu is not supported)
- `ssh`, `ssh-keygen`, `jq`, `git`, `tar`, and `bash`
- A DigitalOcean API token
- A DNS zone in the DigitalOcean account
- A public repo. devnode uses no git credentials. See "Private repos" for a workaround.

devnode runs on macOS and Linux.

## Install

Run `./devnode` in the repo directory. To run `devnode` from any directory, link it into a directory on your `PATH`. Run the commands below in the repo directory. Choose one case.

### With Homebrew

Homebrew owns its `bin` directory, so `sudo` is not needed. The directory is on your `PATH`.

```shell
ln -s "$(pwd)/devnode" "$(brew --prefix)/bin/devnode"
```

To remove the link:

```shell
rm "$(brew --prefix)/bin/devnode"
```

### macOS or Linux default

`/usr/local/bin` is on the `PATH` of macOS and of most Linux systems. Writing to it needs `sudo`.

```shell
sudo mkdir -p /usr/local/bin
sudo ln -s "$(pwd)/devnode" /usr/local/bin/devnode
```

To remove the link:

```shell
sudo rm /usr/local/bin/devnode
```

### Without sudo

Link into a directory that you own. `~/.local/bin` is not on the `PATH` of macOS by default. Add it to the `PATH` in your shell startup file, such as `~/.zshrc` or `~/.bashrc`: `export PATH="$HOME/.local/bin:$PATH"`.

```shell
mkdir -p ~/.local/bin
ln -s "$(pwd)/devnode" ~/.local/bin/devnode
```

To remove the link:

```shell
rm ~/.local/bin/devnode
```

### After you link

- Run `command -v devnode` to check the link. In zsh, run `rehash` if the shell does not find the command.
- devnode follows the link to find its `lib` and `remote` directories. Do not move or delete the repo while the link exists.
- Removing the link does not remove the repo, `~/.devnode`, or the VMs. Run `devnode destroy` for each environment first, if you want to delete the VMs.

## Cost

The default Droplet is `s-4vcpu-8gb`. It costs about $0.07 an hour. A build needs about 6 GB of memory, so a smaller size does not work well.
The VM runs until you delete it. Run `devnode destroy` when you are done.

## Environment variables

| Variable | Use |
|---|---|
| `DIGITALOCEAN_TOKEN` | The DigitalOcean API token. `prepare` and `apply` need it. `destroy` needs it, except with `--dry-run`. |
| `DEVNODE_DOMAIN` | A DNS zone in your DigitalOcean account. The registry host is a random name under it. It needs the same commands as the token. |
| `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN`, `DOCKERHUB_NAMESPACE` | Optional. Set all three to also push the images to Docker Hub. |
| `DEVNODE_HOME` | Optional. The state directory. It must be an absolute path. The default is `~/.devnode`. |

`clone`, `build`, `deploy`, `status`, `list`, and `ssh` need no cloud token. They read the VM address from the local state.
devnode does not print these values or put them in command lines.

### Env file

Instead of `export`, put the variables in `~/.config/devnode/env`. devnode uses `$XDG_CONFIG_HOME/devnode/env` when you set `XDG_CONFIG_HOME`.
Protect the file, because it holds the token:

```shell
mkdir -p ~/.config/devnode
printf '%s\n' 'DIGITALOCEAN_TOKEN=...' 'DEVNODE_DOMAIN=example.com' >~/.config/devnode/env
chmod 600 ~/.config/devnode/env
```

- Each line is `NAME=value`. Blank lines and lines that start with `#` are ignored. A leading `export ` and quotes around the value are allowed.
- devnode reads the file as plain text. It does not run the file and does not expand `$` or backticks.
- The file can set only `DIGITALOCEAN_TOKEN`, `DEVNODE_DOMAIN`, `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN`, and `DOCKERHUB_NAMESPACE`. devnode ignores other names.
- A variable that is already set in the shell wins over the file.
- In text mode, devnode warns when other users can read the file. `devnode help` and `--help` do not read the file.

## Workflow

Set the token and the domain, in the shell or in the env file. Run `apply --dry-run` to preview all four steps. Nothing changes in the cloud or in the clone.
Then run `apply` to run the four steps.

```shell
export DIGITALOCEAN_TOKEN=...
export DEVNODE_DOMAIN=example.com

devnode apply --dry-run --repo https://github.com/my-user/rancher --branch my-fix --version v2.16.1-rc1

devnode apply --repo https://github.com/my-user/rancher --branch my-fix --version v2.16.1-rc1
devnode status
```

The first `apply` creates the VM and installs the tools. It then clones, builds, and deploys. The first build takes about 21 minutes. Later builds are shorter.

`status` prints the Rancher URL, for example `https://rancher.<ip>.sslip.io`.
Log in to Rancher as `admin` with the password `letsmein`. This is the default of rancher-deployer.

You can also run the steps one at a time:

```shell
devnode prepare
devnode clone --repo https://github.com/my-user/rancher --branch my-fix
devnode build --version v2.16.1-rc1
devnode deploy
```

After you push a fix, fetch it and rebuild:

```shell
devnode apply --version v2.16.1-rc2
```

`--repo` and `--branch` are saved at the first `clone`. Later runs do not need them.

### Commands

`--output json|text` goes before the command. `--name` is `default` unless you set it. Use a new name for a second environment. Run `devnode <command> --help` or `-h` to see the flags of a command.

| Command | Use |
|---|---|
| `devnode prepare [--name <n>] [--provider <p>] [--size <s>] [--region <r>] [--dry-run] [--yes]` | Create or refresh the VM. Install the tools and start the registry. Upload the `remote/` scripts. The defaults are `digitalocean`, `s-4vcpu-8gb`, and `sfo3`. |
| `devnode clone [--name <n>] [--repo <url>] [--branch <b>] [--force] [--dry-run] [--yes]` | Clone the repo into `/var/lib/devnode/src` on the VM, or update that clone. The first clone needs `--repo` and `--branch`. A different value later needs `--force`. |
| `devnode build --version <v> [--name <n>] [--dry-run] [--yes]` | Build the clone as it is. Push the images to the registry, and to Docker Hub when you set the variables. |
| `devnode deploy [--name <n>] [--dry-run] [--yes]` | Install Rancher or upgrade it. It has no version option. It deploys the last built version. |
| `devnode apply --version <v> [--name <n>] [--provider <p>] [--size <s>] [--region <r>] [--repo <url>] [--branch <b>] [--dry-run] [--yes]` | Run `prepare`, `clone`, `build`, and `deploy` in order. It skips the steps that are done. It has no `--force`. |
| `devnode destroy [--name <n>] [--dry-run] [--yes]` | Delete the VM, the DNS record, the SSH key, and the local directory. |
| `devnode status [--name <n>]` | Show the VM address, the registry host, the source directory, the clone commit, the built and deployed versions, and the Rancher URL. It reads the local records only. |
| `devnode list` | List the environments with their VM address, clone commit, built version, and deployed version. It reads the local state and makes no cloud call. |
| `devnode ssh [--name <n>] [-- <command>]` | Open a shell on the VM or run one command. |
| `devnode help` | Print the usage text. |

`build` and `apply` always need `--version`, even when nothing changed. Repeat the last version to ask whether everything is current. The `build` step is then `done`.
To preview, add `--dry-run`. Use `devnode apply --dry-run` to see all four steps.

### Preview and confirmation

`--dry-run` shows the steps. Nothing changes in the cloud or in the clone. In text mode, the output starts with the line `Dry run. Nothing changes in the cloud or in the clone.` Each step has a status and a reason:

| Status | Meaning |
|---|---|
| `needed` | The step runs. |
| `done` | The step has nothing to do. |

A step whose precondition fails is an error with a code, not a status. A dry run fails the same way as a real run.

`apply --dry-run` on a new environment shows every step as `needed`:

```
Environment: default (new)
  prepare  needed  create VM (digitalocean, sfo3, s-4vcpu-8gb) and DNS record under example.com, install the tools, start the registry
  clone    needed  clone https://github.com/my-user/rancher@my-fix into /var/lib/devnode/src on the VM
  build    needed  build v2.16.1-rc1 from the clone
  deploy   needed  install Rancher v2.16.1-rc1 in k3d
Docker Hub: skipped (set DOCKERHUB_USERNAME, DOCKERHUB_TOKEN, and DOCKERHUB_NAMESPACE to push)
Terraform: 5 to add, 0 to change, 0 to destroy
```

The same command on an existing environment, after you pushed a fix:

```
Environment: default (exists), VM 203.0.113.7
  prepare  done    VM is ready
  clone    needed  fast-forward /var/lib/devnode/src from a1b2c3d to e4f5a6b
  build    needed  build v2.16.1-rc2 from the clone
  deploy   needed  upgrade Rancher to v2.16.1-rc2
Docker Hub: skipped (set DOCKERHUB_USERNAME, DOCKERHUB_TOKEN, and DOCKERHUB_NAMESPACE to push)
Terraform: 0 to add, 0 to change, 0 to destroy
```

When a step is `needed`, the later steps are `needed` too. devnode then skips the checks that need the VM state.

Rules for a dry run:

- It takes no lock. It never changes the working tree, the records, or Rancher.
- It can upload the `remote/` scripts and run `git fetch` on the VM. Both only refresh the files of devnode and the remote-tracking refs.
- `prepare` and `apply` run `terraform plan`. On a new environment, they can create the key pair and the Terraform data in `~/.devnode/<name>/`.
- `apply` and `clone` run `git ls-remote` on your machine. It fails when the repo or the branch does not exist. In `apply`, it runs before devnode creates the VM.
- A dry run of `destroy` lists the resources that `destroy` deletes.

Rules for confirmation:

- A command that changes something shows the preview and asks `[y/N]`. `--yes` skips the question.
- `destroy` shows only the question. Run `destroy --dry-run` first to see the resources.
- Without a terminal and without `--yes`, the command fails with `confirmation_required`. If you answer no, it fails with `cancelled`.
- A step that is `done` asks nothing.

### Output

Add `--output json` to any command for machine-readable output.

- A dry run prints one preview object on stdout:
  `{"environment","dry_run":true|false,"exists","steps":[{"name","status","reason"}],"warnings":[],"dockerhub":true|false,"terraform":{"add","change","destroy"}|null}`.
  A step can also have `details`, with a list of `lines`. A single step command prints the same object with one step. `terraform` is `null` when the command runs no Terraform plan.
- A real run of `apply` or of a step prints the preview object on stderr. It prints one result object on stdout: `{"environment","ran":[],"skipped":[]}`. The two lists hold step names.
- A real `destroy` prints no preview. It prints `{"environment","destroyed":true}` on stdout.
- `status` prints `{"environment","ip","registry_host","source_dir","clone":{"commit"},"built":{"version","commit"},"deployed":{"version","commit"},"rancher_url","exists"}`. `list` prints `{"environments":[...]}` with one entry like it for each environment, without `exists`.
- An error is `{"error":{"code":"...","message":"..."}}` on stderr.
- In text mode, `prepare`, `clone`, `build`, `deploy`, `apply`, and `destroy` end with a line on stderr, such as `Time: 3m45s`. After an error, the line is `Time: 3m45s (failed)`. JSON mode prints no time line.
- The output of the scripts on the VM and of Terraform goes to stderr.
  In text mode, each block sits between a title line, such as `── terraform plan ───`, and a bare line. The titles are `terraform init|plan|apply|destroy` and `clone|build|deploy on VM`. JSON mode prints no such lines.

Exit code 0 means success or no change. Exit code 1 means error.

### Fixed settings

An environment keeps its `--provider`, `--size`, `--region`, and `DEVNODE_DOMAIN`. If the VM exists and you pass another value, `prepare` and `apply` fail with `setting_fixed`.
Run `devnode destroy` or use a new `--name`. Before the VM exists, you can change all settings.

If a Terraform plan would delete the VM or the DNS record, `prepare` and `apply` fail with `infra_replace`. This happens, for example, when the SSH key in `~/.devnode/<name>/ssh/` is lost.
Restore the changed setting or key. Or run `devnode destroy` first.

`--repo` and `--branch` are saved at the first `clone`. See "The clone".

### Versions

You always set `--version`. devnode never picks or changes a version. Use `v2.16.1-rc1` or `2.16.1-rc1`. Build metadata (`+...`) is not allowed.
devnode uses the value as the image tag (`v2.16.1-rc1`) and as the chart version (`2.16.1-rc1`). It creates no git tag.

`build` reads the commit of the clone (`HEAD` in `/var/lib/devnode/src`). It compares the version and the commit with the last successful build:

| Case | Result |
|---|---|
| No earlier build | Build the commit as the version. |
| Same version, same commit | No change. `build` exits with code 0. |
| New version, same commit | Warning: the clone is unchanged. Did you forget to commit or to run `clone`? `build` builds nothing and does not record the new version. |
| Same version, new commit | Error `version_reused`. Pass a new `--version`. |
| New version, new commit | Build the new commit as the new version. |

`build` needs a clean tree. If `/var/lib/devnode/src` has uncommitted changes, `build` fails with `dirty_tree`. Commit the changes there first. Ignored files do not count.
If the clone has no `dev-scripts/quick`, `build` fails with `unsupported_branch`. Older Rancher branches do not have it.
A rebase changes the commit, so it counts as a change. To build the same commit again, run `destroy` and then `apply`.
devnode records a build only after `build` exits with code 0. After a failed `build`, run `build` again.
`deploy` installs the last built version. It skips the step when that version and commit are already deployed.

## Where the code lives on the VM

The clone is in `/var/lib/devnode/src` on the VM. `build` always builds from this directory. A clone in another directory is invisible to `build`.
`devnode status` shows the directory.

To edit the code on the VM, open a shell and go to the clone. Edit the files. Then commit before you run `build`:

```shell
devnode ssh
cd /var/lib/devnode/src
git add -A
git commit -m "my change"
exit
devnode build --version v2.16.1-rc2
devnode deploy
```

You can also run one command: `devnode ssh -- git -C /var/lib/devnode/src status --short`.
The clone has a detached `HEAD`. If git asks who you are, set `user.name` and `user.email` in the clone.
devnode never pushes. It does not change the push URL of `origin`, so you can push from the VM.

### Private repos

devnode clones anonymously, so the repo must be public. This workaround builds code from a private repo:

1. Run `devnode clone` with a public repo, for example the upstream repo, and a branch.
2. Run `devnode ssh`, then `cd /var/lib/devnode/src`.
3. Add your private remote: `git remote add private <url>`. Fetch with your own credentials: `git fetch private <branch>`.
4. Check out the code: `git checkout --detach private/<branch>`. Or merge or cherry-pick it. Commit your changes.
5. Run `devnode build --version <v>`, then `devnode deploy`.

devnode does not help with the credentials. The credentials stay on the VM until you run `destroy`.
Run `build` and `deploy` in step 5, not `apply`. If the public branch has commits that your checkout lacks, `apply` and `clone` fail with `clone_diverged`.

### The clone

`clone` reads only the pushed tip of the public branch. Changes that you make later live only on the VM.
When the directory has no clone, `clone` runs `git clone --no-tags` and checks out the branch tip as a detached `HEAD`. Then it records the commit.
When a clone exists and you pass no `--force`, `clone` follows these rules. It never runs `git pull`.

1. If devnode has no record of the clone, it fails with `clone_unknown`.
2. If the recorded commit is not in the clone, it fails with `clone_missing_commit`. This happens when someone replaced the clone. A rebase or an amend on the VM keeps the commit, so it does not fail.
3. If the branch tip is `HEAD` or an ancestor of `HEAD`, the clone is up to date. devnode keeps your commits and changes.
4. If the tree is clean and `HEAD` is an ancestor of the tip, `clone` fast-forwards to the tip.
5. Otherwise, `clone` fails with `clone_diverged`. The branch moved and you have local changes or commits.

`--repo` and `--branch` are saved after a successful `clone`. A different `--repo` or `--branch` needs `clone --force`, while a valid clone record exists. Without it, the command fails with `setting_fixed`.
`apply` has no `--force`. A clone that needs `--force` stops the run.

`clone --force` fetches the branch and runs `git checkout --force --detach <tip>` and `git clean -fdx`. It discards:

- uncommitted changes, untracked files, and ignored files,
- local commits that the tip does not contain (git still lists them in `git reflog`).

A different `--repo` removes the directory and clones again. `clone --force --dry-run` lists the changed files (up to 50) and the local commits (up to 20) that `--force` discards.

## State

devnode keeps these records in `~/.devnode/<name>/` (or `$DEVNODE_HOME/<name>/`):

| File | Content |
|---|---|
| `terraform.tfstate` | The cloud resources of the environment. |
| `prepare.json` | `vm_id`. It shows that `prepare` finished. |
| `clone.json` | `vm_id` and `commit`. |
| `last-build.json` | `vm_id`, `version`, and `commit` of the last successful build. |
| `deployed.json` | `vm_id`, `version`, and `commit` of the last deploy. |
| `config` | The settings: provider, size, region, domain, repo, and branch. |

devnode writes a record only after its step exits with code 0. A step command writes only its own record.
devnode ignores a record whose `vm_id` differs from the VM in the Terraform state. A replaced VM then has no prepare, clone, build, or deploy.
A command that changes something takes a lock for the environment. A second run fails with `locked`.

## Errors

| Code | When |
|---|---|
| `no_environment` | The VM does not exist. Run `devnode prepare` first. `status`, `ssh`, and `destroy` use it too. |
| `prepare_incomplete` | The state has resources, but `prepare` did not finish. Run `devnode prepare` again. |
| `no_clone` | `build` runs and the environment has no clone record. Run `devnode clone`. |
| `no_build` | `deploy` runs and the environment has no build record. Run `devnode build --version <v>`. |
| `clone_unknown` | A clone exists and devnode has no record of it. |
| `clone_missing_commit` | The recorded commit is not in the clone. Use `clone --force`. |
| `clone_diverged` | The clone cannot fast-forward to the branch tip. Use `clone --force`. |
| `dirty_tree` | `build` found uncommitted changes in the clone. Commit them on the VM. |
| `unsupported_branch` | The clone has no `dev-scripts/quick`. |
| `version_reused` | The version is the last built one and the commit changed. Pass a new `--version`. |
| `setting_fixed` | A fixed setting changed. Run `destroy` or use a new `--name`. |
| `infra_replace` | The Terraform plan would delete the VM or the DNS record. |
| `confirmation_required` | The command needs an answer and has no terminal. Pass `--yes`. |
| `missing_env` | `DIGITALOCEAN_TOKEN` or `DEVNODE_DOMAIN` is not set in the shell or in the env file. |
| `locked` | Another devnode run holds the lock of the environment. |

Other codes: `missing_value` and `unknown_flag` (a flag error), `unknown_command`, `invalid_<field>` (a value that devnode rejects), `repo_unreachable`, `branch_not_found`, `cancelled`, `terraform_failed`, `apply_failed`, and `step_failed` (a step failed on the VM or over SSH).

## Pinned versions

`remote/lib/config.sh` defines each version once. The VM scripts read it.

| Tool | Version |
|---|---|
| Droplet image | `ubuntu-24-04-x64` |
| Docker | 29.10.1 |
| Helm | v4.3.2 |
| kubectl | v1.37.3 |
| rancher-deployer | v0.6.0 |
| `registry` image | `registry:3.1.2` |
| `nginx` image | `nginx:1.30.8` |
| certbot (snap) | 5.10.0 (the snap follows the stable channel) |
| Terraform | 1.6 or later |
| Providers | `digitalocean/digitalocean` 2.109.0, `hashicorp/random` 3.9.1 (committed `.terraform.lock.hcl`) |

rancher-deployer installs k3d, k3s, and cert-manager. devnode does not pin them.

### Change a pinned version

`remote/lib/config.sh` is the only file that sets the tool versions and the image tags. A flag, a shell variable, or the env file cannot set them.

1. Edit the value in `remote/lib/config.sh`.
2. Edit the same value in the table above and in `tests/remote_config.bats`.
3. Run `make test` and `make lint`.
4. Run `devnode prepare --name <test>` on a new environment. `bootstrap.sh` fails when a tool has another version than the pin. certbot gives a warning only.
5. Run `devnode destroy --name <test>`.

To change a Terraform provider, edit `infra/digitalocean/versions.tf`. Run `terraform init -upgrade` in `infra/digitalocean`. Commit the new `.terraform.lock.hcl`.

A new pin reaches new VMs only. Terraform runs `bootstrap.sh` when it creates the Droplet. `prepare` on an existing VM only uploads the scripts. To use a new pin on an existing environment, run `devnode destroy` and then `devnode prepare`.

## Cluster and registry

The cluster is k3d (k3s in Docker) on the VM. rancher-deployer creates it and installs Rancher from the local chart.
The registry listens on port 5443 of the VM. Rancher holds port 443. The images are `<registry_host>:5443/rancher/rancher:<tag>` and `<registry_host>:5443/rancher/rancher-agent:<tag>`.
Old builds stay on the VM. devnode does not remove them.

## Add a provider

Each provider has a Terraform directory in `infra/<provider>/`. The wrapper runs `terraform -chdir=infra/<provider>`.

1. Copy `infra/digitalocean` to `infra/<provider>`.
2. Keep the variables: `name`, `size`, `region`, `domain`, `ssh_public_key`, `ssh_private_key_path`.
3. Keep the outputs: `ip`, `ssh_user`, `registry_host`, `vm_id`.
4. Replace the Droplet, SSH key, and DNS resources with the ones of the new provider. Keep the `terraform_data` bootstrap.
5. Add the resource types of the VM and the DNS record to `DEVNODE_GUARDED_TYPES` in `lib/prepare.sh`. `prepare` refuses a Terraform plan that deletes them.
6. Run `devnode prepare --provider <provider>`. Pass `--size` and `--region` with values for the new provider. The defaults are the DigitalOcean values.

Optional: add a case in `tf_require_env` (`lib/tf.sh`). It fails early when the credential variable of the provider is not set.

## Tests

Run `make test`. It needs `bats`. The tests ignore your global and system git config.
GNU `parallel` is optional and only for `make test`. When it is installed, `make test` runs the tests in parallel. Set the number of jobs with `TEST_JOBS`. `TEST_JOBS=1` runs the tests one by one.
devnode itself never needs `parallel`.

## Cleanup

Run `devnode destroy`. It runs `terraform destroy`, then deletes `~/.devnode/<name>/`. It removes the VM, the DNS record, and the SSH key.
Run `devnode destroy --dry-run` first to see the resources.
If you lose `~/.devnode/<name>/`, the VM, the DNS record, and the SSH key stay. Delete all three by hand in the cloud console.
The Droplet and the SSH key are named `devnode-<name>-<id>`. The DNS record is named `<id>` in the zone of `DEVNODE_DOMAIN`. The registry host is `<id>.<DEVNODE_DOMAIN>`.

## Known limits

- The registry certificate (Let's Encrypt) lasts 90 days. devnode does not renew it. Delete the environment and create a new one.
- The repo must be public. See "Private repos" for a workaround.
- k3s mode cannot install a local chart, so devnode uses k3d only.
- The VM has no firewall.
- devnode never pushes code or tags to a git remote.
- devnode never discards local changes in the clone, except with `clone --force`.
