# 02 — Step 2: Terraform Foundation (Persistent & Cluster Modules)

## Objective
Create modular Terraform infrastructure in `terraform/shopops/persistent` (5 ECR repositories + 2 DynamoDB tables) and `terraform/shopops/cluster` (VPC, 2 public subnets, IGW, EKS `v1.35`, managed node group of `2 × t3.medium`, `aws-ebs-csi-driver`, and `voclabs` Admin Access Entry), plus `scripts/teardown.sh`.

## Why It Matters
Splitting persistent data (`persistent`) from compute (`cluster`) lets you destroy expensive hourly EKS/EC2 resources (`~$0.19/hr`) at the end of every lab session via `./scripts/teardown.sh` while keeping ECR container images and DynamoDB tables intact between sessions at near-zero cost.

## AWS / Kubernetes / DevOps Concepts Used
- **Amazon ECR:** Private container registry with `scan_on_push = true` and lifecycle policies keeping only the latest 10 images.
- **Amazon DynamoDB (`PAY_PER_REQUEST`):** Serverless NoSQL tables (`shopops-carts` with GSI `idx_global_customerId` for `cart`, `shopops-incidents` for Step 6 Lambda).
- **EKS Access Entries (`API_AND_CONFIG_MAP`):** Maps AWS IAM principal ARNs (`arn:aws:iam::<ACCOUNT_ID>:role/voclabs`) to Kubernetes `AmazonEKSClusterAdminPolicy`.
- **IMDSv2 Hop Limit = 2:** Allows containers inside pods (1 network hop behind node ENI) to read node `LabRole` credentials safely without IRSA.

## Design Decisions and Alternatives Considered
- **Separate `persistent` and `cluster` root modules vs monolith:** Prevents `terraform destroy` from deleting ECR images or DynamoDB tables.
- **Dedicated `10.0.0.0/16` public VPC vs upstream `terraform/lib/vpc`:** Avoids NAT Gateways (~`$0.045/hr` each), honoring Learner Lab limits (`docs/learner-lab-notes.md` §1).
- **Removing `LabRole` `STANDARD` Access Entry:** Because `LabRole` is the managed node group role, EKS auto-creates an `EC2_LINUX` access entry for it; adding a `STANDARD` entry conflicts with node registration (`docs/learner-lab-notes.md` §5).
- **Pure HCL ARN parsing vs `data.aws_iam_session_context`:** `Pvoclabs2` denies `iam:GetRole`, so HCL parses `split("/", data.aws_caller_identity.current.arn)[1]`.
- **Public API CIDR `0.0.0.0/0` vs IP-restricted API:** Kept `0.0.0.0/0` with comment in `cluster/main.tf` because student IPs rotate across sessions.

## Files in the Repo
- `terraform/shopops/persistent/{backend,versions,variables,main,outputs}.tf`
- `terraform/shopops/cluster/{backend,versions,variables,main,outputs}.tf`
- `scripts/teardown.sh`, `scripts/session-end.sh`
- `docs/learner-lab-notes.md`

## Commands Executed
- `terraform -chdir="terraform/shopops/persistent" init -plugin-dir="$HOME/.terraform.d/plugins"` / `validate` / `plan` / `apply`
- `aws ecr describe-repositories ...` & `aws dynamodb describe-table --table-name shopops-carts ...`
- `terraform -chdir="terraform/shopops/cluster" init -plugin-dir="$HOME/.terraform.d/plugins"` / `validate` / `plan` / `apply`
- `aws eks describe-cluster` / `describe-nodegroup` / `describe-addon` / `list-access-entries`
- `./scripts/session-end.sh`

## Results Observed
- **2026-12-02 (commits `a9a6623` 16:54 CET, `2bafe24` 17:06 CET):**
  - `persistent` applied cleanly (`12 added`): 5 `retail-*` ECR repos + `shopops-carts` (hash key `id:S`, GSI `idx_global_customerId` `customerId:S` `ACTIVE`) + `shopops-incidents` (`ACTIVE`).
  - `cluster` applied Day 1 (17:07–17:20 CET, ~14m, `12 added`). User reported `2 nodes Ready` in local terminal.
- **2026-12-03 (after commit `3f74f0b`, 09:07–09:20 CET, `13m 14s`):** Rebuilt cleanly on Day 2 (`shopops-eks` `ACTIVE` `v1.35`, `shopops-eks-ng` `ACTIVE` `2× t3.medium`, `aws-ebs-csi-driver v1.69.0-eksbuild.1` `ACTIVE`, `voclabs` access entry present).
- **2026-12-03 (pasted terminal output):** `2 nodes Ready`, `kube-system` pods `Running`, and `kubectl auth can-i '*' '*'` returned `yes`.

## Verification Evidence
- Terraform outputs + AWS CLI `describe-*` outputs (`docs/evidence-checklist.md` items #3–#6).
- Pasted terminal output confirming `2 nodes Ready`, `kube-system` `Running`, and `kubectl auth can-i '*' '*'` = `yes` (screenshots kept outside repo per `docs/evidence/README.md`).

## Problems Met and How They Were Solved
1. **Terraform `x509` untrusted cert on `registry.terraform.io`:** Downloaded & SHA256-verified `hashicorp/aws v5.100.0` (`darwin_amd64`) into `~/.terraform.d/plugins/` and used `-plugin-dir`.
2. **`data.aws_iam_session_context` `AccessDenied`:** Replaced with HCL string parsing on `data.aws_caller_identity.current.arn`.
3. **`LabRole` Access Entry node conflict:** Removed `LabRole` `STANDARD` entry; deferred Jenkins auth to Kubernetes `ServiceAccount`.
4. **Agent `kubectl` proxy TLS error:** Agent uses AWS CLI + offline `helm`; user runs live `kubectl`/`helm` in their macOS terminal.

## Cost and FinOps Notes
- Persistent layer: `$0.00/hr` idle (`PAY_PER_REQUEST` DynamoDB + empty/small ECR repos).
- Cluster layer when running: EKS control plane `$0.10/hr` + `2 × t3.medium` (~`$0.0832/hr`) + `2 × 20 GiB gp3` (~`$0.0044/hr`) ≈ **`~$0.19/hr`**.

## What I Must Be Able to Explain to the Professor
1. Why `persistent` and `cluster` have separate Terraform state keys.
2. How `http_put_response_hop_limit = 2` enables `aws-ebs-csi-driver` and `cart` pods to use `LabRole` without IRSA/OIDC.
3. Why `voclabs` required HCL ARN parsing and why `LabRole` could not be added as a `STANDARD` EKS Access Entry.

## Limits and Honest Weak Points of This Step
- EKS public API endpoint CIDR is `0.0.0.0/0` (protected by IAM/RBAC auth, not IP allowlisted).
- No multi-platform `.terraform.lock.hcl` (`darwin_amd64` only due to offline plugin mirror).
