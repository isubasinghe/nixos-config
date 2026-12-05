# Binary caches

Run commands from the repository root. Keep `cache.nixos.org` enabled alongside the custom caches.
Accept the cache settings from `flake.nix`, or use `--accept-flake-config`.
Downloads need no credentials. Keep upload credentials outside this repository.
`path:.` can copy untracked and ignored files into the readable Nix store.

## Backblaze B2

The public bucket is `nix-cache-isubasinghe`, in region `us-east-005`.
Its endpoint is `s3.us-east-005.backblazeb2.com`. Machines connect directly to B2 without an Attic server.

### Configure uploads

Create a bucket-scoped read/write application key. Configure the local AWS profile:

```sh
nix shell --inputs-from path:. nixpkgs#awscli2 --command \
  aws configure --profile nix-cache-b2
```

Use the key ID, application key, and region `us-east-005`.
AWS stores credentials in `~/.aws/credentials`.
Copy the existing private signing key securely from Pop!_OS to `~/.config/nix/b2-cache.key`. Set its mode to `600`.
If you replace the signing key, update the trusted public key on every reader.

### Upload selected programs

```sh
python3 scripts/push-b2-cache.py --dry-run
python3 scripts/push-b2-cache.py
```

The defaults are Codex, Ortie, and Emacs. You can supply built store paths instead.
This uploader includes all runtime dependencies, including upstream packages.
It signs uploads and compresses archives with zstd. It limits connections and uses a 60-second connection timeout.
The preview reports uncompressed candidate sizes. Nix skips paths already in B2 during upload.
Repeat the upload command after a failure to resume.

### Upload missing outputs

This uploader checks both caches and keeps upstream dependencies on `cache.nixos.org`.
It excludes removed IDE packages, their archives, unreviewed raw store snapshots, and dependent outputs.
It also excludes modified local outputs and their dependents.

Create the Python environment and upload plan:

```sh
nix build --impure --expr 'let f = builtins.getFlake (toString ./.); pkgs = import f.inputs.nixpkgs { system = builtins.currentSystem; }; in pkgs.python3.withPackages (ps: [ ps.boto3 ps.cryptography ps.zstandard ])' --out-link /tmp/b2-cache-python
/tmp/b2-cache-python/bin/python scripts/push-b2-missing.py plan --output /tmp/b2-plan.json
```

Review the listed outputs and exclusions. Upload the plan:

```sh
/tmp/b2-cache-python/bin/python scripts/push-b2-missing.py upload /tmp/b2-plan.json
```

Repeat the command to resume. The default is four workers. Use `--jobs 1` for sequential uploads.
The uploader checks archive hashes and sizes, rejects known local cache credentials, and uploads selected dependencies first.
It signs metadata and publishes metadata after the compressed archive. A hash mismatch stops the upload.

### Mirror upstream packages

```sh
/tmp/b2-cache-python/bin/python scripts/push-b2-missing.py plan \
  --include-upstream --max-total-gb 100 --output /tmp/b2-mirror-plan.json
/tmp/b2-cache-python/bin/python scripts/push-b2-missing.py upload \
  /tmp/b2-mirror-plan.json --jobs 8
/tmp/b2-cache-python/bin/python scripts/push-b2-missing.py verify \
  /tmp/b2-mirror-plan.json --report /tmp/b2-mirror-report.json
```

The plan includes required upstream paths without recorded builders.
Storage checks count object versions, unfinished multipart uploads, remaining uncompressed data, and overhead.
The helper rejects plans or uploads that could exceed the limit. Do not run separate bulk mirrors concurrently.

The initial mirror uses `nix-b2-mirror.service`:

```sh
systemctl --user status nix-b2-mirror
journalctl --user -u nix-b2-mirror -f
```

Job files, source GC roots, and reports are in `~/.local/state/nix-b2/`.
The service resumes after failures or at the next login. It skips completed paths.
It checks public signatures and archive sizes, then releases source GC roots after success.
The completion report prevents another run. Terminal closure does not stop the service.
Without user lingering, logout can pause the service until the next login.

### Configure downloads

After the first upload creates cache metadata, configure daemon trust on each non-NixOS machine:

```sh
sudo install -m 644 b2-cache-nix.conf /etc/nix/b2-cache.conf
sudo sh -c 'grep -qxF "include b2-cache.conf" /etc/nix/nix.conf || printf "\ninclude b2-cache.conf\n" >> /etc/nix/nix.conf'
sudo systemctl restart nix-daemon
```

On NixOS, declare the cache URL, trusted substituter, and public key through `nix.settings`.
Use the values in [b2-cache-nix.conf](../b2-cache-nix.conf).

## Cachix

The cache is `isubasinghe-nixos`. Install Cachix before you configure daemon trust:

```sh
sudo /usr/bin/env PATH=/nix/var/nix/profiles/default/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  "$(command -v cachix)" use isubasinghe-nixos --mode root-nixconf
sudo systemctl restart nix-daemon
```

Restart the daemon only when no builds are running. The explicit PATH lets Cachix find `nix-env` through sudo.
For trust errors, check `~/.config/nix/nix.conf` for overrides of `substituters` and `trusted-public-keys`.
Save a backup before you remove stale overrides.

Save a read/write upload token as your normal user. Use Bash:

```bash
umask 077
read -rsp 'Cachix token: ' cachix_token
printf '\n'
printf '%s' "$cachix_token" | cachix authtoken --stdin
unset cachix_token
chmod 600 ~/.config/cachix/cachix.dhall
cachix doctor --cache isubasinghe-nixos
```

For a limited cache, upload expensive local builds instead of the complete Home Manager generation:

```bash
set -euo pipefail
for program in codex ortie emacs; do
  readlink -f "$HOME/.nix-profile/bin/$program"
done | cut -d/ -f1-4 | sort -u > /tmp/nixos-cache-builds.txt
cachix push --jobs 2 --num-concurrent-chunks 1 --chunk-size 8388608 \
  isubasinghe-nixos < /tmp/nixos-cache-builds.txt
```

Uploads include runtime dependencies. Check missing compressed sizes against available space.
Cache setup does not enable automatic uploads. See [Cachix upload workflows](https://docs.cachix.org/pushing).
