# Terraform: i.sathyabh.at CDN and Ghost image storage

Replaces the CDK `all-images` stack. Local state only (no Terraform Cloud).

- `bootstrap/`: the `cdn-terraform-wraeclast` IAM role (assumed from wraeclast through IAM Roles
  Anywhere, with its own trust anchor for the poe-agent CA, in account 137944098548) and the `ghost-image-boundary` permissions
  boundary. Run once with admin credentials.
- `cdn/`: the bucket, origin access identity, ACM certificate and CloudFront distribution
  (imported from CDK), the `ghost-image-warmup` Lambda, and the `ghost-pikapods` IAM user whose
  access key Ghost uses. Run from wraeclast with the `cdn-terraform` profile.

State (`terraform.tfstate`) is gitignored and contains the Ghost user's secret key. Back it up
somewhere private.

## How Ghost uses it

Ghost on PikaPods uses its built-in `S3Storage` adapter, configured with env vars
(`terraform output -raw ghost_env`). Uploads land in `s3://i.sathyabh.at/content/images/`, are
served from `https://i.sathyabh.at`, and `urls__image` keeps post content portable.

Ghost only creates resized copies (`content/images/size/wNNN/...`) when a request reaches Ghost.
The Lambda runs on every `content/images/` upload, and for each `*_o.<ext>` original (Ghost's last
write per upload) requests every width in `var.image_widths` from `https://sathyabh.at`, so Ghost
writes the copies to S3 before readers ask CloudFront for them. Widths come from the Wayfinder
theme's `image_sizes` plus Ghost's `contentImageSizes`; update `image_widths` if the theme changes.
It also requests each entry in `var.image_extra_sizes` (default `w200h200`, the cropped thumbnail
the newsletter uses for latest posts).

## Status (2026-12-22)

Steps 1-4 and 6-8 are done: Terraform manages the CDN, Ghost writes to S3 and the warm-up Lambda
runs on uploads. Step 9 (warming existing images) was started. Still open:

- Step 5: the CDK `all-images` stack still exists (its resources are safe either way).
- `urls__image` must be the CDN origin only, `https://i.sathyabh.at`. With `/content/images` on the
  end (as in Ghost's docs example), Ghost strips the whole prefix when saving and renders image URLs
  as `https://sathyabh.at/2026/12/x.png`, which 404.

## Setup order

1. **Certificate (done on wraeclast).** `~/.cdn-terraform/pki/cdn-terraform-wraeclast.{key,csr}`.
   Sign the CSR on the desktop with the poe-agent CA:
   `python pki.py sign --ca-dir ~/.poe-agent/pki/ca --csr cdn-terraform-wraeclast.csr --out cdn-terraform-wraeclast.pem`,
   then copy the `.pem` back to `~/.cdn-terraform/pki/`.
2. **Bootstrap** (admin): `AWS_PROFILE=<admin> terraform -chdir=terraform/bootstrap init && ... apply`.
   Add the printed `aws_config_profile` to `~/.aws/config`. Check:
   `env -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY aws sts get-caller-identity --profile cdn-terraform`.
3. **Import IDs** (admin): `AWS_PROFILE=<admin> scripts/retire-cdk-stack.sh ids` writes `cdn/terraform.tfvars`.
4. **Plan and apply, warm-up off** (wraeclast; unset the exported `librechat` keys first):
   `env -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY terraform -chdir=terraform/cdn plan -var warmup_enabled=false`.
   The plan should import 7 resources and only add tags to them; anything marked
   *replace* or *destroy* means stop. Then `apply -var warmup_enabled=false`.
5. **Retire CDK** (admin): `AWS_PROFILE=<admin> scripts/retire-cdk-stack.sh retire`. Sets every resource
   to Retain, then deletes the stack. Check `https://i.sathyabh.at/` still serves.
6. **Copy existing images**: download the pod's `content/images` over SFTP, then
   `scripts/sync-existing.sh <dir>`. The warm-up is off, so this doesn't trigger the Lambda.
7. **Switch Ghost**: paste `terraform -chdir=terraform/cdn output -raw ghost_env` into PikaPods >
   Edit Pod Settings > Env Vars and restart. Re-run step 6 if anything was uploaded since.
8. **Warm-up on**: `terraform -chdir=terraform/cdn apply` (default `warmup_enabled = true`).
   Upload a test image: its URL should start with `https://i.sathyabh.at/content/images/`, and the
   Lambda log (`/aws/lambda/ghost-image-warmup`) should show 9 sizes (8 widths plus `w200h200`) with status 200/301.
9. **Warm existing images**: `scripts/warm-existing.py` (try `--dry-run` first). Runs one image at
   a time, so the pod isn't flooded.
