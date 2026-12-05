#!/usr/bin/env bash
# Runs an in-cluster HTTP load test against ui.retail.svc.cluster.local and
# watches HPA scaling every 15s up to MAX_SECONDS (default 240s).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOAD_DIR="${PROJECT_ROOT}/deploy/loadtest"
MAX_SECONDS="${MAX_SECONDS:-240}"
INTERVAL=15

if ! command -v kubectl >/dev/null 2>&1; then
  echo "ERROR: kubectl is required." >&2
  exit 1
fi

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
  echo "[Cleanup] Deleting namespace 'load-test'..."
  kubectl delete namespace load-test --ignore-not-found --wait=false >/dev/null 2>&1 || true
}
trap cleanup EXIT INT TERM

echo "============================================================"
echo " ShopOps HPA Load Test (max ${MAX_SECONDS}s)"
echo "============================================================"
kubectl get hpa -n retail
kubectl get deployment ui -n retail

echo "[1/3] Deploying load-test namespace and ui-load-generator Job..."
kubectl apply -f "${LOAD_DIR}/namespace.yaml"
kubectl delete job ui-load-generator -n load-test --ignore-not-found >/dev/null 2>&1 || true
kubectl apply -f "${LOAD_DIR}/ui-load-generator.yaml"

echo "[2/3] Watching HPA and ui replicas every ${INTERVAL}s..."
elapsed=0
while [[ "${elapsed}" -lt "${MAX_SECONDS}" ]]; do
  echo "--- t=${elapsed}s ---"
  kubectl get hpa -n retail
  kubectl get deployment ui -n retail -o wide
  sleep "${INTERVAL}"
  elapsed=$((elapsed + INTERVAL))
done

echo "[3/3] Max runtime (${MAX_SECONDS}s) reached. Cleaning up..."
cleanup
pending_count="$(kubectl get pods -A --field-selector=status.phase=Pending --no-headers 2>/dev/null | wc -l | tr -d ' ')"
echo "Pending pods in cluster: ${pending_count}"
echo "Done. Check 'kubectl get hpa -n retail' after ~2m to observe scale-down."
