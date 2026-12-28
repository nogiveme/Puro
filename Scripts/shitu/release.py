"""Stage a signed PP-ShiTuV2 index for the existing approved image catalog. No network access."""
import base64
import json
import plistlib
import time
import uuid

import numpy as np
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from encoder import ENCODER, PREPROCESS, DIM, WORK
from gallery import PRIVATE, PUBLIC_KEY, catalog, sha


def release():
    previous, data, rows = catalog()
    vectors = (WORK / (sha(data) + ".f16")).read_bytes()
    features = np.frombuffer(vectors, "<f2").astype(np.float32).reshape(len(rows), DIM)
    if not np.allclose(np.linalg.norm(features, axis=1), 1, rtol=0, atol=.001):
        raise ValueError("Invalid embeddings")
    revocations = json.loads((PRIVATE / "revocations.json").read_bytes())
    hashes = set(previous["revokedHashes"]) | set(revocations["revokedHashes"])
    ids = set(previous["revokedArtworkIDs"]) | set(revocations["revokedArtworkIDs"])
    now = int(time.time())
    if now < previous["issuedAt"] or hashes.intersection((sha(vectors), sha(data))):
        raise ValueError("Invalid time or revoked resource")
    for entry in rows:
        until = entry.get("availableUntil")
        if (entry["artworkID"] in ids or (until is not None and until <= now)
                or any(entry[key]["sha256"] in hashes for key in ("display", "thumb"))):
            raise ValueError("Catalog contains retired artwork")
    info = dict(format=3, visibility="approved", count=len(rows),
                catalog=dict(name="catalog.json", sha256=sha(data), bytes=len(data)),
                issuedAt=now, expiresAt=now + 7 * 86400, releaseID=str(uuid.uuid4()),
                revokedHashes=sorted(hashes), revokedArtworkIDs=sorted(ids),
                recognition=dict(model=ENCODER, preprocess=PREPROCESS, dimension=DIM,
                                 vectors=dict(name="vectors.f16", sha256=sha(vectors), bytes=len(vectors))))
    payload = json.dumps(info, separators=(",", ":"), sort_keys=True).encode()
    key = serialization.load_pem_private_key((PRIVATE / "signing.pem").read_bytes(), password=None)
    if not isinstance(key, Ed25519PrivateKey) or key.public_key().public_bytes_raw() != PUBLIC_KEY:
        raise ValueError("Signing key does not match the application's public key")
    signed = json.dumps(dict(payload=base64.b64encode(payload).decode(),
                             signature=base64.b64encode(key.sign(payload)).decode())).encode()
    bundle = dict(manifest=signed, catalog=data, vectors=vectors)
    (WORK / "CardArtIndex.plist").write_bytes(plistlib.dumps(bundle, fmt=plistlib.FMT_BINARY))
    print(info["releaseID"], len(rows), sha(vectors))


if __name__ == "__main__":
    release()
