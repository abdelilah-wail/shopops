# 00 — ShopOps Project Overview & Architecture

## 1. Project Goal & Brief Requirements
ShopOps is a Semester 9 DevOps & Cloud Computing project implementing end-to-end automated deployment, CI/CD, observability, autoscaling, and serverless incident response for AWS's reference 5-microservice application (`aws-containers/retail-store-sample-app` v1.6.3, commit `d7a380b`) on Amazon EKS inside an AWS Academy Learner Lab account (`us-east-1`, `$50` lab cap, `$35` personal ceiling).

Core capabilities required and built:
1. Repository initialization, `.gitignore` hardening, remote Terraform state (`S3 + DynamoDB`), and FinOps session guards.
2. Infrastructure as Code (VPC, EKS cluster, managed nodes, ECR, DynamoDB) with reproducible session rebuild/teardown.
3. Containerized 5-microservice Kubernetes deployment (`ui`, `catalog`, `cart`, `orders`, `checkout`) with health probes, DynamoDB persistence (`cart`), and zero-downtime rolling updates/rollbacks.
4. Automated Jenkins CI/CD (`checkout → docker build → trivy scan → ECR push → helm deploy → rollout status`) via GitHub webhook.
5. Kubernetes observability (`kube-prometheus-stack` with Prometheus, Grafana, `gp3` PVCs, `CrashLoopBackOff` alert rule).
6. Event-driven serverless incident logging (CloudWatch Alarms → SNS → Python Lambda → DynamoDB + S3).
7. Horizontal Pod Autoscaling (`metrics-server` + `ui` HPA `2–5`) and node CPU stress alerting, plus post-mortem and FinOps hygiene.

---

## 2. Final Architecture

### Mermaid Architecture Diagram
```mermaid
flowchart LR
  Dev["Developer Mac (macOS x86_64)<br/>Terraform / kubectl / Helm / AWS CLI"] -->|Apply / Teardown| AWS
  GH["GitHub (abdelilah-wail/shopops)"] -->|Webhook Push| JEC2

  subgraph AWS["AWS Account &lt;ACCOUNT_ID&gt; (us-east-1)"]
    subgraph Persist["Persistent Layer (Never Destroyed by teardown.sh)"]
      S3State["S3: shopops-tfstate-&lt;ACCOUNT_ID&gt;-us-east-1"]
      DDBLock["DynamoDB: shopops-tfstate-lock"]
      ECR["5 ECR Repos (retail-*)"]
      DDBCart["DynamoDB: shopops-carts"]
      DDBInc["DynamoDB: shopops-incidents"]
      S3Inc["S3: shopops-incidents-&lt;ACCOUNT_ID&gt;-us-east-1"]
    end

    subgraph Serverless["Serverless Layer"]
      CW["CloudWatch Alarms<br/>(test-alarm &amp; eks-nodes-high-cpu)"] --> SNS["SNS: shopops-alerts"]
      SNS --> LMB["Lambda: shopops-incident-handler<br/>(Python 3.13, LabRole)"]
      LMB --> DDBInc
      LMB --> S3Inc
      LMB --> Logs["CloudWatch Logs (7d)"]
    end

    subgraph VPC["VPC 10.0.0.0/16 (2 Public Subnets, IGW, No NAT)"]
      JEC2["Jenkins EC2 (t3.small, SSM)<br/>Docker + Trivy + Helm + kubectl"] -->|ECR Push| ECR
      JEC2 -->|TCP 443 Private Endpoint| EKS
      EKS["EKS v1.35 (shopops-eks)<br/>2x t3.medium (LabRole, IMDSv2 hop=2)<br/>ebs-csi-driver + metrics-server"]
      EKS -->|DynamoDB via IMDSv2| DDBCart
      ELB["Classic ELB (:80)"] --> EKS
    end
  end
```

### ASCII Architecture Diagram
```text
+-----------------------------------------------------------------------+
| Developer Mac: Terraform v1.17.2 | kubectl v1.34.1 | Helm v4.3.2      |
+-----------------------------------+-----------------------------------+
                                    |
        +---------------------------+---------------------------+
        v                                                       v
+-------------------------------+       +-------------------------------+
| Persistent / Serverless       |       | VPC 10.0.0.0/16 (Public x2)   |
| - S3: tfstate & incidents     |       | +---------------------------+ |
| - DynamoDB: lock, carts, inc. |       | | Jenkins EC2 (t3.small)    | |
| - 5 ECR Repos (retail-*)      |       | | Docker/Trivy/Helm/SSM     | |
| - CW Alarms -> SNS -> Lambda  |       | +-------------+-------------+ |
+---------------+---------------+       |               | TCP 443       |
                ^                       |               v               |
                | IMDSv2 (cart)         | +---------------------------+ |
                +-----------------------+-| EKS v1.35 (2x t3.medium)  | |
                                        | | retail | monitoring | HPA | |
                                        | +-------------+-------------+ |
                                        |               ^               |
                                        |        Classic ELB (:80)      |
                                        +-------------------------------+
```

---

## 3. Terraform Root Modules (`terraform/shopops/`)

| Module | State Key | Lifecycle | Resources Owned |
|---|---|---|---|
| `persistent` | `shopops/persistent/terraform.tfstate` | Persistent | 5 ECR repos (`scan_on_push`, keep-10 lifecycle, `force_delete`), `shopops-carts` (GSI `idx_global_customerId`), `shopops-incidents`. |
| `serverless` | `shopops/serverless/terraform.tfstate` | Persistent | SNS `shopops-alerts` + topic policy, Lambda `shopops-incident-handler` (`python3.13`), SNS subscription & permission, Log Group (`/aws/lambda/shopops-incident-handler`, 7d), `shopops-test-alarm`. |
| `cluster` | `shopops/cluster/terraform.tfstate` | Per-session (`teardown.sh` 2nd) | VPC (`10.0.0.0/16`), IGW, 2 public subnets, route table, EKS `v1.35`, `voclabs` Access Entry, `2× t3.medium` node group + Launch Template (`hop_limit=2`), `aws-ebs-csi-driver`, `metrics-server`, CloudWatch node CPU alarm. |
| `jenkins` | `terraform/shopops/jenkins/terraform.tfstate` (`shopops/jenkins/terraform.tfstate`) | Per-session (`teardown.sh` 1st) | Jenkins SG (port `8080` restricted to admin IP + GitHub hooks), EKS SG TCP `443` ingress rule, `t3.small` EC2 (`30 GiB gp3`, `LabInstanceProfile`, `2 GB` swap, Jenkins/Docker/Trivy/kubectl/Helm). |

---

## 4. Repository Map (ShopOps Additions)
- `Jenkinsfile`, `.trivyignore`, `.gitignore`
- `deploy/values/{ui,catalog,cart,orders,checkout}.yaml`
- `deploy/jenkins/jenkins-rbac.yaml`
- `deploy/monitoring/{storageclass-gp3.yaml,values.yaml,chaos-test-pod.yaml,rules/crashloop-alert.yaml}`
- `deploy/loadtest/{namespace.yaml,ui-load-generator.yaml,cpu-stress.yaml}`
- `lambda/incident_handler/{handler.py,tests/sample_alarm_event.json,tests/test_handler.py}`
- `scripts/{session-start,session-end,bootstrap-state,deploy-retail,retail-status,prepare-jenkins-tfvars,setup-jenkins-access,install-monitoring,build-lambda,test-incident-chain,hpa-test,node-cpu-alarm-test,teardown}.sh`
- `terraform/shopops/{persistent,serverless,cluster,jenkins}/`
- `docs/{learner-lab-notes,jenkins-setup,evidence-checklist,post-mortem,README-shopops}.md` and `docs/report/`

---

## 5. Graded Criteria Mapped to Proof
| Criterion | Where Proven | Repo Evidence |
|---|---|---|
| FinOps & remote state | S3 + DynamoDB state outside TF, session scripts, teardown | `scripts/bootstrap-state.sh`, `scripts/session-start.sh`, `scripts/session-end.sh`, `scripts/teardown.sh` |
| IaC EKS & Cloud resources | Modular Terraform (4 modules), EKS 1.35 + ECR + DynamoDB | `terraform/shopops/{persistent,cluster}/` |
| Microservices & Kubernetes | 5 Helm services, probes, bounded DBs, ELB, rolling update/rollback | `deploy/values/*.yaml`, `scripts/deploy-retail.sh`, `docs/evidence-checklist.md` |
| CI/CD & DevSecOps | Jenkins on EC2, Trivy HIGH/CRITICAL gate, ECR push, scoped RBAC Helm deploy | `Jenkinsfile`, `.trivyignore`, `deploy/jenkins/jenkins-rbac.yaml`, `terraform/shopops/jenkins/` |
| Monitoring & alerting | `kube-prometheus-stack` `94.5.0`, `gp3` PVCs, `CrashLoopBackOff` rule | `deploy/monitoring/`, `scripts/install-monitoring.sh` |
| Event-driven serverless | CloudWatch → SNS → Python Lambda → DynamoDB + S3 | `terraform/shopops/serverless/`, `lambda/incident_handler/`, `scripts/test-incident-chain.sh` |
| Autoscaling & stress | `metrics-server`, `ui` HPA `2–5`, load & CPU alarm tests | `src/ui/chart/templates/hpa.yaml`, `deploy/loadtest/`, `scripts/{hpa-test,node-cpu-alarm-test}.sh` |

---

## 6. Deviations from Project Brief and Why
| Brief Item | Actual Implementation | Reason |
|---|---|---|
| EKS Kubernetes `1.30` | `1.35` (Standard Support) | `1.30` retired; `1.32–1.34` cost `$0.60/hr` (Extended Support) vs `$0.10/hr` for `1.35`. |
| Unified manifest | Per-service Helm charts (`src/*/chart` + `deploy/values/*.yaml`) | Upstream `src/app` uses Helm/Helmfile; per-service charts give granular `helm upgrade`/`rollback` without `helmfile` dependency. |
| Upstream `terraform/lib/vpc` | Dedicated VPC/subnets in `terraform/shopops/cluster` | Upstream VPC creates NAT Gateways (~`$0.045/hr` each + data fees); Learner Lab allows public subnets only with no NAT. |
| Custom IAM / IRSA roles | `LabRole` + IMDSv2 (`hop_limit=2`) + EKS Access Entry for `voclabs` | Learner Lab blocks `iam:CreateRole`, `iam:CreateUser`, and `iam:GetPolicy`. |
| Terraform `archive` provider & S3 bucket resource | `scripts/build-lambda.sh` + `scripts/bootstrap-state.sh` (`aws s3api`) | Proxy blocks uncached Terraform providers; Learner Lab SCP `p-nxilesyt` denies `s3:GetBucketObjectLockConfiguration`. |
| Jenkins using `LabRole` EKS access entry | Scoped `ServiceAccount/jenkins-deployer` kubeconfig | `LabRole` is the node role and gets an auto-created `EC2_LINUX` entry; adding a `STANDARD` entry conflicts with node join. |
| Standalone `metrics-server` manifest | EKS managed add-on `metrics-server` (`v0.9.1-eksbuild.2`) | Supported natively for `1.35` with zero IAM role needed. |
