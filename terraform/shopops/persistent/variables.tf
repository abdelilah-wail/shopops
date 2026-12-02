variable "aws_region" {
  description = "AWS region (Learner Lab restricts deployments to us-east-1)."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Project tag value applied to all persistent resources."
  type        = string
  default     = "ShopOps"
}

variable "ecr_repositories" {
  description = "ECR repository names for the five retail-store microservices."
  type        = list(string)
  default = [
    "retail-ui",
    "retail-catalog",
    "retail-cart",
    "retail-orders",
    "retail-checkout",
  ]
}

variable "ecr_image_retention_count" {
  description = "Maximum number of images retained per ECR repository."
  type        = number
  default     = 10
}

variable "carts_table_name" {
  description = "DynamoDB table name for the cart microservice."
  type        = string
  default     = "shopops-carts"
}

variable "incidents_table_name" {
  description = "DynamoDB table name for ShopOps incident records."
  type        = string
  default     = "shopops-incidents"
}
