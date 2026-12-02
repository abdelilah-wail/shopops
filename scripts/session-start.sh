#!/usr/bin/env bash
# Read-only session-start check for ShopOps.
# 1. Verifies AWS STS identity and configured region (without printing credentials).
# 2. Confirms LabRole exists in IAM.
# 3. Lists any currently running billable resources via session-end.sh.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AWS_REGION="${AWS_REGION:-us-east-1}"
AWS_ARGS=(--region "${AWS_REGION}" --cli-connect-timeout 10 --cli-read-timeout 15 --no-cli-pager)

for cmd in aws jq; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "ERROR: Required command '${cmd}' is not installed or not in PATH." >&2
    exit 1
  fi
done

echo "============================================================"
echo " ShopOps Session-Start Check"
echo "============================================================"
echo "Reminder: Check the AWS Academy Learner Lab budget display now (\$35 ceiling / \$50 cap)."
echo ""

if ! identity_json="$(aws "${AWS_ARGS[@]}" sts get-caller-identity --output json 2>&1)"; then
  echo "ERROR: Unable to verify AWS identity (credentials missing or expired):" >&2
  echo "${identity_json}" >&2
  echo "Update ~/.aws/credentials from Learner Lab -> AWS Details -> AWS CLI and retry." >&2
  exit 1
fi

account_id="$(echo "${identity_json}" | jq -r '.Account')"
caller_arn="$(echo "${identity_json}" | jq -r '.Arn')"
configured_region="$(aws configure get region 2>/dev/null || true)"

echo "Account ID : ${account_id}"
echo "Caller ARN : ${caller_arn}"
echo "Region     : ${configured_region:-${AWS_REGION}}"

if [[ -n "${configured_region}" && "${configured_region}" != "us-east-1" ]]; then
  echo "WARNING: Configured AWS region is '${configured_region}', expected 'us-east-1'." >&2
fi

if ! labrole_arn="$(aws "${AWS_ARGS[@]}" iam get-role --role-name LabRole --query 'Role.Arn' --output text 2>&1)"; then
  echo "ERROR: Failed to verify LabRole:" >&2
  echo "${labrole_arn}" >&2
  exit 1
fi
echo "LabRole ARN: ${labrole_arn}"
echo ""

"${SCRIPT_DIR}/session-end.sh" --mode start
