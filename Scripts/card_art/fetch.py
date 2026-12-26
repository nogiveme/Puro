"""Resolve the public gallery's image references and cache originals in SQLite."""

import hashlib
import io
import struct
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from urllib.parse import quote, urljoin

import requests
from PIL import Image


INDEX = "https://cards.gtbro.vip/json/gallery.json"
CDN = "https://cards-cdn.gtbro.vip/"
HEADERS = {"User-Agent": "Puro-CardArt/1.0 (local reference catalog)"}
MAX_BYTES = 32 * 1024 * 1024
FORMATS = {"JPEG": "jpg", "PNG": "png", "WEBP": "webp", "GIF": "gif",
           "AVIF": "avif", "BMP": "bmp"}


def references(gallery):
    for card_id, card in enumerate(gallery["cards"], 1):
        folder = gallery["issuers"][card["issuer"]]["imageFolder"]
        variants = card.get("altImageUrl") or card.get("altImage") or card.get("altImageUrls") or []
        if isinstance(variants, str):
            variants = [variants]
        sides = [("front", [card["image"]]), ("back", [card.get("backImageUrl")]),
                 ("alt", variants)]
        for role, names in sides:
            for position, name in enumerate(names):
                if not name:
                    continue
                # Some issuers share an image via ../ and some filenames contain a literal #.
                url = urljoin(CDN + quote(folder), quote(name))
                if not url.startswith(CDN + "issuers/"):
                    raise ValueError(f"Unexpected image path: {name}")
                yield card_id, role, position, url


def display_bytes(data):
    """Decode the default PNG frame if a one-frame APNG declares swapped dimensions."""
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        return data
    offset = 8
    while offset + 12 <= len(data):
        length, kind = struct.unpack_from(">I4s", data, offset)
        if kind == b"IDAT":
            break
        if kind == b"acTL" and length == 8 and len(data) >= offset + 58:
            frames = struct.unpack_from(">I", data, offset + 8)[0]
            control = offset + 20
            if frames == 1 and data[control:control+8] == b"\x00\x00\x00\x1afcTL":
                canvas = struct.unpack_from(">II", data, 16)
                frame = struct.unpack_from(">II", data, control + 12)
                if frame != canvas and frame == canvas[::-1]:
                    # Ignore only the two animation controls. The IDAT and SQLite BLOB stay intact.
                    return data[:offset] + data[control + 38:]
            break
        offset += length + 12
    return data


def inspect_image(data):
    with Image.open(io.BytesIO(display_bytes(data)), formats=tuple(FORMATS)) as image:
        image.load()
        return image.format, image.width, image.height


class Downloader:
    def __init__(self):
        self.local = threading.local()
        self.lock = threading.Lock()
        self.next_request = 0

    def fetch(self, url):
        if not hasattr(self.local, "session"):
            self.local.session = requests.Session()
            self.local.session.headers.update(HEADERS)
        # Limit starts across workers and respect CDN backoff for all connections.
        for attempt in range(3):
            with self.lock:
                time.sleep(max(0, self.next_request - time.monotonic()))
                self.next_request = time.monotonic() + 0.10
            try:
                with self.local.session.get(url, stream=True, allow_redirects=False,
                                            timeout=(8, 25)) as response:
                    if response.status_code == 429:
                        delay = response.headers.get("Retry-After", "")
                        with self.lock:
                            self.next_request = time.monotonic() + (int(delay) if delay.isdigit() else 30)
                    if response.status_code != 200:
                        if response.status_code not in (408, 429) and response.status_code < 500:
                            raise ValueError(f"HTTP {response.status_code}")
                        response.raise_for_status()
                    data = bytearray()
                    for chunk in response.iter_content(65536):
                        data.extend(chunk)
                        if len(data) > MAX_BYTES:
                            raise ValueError("Image exceeds 32 MiB")
                return data, inspect_image(data)
            except (requests.RequestException, OSError):
                if attempt == 2:
                    raise
                time.sleep(2 ** attempt)


def synchronize(db, refs):
    cached = {row[0] for row in db.execute("SELECT url FROM sources WHERE sha256 IS NOT NULL")}
    todo = [url for url in dict.fromkeys(r[3] for r in refs) if url not in cached]
    print(f"{len(todo)} images pending", flush=True)
    if not todo:
        return
    failures = 0
    downloader = Downloader()
    with ThreadPoolExecutor(max_workers=6) as pool:
        jobs = {pool.submit(downloader.fetch, url): url for url in todo}
        for index, job in enumerate(as_completed(jobs), 1):
            url = jobs.pop(job)
            try:
                data, info = job.result()
            except (OSError, ValueError, Image.DecompressionBombError) as exc:
                failures += 1
                digest, error = None, str(exc)
                print(f"{url} {error}", flush=True)
            else:
                digest, error = hashlib.sha256(data).hexdigest(), None
                db.execute("INSERT OR IGNORE INTO images VALUES (?,?,?,?,?,?)",
                           (digest, *info, len(data), data))
            db.execute("""INSERT INTO sources(url, sha256, error) VALUES (?,?,?)
                          ON CONFLICT(url) DO UPDATE SET sha256=excluded.sha256,
                          error=excluded.error, checked_at=CURRENT_TIMESTAMP""", (url, digest, error))
            if index % 25 == 0 or index == len(todo):
                db.commit()
                print(f"{index}/{len(todo)} processed, {failures} failed", flush=True)
