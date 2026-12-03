output "jenkins_instance_id" {
  description = "EC2 instance ID of the Jenkins controller."
  value       = aws_instance.jenkins.id
}

output "jenkins_public_ip" {
  description = "Ephemeral public IPv4 address of the Jenkins EC2 instance (changes if stopped)."
  value       = aws_instance.jenkins.public_ip
}

output "jenkins_url" {
  description = "Jenkins web UI URL."
  value       = "http://${aws_instance.jenkins.public_ip}:8080"
}

output "github_webhook_url" {
  description = "GitHub webhook payload URL to paste into repository Settings -> Webhooks."
  value       = "http://${aws_instance.jenkins.public_ip}:8080/github-webhook/"
}

output "ssm_connect_command" {
  description = "AWS SSM Session Manager command to open a shell on the Jenkins instance (no SSH needed)."
  value       = "aws ssm start-session --target ${aws_instance.jenkins.id} --region ${var.aws_region}"
}

output "initial_admin_password_command" {
  description = "Command to run inside SSM Session Manager to retrieve the Jenkins initialAdminPassword."
  value       = "sudo cat /var/lib/jenkins/secrets/initialAdminPassword"
}
