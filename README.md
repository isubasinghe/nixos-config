# nixos-config

## Usage 

### System config
`sudo nixos-rebuild switch --flake .#hostname`

### Home-manager config 
`home-manager switch --flake .#username@hostname`

For the first installation, run the following from this repository to use the
matching Home Manager and Nixpkgs versions in `flake.lock`:

```sh
hm_source=$(nix eval --impure --raw --expr '(builtins.getFlake (toString ./.)).inputs.home-manager.outPath')
hm_nixpkgs=$(nix eval --impure --raw --expr '(builtins.getFlake (toString ./.)).inputs.nixpkgs.outPath')
NIX_PATH="home-manager=$hm_source:nixpkgs=$hm_nixpkgs" nix-shell '<home-manager>' -A install
```

This bootstraps Home Manager using `~/.config/home-manager/home.nix`. Then apply
this repository's configuration, for example on Pop!_OS:

```sh
home-manager switch --flake .#isubasinghe@pop-os
```

Set `NIX_PATH` so the installer's child processes also use the pinned versions.
Running `nix-shell '<home-manager>' -A install` without this override uses your
channels instead of `flake.lock`. A newer Home Manager channel paired with an
older Nixpkgs channel can fail with `attribute 'genAttrs\u0027' missing`.

### Neovim plugins

Plugin versions are tracked in
`home-manager/programs/neovim/nvim/lazy-lock.json`. Home Manager deploys this
configuration, but does not update the plugin checkouts in
`~/.local/share/nvim/lazy`.

From this repository, update plugins using the writable source configuration:

```sh
XDG_CONFIG_HOME="$PWD/home-manager/programs/neovim" nvim --headless '+Lazy! update' '+qa!'
```

Review the lockfile diff, then apply your Home Manager configuration and restart
Neovim. To sync installed plugins to the tracked versions instead, use the same
command with `'+Lazy! restore'`. Running these commands against the source keeps
Lazy from trying to write the read-only lockfile deployed by Home Manager.

Editing shortcuts (`<leader>` is Space):

| Keys | Action |
|---|---|
| `ysiw)` / `yss)` | Surround a word / line with parentheses |
| `cs)"` / `ds"` | Change parentheses to quotes / remove surrounding quotes |
| Visual `S` then a delimiter | Surround the selection |
| `cia` / `daa` | Change inside an argument / delete an argument (mini.ai) |
| `gc{motion}` / `gcc` | Comment a motion / line using native Neovim commenting |
| `]c` / `[c` | Next / previous Git hunk (native motions in diff windows) |
| `<leader>gs` / `<leader>gr` | Stage or unstage / reset a hunk or visual selection |
| `<leader>gp` | Preview the Git hunk |
| `<leader>gb` / `<leader>gB` | Blame the current line / buffer |
| `ih` | Git hunk text object |
| Visual `<leader>bw` | Open the selected URL in Chawan (`cha`) |

Leap retains `s` and Normal-mode `S`; Harpoon retains `<leader>h` mappings.

### Pop!_OS system and desktop

Pop!_OS uses the same Home Manager + system-manager arrangement as Precision.
`home-manager/home-pop-os.nix` provides the shared development, CLI, Kubernetes,
academic and desktop applications, plus Hyprland, fonts and desktop portals.
`hosts/pop-os/default.nix` provides the login entry, Hyprlock authentication,
system tools, Docker and SSH configuration.

This is Nix-managed software on Pop!_OS. Pop!_OS continues to manage boot, the
kernel and graphics drivers, the login manager, networking, audio, Bluetooth
and the existing user account. Keep those components updated through Pop!_OS.
VirtualBox also needs a host installation with matching kernel modules; the
standalone profile deliberately omits the NixOS VirtualBox package.

Before the first system activation, install `openssh-server` through Pop!_OS.
The pinned system-manager SSH module uses `/usr/sbin/sshd` and the host PAM
stack. SSH uses keys only: put your public key in `~/.ssh/authorized_keys`
before relying on remote access. The host firewall must allow TCP 22 if you
want incoming SSH connections.

Build both configurations before switching:

```sh
nix build 'path:.#homeConfigurations.isubasinghe@pop-os.activationPackage' --no-link
nix build path:.#systemConfigs.pop-os --no-link
```

Apply them from a local terminal on the Pop!_OS machine:

```sh
home-manager switch --flake path:.#isubasinghe@pop-os
nix run --inputs-from path:. system-manager -- switch --flake path:.#pop-os --sudo
```

The second command uses the system-manager version pinned in this repository.
Using `path:.` includes new configuration files before they are committed.
It takes over Docker and SSH services, masking the distro's SSH units and
Docker socket. Docker uses `/var/lib/docker-nix`; containers, images and volumes
from an existing `/var/lib/docker` installation are left there and are not
automatically migrated. The `isubasinghe` account joins the Docker group.

Log out and select **Hyprland (Nix)** at the login screen. Logging in again also
refreshes group membership and the system-manager PATH. The session log is at
`~/.local/state/hyprland-session.log`. Check services with
`systemctl status docker ssh-system-manager`.

### Binary cache

The flake declares `https://isubasinghe-nixos.cachix.org` and its public signing
key. Accept the flake's Nix configuration when prompted, or pass
`--accept-flake-config` to Nix commands. The default NixOS cache stays enabled.

On a multi-user Nix installation such as Pop!_OS, the daemon must also trust the
cache. After installing Cachix, configure it once and restart the daemon when
no builds are running:

```sh
sudo /usr/bin/env PATH=/nix/var/nix/profiles/default/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  "$(command -v cachix)" use isubasinghe-nixos --mode root-nixconf
sudo systemctl restart nix-daemon
```

The explicit PATH lets Cachix find `nix-env` even when sudo removes Nix from
the command environment.

If the cache is still reported as untrusted, check `~/.config/nix/nix.conf`:
user-level `substituters` and `trusted-public-keys` lists override the system
configuration. Back up and remove stale overrides to inherit the system lists.

This cache is public, so downloads need no token. For uploads, create a Cachix
token with read/write access and save it as your normal user. In Bash:

```bash
umask 077
read -rsp 'Cachix token: ' cachix_token
printf '\n'
printf '%s' "$cachix_token" | cachix authtoken --stdin
unset cachix_token
chmod 600 ~/.config/cachix/cachix.dhall
cachix doctor --cache isubasinghe-nixos
```

Keep tokens outside this repository. A `path:.` flake can copy untracked files,
including files ignored by Git, into the readable Nix store. The public signing
key in `flake.nix` is safe to commit; the upload token is not.

For a space-limited cache, prioritize expensive local builds such as Codex,
Ortie, and the configured Emacs package. Select their installed store paths:

```bash
set -euo pipefail
for program in codex ortie emacs; do
  readlink -f "$HOME/.nix-profile/bin/$program"
done | cut -d/ -f1-4 | sort -u > /tmp/nixos-cache-builds.txt
cachix push --jobs 2 --num-concurrent-chunks 1 --chunk-size 8388608 \
  isubasinghe-nixos < /tmp/nixos-cache-builds.txt
```

These uploads include each selected package's runtime dependencies. Check the
missing compressed size against the available cache space when updating them.
Pushing the entire Home Manager generation also includes large desktop
downloads, so it is unsuitable for this limited cache budget.

Configuring the cache does not upload builds automatically. See the
[Cachix documentation](https://docs.cachix.org/pushing) for upload workflows.

### Backblaze B2 cache

The public bucket `nix-cache-isubasinghe` uses the S3 endpoint
`s3.us-east-005.backblazeb2.com` in region `us-east-005`. Machines access B2
directly through outbound connections; no Attic server or shared database is
needed. Downloads use
`https://s3.us-east-005.backblazeb2.com/nix-cache-isubasinghe`.

Create a bucket-scoped read/write B2 application key. Configure it locally as
an AWS credential profile (key ID as access key ID, application key as secret):

```sh
nix shell --inputs-from path:. nixpkgs#awscli2 --command \
  aws configure --profile nix-cache-b2
```

Enter `us-east-005` for the region. Credentials are stored outside this
repository in `~/.aws/credentials`. Uploads also require the private Nix signing
key at `~/.config/nix/b2-cache.key`, with mode `600`. The key was generated on
Pop!_OS; provision it securely on other uploading machines. Do not generate a
replacement without also updating the trusted public key on all readers.

Preview and push the installed Codex, Ortie and Emacs builds:

```sh
python3 scripts/push-b2-cache.py --dry-run
python3 scripts/push-b2-cache.py
```

The helper uploads only the selected programs and their runtime dependencies.
Nix's S3 backend requires referenced paths to exist in the same cache, so these
uploads include upstream dependencies too. It signs uploads and compresses them
with zstd. Explicit built store paths can be passed instead of the default three
programs. The preview shows uncompressed candidate size; paths already present
in B2 are skipped by Nix during the real copy. If a transfer fails, rerun the
same command to resume. The helper limits connections and allows 60 seconds
to establish each connection.

To publish additional built outputs that are missing from `cache.nixos.org`,
use the selective uploader. It checks both caches, excludes the removed
IntelliJ/RustRover/VS Code packages and their archives, and excludes outputs
whose references require those packages or unreviewed raw store snapshots.
It verifies local contents against Nix's recorded hashes and excludes modified
outputs and their dependents.
It uploads each missing output independently, so standard dependencies remain
on `cache.nixos.org` instead of being duplicated in B2.

Prepare its Python environment and make a read-only upload plan:

```sh
nix build --impure --expr 'let f = builtins.getFlake (toString ./.); pkgs = import f.inputs.nixpkgs { system = builtins.currentSystem; }; in pkgs.python3.withPackages (ps: [ ps.boto3 ps.cryptography ps.zstandard ])' --out-link /tmp/b2-cache-python
/tmp/b2-cache-python/bin/python scripts/push-b2-missing.py plan --output /tmp/b2-plan.json
```

The plan lists the exact outputs and exclusions. Publish it with:

```sh
/tmp/b2-cache-python/bin/python scripts/push-b2-missing.py upload /tmp/b2-plan.json
```

Rerun the upload command to resume after an interruption. The uploader verifies
each exported NAR's hash and size, rejects known local cache credentials in the
archive stream, signs the metadata, and publishes metadata only after the
compressed archive has uploaded. It uses four concurrent workers by default
(`--jobs 1` makes uploads sequential), publishing selected dependencies before
their dependents. A local hash mismatch stops the upload rather than publishing
an invalid archive. Keep the official Nix cache enabled alongside
B2: these selectively uploaded outputs may reference dependencies stored there.

With a larger storage allowance, mirror upstream packages as well:

```sh
/tmp/b2-cache-python/bin/python scripts/push-b2-missing.py plan \
  --include-upstream --max-total-gb 100 --output /tmp/b2-mirror-plan.json
/tmp/b2-cache-python/bin/python scripts/push-b2-missing.py upload \
  /tmp/b2-mirror-plan.json --jobs 8
/tmp/b2-cache-python/bin/python scripts/push-b2-missing.py verify \
  /tmp/b2-mirror-plan.json --report /tmp/b2-mirror-report.json
```

Mirror planning also includes required paths without recorded builders when
they are publicly available upstream. The storage check counts existing object
versions and unfinished multipart uploads, then allows for the remaining
uncompressed data plus overhead. It refuses a plan or upload that could exceed
the configured total. Concurrent uploads from other machines can still change
bucket usage, so avoid starting separate bulk mirrors at the same time.

The initial larger mirror runs as the user service `nix-b2-mirror.service`.
Its job files, source GC roots, and final verification report live under
`~/.local/state/nix-b2/`. Check progress with:

```sh
systemctl --user status nix-b2-mirror
journalctl --user -u nix-b2-mirror -f
```

It resumes after failures or at the next login, skips completed paths, verifies
public signatures and archive sizes after uploading, and releases its source
GC roots on success. The completion report prevents the finished job from
running again. Closing a terminal does not interrupt it; logging out can pause
it until the next login when user lingering is disabled.

After the first upload initializes the bucket's binary-cache metadata, enable
daemon trust on each non-NixOS machine:

```sh
sudo install -m 644 b2-cache-nix.conf /etc/nix/b2-cache.conf
sudo sh -c 'grep -qxF "include b2-cache.conf" /etc/nix/nix.conf || printf "\ninclude b2-cache.conf\n" >> /etc/nix/nix.conf'
sudo systemctl restart nix-daemon
```

On NixOS, declare the equivalent cache URL, trusted substituter, and public key
through `nix.settings` instead. Keep `cache.nixos.org` enabled for packages
outside the selected builds. The flake also declares the public
B2 download URL and signing key; credentials are never included in the flake.

## CLI tools reference

Packages come from `home-manager/packages/cli-tools.nix` (all hosts) and a few
module-specific ones noted below.

### AI agents
| Tool | Description |
|---|---|
| `codex` | OpenAI coding agent (cached Nixpkgs unstable package) |
| `claude` | Claude Code (Pop!_OS only; configured in `home-manager/home-pop-os.nix`) |
| `opencode` | terminal coding agent |
| `copilot` | GitHub Copilot CLI (`copilot suggest`, `copilot explain`) |

### Files, search, inspection
| Tool | Description |
|---|---|
| `yazi` | TUI file manager |
| `fd` | fast `find` |
| `rg` / `ag` | fast grep (ripgrep / silver-searcher) |
| `bat` | cat with syntax highlighting |
| `dust` / `duf` | disk usage (du / df replacements) |
| `hexyl` / `bingrep` / `imhex` | hex viewers |
| `ouch` | compress/decompress anything (`ouch decompress x.tar.zst`) |
| `tldr` (tealdeer) | community man pages |

### Git
| Tool | Description |
|---|---|
| `gh` | GitHub CLI |
| `gitui` | TUI git client |
| `delta` | git diff pager |
| `scc` | code stats (lines, complexity) |

### Processes / system
| Tool | Description |
|---|---|
| `procs` | ps replacement |
| `htop` / `bottom` (`btm`) | process monitors |
| `lsof` | open files/sockets |
| `reptyr` / `screen` | steal/keep TTYs across disconnects |

### Shell conveniences
| Tool | Description |
|---|---|
| `fzf` | fuzzy finder |
| `mcfly` | smarter shell history |
| `z` (zoxide) | smart cd |
| `jq` | JSON processor |
| `croc` | send files to another machine |
| `xsel` / `xclip` | X clipboard |

### Network / crypto / secrets
| Tool | Description |
|---|---|
| `nmap` / `dig` | network discovery / DNS |
| `age` / `rage` | modern file encryption |
| `pass` | password store (`pass -c entry` copies to clipboard) |
| `secret-tool` is NOT installed - use `pass` |

### Kubernetes contexts and namespaces

`kubectx` and `kubens` are installed by `home-manager/packages/k8s.nix`,
including the `kubectl ctx` and `kubectl ns` plugin commands.

```sh
kubectl ctx                 # Choose a context interactively with fzf
kubectl ctx CONTEXT         # Switch cluster context
kubectl ctx -               # Return to the previous context
kubectl ns NAMESPACE        # Change the current context's namespace
kubectl config current-context
```

The tools use the standard kubeconfig (`~/.kube/config`, or `KUBECONFIG` when
set). Context switching does not start tunnels: a vCluster reached through a
local port-forward still needs its connection command running.

### Nix
| Tool | Description |
|---|---|
| `nom` (nix-output-monitor) | pretty nix build output |
| `nix-index` | find packages containing a file |
| `cachix` | binary cache hosting |

### Mail / calendar / reminders
| Tool | Description |
|---|---|
| `himalaya` | CLI mail client (M365 work account via msgraph backend) |
| `ortie` | OAuth token manager backing himalaya (`ortie token show -a sqc`) |
| `remind` | reminders + calendar daemon (see below) |
| `gcal` | cal-style month view, marks today |
| `khal` | calendar (config + vdir are nix-managed) |
| `vdirsyncer` | CalDAV sync (needs `~/.config/vdirsyncer/config`) |
| `newsboat` | RSS reader (feed list is nix-managed) |
| `watson` | time tracking |
| `qalc` | unit-aware calculator |

### Docs
| Tool | Description |
|---|---|
| `typst` | modern LaTeX alternative |
| `pandoc` | universal document converter |
| `zathura` | minimal PDF viewer |

### Hyprland session (NixOS, Pop!_OS and Precision)

The `nixos` and Pop!_OS desktops share Precision's Hyprland theme, keybindings, Rofi,
Waybar, notifications, clipboard, screenshots, and idle locking. DocSearch,
the Intel VA-API override, and laptop monitor assignments remain Precision-only.
`vb-100` keeps its XMonad configuration. Pop!_OS setup is described above.

On the NixOS desktop, apply both configurations:

```sh
sudo nixos-rebuild switch --flake .#nixos
home-manager switch --flake .#isithas@nixos
```

Log out and select **Hyprland** at the login screen. NixOS manages the session,
NVIDIA driver, desktop portals, and Hyprlock authentication; Home Manager manages
the desktop settings and user services.

`grim` + `slurp` (screenshots), `wl-clipboard` + `cliphist` (clipboard +
history), `brightnessctl`, `swaync-client -t` (notifications),
`nm-connection-editor` (network).

## Key workflows

**Reminders** — edit the `.reminders` text in
`home-manager/programs/remind/default.nix`, then `home-manager switch`. The
daemon (`-z`) re-reads the file within a minute, no restart needed. Today's
agenda: `remind ~/.reminders`. Reminders fire as critical notifications via
`notify-send`. Only the precision laptop runs the daemon
(`custom.remind.workReminders = true`); other hosts just get the binary.
Never edit `~/.reminders` directly - it is a symlink into the nix store.

**Calendar reminders** — with `custom.remind.calendarReminders = true`
(precision laptop only), each timed event in the khal calendars gets a
notification 10 and 5 minutes before the start, and at the start. The
`calendar-reminders` timer writes the events of the next 7 days to
`~/.local/state/calendar-reminders/calendar.rem` every 5 minutes, and the
`remind-calendar` daemon reads that file. All-day and cancelled events get
no notification.

**Mail** — himalaya's msgraph backend pulls tokens from ortie, which stores
them in `pass` as `ortie/sqc` (never edit that entry by hand). First-time
auth: `ortie auth get -a sqc`. Both `~/.config/himalaya/config.toml` and
`~/.config/ortie/config.toml` are unmanaged files on purpose so the wizards
can still edit them.
