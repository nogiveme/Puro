"""Update the signed index for the existing card gallery in the dedicated R2 bucket."""
import argparse
import fcntl
import json
import plistlib
import re
import shlex
import sys
import time
import urllib.request

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

from encoder import ROOT, DIM
from gallery import BUNDLE, PRIVATE, catalog, sha

PREFIX = "v1/card-art/"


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
    env["R2_PUBLIC_URL"] = env["R2_PUBLIC_URL"].rstrip("/")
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
                                      retries={"mode": "standard", "max_attempts": 5}))


def connect():
    env = settings(PRIVATE / "r2.env")
    origin = json.loads((ROOT / "Puro/CardArtService.json").read_bytes())["origin"]
    if env["R2_PUBLIC_URL"] != origin or not re.fullmatch(r"https://[a-zA-Z0-9.-]+", origin):
        raise ValueError("Unexpected service origin")
    bucket = env["R2_BUCKET"]
    folder = PRIVATE / "r2" / sha((env["R2_ENDPOINT"] + "/" + bucket).encode())
    return client(env), bucket, origin, folder


def inventory(s3, bucket):
    pages = s3.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix=PREFIX)
    return {obj["Key"][len(PREFIX):]: obj for page in pages for obj in page.get("Contents", [])}


def fetch(s3, bucket, name):
    result = s3.get_object(Bucket=bucket, Key=PREFIX + name)
    with result["Body"] as body:
        return body.read(), result["ETag"]


def snapshot():
    bundle = plistlib.loads(BUNDLE.read_bytes())
    info, _, rows = catalog(bundle)
    rec = info["recognition"]
    if not info["issuedAt"] <= time.time() < info["expiresAt"] <= info["issuedAt"] + 7 * 86400:
        raise ValueError("Reissue the signed bundle before publishing")
    files = {}
    for key, meta, name in (("catalog", info["catalog"], "catalog.json"),
                            ("vectors", rec["vectors"], "vectors.f16")):
        data = bundle[key]
        if meta != {"name": name, "sha256": sha(data), "bytes": len(data)}:
            raise ValueError("Resource descriptor mismatch")
        files[f"files/{sha(data)}/{name}"] = data
    if len(bundle["vectors"]) != len(rows) * DIM * 2:
        raise ValueError("Invalid vector count")
    images = {f"images/{row[k]['sha256']}.jpg": row[k]["bytes"] for row in rows for k in ("thumb", "display")}
    if any(row["artworkID"] in info["revokedArtworkIDs"] or row.get("availableUntil", float("inf")) <= time.time()
           for row in rows):
        raise ValueError("Retired artwork")
    return info, bundle["manifest"], files, images


def public_check(origin, name, digest, size):
    url = origin + "/" + PREFIX + name
    request = urllib.request.Request(url, headers={"Cache-Control": "no-cache", "User-Agent": "Puro-Check/1.0"})
    for delay in (0, 2, 5):
        time.sleep(delay)
        try:
            with urllib.request.urlopen(request, timeout=30) as result:
                data = result.read(size + 1)
                if result.geturl() == url and len(data) == size and sha(data) == digest:
                    return
        except OSError:
            pass
    raise ValueError(f"Public readback failed for {name}")


def save(path, state):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(state))
    tmp.replace(path)


def deploy(s3, bucket, origin, folder, apply, prune):
    info, manifest, files, images = snapshot()
    ledger = folder / "state.json"
    old = json.loads(ledger.read_bytes())
    live, etag = fetch(s3, bucket, "manifest.json")
    objects = inventory(s3, bucket)
    if old["key"] != sha(json.loads((ROOT / "Puro/CardArtService.json").read_bytes())["publicKey"].encode()):
        raise ValueError("Signing key changed")
    if live != manifest and (sha(live) != old["digest"] or info["issuedAt"] <= old["issuedAt"]):
        raise ValueError("Concurrent update or stale release")
    if not all(set(old[k]) <= set(info[k]) for k in ("revokedArtworkIDs", "revokedHashes")):
        raise ValueError("Revocation lost")
    if set(images) != {k for k in old["etags"] if k.startswith("images/")}:
        raise ValueError("Index-only deployment requires an unchanged image set")
    blocked = set(old["blocked"]) | set(info["revokedHashes"])
    if blocked.intersection(k[7:-4] for k in images) or blocked.intersection(sha(d) for d in files.values()):
        raise ValueError("Resource withdrawn")
    for name, size in images.items():
        item = objects.get(name)
        if not item or item["ETag"] != old["etags"][name] or item["Size"] != size:
            raise ValueError("Unverified image " + name)
    obsolete = {k: tag for k, tag in old["etags"].items() if k not in images and k not in files}
    for name, tag in obsolete.items():
        if not re.fullmatch(r"files/[0-9a-f]{64}/[a-z]+[.][a-z0-9]+", name):
            raise ValueError("Unexpected managed path")
        if name in objects and objects[name]["ETag"] != tag:
            raise ValueError("Obsolete object changed")
    print("Verified images", len(images), "release", info["releaseID"], flush=True)
    print("Superseded", sorted(obsolete), flush=True)
    if not apply:
        return
    tags = {k: old["etags"][k] for k in images}
    for name, data in files.items():
        if name not in objects:
            mime = "application/json" if name.endswith(".json") else "application/octet-stream"
            s3.put_object(Bucket=bucket, Key=PREFIX + name, Body=data, ContentType=mime,
                          CacheControl="public, max-age=3600", IfNoneMatch="*")
        actual, tags[name] = fetch(s3, bucket, name)
        if actual != data:
            raise ValueError("R2 readback failed")
        public_check(origin, name, sha(data), len(data))
    for name in (min(images, key=images.get), max(images, key=images.get)):
        public_check(origin, name, name.split("/")[1][:-4], images[name])
    print("Public catalog, features and sample images verified", flush=True)
    if live != manifest:
        s3.put_object(Bucket=bucket, Key=PREFIX + "manifest.json", Body=manifest, ContentType="application/json",
                      CacheControl="no-cache, max-age=0, must-revalidate", IfMatch=etag)
    if fetch(s3, bucket, "manifest.json")[0] != manifest:
        raise ValueError("Manifest changed during deployment")
    public_check(origin, "manifest.json", sha(manifest), len(manifest))
    print("Public manifest verified", sha(manifest), flush=True)
    if prune:
        for name in sorted(obsolete):
            if name in objects:
                if fetch(s3, bucket, "manifest.json")[0] != manifest:
                    raise ValueError("Live release changed, stopping cleanup")
                s3.delete_object(Bucket=bucket, Key=PREFIX + name, IfMatch=obsolete[name])
        if obsolete.keys() & inventory(s3, bucket).keys():
            raise ValueError("Incomplete cleanup")
    else:
        tags.update(obsolete)
    retained = {k: info["expiresAt"] if k in files or k in images else old["retained"][k] for k in tags}
    state = dict(old, digest=sha(manifest), etags=tags, retained=retained, cleanup=[],
                 blocked=sorted(blocked))
    state.update({k: info[k] for k in ("issuedAt", "revokedHashes", "revokedArtworkIDs")})
    save(ledger, state)
    print("R2 release verified. Managed objects excluding manifest", len(tags))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="Publish the bundled release")
    parser.add_argument("--prune", action="store_true", help="Remove superseded managed index files after verification")
    args = parser.parse_args()
    try:
        connection = connect()
        with (connection[-1] / "publish.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            deploy(*connection, args.apply, args.prune)
    except ClientError as exc:
        sys.exit(f"R2 {exc.operation_name}: {exc.response['Error']['Code']}")
    except BotoCoreError as exc:
        sys.exit(type(exc).__name__)
