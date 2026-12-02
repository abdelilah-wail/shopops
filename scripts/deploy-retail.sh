#!/usr/bin/env bash
# Deploy the 5 retail-store microservices into namespace 'retail' using per-service Helm charts.
# Intended to be run from the user's local terminal with a valid EKS kubeconfig.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
NAMESPACE="${RETAIL_NAMESPACE:-retail}"
SERVICES=(catalog cart orders checkout ui)

for cmd in kubectl helm; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "ERROR: Required command '${cmd}' is not installed or not in PATH." >&2
    exit 1
  fi
done

echo "Checking Kubernetes cluster connectivity..."
if ! kubectl get nodes >/dev/null 2>&1; then
  echo "ERROR: kubectl cannot reach the cluster. Check ~/.kube/config and AWS credentials." >&2
  exit 1
fi

echo "Ensuring namespace '${NAMESPACE}' exists..."
if ! kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1; then
  kubectl create namespace "${NAMESPACE}"
fi

for svc in "${SERVICES[@]}"; do
  chart_dir="${PROJECT_ROOT}/src/${svc}/chart"
  values_file="${PROJECT_ROOT}/deploy/values/${svc}.yaml"

  if [[ ! -d "${chart_dir}" ]]; then
    echo "ERROR: Chart directory not found: ${chart_dir}" >&2
    exit 1
  fi
  if [[ ! -f "${values_file}" ]]; then
    echo "ERROR: Values file not found: ${values_file}" >&2
    exit 1
  fi

  echo "------------------------------------------------------------"
  echo "Deploying '${svc}' into namespace '${NAMESPACE}'..."
  echo "------------------------------------------------------------"
  helm upgrade --install "${svc}" "${chart_dir}" \
    --namespace "${NAMESPACE}" \
    -f "${values_file}" \
    --wait \
    --timeout 5m
done

echo "============================================================"
echo " Deployment Complete (${NAMESPACE})"
echo "============================================================"
ui_host="$(kubectl get svc ui -n "${NAMESPACE}" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
if [[ -z "${ui_host}" ]]; then
  ui_host="$(kubectl get svc ui -n "${NAMESPACE}" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)"
fi
echo "UI LoadBalancer URL : http://${ui_host:-<pending>}"
echo "Reminder: The UI Classic Load Balancer (~\$0.0225/hr) and EKS cluster remain billable until teardown."
echo "============================================================"
