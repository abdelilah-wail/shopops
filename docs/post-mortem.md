# ShopOps — Blameless Post-Mortem (Steps 1–6)

## 1. Summary
Across Steps 1–6 (2–5 Dec 2026) of deploying `retail-store-sample-app` on Amazon EKS inside AWS Academy Learner Lab, five operational incidents or platform traps were encountered and resolved:
1. **EKS Extended Support Cost Trap** (prevented before apply; `1.30` retired, `1.32–1.34` at `$0.60/hr` vs `1.35` at `$0.10/hr`)
2. **Jenkins `/tmp` `tmpfs` & Trivy Java DB Exhaustion** (Jenkins Build #1 failed, node marked offline)
3. **Jenkins → EKS Private Endpoint Timeout** (Jenkins Build #4 failed on `10.0.1.10:443`)
4. **Grafana `OOMKilled` (Exit Code 137)** (Monitoring Step 5)
5. **Learner Lab SCP Denial on `s3:GetBucketObjectLockConfiguration`** (Serverless Step 6)

No data was lost and all issues were resolved within the `$50` Learner Lab budget (`~$1` spent by 5 Dec 2026).

---

## 2. Timeline (CET)
- **2026-12-02 16:21:** `aws eks describe-cluster-versions` revealed Kubernetes `1.32–1.34` in `EXTENDED_SUPPORT` (`$0.60/hr` control plane) and `1.35–1.37` in `STANDARD_SUPPORT` (`$0.10/hr`). Selected `1.35` (`a9a6623`).
- **2026-12-03 10:55:** Jenkins Build #1 failed in `Trivy Scan` (`write /tmp/trivy-.../javadb.tar.gz: no space left on device`), and Jenkins Built-In Node went offline under the default `Free Temp Space` monitor (`950 MiB` `tmpfs` on `t3.small`). Fixed via `TMPDIR` & `TRIVY_CACHE_DIR` under `/var/lib/jenkins/` (`7b760af`) and `100MiB` monitor threshold in Jenkins UI.
- **2026-12-03 11:16:** Jenkins Build #4 failed in `Deploy to EKS` (`dial tcp 10.0.1.10:443: i/o timeout`). Fixed by adding TCP `443` ingress from Jenkins SG to EKS cluster SG (`0946023`). Build #5 succeeded end-to-end.
- **2026-12-04 23:33:** `kubectl port-forward` to `monitoring-grafana` failed (`connection refused`); `kubectl describe pod` showed `OOMKilled` (`Exit Code 137`) at `256Mi` memory limit and liveness timeouts at `200m` CPU limit. Fixed by raising limits to `500m` CPU / `512Mi` memory (`bcf1436`). *(Exact post-fix screenshot/confirmation in UI was not pasted in chat, though user confirmed running the fix.)*
- **2026-12-05 08:48:** `terraform apply` on `terraform/shopops/serverless` failed on `aws_s3_bucket.incidents` (`AccessDenied` on `s3:GetBucketObjectLockConfiguration` via SCP `p-nxilesyt`). Fixed by managing the bucket via AWS CLI in `scripts/bootstrap-state.sh` (`15897cc`).

---

## 3. Root Causes
1. **EKS Extended Support:** Project brief referenced `1.30`; AWS moved `1.32–1.34` into Extended Support (`6×` control-plane cost).
2. **Jenkins `/tmp` & Trivy:** Amazon Linux 2023 on `t3.small` (2 GiB RAM) mounts `/tmp` as a ~950 MiB `tmpfs`, smaller than Trivy's Java DB extraction and Jenkins' default 1 GiB free-temp threshold.
3. **EKS Private Endpoint Timeout:** `shopops-eks` has `endpointPrivateAccess = true`, so VPC-internal DNS resolves the API server to `10.0.1.10:443`, which the cluster SG blocked from the Jenkins SG.
4. **Grafana `OOMKilled`:** Grafana `13.3.2` + `k8s-sidecar` loading 35 built-in dashboards + Bleve unified-storage indexing exceeded `256Mi` RAM (`GOMEMLIMIT: 230MiB`) and throttled at `200m` CPU.
5. **S3 Object Lock SCP:** Learner Lab SCP `p-nxilesyt` explicitly denies `s3:GetBucketObjectLockConfiguration`, which `hashicorp/aws v5.100.0` calls automatically on `aws_s3_bucket` create/refresh.

---

## 4. What Went Well
- Pre-apply FinOps checks (`describe-cluster-versions`, `simulate-principal-policy`) prevented the `$0.60/hr` Extended Support trap and caught IAM/EKS `LabRole` conflicts early.
- Scoped Kubernetes RBAC (`jenkins-deployer`) + IMDSv2 hop-limit `2` avoided needing any custom IAM roles.
- Clean teardown ordering (`jenkins` → `cluster`) kept total spend around `$1` of `$50`.

## 5. What Went Wrong
- Initial `Jenkinsfile` omitted the `CRITICAL` Trivy gate (`--exit-code 0` on `HIGH` only) until caught during Build #1 review (`7b760af`).
- Initial Grafana resource limits (`200m` / `256Mi`) were undersized for Grafana 13.3.2 sidecar indexing.
- `aws_s3_bucket` in Terraform was not tested against Learner Lab's SCP before `apply` (unlike the state bucket, which had been created via AWS CLI from the start).

---

## 6. Action Items
- [x] Pin EKS `1.35` (Standard Support) in `terraform/shopops/cluster/variables.tf`.
- [x] Use `/var/lib/jenkins/{tmp,trivy-cache}` in `Jenkinsfile` and document the `100MiB` Jenkins node monitor fix in `docs/jenkins-setup.md`.
- [x] Keep `eks_from_jenkins_443` in `terraform/shopops/jenkins/main.tf` so teardown removes it before cluster SG deletion.
- [x] Keep Grafana limits at `500m` CPU / `512Mi` memory in `deploy/monitoring/values.yaml`.
- [x] Manage all persistent S3 buckets via AWS CLI in `scripts/bootstrap-state.sh` and document the SCP workaround in `docs/learner-lab-notes.md`.
