data "aws_caller_identity" "current" {}

data "aws_iam_role" "lab_role" {
  name = "LabRole"
}

locals {
  account_id      = data.aws_caller_identity.current.account_id
  lambda_zip_path = "${path.module}/../../../lambda/incident_handler/build/incident_handler.zip"
  bucket_name     = "shopops-incidents-${local.account_id}-${var.aws_region}"
  log_group_name  = "/aws/lambda/${var.lambda_function_name}"
}

# ------------------------------------------------------------------------------
# S3 Bucket for JSON Incident Reports
# ------------------------------------------------------------------------------
resource "aws_s3_bucket" "incidents" {
  bucket        = local.bucket_name
  force_destroy = true

  tags = {
    Name = local.bucket_name
  }
}

resource "aws_s3_bucket_public_access_block" "incidents" {
  bucket = aws_s3_bucket.incidents.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "incidents" {
  bucket = aws_s3_bucket.incidents.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "incidents" {
  bucket = aws_s3_bucket.incidents.id

  rule {
    id     = "expire-incidents-30d"
    status = "Enabled"

    filter {}

    expiration {
      days = 30
    }
  }
}

# ------------------------------------------------------------------------------
# SNS Topic & CloudWatch Publish Policy
# ------------------------------------------------------------------------------
resource "aws_sns_topic" "alerts" {
  name = var.sns_topic_name

  tags = {
    Name = var.sns_topic_name
  }
}

resource "aws_sns_topic_policy" "allow_cloudwatch" {
  arn = aws_sns_topic.alerts.arn

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowCloudWatchAlarmsPublish"
        Effect = "Allow"
        Principal = {
          Service = "cloudwatch.amazonaws.com"
        }
        Action   = "SNS:Publish"
        Resource = aws_sns_topic.alerts.arn
        Condition = {
          StringEquals = {
            "aws:SourceAccount" = local.account_id
          }
        }
      }
    ]
  })
}

# ------------------------------------------------------------------------------
# CloudWatch Log Group (7-day retention) & Python Lambda (reuses LabRole)
# ------------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "incident_handler" {
  name              = local.log_group_name
  retention_in_days = 7

  tags = {
    Name = local.log_group_name
  }
}

resource "aws_lambda_function" "incident_handler" {
  function_name    = var.lambda_function_name
  role             = data.aws_iam_role.lab_role.arn
  handler          = "handler.lambda_handler"
  runtime          = var.lambda_runtime
  filename         = local.lambda_zip_path
  source_code_hash = filebase64sha256(local.lambda_zip_path)
  timeout          = 15
  memory_size      = 128

  environment {
    variables = {
      INCIDENTS_TABLE  = var.incidents_table_name
      INCIDENTS_BUCKET = aws_s3_bucket.incidents.bucket
    }
  }

  depends_on = [aws_cloudwatch_log_group.incident_handler]

  tags = {
    Name = var.lambda_function_name
  }
}

resource "aws_sns_topic_subscription" "incident_handler" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.incident_handler.arn
}

resource "aws_lambda_permission" "allow_sns" {
  statement_id  = "AllowExecutionFromSNS"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.incident_handler.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.alerts.arn
}

# ------------------------------------------------------------------------------
# Permanent Harmless Test Alarm (for end-to-end set-alarm-state verification)
# ------------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "test_alarm" {
  alarm_name          = "shopops-test-alarm"
  alarm_description   = "Permanent harmless test alarm for ShopOps SNS -> Lambda -> DynamoDB/S3 chain"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  metric_name         = "CPUUtilization"
  namespace           = "AWS/EC2"
  period              = 60
  statistic           = "Average"
  threshold           = 99
  treat_missing_data  = "notBreaching"

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]

  tags = {
    Name = "shopops-test-alarm"
  }
}
