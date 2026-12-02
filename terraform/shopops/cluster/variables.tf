variable "aws_region" {
  description = "AWS region (Learner Lab restricts deployments to us-east-1)."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Project tag value applied to all cluster resources."
  type        = string
  default     = "ShopOps"
}

variable "cluster_name" {
  description = "Name of the EKS cluster."
  type        = string
  default     = "shopops-eks"
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version (must be in standard support to avoid $0.60/hr extended-support surcharge)."
  type        = string
  default     = "1.35"

  validation {
    condition     = contains(["1.35", "1.36", "1.37"], var.kubernetes_version)
    error_message = "kubernetes_version must be a standard-support EKS version (1.35, 1.36, or 1.37)."
  }
}

variable "vpc_cidr" {
  description = "CIDR block for the ShopOps VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "availability_zones" {
  description = "Two us-east-1 availability zones supporting EKS control planes (avoid us-east-1e)."
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b"]
}

variable "public_subnet_cidrs" {
  description = "CIDR blocks for the two public subnets."
  type        = list(string)
  default     = ["10.0.1.0/24", "10.0.2.0/24"]
}

variable "lab_role_name" {
  description = "Existing AWS Academy Learner Lab IAM role reused for cluster, nodes, and Jenkins access."
  type        = string
  default     = "LabRole"
}

variable "node_instance_type" {
  description = "EC2 instance type for EKS managed nodes."
  type        = string
  default     = "t3.medium"
}

variable "node_disk_size" {
  description = "Root EBS volume size in GiB per EKS worker node."
  type        = number
  default     = 20
}

variable "node_min_size" {
  description = "Minimum number of nodes in the managed node group."
  type        = number
  default     = 1
}

variable "node_desired_size" {
  description = "Desired number of nodes in the managed node group."
  type        = number
  default     = 2
}

variable "node_max_size" {
  description = "Maximum number of nodes in the managed node group."
  type        = number
  default     = 3
}

variable "api_public_access_cidrs" {
  description = "CIDR blocks allowed to reach the public EKS API endpoint. Kept at 0.0.0.0/0 for now because Learner Lab / student IPs rotate across sessions; override via gitignored terraform.tfvars or -var when locking down."
  type        = list(string)
  default     = ["0.0.0.0/0"]

  validation {
    condition     = length(var.api_public_access_cidrs) > 0
    error_message = "api_public_access_cidrs must contain at least one CIDR block."
  }
}
