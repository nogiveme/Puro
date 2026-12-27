"""Set the public card service origin and verification key for an iOS build."""

import argparse
import base64
import ipaddress
import json
import os
from pathlib import Path
import re
import tempfile
from urllib.parse import urlsplit


CONFIG = Path(__file__).resolve().parents[2] / "Puro" / "CardArtService.json"


def check_origin(origin):
    if not isinstance(origin, str) or not re.fullmatch(r"https://[a-zA-Z0-9.\[\]:-]+/?", origin):
        raise ValueError("Expected an HTTPS origin without credentials, path, query or fragment")
    url = urlsplit(origin)
    host, port = url.hostname, url.port
    if not host or port == 0:
        raise ValueError("Invalid card service hostname or port")
    if ":" in host:
        ipaddress.IPv6Address(host)
        host = f"[{host}]"
    elif re.fullmatch("[0-9.]+", host):
        ipaddress.IPv4Address(host)
    elif len(host) > 253 or not all(re.fullmatch("[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?", label)
                                    for label in host.split(".")):
        raise ValueError("Invalid card service hostname")
    if port is not None:
        host += f":{port}"
    if host != url.netloc.lower():
        raise ValueError("Invalid card service authority")
    return "https://" + host


def configuration(origin, key):
    # Only the raw 32-byte public key encoded by publish.py keygen, never PEM.
    if not isinstance(key, str) or not re.fullmatch(r"[A-Za-z0-9+/]{43}=", key):
        raise ValueError("Expected one Base64 Ed25519 public key")
    if base64.b64encode(base64.b64decode(key, validate=True)).decode() != key:
        raise ValueError("Invalid Base64 public key")
    return {"origin": check_origin(origin), "publicKey": key}


def configure(origin, key, destination=CONFIG):
    data = configuration(origin, key)
    with tempfile.TemporaryDirectory(dir=destination.parent) as folder:
        temp = Path(folder) / destination.name
        temp.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
        temp.replace(destination)


def from_environment(environ, destination=CONFIG):
    private = {"cards.sqlite3", "identity.json", "vectors.f16", "regions.u8", "neighbors.json",
               "review.json", "approved.json", "revocations.json", ".env"}
    for path in destination.parent.rglob("*"):
        if path.name.lower() in private or path.suffix.lower() in (
                ".env", ".pem", ".p8", ".p12", ".key", ".npz", ".purocards"):
            raise ValueError(f"Remove private file from the Puro app target: {path.name}")
    origin = environ.get("PURO_CARD_ORIGIN")
    key = environ.get("PURO_CARD_PUBLIC_KEY")
    if origin is None and key is None:
        checked = json.loads(destination.read_bytes())
        if checked != {"origin": "", "publicKey": ""}:
            if not isinstance(checked, dict) or set(checked) != {"origin", "publicKey"}:
                raise ValueError("Unexpected CardArtService.json fields")
            configuration(checked["origin"], checked["publicKey"])
        print("Keeping checked-in card service configuration")
        return
    if not origin or not key:
        raise ValueError("Set both PURO_CARD_ORIGIN and PURO_CARD_PUBLIC_KEY, or omit both")
    configure(origin, key, destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--origin", help="HTTPS origin, e.g. https://cards.example.com")
    parser.add_argument("--public-key", type=Path, help="Path to the verification key produced by publish.py")
    parser.add_argument("--from-environment", action="store_true", help="Use Xcode Cloud settings")
    args = parser.parse_args()
    try:
        if args.from_environment:
            if args.origin is not None or args.public_key is not None:
                parser.error("Choose either --from-environment or --origin and --public-key")
            from_environment(os.environ)
        else:
            if not args.origin or not args.public_key:
                parser.error("Both --origin and --public-key are required")
            configure(args.origin, args.public_key.read_text(encoding="ascii").removesuffix("\n"))
    except (OSError, ValueError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
