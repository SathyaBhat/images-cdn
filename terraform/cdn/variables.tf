variable "aws_profile" {
  description = "AWS CLI profile (Roles Anywhere on wraeclast, see terraform/bootstrap)."
  type        = string
  default     = "cdn-terraform"
}

variable "domain" {
  description = "CDN hostname; also the bucket name."
  type        = string
  default     = "i.sathyabh.at"
}

# IDs of the resources the CDK stack `all-images` created. Written to terraform.tfvars by
# `scripts/retire-cdk-stack.sh ids`.
variable "distribution_id" {
  type = string
}

variable "origin_access_identity_id" {
  type = string
}

variable "certificate_arn" {
  type = string
}

variable "ghost_url" {
  description = "Public Ghost site. The warm-up Lambda requests resized images from here."
  type        = string
  default     = "https://sathyabh.at"
}

variable "image_widths" {
  description = <<-EOT
    Widths to pre-create for every uploaded image. Union of the Wayfinder theme's image_sizes
    that its templates use (100, 300, 600, 1000, 1200, 2000) and Ghost's contentImageSizes
    (600, 1000, 1600, 2400). Update when the theme's package.json changes.
  EOT
  type        = list(number)
  default     = [100, 300, 600, 1000, 1200, 1600, 2000, 2400]
}

variable "image_extra_sizes" {
  description = <<-EOT
    Other size/ path segments to pre-create, beyond image_widths. w200h200 is the cropped
    thumbnail Ghost's newsletter uses for the latest-posts list.
  EOT
  type        = list(string)
  default     = ["w200h200"]

  validation {
    condition     = alltrue([for s in var.image_extra_sizes : can(regex("^w[0-9]+h[0-9]+$", s))])
    error_message = "Each entry must look like w200h200."
  }
}

variable "ghost_user_name" {
  description = "IAM user whose access key PikaPods' Ghost uses. Must match terraform/bootstrap."
  type        = string
  default     = "ghost-pikapods"
}

variable "warmup_enabled" {
  description = "Invoke the warm-up Lambda on uploads. Set false during the initial bulk copy."
  type        = bool
  default     = true
}
