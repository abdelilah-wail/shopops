output "ecr_repository_urls" {
  description = "Map of service repository name to ECR repository URL."
  value       = { for k, v in aws_ecr_repository.services : k => v.repository_url }
}

output "ecr_repository_arns" {
  description = "Map of service repository name to ECR repository ARN."
  value       = { for k, v in aws_ecr_repository.services : k => v.arn }
}

output "carts_table_name" {
  description = "Name of the DynamoDB table used by the cart service."
  value       = aws_dynamodb_table.carts.name
}

output "carts_table_arn" {
  description = "ARN of the DynamoDB table used by the cart service."
  value       = aws_dynamodb_table.carts.arn
}

output "incidents_table_name" {
  description = "Name of the DynamoDB table used for incident tracking."
  value       = aws_dynamodb_table.incidents.name
}

output "incidents_table_arn" {
  description = "ARN of the DynamoDB table used for incident tracking."
  value       = aws_dynamodb_table.incidents.arn
}
