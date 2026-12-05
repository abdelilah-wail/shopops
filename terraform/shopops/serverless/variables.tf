variable "aws_region" {
  description = "AWS region (Learner Lab requires us-east-1)."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Project tag value applied to all resources."
  type        = string
  default     = "ShopOps"
}

variable "sns_topic_name" {
  description = "SNS topic name for CloudWatch alarm notifications."
  type        = string
  default     = "shopops-alerts"
}

variable "lambda_function_name" {
  description = "Lambda function name for incident handling."
  type        = string
  default     = "shopops-incident-handler"
}

variable "incidents_table_name" {
  description = "Existing DynamoDB table for ShopOps incidents (managed in persistent module)."
  type        = string
  default     = "shopops-incidents"
}

variable "lambda_runtime" {
  description = "AWS Lambda Python runtime."
  type        = string
  default     = "python3.13"
}
