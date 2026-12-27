"""Publish signed Puro releases to a single Cloudflare R2 bucket."""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import fcntl
from http.client import HTTPException
import json
import os
from pathlib import Path
import re
import shlex
import sys
import time
import urllib.error
import urllib.request

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError, HTTPClientError, IncompleteReadError
from cryptography.exceptions import InvalidSignature

import configure
import publish
from catalog import CONFIG_DIR

ENV = CONFIG_DIR / "r2.env"
WORKERS = 24
SITE = publish.BASE
PREFIX = SITE.as_posix() + "/"
MANIFEST = "manifest.json"
HASH = r"[0-9a-f]{64}"
RESOURCE = re.compile(rf"images/{HASH}[.]jpg|files/{HASH}/(catalog[.]json|vectors[.]f16|regions[.]u8)")


def settings(path):
    if path.stat().st_mode & 0o077:
        raise ValueError("Restrict r2.env permissions with chmod 600")
    env = {}
    for line in path.read_text().splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        name, sep, value = line.removeprefix("export ").partition("=")
        name = name.strip()
        values = shlex.split(value, comments=True)
        if not sep or len(values) != 1 or name in env:
            raise ValueError("Invalid or duplicate entry in r2.env")
        env[name] = values[0]
    url = env["R2_ENDPOINT"].rstrip("/")
    found = re.fullmatch(r"https://([0-9a-f]{32})(?:[.](?:eu|us|fedramp))?[.]r2[.]cloudflarestorage[.]com", url)
    if not found or env.get("R2_ACCOUNT_ID", found[1]) != found[1]:
        raise ValueError("Check R2_ENDPOINT and R2_ACCOUNT_ID")
    if env["R2_BUCKET"] != "puro-card-art":
        raise ValueError("Expected the dedicated puro-card-art bucket")
    env["R2_ENDPOINT"] = url
    env["R2_PUBLIC_URL"] = configure.check_origin(env["R2_PUBLIC_URL"])
    for field in ("R2_ACCESS_KEY_ID", "R2_SECRET_ACCESS_KEY"):
        if not env[field]:
            raise ValueError("Missing R2 credentials")
    return env


def client(env):
    return boto3.client("s3", endpoint_url=env["R2_ENDPOINT"], region_name="auto",
                        aws_access_key_id=env["R2_ACCESS_KEY_ID"],
                        aws_secret_access_key=env["R2_SECRET_ACCESS_KEY"],
                        config=Config(s3={"addressing_style": "path"}, connect_timeout=10, read_timeout=45,
                                      request_checksum_calculation="when_required",
                                      response_checksum_validation="when_required",
                                      max_pool_connections=WORKERS,
                                      retries={"mode": "standard", "max_attempts": 5}))


def read_checked(path, digest):
    if path.is_symlink() or path.resolve() != path:
        raise ValueError(f"Unsafe resource path {path}")
    data = path.read_bytes()
    if publish.sha(data) != digest:
        raise ValueError(f"Digest mismatch for {path.name}")
    return data


def inventory(site, data):
    if data["visibility"] != "approved" or data["format"] != 2:
        raise ValueError("Expected approved format 2")
    if not data["issuedAt"] <= int(time.time()) < data["expiresAt"]:
        raise ValueError("Release is expired or not yet valid, check clock and reissue")
    objects = {}
    parts = [data["catalog"]]
    if data.get("recognition"):
        parts.extend(data["recognition"][k] for k in ("vectors", "regions"))
    for part in parts:
        path = f"files/{part['sha256']}/{part['name']}"
        if not RESOURCE.fullmatch(path):
            raise ValueError("Invalid resource name")
        objects[path] = part["sha256"]
    catalog = next(iter(objects))
    rows = json.loads(read_checked(site / catalog, objects[catalog]))
    images = {}
    for row in rows:
        variants = [row[k]["sha256"] for k in ("thumb", "display")]
        for digest in variants:
            if not re.fullmatch(HASH, digest):
                raise ValueError("Invalid image digest")
            objects[f"images/{digest}.jpg"] = digest
        images[row["artworkID"]] = variants
    return objects, images


def write_atomic(path, data):
    tmp = path.with_suffix(".tmp")
    with tmp.open("wb") as out:
        out.write(data)
        out.flush()
        os.fsync(out.fileno())
    tmp.replace(path)


def state_for_release(old, data, objects, images, digest, key):
    """Remember old JPEG variants for revocation even after re-encoding."""
    if old:
        if key != old["key"]:
            raise ValueError("Unexpected signing key for this site")
        if digest != old["digest"] and data["issuedAt"] <= old["issuedAt"]:
            raise ValueError("Stale manifest. Reissue an approved snapshot to roll back")
        for field in ("revokedArtworkIDs", "revokedHashes"):
            if not set(old[field]).issubset(data[field]):
                raise ValueError(f"Missing prior {field} entries")
    variants = old.get("variants", {}).copy()
    for aid, hashes in images.items():
        variants[aid] = sorted(set(variants.get(aid, [])) | set(hashes))
    blocked = set(old.get("blocked", [])) | set(data["revokedHashes"])
    revoked = set(data["revokedArtworkIDs"])
    for aid in revoked:
        blocked.update(variants.get(aid, []))
    if blocked.intersection(objects.values()):
        raise ValueError("A new resource conflicts with a prior withdrawal")
    for aid, hashes in variants.items():
        if aid not in revoked and blocked.intersection(hashes):
            raise ValueError(f"Include related artwork {aid} in revokedArtworkIDs")

    # Existing clients can read older files until their manifest expires.
    # Discard superseded catalogs and indexes on a withdrawal.
    retained = old.get("retained", {}).copy()
    withdrawn = any(set(data[k]) - set(old.get(k, [])) for k in ("revokedArtworkIDs", "revokedHashes"))
    remove = []
    for name, expiry in retained.items():
        if not RESOURCE.fullmatch(name):
            raise ValueError("Invalid managed path in deployment state")
        file_hash = Path(name).stem if name.startswith("images/") else name.split("/")[1]
        if name not in objects and (expiry <= time.time() or file_hash in blocked or
                                    (withdrawn and name.startswith("files/"))):
            remove.append(name)
    for name in objects:
        retained[name] = max(data["expiresAt"], retained.get(name, 0))
    state = {k: data[k] for k in ("issuedAt", "revokedArtworkIDs", "revokedHashes")}
    state.update(key=key, digest=digest, variants=variants, retained=retained, blocked=sorted(blocked))
    return state, remove


def read_live(s3, bucket):
    try:
        item = s3.get_object(Bucket=bucket, Key=PREFIX + MANIFEST)
    except ClientError as exc:
        if exc.response["Error"]["Code"] == "NoSuchKey":
            return None, None
        raise
    with item["Body"] as body:
        return publish.sha(body.read(publish.MAX_MANIFEST + 1)), item["ETag"]


def upload_assets(s3, bucket, site, objects, known, checkpoint):
    # Only reuse an ETag recorded after checking this object's SHA-256.
    if checkpoint.exists():
        known = known | json.loads(checkpoint.read_bytes())
    existing = {}
    pages = s3.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix=PREFIX)
    for page in pages:
        for item in page.get("Contents", []):
            name = item["Key"][len(PREFIX):]
            if name in objects:
                existing[name] = item["ETag"]

    def transfer(name):
        tag = existing.get(name)
        if tag and tag == known.get(name):
            return name, tag
        target = dict(Bucket=bucket, Key=PREFIX + name)
        if not tag:
            content = read_checked(site / name, objects[name])
            mime = {".jpg": "image/jpeg", ".json": "application/json"}.get(Path(name).suffix,
                                                                          "application/octet-stream")
            try:
                s3.put_object(**target, Body=content, ContentType=mime, CacheControl="public, max-age=3600",
                              IfNoneMatch="*")
            except ClientError as error:
                # A retried conditional PUT can encounter its own completed write.
                if error.response["Error"]["Code"] != "PreconditionFailed":
                    raise
        # SDK retries do not cover a connection lost while streaming the body.
        size = (site / name).stat().st_size
        for attempt in range(5):
            try:
                response = s3.get_object(**target)
                with response["Body"] as stream:
                    if response.get("ContentLength") != size:
                        raise ValueError(f"R2 checksum mismatch (unexpected size) for {name}")
                    data = stream.read()
                if len(data) < size:
                    raise IncompleteReadError(actual_bytes=len(data), expected_bytes=size)
                if publish.sha(data) != objects[name]:
                    raise ValueError(f"R2 checksum mismatch for {name}")
                return name, response["ETag"]
            except (HTTPClientError, IncompleteReadError):
                if attempt == 4:
                    raise
                time.sleep(2 ** attempt)

    tags = {}
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        jobs = [pool.submit(transfer, name) for name in objects]
        try:
            for job in as_completed(jobs):
                name, tag = job.result()
                tags[name] = tag
                if len(tags) % 250 == 0:
                    write_atomic(checkpoint, json.dumps(tags).encode())
                    print(f"Verified {len(tags)}/{len(objects)} objects", flush=True)
        except BaseException:
            for job in jobs:
                job.cancel()
            write_atomic(checkpoint, json.dumps(tags).encode())
            raise
    print(f"Uploaded {len(objects) - len(existing)}, reused {len(existing)} objects")
    return tags


def activate(s3, bucket, site, private, release, envelope, key):
    digest = publish.sha(envelope)
    objects, images = inventory(site, release)
    ledger = private / "state.json"
    old = json.loads(ledger.read_bytes()) if ledger.exists() else {}
    live, etag = read_live(s3, bucket)
    # Recover a successful conditional write interrupted before the local commit.
    pending = private / "pending.json"
    if pending.exists() and live and live != old.get("digest"):
        candidate = json.loads(pending.read_bytes())
        if candidate["digest"] == live:
            pending.replace(ledger)
            old = candidate
    if live != old.get("digest"):
        raise ValueError("Live manifest and local state differ. Restore the matching state backup.")
    state, remove = state_for_release(old, release, objects, images, digest, key)
    checkpoint = private / "verified.json"
    state["etags"] = upload_assets(s3, bucket, site, objects, old.get("etags", {}), checkpoint)
    # Carry cleanup across process failures; only managed paths can be removed.
    remove = sorted((set(remove) | set(old.get("cleanup", []))) - objects.keys())
    state["cleanup"] = remove
    if time.time() >= release["expiresAt"]:
        raise ValueError("Manifest expired during transfer")
    write_atomic(pending, json.dumps(state).encode())
    if live != digest:
        condition = {"IfMatch": etag} if etag else {"IfNoneMatch": "*"}
        s3.put_object(Bucket=bucket, Key=PREFIX + MANIFEST, Body=envelope, ContentType="application/json",
                      CacheControl="no-cache, max-age=0, must-revalidate", **condition)
    if read_live(s3, bucket)[0] != digest:
        raise ValueError("Manifest readback failed. Retry with the same release.")
    pending.replace(ledger)
    checkpoint.unlink(missing_ok=True)
    for name in remove:
        if not RESOURCE.fullmatch(name) or name not in state["retained"]:
            raise ValueError("Invalid cleanup target")
        s3.delete_object(Bucket=bucket, Key=PREFIX + name)
        del state["retained"][name]
    if remove:
        state["cleanup"] = []
        write_atomic(ledger, json.dumps(state).encode())
    print(f"R2 release {release['releaseID']} verified, {len(remove)} retired")


def verify_public(url, envelope):
    req = urllib.request.Request(url, headers={"User-Agent": "Puro-Check/1.0", "Cache-Control": "no-cache"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=15) as response:
                if response.geturl() == url and response.read(len(envelope) + 1) == envelope:
                    return
                reason = "unexpected URL or manifest"
        except urllib.error.HTTPError as error:
            reason = f"HTTP {error.code}"
            error.close()
            if error.code < 500 and error.code not in (404, 408, 429):
                break
        except (HTTPException, OSError) as error:
            reason = type(error).__name__
        if attempt < 2:
            time.sleep(2 ** attempt)
    raise ValueError(f"R2 updated but public verification failed ({reason}). "
                     "Check custom domain and cache, then retry the same release.")


def deploy(source, public_key, env_file, home, dry_run):
    if source.is_symlink():
        raise ValueError("Expected a release directory, not a symlink")
    root = source.resolve()
    site = root / SITE
    key = public_key.read_text().strip()
    envelope = (site / MANIFEST).read_bytes()
    release = publish.verify(root, publish.public_key(public_key))
    if envelope != (site / MANIFEST).read_bytes():
        raise ValueError("Manifest changed during verification")
    if dry_run:
        print(f"Verified {release['count']} artworks. Local dry run only.")
        return
    env = settings(env_file)
    if json.loads(configure.CONFIG.read_bytes()) != configure.configuration(env["R2_PUBLIC_URL"], key):
        raise ValueError("App origin or public key differs. Check CardArtService.json before publishing.")
    folder = home / "r2" / publish.sha((env["R2_ENDPOINT"] + "/" + env["R2_BUCKET"]).encode())
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (folder / "publish.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        activate(client(env), env["R2_BUCKET"], site, folder, release, envelope, publish.sha(key.encode()))
        url = env["R2_PUBLIC_URL"] + "/" + PREFIX + MANIFEST
        verify_public(url, envelope)
        print("Public HTTPS manifest verified")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True, help="Verified publish.py output root")
    parser.add_argument("--public-key", type=Path, default=CONFIG_DIR / "key.pub")
    parser.add_argument("--env-file", type=Path, default=ENV)
    parser.add_argument("--dry-run", action="store_true", help="Verify local files without network access")
    args = parser.parse_args()
    try:
        deploy(args.source, args.public_key, args.env_file, CONFIG_DIR, args.dry_run)
    except ClientError as error:
        sys.exit(f"R2 {error.operation_name}: {error.response['Error']['Code']}")
    except (BotoCoreError, InvalidSignature) as error:
        sys.exit(f"Deployment failed: {type(error).__name__}")
    except (ValueError, OSError, KeyError, TypeError) as error:
        sys.exit(f"Deployment failed: {error}")


if __name__ == "__main__":
    main()
