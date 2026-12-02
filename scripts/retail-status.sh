#!/usr/bin/env bash
# Read-only status check for the ShopOps retail namespace.

set -euo pipefail

NAMESPACE="${RETAIL_NAMESPACE:-retail}"

if ! command -v kubectl >/dev/null 2>&1; then
  echo "ERROR: Required command 'kubectl' is not installed or not in PATH." >&2
  exit 1
fi

echo "============================================================"
echo " ShopOps Retail Status (namespace: ${NAMESPACE})"
echo "============================================================"
if ! kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1; then
  echo "Namespace '${NAMESPACE}' does not exist yet."
  exit 0
fi

echo "--- Pods ---"
kubectl get pods -n "${NAMESPACE}" -o wide

echo ""
echo "--- Services ---"
kubectl get svc -n "${NAMESPACE}"

echo ""
ui_host="$(kubectl get svc ui -n "${NAMESPACE}" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
if [[ -z "${ui_host}" ]]; then
  ui_host="$(kubectl get svc ui -n "${NAMESPACE}" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)"
fi
echo "UI External Endpoint : ${ui_host:-<pending or not created>}"
if [[ -n "${ui_host}" ]]; then
  echo "UI URL               : http://${ui_host}"
fi
echo "Reminder: Any active LoadBalancer (~\$0.0225/hr) is billable until teardown (./scripts/teardown.sh)."
echo "============================================================"
