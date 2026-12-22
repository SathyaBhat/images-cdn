# Bucket, origin access identity, certificate and distribution were created by the CDK stack
# `all-images`. They're imported here unchanged; scripts/retire-cdk-stack.sh then removes the
# stack while retaining them.

import {
  to = aws_s3_bucket.images
  id = var.domain
}

import {
  to = aws_s3_bucket_public_access_block.images
  id = var.domain
}

import {
  to = aws_s3_bucket_website_configuration.images
  id = var.domain
}

import {
  to = aws_s3_bucket_policy.images
  id = var.domain
}

import {
  to = aws_cloudfront_origin_access_identity.images
  id = var.origin_access_identity_id
}

import {
  to = aws_acm_certificate.images
  id = var.certificate_arn
}

import {
  to = aws_cloudfront_distribution.images
  id = var.distribution_id
}

resource "aws_s3_bucket" "images" {
  bucket = var.domain

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_public_access_block" "images" {
  bucket                  = aws_s3_bucket.images.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Set by CDK (website_index_document). CloudFront uses the REST endpoint, so it has no effect
# on serving; kept to match what exists.
resource "aws_s3_bucket_website_configuration" "images" {
  bucket = aws_s3_bucket.images.id
  index_document {
    suffix = "index.html"
  }
}

resource "aws_cloudfront_origin_access_identity" "images" {
  comment = "Origin Access Identity for the S3 bucket ${var.domain}"
}

# Same statement AWS stored for CDK's version (it rewrites CanonicalUser to the OAI's ARN).
# Built from var.domain rather than the bucket resource so the plan can show it unchanged.
data "aws_iam_policy_document" "bucket" {
  statement {
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.domain}/*"]
    principals {
      type        = "AWS"
      identifiers = [aws_cloudfront_origin_access_identity.images.iam_arn]
    }
  }
}

resource "aws_s3_bucket_policy" "images" {
  bucket = aws_s3_bucket.images.id
  policy = data.aws_iam_policy_document.bucket.json
}

resource "aws_acm_certificate" "images" {
  domain_name       = var.domain
  validation_method = "DNS"

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_cloudfront_distribution" "images" {
  enabled             = true
  aliases             = [var.domain]
  default_root_object = "index.html"
  http_version        = "http2"
  is_ipv6_enabled     = true
  price_class         = "PriceClass_All"

  origin {
    origin_id           = "origin1"
    domain_name         = aws_s3_bucket.images.bucket_regional_domain_name
    connection_attempts = 3
    connection_timeout  = 10
    s3_origin_config {
      origin_access_identity = aws_cloudfront_origin_access_identity.images.cloudfront_access_identity_path
    }
  }

  default_cache_behavior {
    target_origin_id       = "origin1"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true
    forwarded_values {
      query_string = false
      cookies {
        forward = "none"
      }
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn = aws_acm_certificate.images.arn
    ssl_support_method  = "sni-only"
  }

  lifecycle {
    prevent_destroy = true
  }
}
