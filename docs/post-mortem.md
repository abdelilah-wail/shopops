# ShopOps — Blameless Post-Mortem (Steps 1–7)

## 1. Summary
Across Steps 1–7 (2–5 Dec 2026) of deploying `retail-store-sample-app` on Amazon EKS inside AWS Academy Learner Lab, operational incidents and platform constraints were resolved:
1. **EKS Extended Support Cost Trap** (`1.30` retired; `1.32–1.34` billed at `$0.60/hr` vs `1.35` at `$0.10/hr`)
2. **(a) Jenkins Built-In Node Offline at First Start** (`Free Temp Space` monitor tripped on ~950 MiB `/tmp` `tmpfs`)
3. **(b) Jenkins Build #1 Trivy Failure** (Trivy Java DB extraction filled `/tmp` `tmpfs`)
4. **Jenkins → EKS Private Endpoint Timeout** (Build #4 timed out on `10.0.1.10:443`)
5. **Throttled Mobile Hotspot Timeouts** (`aws sts`/`iam` CLI calls timed out on 4 Dec 2026)
6. **Helm Repo Stale Proxy CA Path** (`caFile` pointed to a deleted temporary proxy certificate file)
7. **Grafana `OOMKilled` (Exit Code 137)** (Monitoring Step 5 failed `port-forward` and liveness probes)
8. **Learner Lab SCP Denial on `s3:GetBucketObjectLockConfiguration`** (Serverless Step 6 `terraform apply` failed)

No data was lost. Spend remained about `$1` as shown by the Learner Lab bar (which lags); final budget bar: **NOT VERIFIED**.

---

## 2. Timeline (Dates & Verified Git Commit Times)
- **2026-12-02 (commit `a9a6623`, 16:54 CET):** Pre-apply `describe-cluster-versions` showed Kubernetes `1.32–1.34` in `EXTENDED_SUPPORT` (`$0.60/hr`) and `1.35–1.37` in `STANDARD_SUPPORT` (`$0.10/hr`). Selected `1.35`.
- **2026-12-03 (after commit `26a738f`, 10:08 CET):** On Jenkins first start, the Built-In Node went offline because `/tmp` on `t3.small` (AL2023) is a ~950 MiB `tmpfs`, below Jenkins' default 1 GiB free-temp threshold. Fixed in the Jenkins UI (`Configure Monitors` → `Free Temp Space` set to `100MiB`, then brought node online; documented in `docs/jenkins-setup.md`).
- **2026-12-03 (commit `7b760af`, 10:58 CET):** Jenkins Build #1 failed in `Trivy Scan` (`Unable to initialize the Java DB ... write /tmp/trivy-.../javadb.tar.gz: no space left on device`) during the first `trivy image` (`HIGH`) command, before reaching the `CRITICAL` gate. Fixed by moving `TMPDIR` and `TRIVY_CACHE_DIR` to `/var/lib/jenkins/{tmp,trivy-cache}` in a stage-level `environment` block.
- **2026-12-03 (commit `af29d31`, 11:13 CET):** Jenkins Build #3 reached the `CRITICAL` gate and correctly blocked `org.springframework:spring-webflux` `6.2.19` (`CVE-2026-47890`, `CVE-2026-47892`, fixed only in Spring 7.0.9). Documented acceptance in `.trivyignore` with `--ignorefile .trivyignore`.
- **2026-12-03 (commit `0946023`, 11:23 CET):** Jenkins Build #4 failed in `Deploy to EKS` (`dial tcp 10.0.1.10:443: i/o timeout`). Fixed by adding `aws_vpc_security_group_ingress_rule.eks_from_jenkins_443` in `terraform/shopops/jenkins/main.tf`. Build #5 succeeded end-to-end (`Finished: SUCCESS`, tag `5`, Helm rev `4`). GitHub webhook delivery showed a green tick; Build #6 auto-started and was **reported by the student** as succeeded (console **NOT VERIFIED**). Build #2: **NOT VERIFIED**.
- **2026-12-04 (before commit `807c0c8`, 21:53 CET):**
  - Network calls to `iam.amazonaws.com` and `sts.us-east-1.amazonaws.com` timed out (`Read timeout on endpoint URL`) on a throttled mobile hotspot; resolved by switching to 5G.
  - `helm pull` failed because the saved `prometheus-community` Helm repo entry stored an expired ephemeral `--ca-file` path (`/var/folders/.../proxy_cert_*.pem`); resolved by removing and re-adding the repo with the active proxy CA bundle.
- **2026-12-04 (commit `bcf1436`, 23:47 CET):** `kubectl port-forward` to `monitoring-grafana` failed (`connection refused`); `kubectl describe pod` showed `OOMKilled` (`Exit Code 137`) at `256Mi` memory limit and liveness timeouts at `200m` CPU limit. Fixed by raising limits to `500m` CPU / `512Mi` memory (`bcf1436`); student ran the upgrade and **reported by the student** that it worked (output **NOT VERIFIED**). Two `gp3` volumes (`5 GiB`, `2 GiB`) were `in-use`, and `chaos-test` reached `CrashLoopBackOff`; whether `ChaosTestPodCrashLoopBackOff` reached `Firing` is **NOT VERIFIED**.
- **2026-12-05 (commits `cc84ef9` 08:47 CET → `15897cc` 08:56 CET):** `terraform apply` on `terraform/shopops/serverless` failed on `aws_s3_bucket.incidents` (`AccessDenied` on `s3:GetBucketObjectLockConfiguration` via SCP `p-nxilesyt`). Fixed by managing `shopops-incidents-<ACCOUNT_ID>-us-east-1` via AWS CLI in `scripts/bootstrap-state.sh`.

---

## 3. Root Causes
1. **EKS Extended Support:** Project brief referenced `1.30`; AWS moved `1.32–1.34` into Extended Support (`6×` control-plane cost).
2. **Jenkins Built-In Node Offline:** Default `Free Temp Space` monitor threshold (>1 GiB) exceeded `/tmp` `tmpfs` (~950 MiB on 2 GiB `t3.small`).
3. **Jenkins Build #1 Trivy Failure:** `trivy image` extracted the ~950+ MiB Java DB inside `/tmp` `tmpfs` by default instead of the 30 GiB EBS root volume.
4. **EKS Private Endpoint Timeout:** `shopops-eks` has `endpointPrivateAccess = true`, so VPC-internal DNS resolves the API server to `10.0.1.10:443`, which the cluster SG blocked from Jenkins SG.
5. **Hotspot Timeouts:** Throttled mobile uplink dropped/timed out TLS requests to `sts`/`iam`.
6. **Helm Repo Stale CA File:** `helm repo add --ca-file "$SSL_CERT_FILE"` persisted a per-invocation temp CA path into `repositories.yaml`.
7. **Grafana `OOMKilled`:** Grafana `13.3.2` + `k8s-sidecar` loading 35 built-in dashboards + Bleve unified-storage indexing exceeded `256Mi` RAM (`GOMEMLIMIT: 230MiB`) and throttled at `200m` CPU.
8. **S3 Object Lock SCP:** Learner Lab SCP `p-nxilesyt` explicitly denies `s3:GetBucketObjectLockConfiguration`, which `hashicorp/aws v5.100.0` calls automatically on `aws_s3_bucket` create/refresh.

---

## 4. What Went Well
- Pre-apply FinOps checks (`describe-cluster-versions`, `simulate-principal-policy`) prevented the `$0.60/hr` Extended Support trap and caught IAM/EKS `LabRole` conflicts early.
- **Build #3 Trivy `CRITICAL` gate:** Worked as designed (existed from `26a738f`), blocking `spring-webflux` `CVE-2026-47890` and `CVE-2026-47892`, leading to documented risk acceptance in `.trivyignore` (`af29d31`, caveat: `spring-cloud-gateway-webflux` internals not audited).
- Scoped Kubernetes RBAC (`jenkins-deployer`) + IMDSv2 hop-limit `2` avoided custom IAM roles.
- Clean teardown ordering kept total reported spend around `$1` of `$50` (final budget **NOT VERIFIED**).

## 5. What Went Wrong
- Initial `/tmp` `tmpfs` size on AL2023 `t3.small` was overlooked for both Jenkins' node monitor and Trivy's Java DB extraction.
- Initial Grafana resource limits (`200m` / `256Mi`) were undersized for Grafana 13.3.2 sidecar indexing.
- `aws_s3_bucket` in Terraform was not tested against Learner Lab's SCP before `apply` (unlike the state bucket, which used AWS CLI from Day 1).

---

## 6. Action Items
- [x] Pin EKS `1.35` (Standard Support) in `terraform/shopops/cluster/variables.tf`.
- [x] Document the `100MiB` Jenkins `Free Temp Space` monitor fix in `docs/jenkins-setup.md` and keep `TMPDIR`/`TRIVY_CACHE_DIR` under `/var/lib/jenkins/` in `Jenkinsfile`.
- [x] Keep `eks_from_jenkins_443` in `terraform/shopops/jenkins/main.tf` (destroyed before cluster).
- [x] Keep Grafana limits at `500m` CPU / `512Mi` memory in `deploy/monitoring/values.yaml`.
- [x] Manage all persistent S3 buckets via AWS CLI in `scripts/bootstrap-state.sh` (`docs/learner-lab-notes.md` §12).
