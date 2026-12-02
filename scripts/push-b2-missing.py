#!/usr/bin/env python3
"""Plan, publish and verify built store outputs in the B2 cache.

Requires boto3, cryptography and zstandard for uploading. Downloads can combine
this cache with cache.nixos.org. Use --include-upstream to mirror upstream too.
"""

import argparse
import base64
import concurrent.futures
import configparser
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import threading
import time

BUCKET = "nix-cache-isubasinghe"
ENDPOINT = "s3.us-east-005.backblazeb2.com"
UPSTREAM = "https://cache.nixos.org"
PUBLIC = f"https://{ENDPOINT}/{BUCKET}"
IDE = re.compile(r"^(idea(?:IU)?[-.]|rust-rover-|RustRover-|vscode-|VSCode_)")
CONNECTIONS = threading.local()


def metadata_key(path):
    return Path(path).name.split("-", 1)[0] + ".narinfo"


def available(base, path):
    from urllib.parse import urlsplit
    url = urlsplit(base)
    for attempt in range(4):
        connections = getattr(CONNECTIONS, "items", {})
        CONNECTIONS.items = connections
        connection = connections.setdefault(url.netloc, http.client.HTTPSConnection(url.netloc, timeout=30))
        try:
            connection.request("HEAD", url.path + "/" + metadata_key(path))
            response = connection.getresponse()
            response.read()
            if response.status in (200, 404):
                return response.status == 200
            raise RuntimeError(f"Cache returned HTTP {response.status}: {base}")
        except (OSError, http.client.HTTPException, RuntimeError):
            connection.close()
            connections.pop(url.netloc, None)
            if attempt == 3:
                raise
            time.sleep(2 ** attempt)


def intact(path, info):
    actual = subprocess.check_output(["nix", "hash", "path", "--type", "sha256", path], text=True).strip()
    expected = info["narHash"]
    return actual == expected or nix_hash(actual) == nix_hash(expected)


def s3_client():
    import boto3
    from botocore.config import Config
    return boto3.Session(profile_name="nix-cache-b2").client(
        "s3", endpoint_url=f"https://{ENDPOINT}", region_name="us-east-005",
        config=Config(signature_version="s3v4", s3={"addressing_style": "path"},
                      connect_timeout=60, read_timeout=120, max_pool_connections=32,
                      retries={"mode": "standard", "max_attempts": 6},
                      request_checksum_calculation="when_required", response_checksum_validation="when_required"),
    )


def cache_inventory(client):
    """Count retained versions and unfinished uploads, not just live NARs."""
    keys, size = set(), 0
    for page in client.get_paginator("list_object_versions").paginate(Bucket=BUCKET):
        for item in page.get("Versions", []):
            size += item["Size"]
            if item["IsLatest"]:
                keys.add(item["Key"])
    for page in client.get_paginator("list_multipart_uploads").paginate(Bucket=BUCKET):
        for item in page.get("Uploads", []):
            for parts in client.get_paginator("list_parts").paginate(
                    Bucket=BUCKET, Key=item["Key"], UploadId=item["UploadId"]):
                size += sum(part["Size"] for part in parts.get("Parts", []))
    return keys, size


def check_budget(paths, occupied, maximum_gb):
    # Compression normally saves space. Allow expansion plus generous metadata
    # overhead, so even incompressible outputs fit under this run's limit.
    upper_bound = occupied + sum(v["narSize"] for v in paths.values()) * 1.01 + len(paths) * 65536
    print(f"B2 uses {occupied/1e9:.3f} GB; conservative post-upload bound: {upper_bound/1e9:.3f} GB "
          f"(limit {maximum_gb:g} GB).", flush=True)
    if upper_bound > maximum_gb * 1e9:
        raise ValueError("Upload could exceed the configured total storage limit")
    return int(upper_bound)


def plan(args):
    if args.inventory:
        info = json.loads(Path(args.inventory).read_text())
    else:
        info = json.loads(subprocess.check_output(["nix", "path-info", "--all", "--json"], text=True))
    if isinstance(info, list):
        info = {item["path"]: item for item in info}
    built = {p: v for p, v in info.items() if not p.endswith(".drv") and
             (v.get("deriver") or any(s.startswith("cache.nixos.org-1:") for s in v.get("signatures", [])))}
    excluded = {p: "removed IDE" for p in built if IDE.match(Path(p).name[33:])}
    candidates = sorted(set(built) - excluded.keys())
    mirror = getattr(args, "include_upstream", False)
    print(f"Checking {len(candidates)} built outputs...", flush=True)
    upstream, existing, missing = set(), set(), set()

    def check(path):
        if available(UPSTREAM, path):
            return path, "upstream"
        return path, "existing" if available(PUBLIC, path) else "missing"

    occupied = 0
    if mirror:
        keys, occupied = cache_inventory(s3_client())
        existing = {p for p in info if metadata_key(p) in keys}
        eligible, probed = set(candidates), set()
        # Some imported packages and tiny build hooks have no recorded deriver.
        # Include required paths that are public upstream, while leaving local
        # repository snapshots and private/generated inputs out of the mirror.
        while True:
            dependencies = {r for p in eligible for r in info[p]["references"]}
            unknown = dependencies - eligible - existing - excluded.keys() - probed
            unknown = {p for p in unknown if p in info and not p.endswith(".drv")}
            if not unknown:
                break
            probed.update(unknown)
            with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
                for p, public in pool.map(lambda p: (p, available(UPSTREAM, p)), sorted(unknown)):
                    if public and not IDE.match(Path(p).name[33:]):
                        eligible.add(p)
        missing = eligible - existing
        print(f"Included {len(eligible)-len(candidates)} additional public dependencies without recorded builders.", flush=True)
        check_budget({p: info[p] for p in missing}, occupied, args.max_total_gb)
    else:
        with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
            for index, (p, status) in enumerate(pool.map(check, candidates), 1):
                {"upstream": upstream, "existing": existing, "missing": missing}[status].add(p)
                if index % 500 == 0:
                    print(f"Checked {index}/{len(candidates)}; missing so far: {len(missing)}", flush=True)
    print(f"Verifying local contents of {len(missing)} missing outputs...", flush=True)
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        for index, (p, valid) in enumerate(pool.map(lambda p: (p, intact(p, info[p])), sorted(missing)), 1):
            if not valid:
                excluded[p] = "local NAR hash mismatch"
            if index % 500 == 0:
                print(f"Verified local contents: {index}/{len(missing)}", flush=True)
    # Do not publish an output whose closure would require an excluded IDE or
    # an unreviewed raw source/text snapshot. Propagate exclusions to parents.
    selected = missing - excluded.keys()
    while True:
        rejected = {}
        for p in selected:
            unresolved = set(info[p]["references"]) - selected - upstream - existing
            if unresolved:
                rejected[p] = "references an excluded, modified, or unbuilt path"
        if not rejected:
            break
        excluded.update(rejected)
        selected.difference_update(rejected)
    result = {
        "version": 1, "upstream": UPSTREAM, "destination": PUBLIC,
        "paths": {p: info[p] for p in sorted(selected)},
        "upstream_paths": sorted(upstream), "existing_paths": sorted(existing),
        "excluded": excluded, "include_upstream": mirror,
        "max_total_gb": getattr(args, "max_total_gb", 100),
    }
    Path(args.output).write_text(json.dumps(result, indent=2) + "\n")
    print(f"Plan: {len(selected)} new outputs, {sum(info[p]['narSize'] for p in selected)/1e9:.3f} GB uncompressed; "
          f"{len(upstream)} upstream, {len(existing)} already in B2, {len(excluded)} excluded.", flush=True)


def nix_hash(value):
    return "sha256:" + subprocess.check_output(
        ["nix", "hash", "convert", "--hash-algo", "sha256", "--to", "nix32", value], text=True,
    ).strip()


def signing_key():
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
    from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
    path = Path.home() / ".config/nix/b2-cache.key"
    if path.stat().st_mode & 0o077:
        raise ValueError("Signing key must have mode 600")
    name, encoded = path.read_text().strip().split(":", 1)
    raw = base64.b64decode(encoded, validate=True)
    if len(raw) != 64:
        raise ValueError("Invalid Nix Ed25519 signing key")
    key = Ed25519PrivateKey.from_private_bytes(raw[:32])
    public = key.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)
    trust = Path(__file__).resolve().parents[1] / "b2-cache-nix.conf"
    expected = next(l.split("=", 1)[1].strip() for l in trust.read_text().splitlines()
                    if l.startswith("extra-trusted-public-keys ="))
    if raw[32:] != public or name + ":" + base64.b64encode(public).decode() != expected:
        raise ValueError("Signing key does not match configured public key")
    return name, key


def private_values():
    """Known credentials from this setup must never be published in a NAR."""
    values = []
    config = configparser.RawConfigParser()
    config.read(Path.home() / ".aws/credentials")
    for section in config.sections():
        for field in ("aws_access_key_id", "aws_secret_access_key", "aws_session_token"):
            value = config.get(section, field, fallback="")
            if len(value) >= 12:
                values.append(value.encode())
    for name in (".config/nix/b2-cache.key", ".config/cachix/imported-token.txt"):
        path = Path.home() / name
        if path.exists():
            value = path.read_bytes().strip()
            if len(value) >= 12:
                values.append(value)
                if name.endswith(".key"):
                    values.append(value.split(b":", 1)[1])
    return values


def prepare(path, info, directory, name, key, secrets):
    import zstandard
    nar = directory / "payload.nar.zst"
    digest, size, tail = hashlib.sha256(), 0, b""
    overlap = max(map(len, secrets), default=1) - 1
    with subprocess.Popen(["nix-store", "--dump", path], stdout=subprocess.PIPE) as process:
        with nar.open("wb") as output, zstandard.ZstdCompressor(level=2).stream_writer(output) as compressor:
            while block := process.stdout.read(1024 * 1024):
                check = tail + block
                if any(secret in check for secret in secrets):
                    process.kill()
                    raise ValueError(f"Refusing to publish credentials found in {path}")
                tail = check[-overlap:] if overlap else b""
                digest.update(block)
                size += len(block)
                compressor.write(block)
        if process.wait():
            raise RuntimeError(f"NAR export failed: {path}")
    sri = "sha256-" + base64.b64encode(digest.digest()).decode()
    if size != info["narSize"] or nix_hash(sri) != nix_hash(info["narHash"]):
        raise ValueError(f"Local NAR failed hash/size verification: {path}")
    with nar.open("rb") as stream:
        file_hash = hashlib.file_digest(stream, "sha256").hexdigest()
    nar_hash = nix_hash(sri)
    refs = sorted(info["references"])
    fingerprint = f"1;{path};{nar_hash};{size};{','.join(refs)}".encode()
    signature = key.sign(fingerprint)
    key.public_key().verify(signature, fingerprint)
    object_key = f"nar/{file_hash}.nar.zst"
    lines = [f"StorePath: {path}", f"URL: {object_key}", "Compression: zstd",
             f"FileHash: sha256:{file_hash}", f"FileSize: {nar.stat().st_size}",
             f"NarHash: {nar_hash}", f"NarSize: {size}",
             "References: " + " ".join(Path(r).name for r in refs),
             f"Sig: {name}:" + base64.b64encode(signature).decode()]
    if info.get("deriver"):
        lines.append("Deriver: " + Path(info["deriver"]).name)
    if info.get("ca"):
        lines.append("CA: " + info["ca"])
    return nar, object_key, ("\n".join(lines) + "\n").encode()


def upload(args):
    from boto3.s3.transfer import TransferConfig
    manifest = json.loads(Path(args.plan).read_text())
    if manifest["version"] != 1 or manifest["destination"] != PUBLIC or manifest["upstream"] != UPSTREAM:
        raise ValueError("Unexpected upload plan destination/version")
    name, key = signing_key()
    secrets = private_values()
    client = s3_client()
    remote_keys, occupied = cache_inventory(client)
    paths = manifest["paths"]
    check_budget({p: v for p, v in paths.items() if metadata_key(p) not in remote_keys},
                 occupied, manifest.get("max_total_gb", 100))
    transfer = TransferConfig(multipart_threshold=16*1024*1024, multipart_chunksize=8*1024*1024, max_concurrency=2)
    # Publish dependencies first so each advertised path is immediately usable.
    # Self references are allowed; the scheduler rejects cycles between outputs.
    ordered, seen = [], set()
    def visit(p):
        if p in seen or p not in paths:
            return
        seen.add(p)
        for ref in paths[p]["references"]:
            visit(ref)
        ordered.append(p)
    for p in sorted(paths):
        visit(p)
    def publish(index, p):
        if metadata_key(p) in remote_keys or (not manifest.get("include_upstream", False) and available(UPSTREAM, p)):
            print(f"[{index}/{len(ordered)}] Already cached: {p}", flush=True)
            return 0
        print(f"[{index}/{len(ordered)}] Preparing {p}", flush=True)
        with tempfile.TemporaryDirectory(prefix="b2-nar-") as temporary:
            nar, object_key, metadata = prepare(p, paths[p], Path(temporary), name, key, secrets)
            client.upload_file(str(nar), BUCKET, object_key, Config=transfer)
            # Publish metadata last; incomplete uploads never advertise a path.
            client.put_object(Bucket=BUCKET, Key=metadata_key(p), Body=metadata, ContentType="text/plain")
            print(f"Published {p}: {nar.stat().st_size} compressed bytes", flush=True)
            return nar.stat().st_size
    total, done, running = 0, set(), {}
    pending = dict(enumerate(ordered, 1))
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        while pending or running:
            for index, p in list(pending.items()):
                if len(running) >= args.jobs:
                    break
                dependencies = (set(paths[p]["references"]) & paths.keys()) - {p}
                if dependencies <= done:
                    running[pool.submit(publish, index, p)] = p
                    del pending[index]
            if pending and not running:
                raise ValueError("Cyclic references in upload plan; refusing to publish an incomplete group")
            completed, _ = concurrent.futures.wait(running, return_when=concurrent.futures.FIRST_COMPLETED)
            for future in completed:
                total += future.result()
                done.add(running.pop(future))
    print(f"Complete: {len(ordered)} selected paths available; uploaded {total} compressed bytes this run.", flush=True)


def public_request(method, object_key):
    for attempt in range(4):
        if not getattr(CONNECTIONS, "public", None):
            CONNECTIONS.public = http.client.HTTPSConnection(ENDPOINT, timeout=30)
        try:
            CONNECTIONS.public.request(method, f"/{BUCKET}/{object_key}")
            response = CONNECTIONS.public.getresponse()
            data = response.read()
            if response.status != 200:
                raise RuntimeError(f"Public cache returned HTTP {response.status}: {object_key}")
            return data, {k.lower(): v for k, v in response.getheaders()}
        except (OSError, http.client.HTTPException, RuntimeError):
            CONNECTIONS.public.close()
            CONNECTIONS.public = None
            if attempt == 3:
                raise
            time.sleep(2 ** attempt)


def verify(args):
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
    manifest = json.loads(Path(args.plan).read_text())
    if manifest["destination"] != PUBLIC:
        raise ValueError("Unexpected verification destination")
    trust = Path(__file__).resolve().parents[1] / "b2-cache-nix.conf"
    configured = next(l.split("=", 1)[1].strip() for l in trust.read_text().splitlines()
                      if l.startswith("extra-trusted-public-keys ="))
    name, encoded = configured.split(":", 1)
    key = Ed25519PublicKey.from_public_bytes(base64.b64decode(encoded, validate=True))

    def check(path):
        raw, _ = public_request("GET", metadata_key(path))
        fields = dict(l.split(": ", 1) for l in raw.decode().splitlines() if ": " in l)
        info = manifest["paths"][path]
        refs = sorted("/nix/store/" + r for r in fields.get("References", "").split())
        if (fields["StorePath"] != path or int(fields["NarSize"]) != info["narSize"]
                or fields["NarHash"] != nix_hash(info["narHash"]) or refs != sorted(info["references"])):
            raise ValueError(f"Published metadata differs from the plan: {path}")
        signature_name, signature = fields["Sig"].split(":", 1)
        if signature_name != name:
            raise ValueError(f"Unexpected signing key: {path}")
        fingerprint = f"1;{path};{fields['NarHash']};{fields['NarSize']};{','.join(refs)}".encode()
        key.verify(base64.b64decode(signature, validate=True), fingerprint)
        if not re.fullmatch(r"nar/[0-9a-z]{52,64}\.nar\.(zst|xz)", fields["URL"]):
            raise ValueError(f"Unexpected archive URL: {path}")
        _, headers = public_request("HEAD", fields["URL"])
        if int(headers["content-length"]) != int(fields["FileSize"]):
            raise ValueError(f"Published archive size differs: {path}")
        return int(fields["FileSize"])

    sizes = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        for index, size in enumerate(pool.map(check, sorted(manifest["paths"])), 1):
            sizes.append(size)
            if index % 500 == 0:
                print(f"Verified public signatures and archives: {index}/{len(manifest['paths'])}", flush=True)
    report = {"verified_paths": len(sizes), "compressed_bytes": sum(sizes), "completed_at": time.time(),
              "plan_sha256": hashlib.sha256(Path(args.plan).read_bytes()).hexdigest()}
    target = Path(args.report)
    temporary = target.with_suffix(".tmp")
    temporary.write_text(json.dumps(report, indent=2) + "\n")
    temporary.replace(target)
    print(f"Verified {len(sizes)} public paths, {sum(sizes)/1e9:.3f} GB compressed.", flush=True)


def run_job(args):
    """Resume a background job; release only the GC roots made for this plan."""
    report = Path(args.report)
    digest = hashlib.sha256(Path(args.plan).read_bytes()).hexdigest()
    verified = report.exists() and json.loads(report.read_text()).get("plan_sha256") == digest
    if not verified:
        upload(args)
        verify(args)
    planned = set(json.loads(Path(args.plan).read_text())["paths"])
    for root in Path(args.source_roots).iterdir():
        if (re.fullmatch(r"root(?:-[0-9]+)?", root.name) and root.is_symlink()
                and str(root.readlink()) in planned):
            root.unlink()
    report.with_suffix(".complete").write_text("Verified upload completed; source GC roots released.\n")
    print("Mirror job finished and verified.", flush=True)


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    planning = commands.add_parser("plan")
    planning.add_argument("--inventory", help="Existing nix path-info --all --json output")
    planning.add_argument("--output", required=True)
    planning.add_argument("--include-upstream", action="store_true", help="Also mirror packages available from cache.nixos.org")
    planning.add_argument("--max-total-gb", type=float, default=100, help="Conservative total bucket storage limit, including retained versions")
    publishing = commands.add_parser("upload")
    publishing.add_argument("plan")
    publishing.add_argument("--jobs", type=int, choices=range(1, 17), default=4)
    verification = commands.add_parser("verify")
    verification.add_argument("plan")
    verification.add_argument("--report", required=True)
    job = commands.add_parser("run-job")
    job.add_argument("plan")
    job.add_argument("--report", required=True)
    job.add_argument("--source-roots", required=True)
    job.add_argument("--jobs", type=int, choices=range(1, 17), default=8)
    args = parser.parse_args()
    {"plan": plan, "upload": upload, "verify": verify, "run-job": run_job}[args.command](args)
