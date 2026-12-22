# Images CDN

S3 buckets fronted by CloudFront, with no public access to the buckets: CloudFront reads them
through an Origin Access Identity, so S3 URLs can't be used directly.

The repo holds two generations of infrastructure:

| Path | Tool | Manages |
| - | - | - |
| `terraform/` | Terraform (local state) | `i.sathyabh.at`: bucket, CloudFront, certificate, and Ghost image storage for [sathyabh.at](https://sathyabh.at) |
| `app.py`, `images_cdn/` | AWS CDK (Python) | `images.sbhat.me` (`images-cdn` stack) and `joshenoy.weds.sathyabh.at` (`cpgweds` stack) |

`app.py` still defines the `all-images` stack for `i.sathyabh.at`. Terraform now manages those
resources, so don't deploy that stack with CDK. `scripts/retire-cdk-stack.sh` hands it over by
retaining its resources and deleting the stack.

## i.sathyabh.at and Ghost (Terraform)

Ghost on PikaPods stores uploaded images in `s3://i.sathyabh.at/content/images/` with its built-in
`S3Storage` adapter, and they're served from `https://i.sathyabh.at`. Ghost only creates resized
copies (`content/images/size/wNNN/...`) when a request reaches Ghost, so a Lambda
(`ghost-image-warmup`) runs on each upload and requests every width the theme and Ghost use. Those
copies then exist in S3 before readers ask CloudFront for them.

See [`terraform/README.md`](terraform/README.md) for how it fits together, the setup order and the
helper scripts:

- `scripts/sync-existing.sh`: copy Ghost's existing local images into the bucket.
- `scripts/warm-existing.py`: create resized copies for images already in the bucket.
- `scripts/retire-cdk-stack.sh`: hand the CDK `all-images` stack over to Terraform.

Terraform runs from wraeclast with short-lived credentials from IAM Roles Anywhere (the
`cdn-terraform` AWS profile), not access keys. State is local and gitignored, because it holds the
Ghost IAM user's secret key.

## Other CDNs (CDK)

```bash
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cdk diff images-cdn      # or cpgweds
cdk deploy images-cdn
```

Each stack creates a bucket named after the domain, a DNS-validated ACM certificate (add the
validation CNAME when prompted) and a CloudFront distribution. Stacks deploy to `us-east-1`,
because CloudFront only accepts certificates from there.
