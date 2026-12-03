# ShopOps — AWS Academy Learner Lab Workarounds

Summary of AWS Academy Learner Lab constraints encountered and how ShopOps handles them (all in `us-east-1`, personal spending ceiling `$35` / lab cap `$50`).

## 1. Networking: Public Subnets Only, No NAT Gateway
- **Constraint:** NAT Gateways incur hourly + data-processing charges and persist billing across session stops; upstream `terraform/lib/vpc` enables NAT Gateways and places nodes in private subnets.
- **Workaround:** `terraform/shopops/cluster` creates a dedicated VPC (`10.0.0.0/16`) with an Internet Gateway and 2 public subnets (`us-east-1a`, `us-east-1b`, avoiding `us-east-1e` which can reject EKS control-plane placement) with `map_public_ip_on_launch = true` and `kubernetes.io/role/elb = "1"`.

## 2. IAM: Reusing `LabRole` (No New IAM Roles or OIDC/IRSA)
- **Constraint:** Learner Lab blocks `iam:CreateRole`, `iam:CreateUser`, and `iam:GetPolicy` (via `Pvoclabs2`), so Terraform cannot create EKS cluster, node, or IRSA roles.
- **Workaround:** Reuse the pre-created `arn:aws:iam::737305983202:role/LabRole` for both the EKS cluster (`role_arn`) and the managed node group (`node_role_arn`).

## 3. EKS Kubernetes Version: Standard Support Only
- **Constraint:** Kubernetes `1.30` (from the brief) is retired, and `1.32`–`1.34` (including `1.33` in upstream Terraform) are in **Extended Support** (`$0.60/hr` control plane instead of `$0.10/hr`).
- **Workaround:** Pin `kubernetes_version = "1.35"` (Standard Support until `2027-03-27`, `$0.10/hr`, and within +/-1 minor-version skew of local `kubectl v1.34.1`).

## 4. `aws-ebs-csi-driver` Add-on Without IRSA
- **Constraint:** Standard `aws-ebs-csi-driver` setups use an IRSA role (`service_account_role_arn`), which cannot be created in Learner Lab.
- **Workaround:** Verified `LabRole` already allows `ec2:{Create,Delete,Attach,Detach,Describe,Modify}Volume` and `ec2:CreateTags`. Omit `service_account_role_arn` on the add-on and set `http_put_response_hop_limit = 2` (IMDSv2) on the node launch template so `ebs-csi-controller` (and `cart` pods for DynamoDB) inherit `LabRole` from the EC2 instance profile.

## 5. EKS Access Entries: HCL ARN Parsing & Node Role Separation
- **Constraint:**
  1. `data.aws_iam_session_context` calls `iam:GetRole` on `voclabs`, which Learner Lab's `Pvoclabs2` explicitly denies (`AccessDenied`).
  2. EKS Managed Node Groups automatically create an `EC2_LINUX` access entry for `LabRole`, and AWS allows only **one** access entry per principal ARN per cluster — adding a `STANDARD` entry for `LabRole` conflicts with node registration.
- **Workaround:**
  1. Parse `data.aws_caller_identity.current.arn` (`arn:aws:sts::<acct>:assumed-role/voclabs/<session>`) in HCL locals into `arn:aws:iam::<acct>:role/voclabs`, and attach `AmazonEKSClusterAdminPolicy` only to `voclabs`.
  2. Leave `LabRole` without a `STANDARD` access entry so EKS manages its `EC2_LINUX` node entry cleanly; Jenkins deploy access will use Kubernetes RBAC (`ServiceAccount`).

## 6. Terraform Provider Plugin Mirror (Proxy TLS Certificate)
- **Constraint:** Inside the local `antigravity CA` proxy environment on macOS, the Terraform CLI Go binary (`darwin_amd64`) uses Apple Keychain rather than `SSL_CERT_FILE`, causing `x509` trust errors against `registry.terraform.io`.
- **Workaround:** Download and SHA256-verify `hashicorp/aws v5.100.0` (`darwin_amd64`) via `curl` (which honors `CURL_CA_BUNDLE`) into `~/.terraform.d/plugins/` and run `terraform init -plugin-dir="$HOME/.terraform.d/plugins"`.

## 7. Session Lifecycle & State Persistence
- **Constraint:** Only EC2 instances stop at session end; EKS control planes, Load Balancers, and EBS volumes keep billing.
- **Workaround:** Remote state lives outside Terraform in `shopops-tfstate-737305983202-us-east-1` + `shopops-tfstate-lock` (via `scripts/bootstrap-state.sh`). Persistent resources (`terraform/shopops/persistent`: ECR + DynamoDB) stay alive (`$0/hr` idle), while `terraform/shopops/cluster` is created per session and destroyed cleanly via `scripts/teardown.sh` + `scripts/session-end.sh`.

## 8. Upstream Helm Chart Opt-in Probes & DB Resources
- **Constraint:** The upstream `src/{ui,catalog,cart,orders,checkout}/chart/` templates hardcode only `readinessProbe` (no `livenessProbe` or `startupProbe` values), and the in-cluster DB templates (`mysql`, `postgresql`, `rabbitmq`, `redis`) omit container `resources:` blocks, which risks unbounded memory use on `2 x t3.medium` nodes.
- **Workaround:** Added opt-in `livenessProbe`, `startupProbe`, and DB `resources` blocks to the chart templates with empty `{}` defaults in each `values.yaml` (preserving upstream defaults) and configured safe probe timings + bounded DB resources in `deploy/values/*.yaml`.

## 9. Accepted Risks (Trivy `.trivyignore`)
- **CVEs & Library:** `CVE-2026-47890` and `CVE-2026-47892` in `org.springframework:spring-webflux` `6.2.19` (transitive via `spring-boot-starter-webflux` and `spring-cloud-gateway-webflux` `4.2.1` in `src/ui/pom.xml`).
- **Why Accepted:** Fix requires upgrading to Spring Framework `7.0.9` (major Spring 7 / Spring Boot 4 upgrade), which is not applied to avoid breaking the application. Accepted on `3 Dec 2026` via `.trivyignore` (`--ignorefile .trivyignore` on the CRITICAL gate only).
- **Runtime Context & Caveat:** In `src/ui`, no `RouterFunction` functional endpoints exist, and the `/chat` SSE endpoint (`ChatController`) is disabled at runtime by `app.chat.enabled: false` in `deploy/values/ui.yaml`. Caveat: `spring-cloud-gateway-webflux` internals were not audited.
- **Review-by:** Next Spring Boot / Spring Framework minor or major upgrade.


