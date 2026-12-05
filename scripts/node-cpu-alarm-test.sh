#!/usr/bin/env bash
# Stresses EKS node CPU (>75% for 5 min) to trigger shopops-eks-nodes-high-cpu,
# verifies SNS -> Lambda -> DynamoDB/Logs on ALARM, cleans up stress, then
# waits for OK and verifies the resolved record.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOAD_DIR="${PROJECT_ROOT}/deploy/loadtest"

AWS_REGION="${AWS_REGION:-us-east-1}"
ALARM_NAME="${ALARM_NAME:-shopops-eks-nodes-high-cpu}"
TABLE_NAME="${INCIDENTS_TABLE:-shopops-incidents}"
LOG_GROUP="${LAMBDA_LOG_GROUP:-/aws/lambda/shopops-incident-handler}"
STRESS_REPLICAS="${STRESS_REPLICAS:-4}"
MAX_SECONDS="${MAX_SECONDS:-1500}"
OK_WAIT_SECONDS="${OK_WAIT_SECONDS:-720}"
INTERVAL=30
AWS_ARGS=(--region "${AWS_REGION}" --cli-connect-timeout 10 --cli-read-timeout 15 --no-cli-pager)

for cmd in aws kubectl jq; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "ERROR: Required command '${cmd}' is not installed." >&2
    exit 1
  fi
done

# Refuse to start if namespace load-test already has Running/Pending pods from another test.
if kubectl get namespace load-test >/dev/null 2>&1; then
  active_pods="$(kubectl get pods -n load-test --field-selector=status.phase!=Succeeded,status.phase!=Failed --no-headers 2>/dev/null | wc -l | tr -d ' ')"
  if [[ "${active_pods}" -gt 0 ]]; then
    echo "ERROR: Namespace 'load-test' already has ${active_pods} active pod(s) from another test." >&2
    echo "Run 'kubectl delete namespace load-test' and wait for it to terminate before starting." >&2
    exit 1
  fi
fi

cleanup() {
  echo ""
  echo "[Cleanup] Deleting namespace 'load-test' so CPU stress stops..."
  kubectl delete namespace load-test --ignore-not-found --wait=false >/dev/null 2>&1 || true
}
trap cleanup EXIT INT TERM

print_incidents_and_logs() {
  echo "Latest DynamoDB items in '${TABLE_NAME}':"
  aws "${AWS_ARGS[@]}" dynamodb scan --table-name "${TABLE_NAME}" --limit 10 --output json \
    | jq '[.Items[] | {id: .id.S, alarm_name: .alarm_name.S, state: .state.S, timestamp: .timestamp.S}] | sort_by(.timestamp) | reverse'

  local latest_stream
  latest_stream="$(aws "${AWS_ARGS[@]}" logs describe-log-streams \
    --log-group-name "${LOG_GROUP}" \
    --order-by LastEventTime --descending --limit 1 \
    --query 'logStreams[0].logStreamName' --output text 2>/dev/null || true)"
  if [[ -n "${latest_stream}" && "${latest_stream}" != "None" ]]; then
    echo "Recent Lambda logs:"
    aws "${AWS_ARGS[@]}" logs get-log-events \
      --log-group-name "${LOG_GROUP}" \
      --log-stream-name "${latest_stream}" \
      --limit 20 --query 'events[].message' --output text
  fi
}

echo "============================================================"
echo " ShopOps Node CPU Alarm Test (max ${MAX_SECONDS}s / 25m)"
echo " Alarm: ${ALARM_NAME} | Replicas: ${STRESS_REPLICAS}"
echo " Note : Basic EC2 monitoring publishes every 5 min (period=300)."
echo "        INSUFFICIENT_DATA in the first minutes is normal."
echo "============================================================"

echo "[1/5] Applying cpu-stress Deployment (${STRESS_REPLICAS} replicas)..."
kubectl apply -f "${LOAD_DIR}/namespace.yaml"
kubectl apply -f "${LOAD_DIR}/cpu-stress.yaml"
kubectl scale deployment/node-cpu-stress -n load-test --replicas="${STRESS_REPLICAS}"

echo "[2/5] Polling '${ALARM_NAME}' every ${INTERVAL}s (may take ~5-10 min)..."
elapsed=0
alarm_fired=0
while [[ "${elapsed}" -lt "${MAX_SECONDS}" ]]; do
  state="$(aws "${AWS_ARGS[@]}" cloudwatch describe-alarms \
    --alarm-names "${ALARM_NAME}" \
    --query 'MetricAlarms[0].StateValue' \
    --output text)"
  echo "--- t=${elapsed}s | Alarm=${state} ---"
  kubectl top nodes 2>/dev/null || true

  if [[ "${state}" == "ALARM" ]]; then
    alarm_fired=1
    break
  fi
  sleep "${INTERVAL}"
  elapsed=$((elapsed + INTERVAL))
done

if [[ "${alarm_fired}" -eq 1 ]]; then
  echo "[3/5] Alarm reached ALARM! Waiting 15s for SNS -> Lambda -> DynamoDB/Logs..."
  sleep 15
  print_incidents_and_logs

  echo "[4/5] Stopping CPU stress and waiting for '${ALARM_NAME}' to return to OK..."
  kubectl delete namespace load-test --ignore-not-found --wait=true
  ok_elapsed=0
  alarm_ok=0
  while [[ "${ok_elapsed}" -lt "${OK_WAIT_SECONDS}" ]]; do
    state="$(aws "${AWS_ARGS[@]}" cloudwatch describe-alarms \
      --alarm-names "${ALARM_NAME}" \
      --query 'MetricAlarms[0].StateValue' \
      --output text)"
    echo "--- post-cleanup t=${ok_elapsed}s | Alarm=${state} ---"
    if [[ "${state}" == "OK" ]]; then
      alarm_ok=1
      break
    fi
    sleep "${INTERVAL}"
    ok_elapsed=$((ok_elapsed + INTERVAL))
  done

  if [[ "${alarm_ok}" -eq 1 ]]; then
    echo "[5/5] Alarm returned to OK! Waiting 15s for resolved incident..."
    sleep 15
    print_incidents_and_logs
  else
    echo "WARNING: Alarm did not return to OK within ${OK_WAIT_SECONDS}s." >&2
  fi
else
  echo "WARNING: Alarm did not reach ALARM within ${MAX_SECONDS}s." >&2
  cleanup
fi

pending_count="$(kubectl get pods -A --field-selector=status.phase=Pending --no-headers 2>/dev/null | wc -l | tr -d ' ')"
echo "Pending pods in cluster: ${pending_count}"
echo "Done."
