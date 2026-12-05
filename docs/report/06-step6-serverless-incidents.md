# 06 — Step 6: Event-Driven Serverless Incident Handling

## Objective
Build a persistent, event-driven serverless incident pipeline: `CloudWatch Metric Alarms → SNS Topic (shopops-alerts) → Python 3.13 Lambda (shopops-incident-handler, LabRole) → DynamoDB (shopops-incidents) + S3 (shopops-incidents-<ACCOUNT_ID>-us-east-1/incidents/YYYY/MM/DD/<id>.json) + CloudWatch Logs (7-day retention)`, plus a node CPU alarm on the EKS node group ASG.

## Why It Matters
Even if the EKS cluster goes unhealthy or nodes saturate CPU, an out-of-cluster serverless pipeline continues operating independently for near-zero cost, creating an immutable audit trail of every `ALARM` and `resolved` (`OK`) event.

## AWS / Kubernetes / DevOps Concepts Used
- **Amazon SNS Fan-out & `aws_sns_topic_policy`:** Decouples CloudWatch Alarms from consumers while restricting `SNS:Publish` to `cloudwatch.amazonaws.com` scoped by `aws:SourceAccount`.
- **AWS Lambda (`python3.13`, `128 MB`, `15s` timeout):** Stateless event processor reusing `LabRole` (`dynamodb:PutItem`, `s3:PutObject`, `logs:*`).
- **Event State Normalization:** Converts CloudWatch `NewStateValue == "OK"` into `state = "resolved"` while keeping `raw_state = "OK"` in the S3 JSON payload.

## Design Decisions and Alternatives Considered
- **AWS CLI S3 bucket management (`scripts/bootstrap-state.sh`) vs Terraform `aws_s3_bucket`:** Learner Lab SCP `p-nxilesyt` explicitly denies `s3:GetBucketObjectLockConfiguration`, breaking Terraform's `aws_s3_bucket` refresh/create; AWS CLI bypasses this cleanly.
- **`scripts/build-lambda.sh` (`zip`) vs Terraform `archive` provider:** Local plugin mirror only holds `hashicorp/aws v5.100.0` (proxy blocks downloading `archive`), so packaging happens deterministically via `zip -X` and `filebase64sha256(...)`.
- **`python3.13` runtime + lazy `import boto3`:** Verified in `aws lambda create-function help` (`python3.6`–`3.15`); lazy import inside `_get_clients()` lets plain `unittest.mock` unit tests run locally with zero pip installs.
- **`period = 300`, `evaluation_periods = 1` on `cluster` EC2 CPU alarm:** Node Launch Template uses basic 5-minute EC2 monitoring (no `monitoring { enabled = true }`), so `period = 60` would cause `INSUFFICIENT_DATA`.

## Files in the Repo
- `terraform/shopops/serverless/{backend,versions,variables,main,outputs}.tf`
- `terraform/shopops/cluster/main.tf` (`data.aws_sns_topic.alerts` + `aws_cloudwatch_metric_alarm.eks_nodes_high_cpu`)
- `lambda/incident_handler/{handler.py,tests/sample_alarm_event.json,tests/test_handler.py}`
- `scripts/{build-lambda.sh,test-incident-chain.sh,bootstrap-state.sh,session-end.sh}`
- `.gitignore` (`lambda/**/build/`, `*.zip`, `__pycache__/`, `*.pyc`)

## Commands Executed
- `aws iam simulate-principal-policy` on `voclabs` & `LabRole` (all 14 actions `allowed`)
- `python3 lambda/incident_handler/tests/test_handler.py` (`Ran 3 tests in 0.009s — OK`)
- `./scripts/bootstrap-state.sh` (configured `shopops-incidents-<ACCOUNT_ID>-us-east-1` with AES256, public access blocks, 30d `incidents/` expiry)
- `./scripts/build-lambda.sh && terraform -chdir="terraform/shopops/serverless" apply`
- `./scripts/test-incident-chain.sh` (`set-alarm-state` `ALARM` → wait 30s → verify DynamoDB/S3/Logs → reset `OK`)
- `./scripts/session-end.sh`

## Results Observed
- **2026-12-05 (commit `cc84ef9` 08:47 CET → `15897cc` 08:56 CET):**
  - After resolving the S3 Object Lock SCP issue via `bootstrap-state.sh` and `terraform state rm aws_s3_bucket.incidents`, `serverless` applied cleanly (`3 added`: Lambda `shopops-incident-handler` `Active` `python3.13`, SNS subscription `00bd443c-...`, Lambda permission).
  - `./scripts/test-incident-chain.sh` verified full end-to-end execution:
    - `ALARM` (`e8e5a2b5-1676-489f-80d9-fc043c34a4f4`, `Duration: 7872.06 ms`, `Max Memory Used: 95 MB`): stored in DynamoDB `shopops-incidents` + S3 `incidents/2026/12/05/e8e5a2b5-1676-489f-80d9-fc043c34a4f4.json` (`391` bytes).
    - `OK → resolved` (`9ce19110-ec83-4b7c-bf15-ff3337352914`, `Duration: 639.76 ms`): stored in DynamoDB (`state: "resolved"`) + S3 (`386` bytes).
  - `./scripts/session-end.sh` reported `CLEAN: 0 billable non-persistent resources found.`

## Verification Evidence
- `test_handler.py` unit test pass (`3/3 OK`).
- AWS CLI verification of SNS subscription, Lambda config, Log Group retention `7d`, S3 encryption/public-block/lifecycle, and live DynamoDB + S3 + CloudWatch Logs output from `test-incident-chain.sh`.

## Problems Met and How They Were Solved
1. **`No module named 'boto3'` in local Python 3.12 test:** Lazy-imported `boto3` inside `_get_clients()`.
2. **Learner Lab SCP `p-nxilesyt` denied `s3:GetBucketObjectLockConfiguration`:** Removed `aws_s3_bucket*` from Terraform and managed the bucket via AWS CLI in `scripts/bootstrap-state.sh` (`15897cc`).
3. **EKS CPU alarm period mismatch:** Changed `period` from `60` to `300` (`evaluation_periods = 1`) in `cluster/main.tf` to match basic EC2 monitoring.

## Cost and FinOps Notes
- Serverless resources are persistent and excluded from `teardown.sh`.
- Idle cost: **`$0.00/hr`** (AWS Free Tier covers Lambda invocations, SNS, CloudWatch Logs 7d, 2 CloudWatch alarms, and tiny JSON files in S3 with 30-day expiration).

## What I Must Be Able to Explain to the Professor
1. Why `serverless` must be applied before `cluster` (`data.aws_sns_topic.alerts` dependency).
2. Why `terraform/shopops/serverless/main.tf` has no `aws_s3_bucket` resource (Learner Lab SCP denial on `GetBucketObjectLockConfiguration`).
3. Why the Lambda logs a `resolved` entry once right after `cluster` creation (`shopops-eks-nodes-high-cpu` initial transition `INSUFFICIENT_DATA → OK` triggers `ok_actions`, not a real incident).

## Limits and Honest Weak Points of This Step
- Lambda uses synchronous `put_item`/`put_object` with no SNS Dead Letter Queue (DLQ); failures rely on Lambda retries and CloudWatch Logs visibility.
- `shopops-incidents` DynamoDB table has no TTL configured (unlike S3's 30-day lifecycle).
