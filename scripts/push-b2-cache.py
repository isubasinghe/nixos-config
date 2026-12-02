#!/usr/bin/env python3
"""Publish selected local builds and their required runtime dependencies to B2."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
from urllib.parse import urlencode


BUCKET = "nix-cache-isubasinghe"
ENDPOINT = "s3.us-east-005.backblazeb2.com"
REGION = "us-east-005"


def store_root(value):
    path = Path(value).resolve(strict=True)
    if len(path.parts) < 4 or path.parts[:3] != ("/", "nix", "store"):
        raise ValueError(f"Not a Nix store path: {value}")
    return str(Path(*path.parts[:4]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="*", help="Built store paths; defaults to installed Codex, Ortie and Emacs")
    parser.add_argument("--dry-run", action="store_true", help="List candidates and uncompressed size without uploading")
    parser.add_argument("--profile", default="nix-cache-b2", help="AWS credential profile (default: nix-cache-b2)")
    parser.add_argument(
        "--key-file", type=Path,
        default=Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "nix/b2-cache.key",
        help="Private Nix signing key outside the repository",
    )
    args = parser.parse_args()
    supplied = args.paths or [str(Path.home() / ".nix-profile/bin" / name) for name in ("codex", "ortie", "emacs")]
    roots = sorted({store_root(path) for path in supplied})
    result = subprocess.run(
        ["nix", "path-info", "--recursive", "--json", *roots],
        check=True, capture_output=True, text=True,
    )
    info = json.loads(result.stdout)
    if isinstance(info, list):
        info = {entry["path"]: entry for entry in info}
    # Unlike Cachix, Nix's S3 store requires every reference to be valid in
    # this cache. Limit the roots, but retain their complete runtime closure.
    selected = sorted(info)
    size = sum(info[path]["narSize"] for path in selected)
    print(f"Selected {len(selected)} of {len(info)} runtime paths: {size / 1e6:.1f} MB uncompressed.", flush=True)
    for path in selected:
        print(path, flush=True)
    if args.dry_run or not selected:
        return
    key = args.key_file.expanduser().resolve(strict=True)
    if key.stat().st_mode & 0o077:
        raise ValueError(f"Signing key must be private: chmod 600 {key}")
    trust_file = Path(__file__).resolve().parents[1] / "b2-cache-nix.conf"
    public_key = next(
        line.split("=", 1)[1].strip() for line in trust_file.read_text().splitlines()
        if line.startswith("extra-trusted-public-keys =")
    )
    with key.open("rb") as stream:
        derived = subprocess.run(
            ["nix", "key", "convert-secret-to-public"], stdin=stream,
            capture_output=True, check=True,
        ).stdout.decode().strip()
    if derived != public_key:
        raise ValueError("The signing key does not match b2-cache-nix.conf; refusing to upload.")
    params = urlencode({
        "endpoint": ENDPOINT, "region": REGION, "scheme": "https",
        "profile": args.profile, "secret-key": str(key),
        "compression": "zstd", "compression-level": "2",
        "priority": "50",
        "multipart-upload": "true", "multipart-chunk-size": str(8 * 1024 * 1024),
    })
    subprocess.run(
        ["nix", "copy", "--option", "connect-timeout", "60",
         "--option", "http-connections", "4",
         "--to", f"s3://{BUCKET}?{params}", *roots],
        check=True,
    )


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        if isinstance(error, subprocess.CalledProcessError) and error.stderr:
            print(error.stderr, file=sys.stderr, end="")
        sys.exit(str(error))
