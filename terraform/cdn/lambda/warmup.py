"""Pre-create Ghost's resized images as soon as an image is uploaded to S3.

Ghost (S3Storage adapter) stores each upload twice under content/images/YYYY/MM/:
`photo.jpg` (optimised, max 2000px) and then `photo_o.jpg` (the original). Ghost only creates
resized copies (content/images/size/wNNN/...) when a request for one reaches Ghost, so with
images served from CloudFront they'd never be made. This function requests each width from
Ghost once, which makes Ghost resize the original and write the copy to S3.

Triggered by s3:ObjectCreated on content/images/. It acts only on `*_o.<ext>` keys: that's
the last of the two writes, so Ghost resizes from the full-quality original. Resized copies
(`content/images/size/...`) also trigger it and are skipped, which prevents a loop.

Also used by scripts/warm-existing.py for images uploaded before this existed.
"""

import os
import re
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

PREFIX = "content/images/"
ORIGINAL_RE = re.compile(r"^(?P<base>.+)_o(?P<ext>\.[A-Za-z0-9]+)$")
# Ghost won't resize these (packages/image-transform: shouldResizeFileExtension).
SKIP_EXT = {".ico", ".svg", ".svgz"}
USER_AGENT = "ghost-image-warmup/1 (+https://i.sathyabh.at)"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


opener = urllib.request.build_opener(NoRedirect)


def image_path(key):
    """content/images/2026/12/photo_o.jpg -> 2026/12/photo.jpg; None if nothing to warm."""
    if not key.startswith(PREFIX) or key.startswith(PREFIX + "size/"):
        return None
    rel = key[len(PREFIX):]
    m = ORIGINAL_RE.match(rel)
    if not m or m["ext"].lower() in SKIP_EXT:
        return None
    return m["base"] + m["ext"]


def size_tokens(widths, extra_sizes=()):
    """[100, 300] + ["w200h200"] -> ["w100", "w300", "w200h200"]: path segments after size/."""
    return [f"w{int(w)}" for w in widths] + [s for s in extra_sizes if s]


def warm_one(ghost_url, size, rel):
    url = f"{ghost_url}/{PREFIX}size/{size}/{urllib.parse.quote(rel)}"
    req = urllib.request.Request(url, method="GET", headers={"User-Agent": USER_AGENT})
    try:
        with opener.open(req, timeout=60) as resp:
            status = resp.status
    except urllib.error.HTTPError as e:
        # S3Storage.serve() answers with a 301 to the CDN once the copy exists.
        status = e.code
    return size, status


def warm(rel, ghost_url, sizes):
    """Request every size (e.g. "w600", "w200h200") for one image. Returns {size: status}; raises if any failed."""
    with ThreadPoolExecutor(max_workers=4) as pool:
        results = dict(pool.map(lambda s: warm_one(ghost_url, s, rel), sizes))
    # 301: the copy exists in S3 (Ghost made it, or already had). Anything else, including a
    # 302 back to the original (Ghost doesn't know the width, or won't resize the file), is a
    # failure worth seeing in the logs.
    failed = {w: s for w, s in results.items() if s not in (200, 301)}
    if failed:
        raise RuntimeError(f"{rel}: failed sizes {failed}")
    return results


def handler(event, _context):
    ghost_url = os.environ["GHOST_URL"].rstrip("/")
    sizes = size_tokens(os.environ["IMAGE_WIDTHS"].split(","), os.environ.get("IMAGE_EXTRA_SIZES", "").split(","))
    for record in event.get("Records", []):
        key = urllib.parse.unquote_plus(record["s3"]["object"]["key"])
        rel = image_path(key)
        if rel is None:
            continue
        # Raising makes Lambda retry the async invocation (twice), e.g. if Ghost was restarting.
        print(rel, warm(rel, ghost_url, sizes))
