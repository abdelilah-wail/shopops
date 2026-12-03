# ShopOps — Evidence Checklist (Steps 2 & 3)

Use this checklist to capture terminal outputs and screenshots for the demo video and final defense. **Never include AWS keys or `~/.aws/credentials` in screenshots.**

---

## Step 2 — Terraform Foundation & AWS Academy Learner Lab FinOps

| # | Evidence / Artifact to Capture | Command / Source | What It Proves | Graded Criterion |
| --- | --- | --- | --- | --- |
| 1 | Session-start & FinOps baseline | `./scripts/session-start.sh` | Valid `voclabs` identity, `LabRole` verified, `us-east-1` only, `0` stray billable resources | FinOps & Learner Lab compliance |
| 2 | Remote-state bootstrap | `./scripts/bootstrap-state.sh` + S3/DynamoDB console | `shopops-tfstate-737305983202-us-east-1` (versioned, AES256, public-blocked) and `shopops-tfstate-lock` live outside Terraform | Remote state & lock management |
| 3 | Persistent layer apply | `terraform -chdir="terraform/shopops/persistent" output` + `aws ecr describe-repositories` | 5 ECR repos (`scan_on_push=true`, keep-last-10 lifecycle) and 2 `PAY_PER_REQUEST` DynamoDB tables (`shopops-carts` + `idx_global_customerId`, `shopops-incidents`) | Persistent IaC & data layer |
| 4 | Cluster layer apply | `terraform -chdir="terraform/shopops/cluster" output` + `aws eks describe-cluster` | EKS `v1.35` (Standard Support, `$0.10/hr`), VPC `10.0.0.0/16` with 2 public subnets (no NAT Gateway), `LabRole` reuse, `aws-ebs-csi-driver` `ACTIVE` | Ephemeral EKS IaC & cost control |
| 5 | Cluster nodes & admin RBAC | `kubectl get nodes -o wide`, `kubectl get pods -A`, `kubectl auth can-i '*' '*'` | 2 `t3.medium` nodes `Ready`, system + CSI pods `Running`, `voclabs` Access Entry grants admin (`yes`) | Cluster readiness & IAM Access Entries |
| 6 | Clean session teardown | `./scripts/teardown.sh` + `./scripts/session-end.sh` + Learner Lab budget bar | Load Balancers, PVCs, EKS, EC2, and EBS volumes destroyed; `0` billable non-persistent resources remain; spend within `$35` ceiling | Automated teardown & budget discipline |

---

## Step 3 — Retail Microservices, Probes, DynamoDB Persistence & Zero-Downtime Rollout

| # | Evidence / Artifact to Capture | Command / Source | What It Proves | Graded Criterion |
| --- | --- | --- | --- | --- |
| 7 | Helm lint & offline checks | `helm lint --strict src/<svc>/chart -f deploy/values/<svc>.yaml` | All 5 per-service charts validate cleanly with opt-in probes and DB resource bounds | Helm chart quality & validation |
| 8 | Retail deployment & pods | `./scripts/deploy-retail.sh` + `kubectl get pods -n retail -o wide` | All 10 pods (`ui`×2, `catalog`, `carts`, `orders`, `checkout`, `mysql`, `postgresql`, `rabbitmq`, `redis`) `Running` & `Ready`, 0 PVCs | Microservices deployment on EKS |
| 9 | Liveness, startup & readiness probes | `kubectl describe pod -n retail -l app.kubernetes.io/name=ui` (and `catalog`) | Real `/actuator/health/liveness` + `startupProbe` on Java services and `/health` on Go/Node services | Kubernetes health & self-healing |
| 10 | Live storefront & cart action | Browser screenshot of `http://<ui-lb-hostname>` with item in cart | `ui` Classic Load Balancer reachable; end-to-end UI → catalog → cart flow works | Working application & ingress/LB |
| 11 | DynamoDB cart persistence | `aws dynamodb scan --table-name shopops-carts --max-items 10` | Real AWS DynamoDB stores `<customerId>:<itemId>` items via IMDSv2 `LabRole` (no local DynamoDB, no static keys) | Cloud-native persistence & zero-secret auth |
| 12 | Rolling update & rollback | `helm upgrade ui ... --set image.tag=1.6.2 --wait`, `kubectl rollout status`, `curl` loop (`200`), `helm rollback ui 1` | Zero-downtime `RollingUpdate` across 2 `ui` replicas and clean Helm revision rollback | Release management & availability |
