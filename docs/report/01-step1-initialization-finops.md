# 01 — Step 1: Initialization & FinOps Foundation

## Objective
Initialize the `shopops` Git fork locally, map the 5 upstream microservices and Kubernetes manifest options, harden `.gitignore`, verify AWS Learner Lab identity and `LabRole`, check AWS Budgets permissions, and create FinOps session guard scripts plus S3/DynamoDB Terraform remote state outside Terraform.

## Why It Matters
AWS Academy Learner Lab accounts enforce a strict `$50` total cap and ~4-hour expiring credentials. If EKS, Load Balancers, or EBS volumes are left running after a lab session stops EC2 nodes, they silently drain the budget. Bootstrapping remote state outside Terraform ensures `terraform destroy` can clean up infrastructure without deleting state history.

## AWS / Kubernetes / DevOps Concepts Used
- **AWS STS (`GetCallerIdentity`):** Verifies active temporary session credentials (`voclabs` assumed role) and account `<ACCOUNT_ID>`.
- **IAM Role Simulation (`SimulatePrincipalPolicy`):** Read-only check of allowed/denied IAM actions without creating resources.
- **Terraform Remote State (`S3` + `DynamoDB`):** Stores `.tfstate` encrypted in S3 (`AES256`, versioned, public-blocked) with state locking via a DynamoDB hash key (`LockID`).

## Design Decisions and Alternatives Considered
- **Per-service Helm charts vs unified YAML / `helmfile`:** Chose `src/{ui,catalog,cart,orders,checkout}/chart` directly instead of upstream `helmfile` (`src/app/helmfile.yaml`), avoiding an extra CLI dependency while preserving per-service upgrades.
- **Separate AWS CLI bootstrap (`scripts/bootstrap-state.sh`) vs Terraform-managed state bucket:** Chose AWS CLI so `terraform destroy` can never accidentally wipe `.tfstate` (and later avoided the SCP `s3:GetBucketObjectLockConfiguration` restriction).
- **Automated `session-start.sh` & `session-end.sh` vs AWS Budgets:** Chose explicit read-only resource inventory scripts + Learner Lab UI checks because AWS Budgets alarms were unusable in Learner Lab.

## Files in the Repo
- `.gitignore` (hardened for `*.tfstate*`, `.terraform/`, `*.tfvars`, credentials, `*kubeconfig*`, `.env*`)
- `Jenkinsfile` (initial placeholder)
- `terraform/shopops/backend.tf` (initial backend check, later moved into module directories)
- `scripts/session-start.sh`
- `scripts/session-end.sh`
- `scripts/bootstrap-state.sh`

## Commands Executed
- `for cmd in aws terraform kubectl helm docker trivy git jq python3; do ...`: Verify installed tool versions.
- `git clone https://github.com/abdelilah-wail/shopops.git .`: Clone student's fork directly into workspace root.
- `aws iam get-role --role-name LabRole --cli-connect-timeout 10 --cli-read-timeout 15 --query 'Role.Arn' --output text`: Confirm `LabRole` ARN.
- `aws budgets describe-budgets ...` & `aws iam simulate-principal-policy ...`: Check Budgets API and EC2 instance type permissions.
- `aws eks describe-cluster-versions --region us-east-1 ...`: Inspect supported EKS Kubernetes versions and support end dates.
- `./scripts/session-start.sh`, `./scripts/bootstrap-state.sh`, `./scripts/session-end.sh`: Run FinOps checks and create remote state.
- `git commit -m "chore: session scripts, jenkinsfile placeholder, gitignore hardening"`: Commit Step 1 baseline.

## Results Observed
- **2026-12-02 (commit `c9ff369`, 16:32 CET):** Cloned `abdelilah-wail/shopops` (`d7a380b`). Verified tools (`aws-cli/2.43.1`, `Terraform v1.17.2`, `kubectl v1.34.1`, `Helm v4.3.2`, `trivy 0.76.2`, `jq-1.7.1`, `Python 3.12.13`).
- Verified `LabRole` and `session-start.sh` reported `CLEAN: 0 billable non-persistent resources found.`
- `bootstrap-state.sh` created S3 bucket `shopops-tfstate-<ACCOUNT_ID>-us-east-1` (`Versioning: Enabled`, `AES256`, 4 public access blocks `true`, 30d noncurrent expiration) and DynamoDB `shopops-tfstate-lock` (`ACTIVE`, `PAY_PER_REQUEST`, `LockID:S`).
- `describe-cluster-versions` revealed `1.32–1.34` in `EXTENDED_SUPPORT` (`$0.60/hr`) vs `1.35–1.37` in `STANDARD_SUPPORT` (`$0.10/hr`).
- Budget reported by user: `$0 of $50`.

## Verification Evidence
- `./scripts/session-start.sh` output (`docs/evidence-checklist.md` item #1).
- `./scripts/bootstrap-state.sh` verification summary (`docs/evidence-checklist.md` item #2).

## Problems Met and How They Were Solved
- **`aws sts` hanging without timeouts:** Added `--cli-connect-timeout 10 --cli-read-timeout 15 --no-cli-pager` to all AWS CLI commands and scripts.
- **Git in sandbox error (`xcode_select_link`):** Executed `git` commands with sandbox bypass after initial sandbox check failed.
- **Upstream `src/checkout/.env` tracked in Git:** Inspected safely (`TEST=<MASKED (len=10)>`); verified non-sensitive and left untouched.
- **Outdated K8s `1.30` in brief:** Caught via `describe-cluster-versions` and switched target to `1.35`.

## Cost and FinOps Notes
- S3 state bucket and `PAY_PER_REQUEST` DynamoDB lock table cost `$0.00/hr` idle (pennies/month for state objects).

## What I Must Be Able to Explain to the Professor
1. Why remote state must live outside Terraform and use `S3 + DynamoDB` locking instead of local `.tfstate`.
2. Why Kubernetes `1.30`/`1.33` would trigger a `6×` control-plane surcharge (`$0.60/hr` Extended Support) vs `1.35` (`$0.10/hr`).
3. How `session-start.sh` / `session-end.sh` enforce the `$35` personal spending ceiling despite Learner Lab billing dashboard lag.

## Limits and Honest Weak Points of This Step
- `src/checkout/.env` remains tracked from upstream (`TEST=<MASKED>`).
- Learner Lab's billing console bar lags behind real-time usage, so `session-end.sh` checks resource existence rather than exact dollar spend.
