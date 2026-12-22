# One-time setup, run with admin credentials:
#   AWS_PROFILE=<admin> terraform -chdir=terraform/bootstrap apply
#
# Creates the Roles Anywhere profile and IAM role that wraeclast uses to run terraform/cdn,
# plus the permissions boundary that every role or user created by terraform/cdn must carry.
# The trust anchor uses the poe-agent offline CA (~/.poe-agent/pki/ca.pem); poe-agent's own
# anchor is in another account (438465161071), so this account gets its own. The role trusts
# only the certificate CN below.

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}

locals {
  account_id = "137944098548"
  name       = "cdn-terraform-wraeclast"
  bucket     = "i.sathyabh.at"
  # Lambda functions, their roles and log groups created by terraform/cdn all use this prefix.
  prefix = "ghost-image-"
  # The IAM user PikaPods' Ghost uses for uploads.
  ghost_user = "ghost-pikapods"
  tags = {
    used_for   = "Blog images CDN"
    managed_by = "Terraform"
  }
}

variable "ca_pem_path" {
  description = "CA certificate for the trust anchor (public part of the poe-agent CA)."
  type        = string
  default     = "~/.cdn-terraform/pki/ca.pem"
}

provider "aws" {
  region = "us-east-1"
  default_tags {
    tags = local.tags
  }
  allowed_account_ids = [local.account_id]
}

# --- Permissions boundary for anything terraform/cdn creates in IAM ---------------------------
# The cdn role can only create roles/users that carry this boundary, so it can't mint itself
# more access. The boundary allows what Ghost and the warm-up Lambda need, nothing else.

data "aws_iam_policy_document" "boundary" {
  statement {
    sid = "GhostImageObjects"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:AbortMultipartUpload",
    ]
    resources = ["arn:aws:s3:::${local.bucket}/content/*"]
  }
  statement {
    sid       = "GhostImageList"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${local.bucket}"]
  }
  statement {
    sid = "LambdaLogs"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["arn:aws:logs:*:${local.account_id}:log-group:/aws/lambda/${local.prefix}*"]
  }
}

resource "aws_iam_policy" "boundary" {
  name        = "${local.prefix}boundary"
  description = "Permissions boundary for roles and users created by the cdn Terraform role"
  policy      = data.aws_iam_policy_document.boundary.json
}

resource "aws_rolesanywhere_trust_anchor" "ca" {
  name    = "cdn-terraform"
  enabled = true
  source {
    source_type = "CERTIFICATE_BUNDLE"
    source_data {
      x509_certificate_data = file(pathexpand(var.ca_pem_path))
    }
  }
}

# --- Role assumed from wraeclast via Roles Anywhere ---------------------------------------------

data "aws_iam_policy_document" "trust" {
  statement {
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["rolesanywhere.amazonaws.com"]
    }
    actions = ["sts:AssumeRole", "sts:TagSession", "sts:SetSourceIdentity"]
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalTag/x509Subject/CN"
      values   = [local.name]
    }
    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_rolesanywhere_trust_anchor.ca.arn]
    }
  }
}

resource "aws_iam_role" "cdn" {
  name                 = local.name
  description          = "Terraform for the i.sathyabh.at CDN and Ghost image Lambda, from wraeclast"
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "cdn" {
  statement {
    sid       = "Identity"
    actions   = ["sts:GetCallerIdentity"]
    resources = ["*"]
  }

  # Bucket settings only (policy, notifications, website, public access block, tags), plus
  # listing for scripts/warm-existing.py. No s3:DeleteBucket and no object reads or writes.
  statement {
    sid = "BucketConfig"
    actions = [
      "s3:GetBucket*",
      "s3:GetAccelerateConfiguration",
      "s3:GetLifecycleConfiguration",
      "s3:GetReplicationConfiguration",
      "s3:GetEncryptionConfiguration",
      "s3:GetIntelligentTieringConfiguration",
      "s3:GetAnalyticsConfiguration",
      "s3:GetInventoryConfiguration",
      "s3:GetMetricsConfiguration",
      "s3:GetObjectLockConfiguration",
      "s3:ListBucket",
      "s3:PutBucketPolicy",
      "s3:PutBucketNotification",
      "s3:PutBucketWebsite",
      "s3:PutBucketPublicAccessBlock",
      "s3:PutBucketTagging",
      "s3:PutBucketCORS",
    ]
    resources = ["arn:aws:s3:::${local.bucket}"]
  }

  statement {
    sid = "CloudFront"
    actions = [
      "cloudfront:Get*",
      "cloudfront:List*",
      "cloudfront:UpdateDistribution",
      "cloudfront:CreateInvalidation",
      "cloudfront:UpdateCloudFrontOriginAccessIdentity",
      "cloudfront:TagResource",
      "cloudfront:UntagResource",
    ]
    resources = ["*"]
  }

  statement {
    sid = "Certificate"
    actions = [
      "acm:DescribeCertificate",
      "acm:ListCertificates",
      "acm:ListTagsForCertificate",
      "acm:AddTagsToCertificate",
      "acm:RemoveTagsFromCertificate",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "Lambda"
    actions   = ["lambda:*"]
    resources = ["arn:aws:lambda:*:${local.account_id}:function:${local.prefix}*"]
  }

  statement {
    sid = "LambdaLogs"
    actions = [
      "logs:CreateLogGroup",
      "logs:DeleteLogGroup",
      "logs:PutRetentionPolicy",
      "logs:DeleteRetentionPolicy",
      "logs:TagResource",
      "logs:UntagResource",
      "logs:ListTagsForResource",
      "logs:FilterLogEvents",
      "logs:GetLogEvents",
    ]
    resources = [
      "arn:aws:logs:*:${local.account_id}:log-group:/aws/lambda/${local.prefix}*",
      "arn:aws:logs:*:${local.account_id}:log-group:/aws/lambda/${local.prefix}*:*",
    ]
  }

  statement {
    sid       = "LogsDescribe"
    actions   = ["logs:DescribeLogGroups", "logs:DescribeLogStreams"]
    resources = ["*"]
  }

  # Roles and the Ghost user may only be created or given policies with the boundary attached.
  statement {
    sid = "IamWithBoundary"
    actions = [
      "iam:CreateRole",
      "iam:PutRolePolicy",
      "iam:AttachRolePolicy",
      "iam:PutRolePermissionsBoundary",
      "iam:CreateUser",
      "iam:PutUserPolicy",
      "iam:AttachUserPolicy",
      "iam:PutUserPermissionsBoundary",
    ]
    resources = [
      "arn:aws:iam::${local.account_id}:role/${local.prefix}*",
      "arn:aws:iam::${local.account_id}:user/${local.ghost_user}",
    ]
    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.boundary.arn]
    }
  }

  statement {
    sid = "IamManage"
    actions = [
      "iam:GetRole",
      "iam:GetRolePolicy",
      "iam:ListRolePolicies",
      "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole",
      "iam:UpdateAssumeRolePolicy",
      "iam:UpdateRole",
      "iam:UpdateRoleDescription",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:DeleteRole",
      "iam:DeleteRolePolicy",
      "iam:DetachRolePolicy",
      "iam:GetUser",
      "iam:GetUserPolicy",
      "iam:ListUserPolicies",
      "iam:ListAttachedUserPolicies",
      "iam:ListGroupsForUser",
      "iam:ListAccessKeys",
      "iam:CreateAccessKey",
      "iam:UpdateAccessKey",
      "iam:DeleteAccessKey",
      "iam:TagUser",
      "iam:UntagUser",
      "iam:DeleteUser",
      "iam:DeleteUserPolicy",
      "iam:DetachUserPolicy",
    ]
    resources = [
      "arn:aws:iam::${local.account_id}:role/${local.prefix}*",
      "arn:aws:iam::${local.account_id}:user/${local.ghost_user}",
    ]
  }

  statement {
    sid       = "ReadBoundary"
    actions   = ["iam:GetPolicy", "iam:GetPolicyVersion"]
    resources = [aws_iam_policy.boundary.arn]
  }

  statement {
    sid       = "PassLambdaRoles"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/${local.prefix}*"]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com"]
    }
  }

  # The CDK stack `all-images` is retired once with admin credentials
  # (scripts/retire-cdk-stack.sh). This role gets no CloudFormation access: UpdateStack runs as
  # CDK's admin cfn-exec-role, so granting it here would amount to admin.
}

resource "aws_iam_role_policy" "cdn" {
  name   = "cdn-terraform"
  role   = aws_iam_role.cdn.id
  policy = data.aws_iam_policy_document.cdn.json
}

resource "aws_rolesanywhere_profile" "cdn" {
  name             = "cdn-terraform"
  enabled          = true
  role_arns        = [aws_iam_role.cdn.arn]
  duration_seconds = 3600
}

output "aws_config_profile" {
  description = "Add this to ~/.aws/config on wraeclast."
  value       = <<-EOT
    [profile cdn-terraform]
    region = us-east-1
    credential_process = /home/sathyabhat/.poe-agent/bin/aws_signing_helper credential-process --certificate /home/sathyabhat/.cdn-terraform/pki/${local.name}.pem --private-key /home/sathyabhat/.cdn-terraform/pki/${local.name}.key --trust-anchor-arn ${aws_rolesanywhere_trust_anchor.ca.arn} --profile-arn ${aws_rolesanywhere_profile.cdn.arn} --role-arn ${aws_iam_role.cdn.arn}
  EOT
}

output "boundary_arn" {
  value = aws_iam_policy.boundary.arn
}
