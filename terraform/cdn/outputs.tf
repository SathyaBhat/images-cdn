output "ghost_env" {
  description = "Env vars for PikaPods > Edit Pod Settings > Env Vars. Print with: terraform output -raw ghost_env"
  sensitive   = true
  value       = <<-EOT
    storage__active=S3Storage
    storage__S3Storage__bucket=${aws_s3_bucket.images.id}
    storage__S3Storage__region=us-east-1
    storage__S3Storage__cdnUrl=https://${var.domain}
    storage__S3Storage__staticFileURLPrefix=content/images
    storage__S3Storage__multipartUploadThresholdBytes=52428800
    storage__S3Storage__multipartChunkSizeBytes=10485760
    storage__S3Storage__accessKeyId=${aws_iam_access_key.ghost.id}
    storage__S3Storage__secretAccessKey=${aws_iam_access_key.ghost.secret}
    urls__image=https://${var.domain}
  EOT
}

output "distribution_domain" {
  value = aws_cloudfront_distribution.images.domain_name
}

output "warmup_function" {
  value = aws_lambda_function.warmup.function_name
}

output "image_widths" {
  value = var.image_widths
}

output "image_extra_sizes" {
  value = var.image_extra_sizes
}
