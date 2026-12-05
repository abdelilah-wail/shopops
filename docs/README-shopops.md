# ShopOps — AWS Academy Learner Lab DevOps Reference

Automated deployment, CI/CD, observability, autoscaling, and serverless incident handling for `aws-containers/retail-store-sample-app` (`v1.6.3`) on Amazon EKS (`v1.35`) in `us-east-1`.

---

## 1. Architecture Overview
- **Persistent Layer (`terraform/shopops/persistent` + `scripts/bootstrap-state.sh`):**
  - Created via `scripts/bootstrap-state.sh` (AWS CLI, bypassing Terraform `aws_s3_bucket` SCP restriction): S3 remote state bucket `shopops-tfstate-<ACCOUNT_ID>-us-east-1`, S3 incidents bucket `shopops-incidents-<ACCOUNT_ID>-us-east-1` (30-day `incidents/` lifecycle, AES256, public access blocked), and DynamoDB lock table `shopops-tfstate-lock`.
  - Managed via `terraform/shopops/persistent`: 5 ECR repositories (`retail-{ui,catalog,cart,orders,checkout}`, scan-on-push, keep-last-10 lifecycle) and DynamoDB tables `shopops-carts` (GSI `idx_global_customerId`) + `shopops-incidents`.
- **EKS Cluster (`terraform/shopops/cluster`):**
  - Dedicated VPC (`10.0.0.0/16`), IGW, 2 public subnets (`us-east-1a`, `us-east-1b`), no NAT Gateway.
  - EKS `1.35` (`shopops-eks`), `2 × t3.medium` managed nodes (`LabRole`, IMDSv2 hop-limit `2`), `aws-ebs-csi-driver` (`v1.69.0-eksbuild.1`), `metrics-server` (`v0.9.1-eksbuild.2`), `voclabs` Admin Access Entry, and CloudWatch node CPU alarm (`shopops-eks-nodes-high-cpu`, `>75%`, `period = 300`).
- **Application (`deploy/values/*.yaml`, namespace `retail`):**
  - 5 per-service Helm charts (`catalog`+MySQL `emptyDir`, `cart`→DynamoDB, `orders`+PostgreSQL/RabbitMQ `emptyDir`, `checkout`+Redis `emptyDir`, `ui` `LoadBalancer` Classic ELB + HPA `2–5` at `50%` CPU).
- **CI/CD (`terraform/shopops/jenkins`, `Jenkinsfile`, `deploy/jenkins/jenkins-rbac.yaml`):**
  - Ephemeral `t3.small` EC2 (`LabInstanceProfile`, SSM Session Manager, 2 GB swap), Docker build → Trivy (`HIGH` report + `CRITICAL` gate with `.trivyignore`) → ECR push → Helm deploy via scoped `jenkins-deployer` kubeconfig.
- **Monitoring (`deploy/monitoring/`):**
  - `kube-prometheus-stack` (`94.5.0`) on `gp3` EBS (`5Gi` Prometheus `2d` retention, `2Gi` Grafana `500m`/`512Mi`, Alertmanager off) + custom `PrometheusRule` (`ChaosTestPodCrashLoopBackOff`).
- **Serverless Incident Chain (`terraform/shopops/serverless`, `lambda/incident_handler/`):**
  - CloudWatch Alarms → SNS `shopops-alerts` → Python `3.13` Lambda (`LabRole`) → DynamoDB `shopops-incidents` + S3 `incidents/YYYY/MM/DD/<id>.json` (records `ALARM` and `OK` as `resolved`).
  - *Note:* When a newly created CloudWatch alarm with `ok_actions` evaluates for the first time after cluster creation (`INSUFFICIENT_DATA → OK`), SNS/Lambda records an initial `resolved` entry—that is the alarm's initial baseline transition, not a real incident.

---

## 2. Step 7 Autoscaling & Node Alarm Setup
- **HPA (`ui`):** `minReplicas: 2`, `maxReplicas: 5`, `targetCPUUtilizationPercentage: 50` (`scaleUp` stabilization `15s`, `scaleDown` stabilization `120s`), backed by EKS managed add-on `metrics-server` (`v0.9.1-eksbuild.2`).
- **In-cluster Load & Stress (`deploy/loadtest/`):**
  - `ui-load-generator` Job (`public.ecr.aws/docker/library/httpd:2.4-alpine` running `ab`) targets `http://ui.retail.svc.cluster.local/`.
  - `node-cpu-stress` Deployment (`4` replicas of `public.ecr.aws/docker/library/busybox:1.36`) targets `shopops-eks-nodes-high-cpu` (`period = 300`, `threshold = 75%`, reaching `ALARM` then returning to `OK`, with Lambda recording both states).
  - *(Note: Live terminal outputs of `hpa-test.sh` (`2 → 5 → 2 → 4 → 2/2`) and `node-cpu-alarm-test.sh` (`ALARM` `09:16:05Z`, `resolved` `09:20:05Z`) were verified on 5 Dec; see `docs/evidence/README.md` for what belongs in `docs/evidence/`.)*

---

## 3. Prerequisites
- macOS/Linux workstation with `aws` CLI v2, `terraform` (>= 1.5), `kubectl`, `helm`, `docker`, `jq`, `zip`, `python3`.
- AWS Academy Learner Lab credentials in `~/.aws/credentials` and `region = us-east-1` in `~/.aws/config`.
- *(If behind a TLS-inspecting proxy)* Local Terraform AWS provider mirror in `~/.terraform.d/plugins/`.

---

## 4. Repository Layout
```text
├── Jenkinsfile                     # CI/CD pipeline for retail-ui
├── .trivyignore                    # Documented CVE risk acceptance
├── deploy/
│   ├── jenkins/jenkins-rbac.yaml   # Scoped ServiceAccount + Role in retail
│   ├── values/*.yaml               # Per-service Helm overrides
│   ├── monitoring/                 # gp3 StorageClass, values, rules, chaos-test
│   └── loadtest/                   # HPA load generator & node CPU stress
├── lambda/incident_handler/        # Python 3.13 Lambda + unit tests
├── scripts/                        # Session, bootstrap, deploy, test & teardown scripts
├── terraform/shopops/
│   ├── persistent/                 # ECR + DynamoDB tables
│   ├── serverless/                 # SNS + Lambda + Logs + test alarm
│   ├── cluster/                    # VPC + EKS 1.35 + addons + CPU alarm
│   └── jenkins/                    # Jenkins EC2 + SGs + EKS 443 rule
└── docs/                           # Learner Lab notes, Jenkins guide, post-mortem, report/
```

---

## 5. Session Workflow (Reproducing End-to-End)
1. **Session Start:** `./scripts/session-start.sh` (verify identity and 0 leftover billable resources; check Learner Lab budget).
2. **One-Time / Persistent Setup:**
   - `./scripts/bootstrap-state.sh` (creates remote-state bucket, `shopops-incidents-<ACCOUNT_ID>-us-east-1` bucket, and lock table)
   - `terraform -chdir="terraform/shopops/persistent" apply`
   - `./scripts/build-lambda.sh && terraform -chdir="terraform/shopops/serverless" apply`
   - Verify chain: `./scripts/test-incident-chain.sh`
3. **EKS Cluster & Apps (Per Session):**
   - `terraform -chdir="terraform/shopops/cluster" apply`
   - `aws eks update-kubeconfig --region us-east-1 --name shopops-eks --cli-connect-timeout 10 --cli-read-timeout 15`
   - `./scripts/deploy-retail.sh && ./scripts/retail-status.sh`
4. **Jenkins (Optional Per Session):** See [jenkins-setup.md](jenkins-setup.md) (`prepare-jenkins-tfvars.sh` → `apply` → `setup-jenkins-access.sh` → SSM password → `100MiB` temp monitor → credential → job → webhook).
5. **Monitoring & Autoscaling Tests:**
   - `./scripts/install-monitoring.sh` *(run separately from HPA/CPU stress tests if keeping pod count well below 34)*
   - `./scripts/hpa-test.sh` (HPA scaling `2 → 5`)
   - `./scripts/node-cpu-alarm-test.sh` (triggers `shopops-eks-nodes-high-cpu` `ALARM` → `OK`, verifies `shopops-incidents` + Lambda logs)
6. **Mandatory Session End Teardown:**
   - `./scripts/teardown.sh` (deletes `load-test`, `retail` LB, `monitoring` + PVCs, `jenkins`, then `cluster`, and runs `session-end.sh`).

---

## 6. FinOps Rules & Known Learner Lab Limits
- **Budget:** `$50` lab cap / `$35` personal ceiling. Never leave EKS (`~$0.10/hr`), nodes (`~$0.083/hr`), ELB (`~$0.0225/hr`), or Jenkins (`~$0.0208/hr`) running between sessions.
- **IAM & SCP Limits:** No new IAM roles (`LabRole` only, `voclabs` session role); no `iam:GetRole` (`data.aws_iam_session_context`); no `s3:GetBucketObjectLockConfiguration` (buckets created via AWS CLI); no NAT Gateway (public subnets only).
- **See [learner-lab-notes.md](learner-lab-notes.md) and [post-mortem.md](post-mortem.md) for full details.**
