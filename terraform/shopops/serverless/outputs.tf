output "sns_topic_arn" {
  description = "ARN of the shopops-alerts SNS topic."
  value       = aws_sns_topic.alerts.arn
}

output "sns_topic_name" {
  description = "Name of the shopops-alerts SNS topic."
  value       = aws_sns_topic.alerts.name
}

output "incidents_bucket_name" {
  description = "S3 bucket storing JSON incident reports (managed by scripts/bootstrap-state.sh)."
  value       = local.bucket_name
}

output "lambda_function_name" {
  description = "Incident handler Lambda function name."
  value       = aws_lambda_function.incident_handler.function_name
}

output "lambda_log_group_name" {
  description = "CloudWatch Log Group for the incident handler Lambda."
  value       = aws_cloudwatch_log_group.incident_handler.name
}

output "test_alarm_name" {
  description = "Permanent test CloudWatch alarm name."
  value       = aws_cloudwatch_metric_alarm.test_alarm.alarm_name
}
