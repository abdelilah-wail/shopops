data "terraform_remote_state" "cluster" {
  backend = "s3"

  config = {
    bucket = "shopops-tfstate-737305983202-us-east-1"
    key    = "shopops/cluster/terraform.tfstate"
    region = var.aws_region
  }
}

data "aws_ssm_parameter" "al2023_ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

data "aws_eks_cluster" "main" {
  name = data.terraform_remote_state.cluster.outputs.cluster_name
}

locals {
  vpc_id           = data.terraform_remote_state.cluster.outputs.vpc_id
  public_subnet_id = data.terraform_remote_state.cluster.outputs.public_subnet_ids[0]
}

resource "aws_security_group" "jenkins" {
  name        = "${var.instance_name}-sg"
  description = "Allow Jenkins UI/webhooks on 8080 from admin IP and GitHub hooks only (no SSH)."
  vpc_id      = local.vpc_id

  egress {
    description = "Allow all outbound traffic (ECR, EKS API, GitHub, package repos)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.instance_name}-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "jenkins_admin_8080" {
  count = var.admin_ip_cidr != "" ? 1 : 0

  security_group_id = aws_security_group.jenkins.id
  description       = "Jenkins web UI from admin IP"
  ip_protocol       = "tcp"
  from_port         = 8080
  to_port           = 8080
  cidr_ipv4         = var.admin_ip_cidr
}

resource "aws_vpc_security_group_ingress_rule" "jenkins_github_8080" {
  for_each = toset(var.github_webhook_cidrs)

  security_group_id = aws_security_group.jenkins.id
  description       = "GitHub webhook delivery (${each.value})"
  ip_protocol       = "tcp"
  from_port         = 8080
  to_port           = 8080
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_ingress_rule" "eks_from_jenkins_443" {
  security_group_id            = data.aws_eks_cluster.main.vpc_config[0].cluster_security_group_id
  referenced_security_group_id = aws_security_group.jenkins.id
  description                  = "Allow Jenkins EC2 to reach EKS private API endpoint on 443"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443

  tags = {
    Name    = "shopops-eks-from-jenkins-443"
    Project = var.project_name
  }
}

resource "aws_instance" "jenkins" {
  ami                         = data.aws_ssm_parameter.al2023_ami.value
  instance_type               = var.instance_type
  subnet_id                   = local.public_subnet_id
  associate_public_ip_address = true
  iam_instance_profile        = var.instance_profile_name
  vpc_security_group_ids      = [aws_security_group.jenkins.id]
  user_data_replace_on_change = true

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_size           = var.root_volume_size
    volume_type           = "gp3"
    delete_on_termination = true
  }

  user_data = <<-EOF
    #!/usr/bin/env bash
    set -euo pipefail
    exec > >(tee -a /var/log/shopops-jenkins-init.log) 2>&1

    echo "=== [1/7] Configuring 2 GB swapfile ==="
    if [[ ! -f /swapfile ]]; then
      fallocate -l 2G /swapfile
      chmod 600 /swapfile
      mkswap /swapfile
      swapon /swapfile
      echo '/swapfile none swap sw 0 0' >> /etc/fstab
    fi
    free -h

    echo "=== [2/7] Installing Docker, git, jq, and Java 21 (required by Jenkins LTS) ==="
    dnf install -y docker git jq tar unzip java-21-amazon-corretto-headless
    systemctl enable --now docker

    echo "=== [3/7] Installing Jenkins LTS ==="
    curl -fsSL -o /etc/yum.repos.d/jenkins.repo https://pkg.jenkins.io/redhat-stable/jenkins.repo
    rpm --import https://pkg.jenkins.io/redhat-stable/jenkins.io-2023.key
    dnf install -y jenkins
    usermod -aG docker jenkins
    systemctl enable --now jenkins

    echo "=== [4/7] Installing kubectl (v1.35.9, matching EKS 1.35) ==="
    curl -fsSL -o /usr/local/bin/kubectl https://dl.k8s.io/release/v1.35.9/bin/linux/amd64/kubectl
    chmod 0755 /usr/local/bin/kubectl
    kubectl version --client

    echo "=== [5/7] Installing Helm ==="
    curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
    helm version --short

    echo "=== [6/7] Installing Trivy ==="
    curl -sfL https://raw.githubusercontent.com/aquasecurity/trivy/main/contrib/install.sh | sh -s -- -b /usr/local/bin
    trivy --version

    echo "=== [7/7] Verifying AWS CLI v2 ==="
    aws --version
    echo "=== ShopOps Jenkins bootstrap complete ==="
  EOF

  tags = {
    Name = var.instance_name
  }
}
