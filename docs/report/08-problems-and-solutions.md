# 08 — Problems & Solutions Catalogue

Complete catalogue of every operational, platform, networking, security, and tooling issue encountered in ShopOps.

---

### 1. AWS CLI Hanging Without Timeouts (`sts get-caller-identity`)
- **Symptom:** User's initial `aws sts get-caller-identity` hung indefinitely.
- **Cause:** Default AWS CLI timeouts are long when network/IMDS or credentials stall.
- **Fix:** Standardized `--cli-connect-timeout 10 --cli-read-timeout 15 --no-cli-pager` in all AWS CLI calls and scripts.
- **Lesson:** Always set explicit connect/read timeouts in lab automation.

### 2. EKS Extended Support Cost Trap (`1.30` / `1.33` vs `1.35`)
- **Symptom:** Project brief cited Kubernetes `1.30`, and upstream Terraform referenced `1.33`.
- **Exact Check (`aws eks describe-cluster-versions`):** `1.32–1.34` were in `EXTENDED_SUPPORT` (`$0.60/hr`); `1.35–1.37` were in `STANDARD_SUPPORT` (`$0.10/hr`).
- **Fix (commit `a9a6623`):** Pinned `kubernetes_version = "1.35"` (`STANDARD_SUPPORT` until `2027-03-27`).
- **Lesson:** Query `describe-cluster-versions` before deploying EKS to avoid a `6×` control-plane fee.

### 3. Proxy TLS Inspection Breaking Terraform & `kubectl` (`antigravity CA`)
- **Symptom:** `terraform init` failed against `registry.terraform.io`; `kubectl` failed against EKS API from the agent shell.
- **Exact Error:** `Get "https://registry.terraform.io/.well-known/terraform.json": tls: failed to verify certificate: x509: “registry.terraform.io” certificate is not trusted` (`openssl` showed `issuer=CN=antigravity CA`).
- **Cause:** macOS Go binaries (`terraform`, `kubectl`, `helm`) check Apple System Keychain rather than `SSL_CERT_FILE`.
- **Fix:** Cached & SHA256-verified `hashicorp/aws v5.100.0` (`darwin_amd64`) into `~/.terraform.d/plugins/` and used `-plugin-dir="$HOME/.terraform.d/plugins"`. Live `kubectl`/`helm` ran directly from the user's macOS terminal.
- **Lesson:** Maintain a local Terraform plugin mirror when working behind TLS-inspecting proxies.

### 4. `data.aws_iam_session_context` `AccessDenied` (`Pvoclabs2`)
- **Symptom:** Initial `terraform plan` on `cluster` failed while reading `data.aws_iam_session_context.current`.
- **Cause:** That data source calls `iam:GetRole` on `voclabs`, which Learner Lab policy `Pvoclabs2` explicitly denies.
- **Fix (commit `a9a6623`):** Parsed `data.aws_caller_identity.current.arn` in pure HCL (`split("/", ...)[1]`) to construct `arn:aws:iam::<ACCOUNT_ID>:role/voclabs`.
- **Lesson:** Prefer pure HCL string parsing over IAM read calls in restricted sandboxes.

### 5. `LabRole` EKS Access Entry Conflict with Managed Node Group
- **Symptom:** Planned `aws_eks_access_entry` (`STANDARD`) for `LabRole` risked blocking managed node registration.
- **Cause:** EKS automatically creates an `EC2_LINUX` Access Entry for the node role (`LabRole`); AWS permits only one Access Entry per principal ARN per cluster.
- **Fix (commits `2bafe24`, `26a738f`):** Removed `LabRole` Access Entry from `cluster/main.tf` and authenticated Jenkins using a scoped Kubernetes `ServiceAccount` (`jenkins-deployer`).
- **Lesson:** Never add a `STANDARD` EKS Access Entry for an IAM role already used by an EKS Node Group.

### 6. Jenkins Built-In Node Marked Offline on First Start (`/tmp` `tmpfs`)
- **Symptom:** Right after Jenkins unlocked, Jenkins marked Built-In Node offline under the `Free Temp Space` monitor.
- **Cause:** Amazon Linux 2023 on `t3.small` (2 GiB RAM) mounts `/tmp` as a ~950 MiB `tmpfs`, smaller than Jenkins' default >1 GiB free-temp threshold.
- **Fix:** In Jenkins UI (`Configure Monitors → Free Temp Space`), lowered threshold to `100MiB` and clicked **Bring this node back online** (documented in `docs/jenkins-setup.md` §7).
- **Lesson:** Check both EBS root size (`30 GiB`) and `/tmp` `tmpfs` sizing on small EC2 instances.

### 7. Jenkins Build #1 Trivy Failure (`no space left on device`)
- **Symptom:** Docker build succeeded, then Trivy failed during Java DB initialization (before reaching the `CRITICAL` gate).
- **Exact Error:** `Unable to initialize the Java DB ... write /tmp/trivy-.../javadb.tar.gz: no space left on device`
- **Cause:** Trivy extracted the vulnerability + Java DB (~962 MiB+) into `/tmp` `tmpfs` (~950 MiB).
- **Fix (commit `7b760af`):** Added stage-level `environment { TMPDIR = '/var/lib/jenkins/tmp'; TRIVY_CACHE_DIR = '/var/lib/jenkins/trivy-cache' }` to `Trivy Scan` on the 30 GiB root disk, cleaning `/var/lib/jenkins/tmp/*` in `post { always }`.
- **Lesson:** Always point Trivy's temp and cache dirs to persistent EBS storage rather than `tmpfs`.

### 8. Jenkins Build #3 `CRITICAL` Gate Blocked `spring-webflux` CVEs
- **Symptom:** `CRITICAL` gate failed on 2 fixable CVEs in `org.springframework:spring-webflux` `6.2.19`: `CVE-2026-47890` and `CVE-2026-47892` (fixed only in Spring Framework `7.0.9`).
- **Cause:** Transitive dependency via `spring-boot-starter-webflux` and `spring-cloud-gateway-webflux 4.2.1`.
- **Fix (commit `af29d31`):** Confirmed no `RouterFunction` endpoints exist in `src/ui` and `/chat` SSE is disabled (`app.chat.enabled: false`); created `.trivyignore` with review-by condition and `--ignorefile .trivyignore` (with caveat that gateway internals were not audited).
- **Lesson:** Document CVE risk acceptances explicitly with runtime context and expiration/review criteria rather than disabling security gates.

### 9. Jenkins Build #4 Timeout Reaching EKS Private Endpoint (`10.0.1.10:443`)
- **Symptom:** Trivy & ECR push (`retail-ui:4`) passed, `Deploy to EKS` failed.
- **Exact Error:** `Kubernetes cluster unreachable ... dial tcp 10.0.1.10:443: i/o timeout`
- **Cause:** `shopops-eks` has `endpointPrivateAccess = true`, so VPC-internal DNS resolves the API server to private IP `10.0.1.10:443`, and cluster SG `sg-0b63c9ba8b991107a` blocked Jenkins SG `sg-0a6204d279b128c6a`.
- **Fix (commit `0946023`):** Added `aws_vpc_security_group_ingress_rule.eks_from_jenkins_443` in `terraform/shopops/jenkins/main.tf`. Build #5 succeeded.
- **Lesson:** Whenever `endpointPrivateAccess` is enabled on EKS, explicitly allow TCP `443` from in-VPC CI/CD runners into the EKS cluster SG.

### 10. Throttled Mobile Hotspot Timeouts (`iam`/`sts`)
- **Symptom (2026-12-04):** `session-start.sh` failed with `aws: [ERROR]: Read timeout on endpoint URL: "https://sts.us-east-1.amazonaws.com/"` and `iam.amazonaws.com` timed out.
- **Cause:** Throttled/congested mobile hotspot connection.
- **Fix:** Switched to 5G connection; all subsequent AWS CLI and Terraform calls succeeded.

### 11. Helm Repo Entry With Deleted Temporary Proxy CA File
- **Symptom (2026-12-04):** `helm pull` failed after `helm repo add --ca-file "$SSL_CERT_FILE"`.
- **Exact Error:** `Error: can't create TLS config for client: can't read CA file: "/var/folders/.../proxy_cert_3225959471.pem": open ...: no such file or directory`
- **Cause:** `helm repo add` saved the ephemeral per-shell `$SSL_CERT_FILE` path into `repositories.yaml`, which disappeared in the next shell.
- **Fix:** Removed `prometheus-community` (`helm repo remove`) and ran `helm repo add ... --ca-file "$SSL_CERT_FILE" && helm pull ... --ca-file "$SSL_CERT_FILE"` in the same shell.

### 12. Grafana `OOMKilled` (`Exit Code 137`) & Liveness Timeouts
- **Symptom (2026-12-04):** `kubectl port-forward ... 3000:80` failed with `dial tcp4 127.0.0.1:3000: connect: connection refused`; pod stuck at `2/3 CrashLoopBackOff`.
- **Exact Output (`kubectl describe pod`):** `Last State: Terminated / Reason: OOMKilled / Exit Code: 137`, `Liveness probe failed ... context deadline exceeded`.
- **Cause:** Grafana `13.3.2` + `k8s-sidecar` loading 35 dashboards + Bleve search indexing exceeded `256Mi` RAM (`GOMEMLIMIT: 230MiB`) and `200m` CPU.
- **Fix (commit `bcf1436`):** Raised Grafana `resources` in `deploy/monitoring/values.yaml` to `100m`/`256Mi` requests and `500m`/`512Mi` limits.

### 13. Learner Lab SCP Denied `s3:GetBucketObjectLockConfiguration`
- **Symptom (2026-12-05):** `terraform apply` on `serverless` created the S3 bucket then errored before saving it to state.
- **Exact Error:** `Error: reading S3 Bucket (shopops-incidents-<ACCOUNT_ID>-us-east-1) object lock configuration ... AccessDenied: ... is not authorized to perform: s3:GetBucketObjectLockConfiguration ... with an explicit deny in a service control policy: arn:aws:organizations::947617034317:policy/o-7exbk6ippi/service_control_policy/p-nxilesyt`
- **Cause:** `hashicorp/aws v5.100.0` `aws_s3_bucket` calls `GetObjectLockConfiguration` during create/read, which SCP `p-nxilesyt` explicitly denies.
- **Fix (commit `15897cc`):** Removed `aws_s3_bucket*` from Terraform (`terraform state rm aws_s3_bucket.incidents`) and extended `scripts/bootstrap-state.sh` (`aws s3api`) to manage the bucket outside Terraform.
