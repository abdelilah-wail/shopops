# 04 — Step 4: Jenkins CI/CD, Trivy DevSecOps & Scoped EKS RBAC

## Objective
Provision an ephemeral Jenkins EC2 controller (`t3.small` in the cluster VPC's public subnet with `LabInstanceProfile` and AWS SSM Session Manager), build a `Jenkinsfile` pipeline for `retail-ui` (`Checkout → Build Image → Trivy Scan → Push to ECR → Deploy to EKS → Rollout Status`), and authenticate Jenkins to EKS via a namespace-scoped Kubernetes `ServiceAccount` (`jenkins-deployer`).

## Why It Matters
CI/CD automates image building, vulnerability gating (`Trivy`), registry publishing (`ECR`), and Kubernetes rollout (`Helm`). Because `LabRole` cannot be given a `STANDARD` EKS Access Entry without breaking node registration, a scoped Kubernetes `Role` enforces least-privilege deployment into namespace `retail` only.

## AWS / Kubernetes / DevOps Concepts Used
- **EC2 Instance Profile (`LabInstanceProfile`):** Grants Jenkins EC2 temporary ECR push/pull and SSM Session Manager permissions with zero static AWS keys.
- **AWS SSM Session Manager:** Browser/CLI shell access into EC2 without opening SSH port 22 or storing SSH private keys.
- **Trivy Two-Tier Scanning:** Non-blocking `HIGH` informational report (`--exit-code 0`) + blocking `CRITICAL` fixable gate (`--ignore-unfixed --ignorefile .trivyignore --exit-code 1`).
- **Scoped Kubernetes RBAC:** `ServiceAccount` + `Role` + `RoleBinding` limited to namespace `retail`, exported to a standalone kubeconfig (`~/.kube/shopops-jenkins-kubeconfig`) uploaded to Jenkins as a `Secret file` credential.

## Design Decisions and Alternatives Considered
- **Separate Terraform root module (`terraform/shopops/jenkins`) reading `cluster` remote state:** Ensures `scripts/teardown.sh` destroys `jenkins` **before** `cluster` cleanly, removing cross-SG rules first.
- **SSM Session Manager vs SSH keypair:** Avoids SSH port 22 exposure and key management in Git.
- **Dynamic SG helper (`scripts/prepare-jenkins-tfvars.sh`) + no Elastic IP:** Pulls current caller `/32` IP + GitHub `hooks` CIDRs from `https://api.github.com/meta` into gitignored `terraform.tfvars` each session.
- **2 GiB `/swapfile` in EC2 `user-data`:** Prevents OOM during Maven/Java container builds on `t3.small` (2 GiB RAM).

## Files in the Repo
- `terraform/shopops/jenkins/{backend,versions,variables,main,outputs}.tf`
- `Jenkinsfile`, `.trivyignore`
- `deploy/jenkins/jenkins-rbac.yaml`
- `scripts/{prepare-jenkins-tfvars.sh,setup-jenkins-access.sh,teardown.sh}`
- `docs/jenkins-setup.md`

## Commands Executed
- `./scripts/prepare-jenkins-tfvars.sh` (detected caller `/32` IP + 7 GitHub webhook CIDRs)
- `terraform -chdir="terraform/shopops/jenkins" apply` (initial EC2 + later `eks_from_jenkins_443` rule)
- `aws ec2 describe-instance-status` & `aws ssm describe-instance-information`
- `aws iam simulate-principal-policy` on `LabRole` for `ecr:BatchGetImage`, `ecr:GetDownloadUrlForLayer`, `ecr:GetAuthorizationToken` -> all `allowed`
- User terminal: `./scripts/setup-jenkins-access.sh`, Jenkins builds #1–#5 (`[REPORTED]`), GitHub webhook setup

## Results Observed
- **2026-12-03 (commit `26a738f`, 10:08 CET):** Applied Jenkins module (`i-0b629585d29742bd3`, SSM `Online` Agent `3.3.5828.0`, both EC2 status checks `ok`).
- **Build #1 → commit `7b760af` (10:58 CET):** Failed on Trivy Java DB `/tmp` `tmpfs` (`950 MiB`); fixed with `TMPDIR` & `TRIVY_CACHE_DIR` under `/var/lib/jenkins/`.
- **Build #2:** Not established (**NOT VERIFIED**).
- **Build #3 → commit `af29d31` (11:13 CET):** Console showed Trivy `CRITICAL` gate blocking `org.springframework:spring-webflux` `6.2.19` (`CVE-2026-47890`, `CVE-2026-47892`, fixed only in Spring 7.0.9). Accepted via `.trivyignore` (`--ignorefile .trivyignore`).
- **Build #4 → commit `0946023` (11:23 CET):** `retail-ui:4` pushed to ECR; console showed `Deploy to EKS` timeout (`dial tcp 10.0.1.10:443: i/o timeout`) because EKS private endpoint (`endpointPrivateAccess=true`) blocked Jenkins SG. Added `aws_vpc_security_group_ingress_rule.eks_from_jenkins_443` (`sgr-0eeb6d9b6f599b78f`).
- **Build #5:** Succeeded end-to-end (`Finished: SUCCESS`, image tag `5`, Helm revision `4`, rollout finished in ~7 seconds).
- **2026-12-03 (commit `8f510ca`, 11:35 CET):** GitHub webhook delivery showed a green tick; Build #6 started automatically after push and, as **reported by the student**, succeeded (console not pasted — **NOT VERIFIED**).

## Verification Evidence
- AWS CLI outputs (`i-0b629585d29742bd3` SSM `Online`, `sg-0b63c9ba8b991107a` TCP `443` ingress rule, `ecr:*` policy simulation).
- `Jenkinsfile` & `.trivyignore` in Git.
- Jenkins consoles for Builds #3, #4, #5 (`Finished: SUCCESS`, tag `5`, Helm rev `4`) and GitHub webhook green tick (screenshots kept outside repo per `docs/evidence/README.md`).
- **NOT VERIFIED:** Build #2 details and Build #6 console output (Build #6 success reported by the student).

## Problems Met and How They Were Solved
1. **Jenkins Built-In Node offline on first start:** Lowered `Free Temp Space` monitor to `100MiB` in Jenkins UI (`docs/jenkins-setup.md` §7).
2. **Trivy Java DB `no space left on device` on `/tmp`:** Moved `TMPDIR` & `TRIVY_CACHE_DIR` to `/var/lib/jenkins/` (`7b760af`).
3. **`spring-webflux` CRITICAL CVEs:** Verified `RouterFunction` unused and `/chat` SSE disabled; documented risk acceptance in `.trivyignore` (`af29d31`).
4. **EKS private IP `10.0.1.10:443` timeout:** Added `eks_from_jenkins_443` SG rule (`0946023`).

## Cost and FinOps Notes
- `t3.small` (~`$0.0208/hr`) + `30 GiB gp3` (~`$0.0033/hr`) + ephemeral public IPv4 (`$0.005/hr`) ≈ **`~$0.029–$0.03/hr`**.
- Rebuilt only when CI/CD is demonstrated; destroyed first by `scripts/teardown.sh`.

## What I Must Be Able to Explain to the Professor
1. Why `LabRole` could not be used for Jenkins `kubectl` authentication and how `ServiceAccount/jenkins-deployer` solves it.
2. Why `10.0.1.10:443` timed out even though `endpointPublicAccess` was `true` (VPC-internal DNS resolves EKS API to private ENIs).
3. Why `/tmp` filled on AL2023 (`tmpfs` = 50% of 2 GiB RAM) and why `--ignorefile .trivyignore` requires explicit justification.

## Limits and Honest Weak Points of This Step
- Jenkins runs plain HTTP `:8080` (no HTTPS/ACM, mitigated by `<ADMIN_IP>/32` + GitHub CIDR SG rules).
- Ephemeral public IP & Jenkins config must be reconfigured after every `teardown.sh` rebuild (8-step checklist in `docs/jenkins-setup.md`).
- `spring-cloud-gateway-webflux` internals were not audited for `CVE-2026-47890` / `CVE-2026-47892`.
