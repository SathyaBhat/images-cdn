#!/usr/bin/env python3
"""Pre-create resized images for everything already in the bucket.

Run once after Ghost has switched to S3Storage and scripts/sync-existing.sh has copied the old
images up. New uploads are handled by the ghost-image-warmup Lambda.

    scripts/warm-existing.py [--dry-run]

Lists content/images/ with the Ghost user's key, then asks Ghost for every size of every
image (same code as the Lambda). Sizes that already exist in S3 come back as an immediate 301,
so re-running is cheap. Images from before Ghost kept `_o` originals are warmed too; Ghost
resizes those from the stored file.
"""

import argparse
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "terraform" / "cdn" / "lambda"))
import warmup  # noqa: E402

TF = ["terraform", f"-chdir={ROOT / 'terraform' / 'cdn'}"]


def tf_outputs():
    env = dict(
        line.split("=", 1)
        for line in subprocess.check_output(TF + ["output", "-raw", "ghost_env"], text=True).splitlines()
        if "=" in line
    )
    widths = json.loads(subprocess.check_output(TF + ["output", "-json", "image_widths"], text=True))
    extra = json.loads(subprocess.check_output(TF + ["output", "-json", "image_extra_sizes"], text=True))
    return env, warmup.size_tokens(widths, extra)


def list_keys(env):
    aws_env = {k: v for k, v in os.environ.items() if not k.startswith("AWS_")}
    aws_env["AWS_ACCESS_KEY_ID"] = env["storage__S3Storage__accessKeyId"]
    aws_env["AWS_SECRET_ACCESS_KEY"] = env["storage__S3Storage__secretAccessKey"]
    out = subprocess.check_output(
        ["aws", "s3api", "list-objects-v2", "--region", "us-east-1",
         "--bucket", env["storage__S3Storage__bucket"], "--prefix", warmup.PREFIX,
         "--query", "Contents[].Key", "--output", "json"],
        env=aws_env, text=True,
    )
    return json.loads(out) or []


def images_to_warm(keys):
    """Every image Ghost would resize: originals (`_o`) map to their name, plus legacy images."""
    names = set()
    covered = set()
    for key in keys:
        rel = warmup.image_path(key)
        if rel:
            names.add(rel)
            covered.add(warmup.PREFIX + rel)
    for key in keys:
        if key.startswith(warmup.PREFIX + "size/") or key in covered:
            continue
        rel = key[len(warmup.PREFIX):]
        # Site icons (icon/) and bookmark-card thumbnails (thumbnail/) are never shown at the
        # theme/content widths; only dated upload folders (YYYY/MM/) are.
        if not rel[:4].isdigit():
            continue
        stem, ext = os.path.splitext(rel)
        if stem.endswith("_o") or not ext or ext.lower() in warmup.SKIP_EXT:
            continue
        names.add(rel)
    return sorted(names)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--ghost-url", default="https://sathyabh.at")
    args = ap.parse_args()

    env, sizes = tf_outputs()
    images = images_to_warm(list_keys(env))
    print(f"{len(images)} images x {len(sizes)} sizes", file=sys.stderr)
    failures = 0
    for i, rel in enumerate(images, 1):
        if args.dry_run:
            print(rel)
            continue
        try:
            warmup.warm(rel, args.ghost_url.rstrip("/"), sizes)
            print(f"[{i}/{len(images)}] ok {rel}", flush=True)
        except Exception as e:  # keep going; report at the end
            failures += 1
            print(f"[{i}/{len(images)}] FAIL {e}", file=sys.stderr, flush=True)
    if failures:
        sys.exit(f"{failures} images had failures; re-run to retry")


if __name__ == "__main__":
    main()
