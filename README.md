# nixos-config

NixOS and Home Manager configurations for NixOS, Pop!_OS, and Precision hosts.
Run commands from this repository.

## Apply

Replace `hostname` and `username@hostname` with entries from [flake.nix](flake.nix).

```sh
sudo nixos-rebuild switch --flake .#hostname
home-manager switch --flake .#username@hostname
```

For the NixOS desktop, use `nixos` and `isithas@nixos`.
Select **Hyprland** at the next login. `vb-100` uses XMonad.

### Install Home Manager

Use the versions in `flake.lock` to prevent channel mismatches:

```sh
hm_source=$(nix eval --impure --raw --expr '(builtins.getFlake (toString ./.)).inputs.home-manager.outPath')
hm_nixpkgs=$(nix eval --impure --raw --expr '(builtins.getFlake (toString ./.)).inputs.nixpkgs.outPath')
NIX_PATH="home-manager=$hm_source:nixpkgs=$hm_nixpkgs" nix-shell '<home-manager>' -A install
```

The installer uses `~/.config/home-manager/home.nix`. Then apply the required host configuration.

### Pop!_OS

Pop!_OS manages boot, drivers, login, networking, audio, Bluetooth, and user accounts.
Home Manager manages applications and desktop settings. system-manager manages Docker, SSH, Mullvad VPN, and the Hyprland session entry.
Install VirtualBox through Pop!_OS if required.

Before the first system switch:

1. Install `openssh-server` through Pop!_OS.
2. Add your public key to `~/.ssh/authorized_keys`. SSH accepts keys only.
3. Allow TCP 22 through the host firewall if you need incoming SSH connections.

Build both configurations:

```sh
nix build 'path:.#homeConfigurations.isubasinghe@pop-os.activationPackage' --no-link
nix build path:.#systemConfigs.pop-os --no-link
```

Apply them from a local terminal:

```sh
home-manager switch --flake path:.#isubasinghe@pop-os
nix run --inputs-from path:. system-manager -- switch --flake path:.#pop-os --sudo
```

`path:.` includes untracked files. Keep credentials outside this repository.
system-manager replaces the distro SSH and Docker services. Docker uses `/var/lib/docker-nix`.
It does not migrate containers, images, or volumes from `/var/lib/docker`.

Select **Hyprland (Nix)** at the next login. A new login applies Docker group membership and PATH changes.
Check services with `systemctl status docker ssh-system-manager`.
Read session errors in `~/.local/state/hyprland-session.log`.

Mullvad requires both configurations above: Home Manager installs the GUI and CLI,
and system-manager runs the VPN daemon. After applying them, open **Mullvad VPN**
from the application launcher and sign in with your Mullvad account.
Check the daemon with `systemctl status mullvad-daemon` and the VPN with `mullvad status`.

## Update

### Claude Code

Claude Code uses [llm-agents.nix](https://github.com/numtide/llm-agents.nix) on Pop!_OS.
Update its input, then apply Home Manager:

```sh
nix flake update llm-agents
home-manager switch --flake .#isubasinghe@pop-os
```

`flake.lock` records the version. A rebuild alone does not update it.
This input follows packaged releases independently of the other applications' Nixpkgs inputs.

### Neovim plugins

Update plugins through the writable source configuration:

```sh
XDG_CONFIG_HOME="$PWD/home-manager/programs/neovim" nvim --headless '+Lazy! update' '+qa!'
```

Review `home-manager/programs/neovim/nvim/lazy-lock.json`. Apply Home Manager. Restart Neovim.
Use `'+Lazy! restore'` instead to install the recorded versions.
Home Manager does not update plugin checkouts. Do not edit the deployed lockfile in the Nix store.

### Neovim keys

Leader is **Space**. Pause after `Space g` or `Space l` to see the available actions.

| Keys | Action |
|---|---|
| `Space ga` / `Space gc` | Stage the current saved file / commit staged changes |
| `Space gu` / `Space gv` | Unstage the current file / choose a base branch for review |
| `Space gd` / `Space gD` / `Space gq` | Review working changes / staged changes / close Diffview |
| `Space gg` / `Space gl` | Open Neogit / file history |
| `Space gs` / `Space gr` / `Space gp` | Stage or unstage / discard / preview a hunk |
| `Space gb` / `Space gB` | Blame the line / buffer |
| `Space ld` / `Space lr` / `Space li` | Definition / references / implementation |
| `Space ln` / `Space la` / `Space lf` | Rename / code action / format |
| `Space lW` / `Space lci` | Search workspace symbols / find incoming calls |

Bare `gd`, `gr`, and `gi` remain LSP shortcuts. `Space gs` and `Space gr` also work on visual selections.
Branch review compares the chosen base's merge base with `HEAD`. LSP features depend on language server support.

## Workflows

| Task | Instructions |
|---|---|
| Binary caches | See [cache setup and uploads](docs/cache.md). |
| Kubernetes | Use `kubectl ctx`, `kubectl ctx CONTEXT`, `kubectl ctx -`, and `kubectl ns NAMESPACE`. |
| Mail | Run `ortie auth get -a sqc` for initial authentication. Himalaya uses Ortie tokens from `pass`. |
| Reminders | Edit [remind/default.nix](home-manager/programs/remind/default.nix). Apply Home Manager. Read today's agenda with `remind ~/.reminders`. |

Kubernetes uses `~/.kube/config` or `KUBECONFIG`. Context changes do not start tunnels.
Keep the connection command running for vClusters that require a local port-forward.

Do not edit the `ortie/sqc` entry in `pass` manually.
Mail setup tools can edit `~/.config/himalaya/config.toml` and `~/.config/ortie/config.toml`. Nix does not manage these files.

Do not edit `~/.reminders`: it links to the Nix store.
Only Precision enables the reminder daemons. The work daemon reads changes within a minute and sends critical notifications.
Calendar alerts occur 10 and 5 minutes before timed events, and at their start.
The calendar timer refreshes seven days of events every five minutes. It excludes cancelled and all-day events.
Its generated file is `~/.local/state/calendar-reminders/calendar.rem`.

## Configuration

| Area | Source |
|---|---|
| Hosts and services | [hosts/](hosts/) |
| CLI tools | [cli-tools.nix](home-manager/packages/cli-tools.nix) |
| Kubernetes tools | [k8s.nix](home-manager/packages/k8s.nix) |
| Desktop applications | [desktop.nix](home-manager/packages/desktop.nix) |
| Hyprland shortcuts and services | [hyprland/](home-manager/programs/hyprland/) |
| Neovim shortcuts | [keymaps.lua](home-manager/programs/neovim/nvim/lua/config/keymaps.lua), [plugins/](home-manager/programs/neovim/nvim/lua/plugins/) |

NixOS, Pop!_OS, and Precision share Hyprland settings. DocSearch, the Intel VA-API override, and laptop monitor assignments apply only to Precision.
