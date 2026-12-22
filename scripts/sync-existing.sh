#!/usr/bin/env bash
# Copy Ghost's existing local images into the bucket, using the Ghost user's own key.
#
#   1. Download the pod's content/images folder over SFTP (PikaPods > pod > Files).
#   2. scripts/sync-existing.sh /path/to/downloaded/images
#
# Keys end up as content/images/YYYY/MM/..., the same paths Ghost already uses, including the
# resized copies under content/images/size/ that Ghost has made so far.
# Safe to re-run; `aws s3 sync` only uploads what's missing or changed. Nothing is deleted.
set -euo pipefail

src="${1:?usage: $0 <local images dir>}"
[[ -d "$src" ]] || { echo "not a directory: $src" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")/.." && pwd)"

env_out=$(terraform -chdir="$HERE/terraform/cdn" output -raw ghost_env)
get() { printf '%s\n' "$env_out" | sed -n "s/^storage__S3Storage__$1=//p"; }

unset AWS_PROFILE AWS_SESSION_TOKEN
AWS_ACCESS_KEY_ID=$(get accessKeyId) AWS_SECRET_ACCESS_KEY=$(get secretAccessKey) \
  aws s3 sync "$src" "s3://$(get bucket)/content/images/" --region us-east-1 \
    --exclude "*.DS_Store" --no-progress
