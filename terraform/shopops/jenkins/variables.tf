variable "aws_region" {
  description = "AWS region (Learner Lab restricts deployments to us-east-1)."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Project tag value applied to all Jenkins resources."
  type        = string
  default     = "ShopOps"
}

variable "instance_name" {
  description = "EC2 Name tag for the Jenkins controller instance."
  type        = string
  default     = "shopops-jenkins"
}

variable "instance_type" {
  description = "EC2 instance type for Jenkins (x86_64)."
  type        = string
  default     = "t3.small"
}

variable "root_volume_size" {
  description = "Root gp3 EBS volume size in GiB (30 GiB accommodates Docker, Jenkins, Maven cache, Trivy DB, and 2 GiB swap)."
  type        = number
  default     = 30
}

variable "instance_profile_name" {
  description = "Existing Learner Lab IAM instance profile attached to LabRole."
  type        = string
  default     = "LabInstanceProfile"
}

variable "admin_ip_cidr" {
  description = "Your current public IP (/32) allowed to reach Jenkins port 8080. Generated into gitignored terraform.tfvars by scripts/prepare-jenkins-tfvars.sh."
  type        = string
  default     = ""
}

variable "github_webhook_cidrs" {
  description = "GitHub webhook IPv4 CIDRs allowed to reach port 8080. Generated into gitignored terraform.tfvars by scripts/prepare-jenkins-tfvars.sh."
  type        = list(string)
  default     = []
}
