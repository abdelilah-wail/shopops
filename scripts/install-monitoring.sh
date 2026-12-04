#!/usr/bin/env bash
# Idempotent installer for ShopOps Prometheus + Grafana monitoring stack.
# Runs locally against the active EKS cluster context.
#
# CRD size fallback (if Helm fails on CRD annotation size / ownership):
#   helm show crds prometheus-community/kube-prometheus-stack --version 94.5.0 | kubectl apply --server-side --force-conflicts -f -
#   then re-run helm upgrade --install with --skip-crds.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
MON_DIR="${PROJECT_ROOT}/deploy/monitoring"
NAMESPACE="${MONITORING_NAMESPACE:-monitoring}"
RELEASE="${MONITORING_RELEASE:-monitoring}"
CHART_VERSION="94.5.0"

for cmd in kubectl helm; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "ERROR: Required command '${cmd}' is not installed." >&2
    exit 1
  fi
done

echo "[1/5] Checking Kubernetes cluster connectivity..."
kubectl get nodes -o wide

echo "[2/5] Ensuring namespace '${NAMESPACE}' and gp3 StorageClass..."
kubectl create namespace "${NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f "${MON_DIR}/storageclass-gp3.yaml"

echo "[3/5] Adding/updating prometheus-community Helm repo and verifying chart version..."
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update prometheus-community

chart_match="$(helm search repo prometheus-community/kube-prometheus-stack --version "${CHART_VERSION}" -o json | grep -F "\"version\":\"${CHART_VERSION}\"" || true)"
if [[ -z "${chart_match}" ]]; then
  echo "ERROR: Pinned chart prometheus-community/kube-prometheus-stack version '${CHART_VERSION}' was not found in Helm repo." >&2
  helm search repo prometheus-community/kube-prometheus-stack --versions | head -n 10 >&2 || true
  exit 1
fi
echo "Verified chart in repo:"
helm search repo prometheus-community/kube-prometheus-stack --version "${CHART_VERSION}"

echo "[4/5] Installing/upgrading kube-prometheus-stack (${CHART_VERSION})..."
if ! helm upgrade --install "${RELEASE}" prometheus-community/kube-prometheus-stack \
  --version "${CHART_VERSION}" \
  --namespace "${NAMESPACE}" \
  -f "${MON_DIR}/values.yaml" \
  --wait \
  --timeout 10m; then
  echo "" >&2
  echo "ERROR: Helm install/upgrade failed or timed out. Diagnostics for '${NAMESPACE}':" >&2
  echo "--- Pods ---" >&2
  kubectl get pods -n "${NAMESPACE}" -o wide >&2 || true
  echo "--- PVCs ---" >&2
  kubectl get pvc -n "${NAMESPACE}" >&2 || true
  echo "--- Recent Events ---" >&2
  kubectl get events -n "${NAMESPACE}" --sort-by=.lastTimestamp | tail -n 30 >&2 || true
  echo "" >&2
  echo "If the failure is due to CRD size/ownership, run:" >&2
  echo "  helm show crds prometheus-community/kube-prometheus-stack --version ${CHART_VERSION} | kubectl apply --server-side --force-conflicts -f -" >&2
  echo "and re-run helm upgrade --install with --skip-crds." >&2
  exit 1
fi

echo "[5/5] Applying custom PrometheusRules..."
kubectl apply -f "${MON_DIR}/rules/"

echo ""
echo "=== Monitoring Pods ==="
kubectl get pods -n "${NAMESPACE}" -o wide
echo ""
echo "=== Monitoring PVCs ==="
kubectl get pvc -n "${NAMESPACE}"
echo ""
echo "Next steps:"
echo "  Read Grafana admin password:"
echo "    kubectl get secret ${RELEASE}-grafana -n ${NAMESPACE} -o jsonpath='{.data.admin-password}' | base64 --decode; echo"
echo "  Port-forward Grafana (http://localhost:3000):"
echo "    kubectl port-forward -n ${NAMESPACE} svc/${RELEASE}-grafana 3000:80"
echo "  Port-forward Prometheus UI (http://localhost:9090):"
echo "    kubectl port-forward -n ${NAMESPACE} svc/${RELEASE}-kube-prometheus-prometheus 9090:9090"
