# 09 — FinOps & Security Model

## 1. FinOps Cost Model (Region `us-east-1`)

### Active Per-Session Resources (Destroyed by `./scripts/teardown.sh`)
| Resource | Pricing Basis (Approximate) | Hourly Rate |
|---|---|---|
| EKS Control Plane (`shopops-eks` v1.35 Standard Support) | Flat per-cluster | `~$0.1000/hr` |
| EKS Managed Nodes (`2 × t3.medium` On-Demand) | `2 × ~$0.0416/hr` | `~$0.0832/hr` |
| Node Root EBS (`2 × 20 GiB gp3`) | `40 GiB × $0.08/GB-mo ÷ 730` | `~$0.0044/hr` |
| UI Classic Load Balancer (`Service/ui`) | ELB hourly + LCU/GB | `~$0.0225/hr` |
| **Cluster + App Subtotal** | | **`~$0.21/hr`** |
| Jenkins EC2 (`1 × t3.small`, optional per session) | On-Demand EC2 | `~$0.0208/hr` |
| Jenkins EBS (`30 GiB gp3`) + Ephemeral Public IPv4 | Storage + IPv4 (`$0.005/hr`) | `~$0.0083/hr` |
| Monitoring EBS (`5 GiB + 2 GiB gp3`, optional) | `7 GiB gp3` | `~$0.0008/hr` |
| T3 Unlimited Burst Credits (10m CPU stress) | `~0.37` surplus vCPU-hr × `$0.05` (if credits exhausted) | `< $0.02` one-off |

### Persistent Resources (`$0/hr` Idle, Never Destroyed by `teardown.sh`)
| Resource | Purpose | Why Persistent |
|---|---|---|
| `shopops-tfstate-<ACCOUNT_ID>-us-east-1` (S3) | Terraform remote state (versioned, AES256) | Preserves state across rebuilds/teardowns |
| `shopops-tfstate-lock` (DynamoDB) | Terraform state lock (`PAY_PER_REQUEST`) | Zero idle cost; no RCUs/WCUs reserved |
| 5 ECR repositories (`retail-*`) | App images (`scan_on_push`, keep-10 lifecycle) | Avoids rebuilding from scratch; tiny storage |
| `shopops-carts` & `shopops-incidents` (DynamoDB) | Persistent cart & incident audit records (`PAY_PER_REQUEST`) | Retains demo evidence & zero idle cost |
| `shopops-incidents-<ACCOUNT_ID>-us-east-1` (S3) | Incident JSON archive (30-day lifecycle) | Complements DynamoDB audit trail |
| `shopops-alerts` (SNS), `shopops-incident-handler` (Lambda `python3.13`), `/aws/lambda/...` (Logs 7d), `shopops-test-alarm` | Serverless incident pipeline | Zero idle compute cost |

### Per-Session FinOps Routine
1. **Start:** Run `./scripts/session-start.sh`, verify `CLEAN: 0 billable non-persistent resources found`, record Learner Lab budget (`$35` personal ceiling / `$50` lab cap).
2. **Apply:** Build only needed modules (`cluster`, optionally `jenkins`), tracking session timer (~4h).
3. **Teardown:** Always run `./scripts/teardown.sh` (deletes `load-test`, `retail` LB, `monitoring` + PVCs, waits for AWS LBs & CSI EBS volumes to vanish, destroys `jenkins` first then `cluster`, and runs `./scripts/session-end.sh` verifying exit `0` / `CLEAN`).
4. **Spend:** Learner Lab bar showed **`about $1 of $50`** before Step 7; final post-Step-7 budget bar: **`NOT VERIFIED`**.
5. **EKS `upgrade_policy`:** New EKS clusters default to `upgrade_policy.support_type = EXTENDED` in AWS; this only bills the Extended Support rate after `1.35` leaves Standard Support (around March 2027). A possible future improvement is setting `upgrade_policy { support_type = "STANDARD" }` explicitly in Terraform.

---

## 2. Security Choices & Honest Limits

| Control | Implementation | Purpose | Honest Limit / Trade-off |
|---|---|---|---|
| **IAM Role Reuse (`LabRole`)** | Node group, EBS CSI, `cart` pod, Jenkins EC2, and Lambda all reuse `LabRole`. | Complies with Learner Lab ban on `iam:CreateRole`. | Broad shared permissions (`LabRole` gives nodes/pods DynamoDB + EC2/ECR permissions instead of per-pod least-privilege IRSA). |
| **IMDSv2 Hop Limit = 2** | `http_tokens = "required"`, `http_put_response_hop_limit = 2` on `eks_nodes` LT. | Required so container pods can fetch `LabRole` credentials without static keys. | Any pod in the cluster on those nodes can reach IMDSv2 and assume `LabRole`. |
| **Zero Keys in Git** | `.gitignore` blocks `*.tfstate*`, `*.tfvars`, `*kubeconfig*`, `.env*`, `lambda/**/build/`, `*.zip`. | Keeps public GitHub fork safe from credential leaks. | Upstream `src/checkout/.env` (`TEST=<MASKED>`) remains tracked; `<ACCOUNT_ID>` appears in Terraform `backend.tf` and bucket names in the public repo (an AWS account ID is an identifier, not a secret; no credentials were ever committed). |
| **Scoped Jenkins RBAC** | `ServiceAccount/jenkins-deployer` + `Role` in namespace `retail` only (`deploy/jenkins/jenkins-rbac.yaml`). | Avoids cluster-admin in Jenkins and avoids `LabRole` EKS Access Entry conflict. | Static `ServiceAccount` token stored in `~/.kube/shopops-jenkins-kubeconfig` (`chmod 600`) and Jenkins credentials instead of short-lived OIDC tokens. |
| **Jenkins Network & Access** | Port `8080` restricted to `<ADMIN_IP>/32` + GitHub `hooks` CIDRs; NO SSH port 22; SSM Session Manager only. | Eliminates SSH brute force and open Jenkins exposure. | Uses plain HTTP `:8080` (no TLS cert/ALB) because public IP rotates every session without DNS/ACM. |
| **Container Supply Chain (`Trivy`)** | `HIGH` non-blocking report + `CRITICAL --ignore-unfixed` gate in `Jenkinsfile`; `.trivyignore` documents accepted CVEs. | Blocks fixable critical vulnerabilities before pushing to ECR. | `CVE-2026-47890` & `CVE-2026-47892` (`spring-webflux 6.2.19`) accepted; `spring-cloud-gateway-webflux` internals were not audited. |
| **Public ECR Base Images** | `load-test` and `chaos-test` use `public.ecr.aws/docker/library/*`. | Avoids unauthenticated Docker Hub rate limits. | Upstream retail app images (`ui`, `catalog`, etc.) rely on upstream AWS ECR public images unless rebuilt by Jenkins. |
| **EKS API Endpoint** | `endpointPublicAccess = true` (`0.0.0.0/0`), `endpointPrivateAccess = true` (with Jenkins SG → Cluster SG `443`). | Allows Mac terminal access despite rotating home/mobile IPs while Jenkins reaches `10.0.1.10:443`. | Public API endpoint is internet-reachable (protected by AWS IAM / K8s RBAC auth, not CIDR allowlisted). |
| **Data Encryption & Public Blocks** | S3 buckets enforce `AES256` + all 4 `PublicAccessBlock` flags; `gp3` StorageClass sets `encrypted: "true"`. | Protects stored `.tfstate`, incident JSONs, and Prometheus/Grafana EBS volumes. | `src/ui` Classic ELB serves HTTP `:80` without HTTPS/TLS. |
