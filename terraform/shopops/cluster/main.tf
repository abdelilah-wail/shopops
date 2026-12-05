data "aws_caller_identity" "current" {}

data "aws_iam_role" "lab_role" {
  name = var.lab_role_name
}

# Derive the underlying IAM role ARN (arn:aws:iam::<acct>:role/<role>) from the STS
# assumed-role session ARN (arn:aws:sts::<acct>:assumed-role/<role>/<session>) using
# string parsing, because Learner Lab's Pvoclabs2 explicitly denies iam:GetRole on voclabs
# (which breaks data.aws_iam_session_context).
locals {
  is_assumed_role   = can(regex("^arn:[^:]+:sts::[^:]+:assumed-role/", data.aws_caller_identity.current.arn))
  session_role_name = local.is_assumed_role ? split("/", split(":", data.aws_caller_identity.current.arn)[5])[1] : null
  caller_role_arn   = local.is_assumed_role ? "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/${local.session_role_name}" : data.aws_caller_identity.current.arn
}

# ------------------------------------------------------------------------------
# Networking: VPC + 2 Public Subnets + IGW (No NAT Gateway per Learner Lab rules)
# ------------------------------------------------------------------------------
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.cluster_name}-vpc"
  }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.cluster_name}-igw"
  }
}

resource "aws_subnet" "public" {
  count = length(var.public_subnet_cidrs)

  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnet_cidrs[count.index]
  availability_zone       = var.availability_zones[count.index]
  map_public_ip_on_launch = true

  tags = {
    Name                                        = "${var.cluster_name}-public-${var.availability_zones[count.index]}"
    "kubernetes.io/role/elb"                    = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "${var.cluster_name}-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  count = length(aws_subnet.public)

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# ------------------------------------------------------------------------------
# EKS Control Plane (reuses LabRole; Access Entries manage admin RBAC)
# ------------------------------------------------------------------------------
resource "aws_eks_cluster" "main" {
  name     = var.cluster_name
  version  = var.kubernetes_version
  role_arn = data.aws_iam_role.lab_role.arn

  access_config {
    authentication_mode                         = "API_AND_CONFIG_MAP"
    bootstrap_cluster_creator_admin_permissions = false
  }

  # Keep public endpoint open (0.0.0.0/0) for now via var.api_public_access_cidrs because
  # Learner Lab sessions and student ISP IPs rotate across sessions; lock down later if needed.
  vpc_config {
    subnet_ids              = aws_subnet.public[*].id
    endpoint_private_access = true
    endpoint_public_access  = true
    public_access_cidrs     = var.api_public_access_cidrs
  }

  depends_on = [aws_route_table_association.public]

  tags = {
    Name = var.cluster_name
  }
}

resource "aws_eks_access_entry" "voclabs_admin" {
  cluster_name  = aws_eks_cluster.main.name
  principal_arn = local.caller_role_arn
  type          = "STANDARD"
}

resource "aws_eks_access_policy_association" "voclabs_admin" {
  cluster_name  = aws_eks_cluster.main.name
  principal_arn = aws_eks_access_entry.voclabs_admin.principal_arn
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }
}

# Note: Do NOT add a STANDARD access entry for LabRole here. EKS automatically creates
# an EC2_LINUX access entry for LabRole when the managed node group attaches node_role_arn = LabRole,
# and AWS allows only one access entry per principal ARN per cluster. Jenkins deploy rights
# will be granted via Kubernetes RBAC (ServiceAccount) in Step 4 instead.

# ------------------------------------------------------------------------------
# Managed Node Group (reuses LabRole; IMDSv2 hop limit = 2 for pod fallback)
# ------------------------------------------------------------------------------
resource "aws_launch_template" "eks_nodes" {
  name_prefix = "${var.cluster_name}-node-"

  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = var.node_disk_size
      volume_type           = "gp3"
      delete_on_termination = true
    }
  }

  # Hop limit = 2 allows pods (ebs-csi-controller, cart) to inherit the node's
  # LabRole instance profile without creating OIDC/IRSA IAM roles.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name    = "${var.cluster_name}-node"
      Project = var.project_name
    }
  }

  tag_specifications {
    resource_type = "volume"
    tags = {
      Name    = "${var.cluster_name}-node-ebs"
      Project = var.project_name
    }
  }

  tags = {
    Name = "${var.cluster_name}-node-lt"
  }
}

resource "aws_eks_node_group" "main" {
  cluster_name    = aws_eks_cluster.main.name
  node_group_name = "${var.cluster_name}-ng"
  node_role_arn   = data.aws_iam_role.lab_role.arn
  subnet_ids      = aws_subnet.public[*].id
  instance_types  = [var.node_instance_type]
  capacity_type   = "ON_DEMAND"

  scaling_config {
    min_size     = var.node_min_size
    desired_size = var.node_desired_size
    max_size     = var.node_max_size
  }

  update_config {
    max_unavailable = 1
  }

  launch_template {
    id      = aws_launch_template.eks_nodes.id
    version = aws_launch_template.eks_nodes.latest_version
  }

  depends_on = [
    aws_eks_access_policy_association.voclabs_admin,
  ]

  tags = {
    Name = "${var.cluster_name}-ng"
  }
}

# ------------------------------------------------------------------------------
# EBS CSI Driver Add-on (uses node LabRole via IMDSv2 hop limit = 2; no IRSA)
# ------------------------------------------------------------------------------
resource "aws_eks_addon" "ebs_csi" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "aws-ebs-csi-driver"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [aws_eks_node_group.main]

  tags = {
    Name = "${var.cluster_name}-ebs-csi"
  }
}

# ------------------------------------------------------------------------------
# Metrics Server Add-on (required for HPA CPU/memory utilization metrics)
# ------------------------------------------------------------------------------
resource "aws_eks_addon" "metrics_server" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "metrics-server"
  addon_version               = "v0.9.1-eksbuild.2"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [aws_eks_node_group.main]

  tags = {
    Name = "${var.cluster_name}-metrics-server"
  }
}

# ------------------------------------------------------------------------------
# CloudWatch Alarm on Managed Node Group ASG CPU (requires serverless applied first)
# ------------------------------------------------------------------------------
data "aws_sns_topic" "alerts" {
  name = "shopops-alerts"
}

resource "aws_cloudwatch_metric_alarm" "eks_nodes_high_cpu" {
  alarm_name          = "${var.cluster_name}-nodes-high-cpu"
  alarm_description   = "EKS managed node group average CPUUtilization > 75% (5-min basic monitoring)"
  comparison_operator = "GreaterThanThreshold"
  # Node launch template uses basic monitoring (5-minute intervals, no monitoring { enabled = true }),
  # so period = 300 and evaluation_periods = 1 avoid INSUFFICIENT_DATA gaps.
  evaluation_periods = 1
  metric_name        = "CPUUtilization"
  namespace          = "AWS/EC2"
  period             = 300
  statistic          = "Average"
  threshold          = 75
  treat_missing_data = "notBreaching"

  dimensions = {
    AutoScalingGroupName = aws_eks_node_group.main.resources[0].autoscaling_groups[0].name
  }

  alarm_actions = [data.aws_sns_topic.alerts.arn]
  ok_actions    = [data.aws_sns_topic.alerts.arn]

  tags = {
    Name = "${var.cluster_name}-nodes-high-cpu"
  }
}
