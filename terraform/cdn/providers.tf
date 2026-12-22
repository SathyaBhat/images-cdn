terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.8"
    }
  }
  # Local state on wraeclast. The state holds the Ghost user's secret access key, and this
  # repo is public, so terraform.tfstate* is gitignored. Back it up somewhere private.
}

# Bucket, distribution, certificate and Lambda all live in us-east-1
# (CloudFront certificates must, and S3 notifications need the Lambda in the bucket's region).
provider "aws" {
  region              = "us-east-1"
  profile             = var.aws_profile
  allowed_account_ids = ["137944098548"]
  default_tags {
    tags = {
      used_for   = "Blog images"
      created_by = "sathyabhat"
      managed_by = "Terraform"
    }
  }
}
