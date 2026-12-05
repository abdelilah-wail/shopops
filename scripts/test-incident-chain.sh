#!/usr/bin/env bash
# End-to-end test for ShopOps serverless incident chain:
#   CloudWatch (shopops-test-alarm) -> SNS (shopops-alerts) -> Lambda -> DynamoDB + S3 + Logs.

set -euo pipefail

AWS_REGION="${AWS_REGION:-us-east-1}"
ALARM_NAME="${ALARM_NAME:-shopops-test-alarm}"
TABLE_NAME="${INCIDENTS_TABLE:-shopops-incidents}"
LOG_GROUP="${LAMBDA_LOG_GROUP:-/aws/lambda/shopops-incident-handler}"
AWS_ARGS=(--region "${AWS_REGION}" --cli-connect-timeout 10 --cli-read-timeout 15 --no-cli-pager)

for cmd in aws jq; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "ERROR: Required command '${cmd}' is not installed." >&2
    exit 1
  fi
done

ACCOUNT_ID="$(aws "${AWS_ARGS[@]}" sts get-caller-identity --query 'Account' --output text)"
BUCKET_NAME="${INCIDENTS_BUCKET:-shopops-incidents-${ACCOUNT_ID}-${AWS_REGION}}"

echo "[1/5] Triggering '${ALARM_NAME}' -> ALARM..."
aws "${AWS_ARGS[@]}" cloudwatch set-alarm-state \
  --alarm-name "${ALARM_NAME}" \
  --state-value ALARM \
  --state-reason "ShopOps manual end-to-end incident chain test"

echo "[2/5] Waiting 30 seconds for SNS -> Lambda -> DynamoDB/S3..."
sleep 30

echo "[3/5] Latest items in DynamoDB table '${TABLE_NAME}':"
aws "${AWS_ARGS[@]}" dynamodb scan \
  --table-name "${TABLE_NAME}" \
  --limit 10 \
  --output json | jq '[.Items[] | {
    id: .id.S,
    alarm_name: .alarm_name.S,
    state: .state.S,
    timestamp: .timestamp.S,
    source: .source.S
  }] | sort_by(.timestamp) | reverse'

echo "[4/5] Objects under s3://${BUCKET_NAME}/incidents/:"
aws "${AWS_ARGS[@]}" s3 ls "s3://${BUCKET_NAME}/incidents/" --recursive || true

echo "[5/5] Recent Lambda log events from '${LOG_GROUP}':"
latest_stream="$(aws "${AWS_ARGS[@]}" logs describe-log-streams \
  --log-group-name "${LOG_GROUP}" \
  --order-by LastEventTime \
  --descending \
  --limit 1 \
  --query 'logStreams[0].logStreamName' \
  --output text 2>/dev/null || true)"

if [[ -n "${latest_stream}" && "${latest_stream}" != "None" ]]; then
  aws "${AWS_ARGS[@]}" logs get-log-events \
    --log-group-name "${LOG_GROUP}" \
    --log-stream-name "${latest_stream}" \
    --limit 20 \
    --query 'events[].message' \
    --output text
else
  echo "  (no log streams found yet)"
fi

echo ""
echo "[Cleanup] Resetting '${ALARM_NAME}' -> OK..."
aws "${AWS_ARGS[@]}" cloudwatch set-alarm-state \
  --alarm-name "${ALARM_NAME}" \
  --state-value OK \
  --state-reason "ShopOps manual end-to-end test completed"
echo "Done."
