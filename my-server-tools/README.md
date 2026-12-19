# Server Tools

Standalone Bash scripts for setting up Debian and Ubuntu servers, managing local accounts and shared storage, and provisioning GPU nodes. The account tools also work on Debian and Ubuntu derivatives. NVIDIA setup requires native Ubuntu with systemd.

From the Dev-Setup repository root, run `cd my-server-tools` before using the examples. Every command accepts `-h` or `--help` without `sudo`.

| Command                                                              | Purpose                                                                                             |
| -------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------- |
| [`bootstrap-server`](#bootstrap-a-fresh-server)                      | Configure the host admin and system storage, then build the template for new users.                 |
| [`add-user`](#add-user)                                              | Create a local account, its home, and its data directory.                                           |
| [`delete-user`](#delete-user)                                        | Remove a local account, its home, and its data.                                                     |
| [`update-user-template`](#refresh-the-template)                      | Update the software that new accounts inherit.                                                      |
| [`setup-nvidia-toolkits`](#set-up-the-nvidia-driver-on-a-gpu-server) | Install the host driver, Fabric Manager on NVSwitch nodes, and NVIDIA Container Toolkit for Docker. |
| [`foreach-user-run`](#foreach-user-run)                              | Run a command in each eligible local user’s home.                                                   |
| [`warn-user`](#warn-user)                                            | Send a message to one user’s logged-in terminals.                                                   |
| [`drop-caches`](#drop-caches)                                        | Flush pending writes and drop kernel filesystem caches.                                             |

For disk usage, package upgrades, and cache cleanup across accounts, see [Routine maintenance](#routine-maintenance).

## Bootstrap a fresh server

Create `/data` or mount your data disk there. Allow space for a temporary copy of the user template and for Docker images, containers, and volumes. If `/data` is a separate filesystem, configure it to mount before Docker and containerd start.

Use a fresh node or one configured by an earlier bootstrap. Keep the node idle and its mounts unchanged during setup. The bootstrap manages the local Docker and containerd services and may stop them to [move their data](#docker-and-containerd).

Run the bootstrap from your regular admin account to configure its home and build `/etc/skel` for new users.

```bash
sudo bin/bootstrap-server
```

- **Admin account.** From a root shell, use `bin/bootstrap-server --user YOUR_LOGIN` with the exact name of an existing local admin. On a minimal host you can copy the standalone script to the node. It installs `sudo` if needed and checks the account’s access. With standard input redirected, the admin needs passwordless sudo for the setup commands.
- **Package mirrors.** Use `--set-mirrors` for CERNET mirrors or `--no-set-mirrors` to keep the existing sources on both the host and the template. If you omit both flags, the bootstrap prompts once in a terminal. Pressing Enter or running unattended keeps the existing sources.
- **Template customization.** Pass `--edit` to open a shell as `server-admin` in the build container. Type `exit` when ready to publish the template.

### System storage

`/data/system` holds system files and directories that would otherwise take up space on the root filesystem. It mirrors the original paths below `/`. For example, `/opt/example` maps to `/data/system/opt/example`.

The bootstrap sets `/data/system` to `root:root` with mode `0755` and copies the permission bits from `/var` to `/data/system/var`. It stages the user template in a private temporary directory under `/data/system/var` before copying it to `/etc/skel`.

If `/data/system` and `/data/system/var` already exist, they must be root-owned directories separate from their ancestors. `/data` may be a symlink. Before changing permissions, the bootstrap checks whether any of these paths point into `/var/lib/docker` or `/var/lib/containerd` through a symlink or bind mount.

#### Docker and containerd

On systemd hosts, the bootstrap tries to move both local stores to `/data/system` so [containerd image layers and snapshots](https://docs.docker.com/engine/daemon/#daemon-data-directory) share the data disk with Docker volumes. **The move is optional.** If the bootstrap skips it, it prints the reason and continues building the template with the existing settings. The build still needs a working Docker Engine.

| Original path (becomes a symlink) | New data directory                | Daemon setting                           |
| --------------------------------- | --------------------------------- | ---------------------------------------- |
| `/var/lib/docker`                 | `/data/system/var/lib/docker`     | `data-root` in `/etc/docker/daemon.json` |
| `/var/lib/containerd`             | `/data/system/var/lib/containerd` | `root` in `/etc/containerd/config.toml`  |

If either original path is a symlink or either destination already exists, the bootstrap skips the move for both services. This leaves completed migrations and partial setups untouched.

For a fresh layout, the bootstrap checks `/data/system/var/lib` for conflicting mounts and validates the settings with `/usr/bin/dockerd --validate` and `/usr/bin/containerd config dump`. If it finds a mount conflict or a custom storage path in either configuration file listed above, it skips the move without stopping the services.

The bootstrap gives `/data/system/var/lib` the permissions of `/var/lib`, then stops `docker.service`, `docker.socket`, and `containerd.service`. It skips the move if a mount remains at or below either store or if a directory from a store is bind-mounted elsewhere.

The bootstrap copies and verifies the data, installs the settings and symlinks, and starts the services. Once containerd is active and Docker reports the new directory, the bootstrap renames the backup directory to end in `.cleanup` and deletes it. If the move or rename fails, the bootstrap tries to restore the original paths and settings so you can rerun it.

If deletion fails, the bootstrap reports the remaining `/var/lib/.bootstrap-server.*.cleanup` directory and continues building the template. Later runs warn and continue. Inspect the backup before removing it.

If an interrupted move or failed rollback leaves a backup without the `.cleanup` suffix, the next run stops. Inspect it before retrying because it may contain the only copy of the original data.

### What the bootstrap changes

1. It installs APT prerequisites, clones Dev-Setup under `/tmp`, and runs it as the host admin. The host and container use the same revision, per-user Homebrew, and noninteractive setup. [Dev-Setup repository](https://github.com/XuehaiPan/Dev-Setup)
2. It runs the [Docker installer](https://get.docker.com/) with `--no-autostart` if the CLI is missing or a systemd host lacks `docker.service`. On systemd hosts it starts Docker for the build. The bootstrap requires Docker Engine and does not support Podman. The template build honors the selected Docker context, `DOCKER_CONTEXT`, and `DOCKER_HOST`. Use `sudo docker context show` and `sudo docker info` to check which daemon the build will use.
3. In a container matching the host’s distribution, release, and Debian package architecture, it runs Dev-Setup as `server-admin` with passwordless sudo. It copies selected profiles, settings, and tools to `/etc/skel` as `root:root`, preserving relative symlinks and hard links. For the host admin and the template account, it sets `DEFAULT_USER="root"` in Zsh. If `/usr/bin/vim.basic` is available, it creates `~/.selected_editor` for accounts missing that file.
4. It removes the temporary checkout and container. After a successful run on systemd hosts, it restores the previous Docker and containerd service, socket, and boot settings, including masks. Newly installed units are stopped and disabled.

Rerunning the bootstrap reconfigures the host admin and rebuilds the template. It removes obsolete files inside the directories it copies and preserves unrelated top-level entries in `/etc/skel`. For routine updates between account creations, use [Refresh the template](#refresh-the-template).

## User management

### `add-user`

After bootstrapping, use `add-user` to create a local account from `/etc/skel`.

```bash
sudo bin/add-user alice
```

Alice gets Zsh, a locked password, a private home at `/home/alice` (mode `0700`), and a personal data directory at `/data/alice`. The script replaces `server-admin` with `alice` in copied text files and creates each link below if its name is free in the new home.

| Home link       | Destination            |
| --------------- | ---------------------- |
| `~/data`        | `/data/alice`          |
| `~/Projects`    | `/data/alice/Projects` |
| `~/shared-data` | `/data/shared-data`    |

**Shared storage.** An existing `/data/shared-data` may be a directory or a symlink to a directory. Its contents and permissions are preserved. A regular file, a symlink to a file, or a dangling symlink stops account creation. If the path is missing, the script creates the shared directory as `root:root` with mode `0777` after `useradd` succeeds.

**SSH access.** Append Alice’s public key to `/home/alice/.ssh/authorized_keys`, or to the location configured by `AuthorizedKeysFile` on the host. The script creates the default key file if needed and sets `.ssh` to mode `0700` and `authorized_keys` to `0600`.

If `/home/alice` or `/data/alice` already exists, inspect it and move it aside before retrying. If `useradd` registers the login and then fails, the script keeps the reserved data directory and identifies the home to inspect. To create the optional `server-admin` account on the host, use `sudo bin/add-user server-admin`.

### `delete-user`

**Deletion is permanent.** The command removes the local account and its recorded home using `deluser --remove-home` with the host’s `deluser` configuration. It then checks the local account database again and removes `/data/USERNAME` once the exact login is gone.

```bash
sudo bin/delete-user alice
```

Unmount any volume at or beneath `/data/USERNAME` first. If the script finds one, it prints the mount point and stops before deleting the account. The script also refuses to delete `server-admin` or any account with UID 0.

## Refresh the template

Run `update-user-template` between account creations. New accounts inherit the refreshed software.

```bash
sudo bin/update-user-template
```

The updater first recovers any interrupted Conda update from its saved copy. It then fast-forwards Git checkouts with a configured upstream under `.linuxbrew`, `.oh-my-zsh`, `.fzf`, and `.vim` in `/etc/skel`. It refreshes the fzf executable by running `.fzf/install --bin` as `nobody`.

If `/etc/skel/Miniforge3` exists, allow room in `/tmp` for a working copy and a rollback copy. The updater mounts a temporary home privately at `/home/server-admin`, the path where the template’s Conda installation was built. It runs Conda as the host’s `server-admin` account if available, otherwise as `nobody`. It updates the base and named environments, cleans the package cache, and copies the result back to `/etc/skel/Miniforge3`.

The updater reads `.condarc` from the template. If it is missing and the host has a `server-admin` account, it looks in `/home/server-admin` for `.condarc`. Recovery after an interruption requires the rollback copy to survive. Compiled packages with an embedded prefix can still refer to `/home/server-admin/Miniforge3` after a new user’s text files have been personalized.

## Set up the NVIDIA driver on a GPU server

Run `setup-nvidia-toolkits` on a fresh Ubuntu server running systemd or a server whose drivers were installed by [`nvitop`](https://github.com/XuehaiPan/nvitop/blob/main/install-nvidia-driver.sh). Setup does not need `nvidia-smi` on a fresh host. If the machine has a mixed or broken NVIDIA installation, clean it up separately before running setup.

**Drain container workloads first.** Every run stops active `docker.service`, `docker.socket`, and `containerd.service` units before driver setup and starts them again afterward. This can interrupt running containers even when all packages are current.

```bash
# Use the default LTS selection.
sudo bin/setup-nvidia-toolkits

# Use the server driver family on an NVSwitch host.
sudo bin/setup-nvidia-toolkits --server

# Choose a Production branch.
sudo bin/setup-nvidia-toolkits --production-branch

# Choose a specific driver package.
sudo bin/setup-nvidia-toolkits --package=nvidia-driver-580-server-open

# Upgrade the installed driver within its current branch, package family, and flavor.
sudo bin/setup-nvidia-toolkits --upgrade
```

**Automatic selection.** The installer uses `jq` to read branch types and release dates from [NVIDIA’s release feed](https://docs.nvidia.com/datacenter/tesla/drivers/releases.json). From a branch’s first release, it allows one year for Production and three years for LTS. It selects the newest eligible branch APT offers for the chosen package family and flavor, skipping packages that already redirect to another branch. Rerunning setup with the default LTS selection can switch branches and purge the previous driver packages.

Use `--server` for the server family. The flags `--open` and `--proprietary` match package names with and without the `-open` suffix, respectively. A transitional package such as `nvidia-driver-620` can still install `nvidia-driver-620-open`. With `--open` alone, interactive setup prompts for a branch and defaults to LTS.

**Explicit selection.** Use `--package` to skip the release feed. Setup passes the requested name to `nvitop` when installation or upgrade is needed. For example, `nvidia-driver-615` can install `nvidia-driver-620`, which in turn installs `nvidia-driver-620-open`.

**APT refresh.** With either selection method, `nvitop` refreshes APT before installing the driver. The selected package can then redirect to a different branch, even outside the requested LTS or Production track. Setup reports the change and verifies that the installed branch is loaded.

**Upgrades.** On a fresh server, `--upgrade` has no effect. A normal rerun keeps the installed version if the selected package resolves to the same driver. With `--upgrade`, setup uses `nvitop`’s `--upgrade-only` mode to keep the same driver and let APT choose the version, which may be older. To switch drivers, omit `--upgrade` when using `--lts-branch`, `--production-branch`, or `--package NAME`.

**Unattended runs.** Pass `--yes` when running without a terminal. This authorizes stopping services and terminating processes using the GPUs.

**NVSwitch nodes.** Use `--server` if the standard driver conflicts with Fabric Manager. For switches detected before Docker stops, setup simulates driver installs and upgrades together with Fabric Manager. It rejects extra removals required by Fabric Manager. If setup skips `nvitop` and Fabric Manager is missing, it simulates the standalone install with existing package holds in place.

Setup also checks for switches that appear only after the driver loads. Before stopping Fabric Manager for a separate update, setup simulates that update with the current package holds in place.

Setup installs and holds `nvidia-fabricmanager-<branch>` for the effective driver branch, then enables and starts the service. Install the NVLink Subnet Manager (`nvlsm`) separately if required. Drain GPU workloads before changing the driver or Fabric Manager. If both packages are current, Fabric Manager stays running.

After setup, list the GPUs and their driver versions. On NVSwitch nodes, the service check should print `active`.

```bash
nvidia-smi --query-gpu=name,driver_version --format=csv
systemctl is-active nvidia-fabricmanager.service  # NVSwitch nodes only
```

### Docker GPU access

The installer sets up Docker Engine if needed. For `nvidia-container-toolkit`, it uses NVIDIA’s trusted stable APT index. If that index is missing, it writes the repository list to `/etc/apt/sources.list.d/nvidia-container-toolkit.list` with `signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg`. On hosts with a custom APT sources directory, enable the stable repository where APT reads it.

On a new toolkit installation, setup registers the NVIDIA runtime in `/etc/docker/daemon.json`. If Docker was already running, setup checks registration through `/var/run/docker.sock` after starting it again. If startup or verification fails or is interrupted, setup tries to restore the previous configuration. It skips rollback if it detects a change to the file contents. Avoid editing the file during setup. Rerun setup to retry registration.

Starting Docker can temporarily activate `containerd.service`. On exit, setup restores each Docker and containerd unit to its original active or inactive state. To restart `docker.socket`, setup may temporarily unmask `docker.service` without starting it. If systemd reports `start-limit-hit` during recovery, setup clears the failed state for that unit and retries once.

Once Docker is active, list the GPUs from inside a container.

```bash
sudo docker run --rm --runtime=nvidia --gpus all ubuntu:latest nvidia-smi -L
```

## Other commands

### `foreach-user-run`

Run a command as each eligible local user whose recorded home is an existing directory at `/home/USERNAME`. Each command runs in `/bin/bash`, regardless of the user’s login shell. Bash sources `~/.bash_profile` and changes to the user’s home before evaluating the command.

Pass the command as one nonblank string. Single quotes let the target user’s Bash expand variables and globs, so this example prints each user’s home directory. If the command string starts with a dash, put `--` before it.

```bash
sudo bin/foreach-user-run 'echo "${HOME}"'
```

By default, `foreach-user-run` stops at the first failure. With `--keep-going`, it finishes the remaining accounts and lists each failed account with its exit code. In both modes, it returns the first nonzero exit code, or zero if all commands succeed.

To compare dotfiles with the template interactively, run Vim from a terminal. Quit Vim to move to the next account.

```bash
sudo bin/foreach-user-run 'vim -c "DirDiff /etc/skel/.dotfiles ~/.dotfiles"'
```

To print a unified diff of each account’s top-level dotfiles against the template, use `colordiff` with `--keep-going`. This lets the comparison continue when `colordiff` reports differences with a nonzero exit code.

```bash
sudo bin/foreach-user-run --keep-going 'colordiff -uEB /etc/skel/.dotfiles ~/.dotfiles'
```

### `warn-user`

Pass the exact login name and a message. Each terminal where that user is logged in displays the message 30 times, followed by the system uptime.

```bash
sudo bin/warn-user alice "Please save your work."
```

### `drop-caches`

Flush pending writes with `sync` and drop the system-wide filesystem caches by setting `vm.drop_caches=3`.

```bash
sudo bin/drop-caches
```

## Routine maintenance

List `/data` and its immediate subdirectories, including `/data/system`, by size. The `-H` flag follows `/data` if it’s a symlink, and `-x` keeps the scan on that filesystem.

```bash
sudo du -Hxh --max-depth=1 -- /data | sort -hr
```

Update Homebrew and list outdated packages for each account.

```bash
sudo bin/foreach-user-run --keep-going 'brew update && brew outdated --greedy'
```

Install the same Homebrew packages for each account. Cleanup runs even if the update or install fails, and the subshell passes a failure back to `foreach-user-run`.

```bash
sudo bin/foreach-user-run '(
    result=0
    brew update && brew install gh uv codex claude-code@latest || result="$?"
    brew cleanup --scrub --prune=all || exit "$?"
    exit "${result}"
)'
```

Refresh each account with the upgrade helpers from its Dev-Setup Bash profile. This also clears Homebrew downloads and the pre-commit, pip, and uv caches. Running `uv cache clean` after both `uvx` commands clears the tools they cached. A 60-second timeout prevents cleanup from waiting indefinitely when the cache is still in use.

```bash
sudo bin/foreach-user-run '{
    upgrade_homebrew
    brew cleanup --scrub --prune=all
    uvx pre-commit clean
    uvx pip cache purge
    timeout 60s uv cache clean
    upgrade_ohmyzsh
    upgrade_fzf
    upgrade_vim
}'
```

Preview the space each account could reclaim from cached Conda archives. Replace `--dry-run` with `--yes` to remove them.

```bash
sudo bin/foreach-user-run 'conda clean --tarballs --dry-run'
```
