# Created by terraform/bootstrap. Looked up by ARN: lookup by name needs iam:ListPolicies.
data "aws_iam_policy" "boundary" {
  arn = "arn:aws:iam::137944098548:policy/ghost-image-boundary"
}

# --- Warm-up Lambda ---------------------------------------------------------------------------

data "archive_file" "warmup" {
  type        = "zip"
  source_file = "${path.module}/lambda/warmup.py"
  output_path = "${path.module}/.build/warmup.zip"
}

data "aws_iam_policy_document" "lambda_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "warmup" {
  name                 = "ghost-image-warmup"
  assume_role_policy   = data.aws_iam_policy_document.lambda_trust.json
  permissions_boundary = data.aws_iam_policy.boundary.arn
}

resource "aws_cloudwatch_log_group" "warmup" {
  name              = "/aws/lambda/ghost-image-warmup"
  retention_in_days = 30
}

# The function only makes HTTP requests to Ghost; it needs no S3 access.
data "aws_iam_policy_document" "warmup" {
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.warmup.arn}:*"]
  }
}

resource "aws_iam_role_policy" "warmup" {
  name   = "logs"
  role   = aws_iam_role.warmup.id
  policy = data.aws_iam_policy_document.warmup.json
}

resource "aws_lambda_function" "warmup" {
  function_name    = "ghost-image-warmup"
  description      = "Requests Ghost's resized image sizes once per upload so CloudFront can serve them"
  role             = aws_iam_role.warmup.arn
  runtime          = "python3.14"
  architectures    = ["arm64"]
  handler          = "warmup.handler"
  filename         = data.archive_file.warmup.output_path
  source_code_hash = data.archive_file.warmup.output_base64sha256
  # Eight resizes of a large photo on a small pod can take a while.
  timeout     = 300
  memory_size = 128

  environment {
    variables = {
      GHOST_URL         = var.ghost_url
      IMAGE_WIDTHS      = join(",", var.image_widths)
      IMAGE_EXTRA_SIZES = join(",", var.image_extra_sizes)
    }
  }

  depends_on = [aws_iam_role_policy.warmup, aws_cloudwatch_log_group.warmup]
}

resource "aws_lambda_permission" "s3" {
  statement_id   = "AllowS3Invoke"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.warmup.function_name
  principal      = "s3.amazonaws.com"
  source_arn     = aws_s3_bucket.images.arn
  source_account = "137944098548"
}

# The bucket has one notification configuration, owned entirely by this resource.
# Off (var.warmup_enabled = false) while scripts/sync-existing.sh copies the old images, or every
# copied original would invoke the Lambda at once and flood the pod with resize requests.
resource "aws_s3_bucket_notification" "images" {
  count  = var.warmup_enabled ? 1 : 0
  bucket = aws_s3_bucket.images.id

  lambda_function {
    lambda_function_arn = aws_lambda_function.warmup.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "content/images/"
  }

  depends_on = [aws_lambda_permission.s3]
}

# --- IAM user for Ghost on PikaPods -------------------------------------------------------------

resource "aws_iam_user" "ghost" {
  name                 = var.ghost_user_name
  permissions_boundary = data.aws_iam_policy.boundary.arn
}

data "aws_iam_policy_document" "ghost" {
  statement {
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:AbortMultipartUpload",
    ]
    resources = ["${aws_s3_bucket.images.arn}/content/*"]
  }
  # Lets HeadObject on a missing key return 404 instead of 403; S3Storage.exists() relies on
  # that to tell "not there yet" from an error. No s3:prefix condition: HeadObject requests
  # don't carry one, so a condition would bring back the 403.
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.images.arn]
  }
}

resource "aws_iam_user_policy" "ghost" {
  name   = "ghost-images"
  user   = aws_iam_user.ghost.name
  policy = data.aws_iam_policy_document.ghost.json
}

resource "aws_iam_access_key" "ghost" {
  user = aws_iam_user.ghost.name
}
