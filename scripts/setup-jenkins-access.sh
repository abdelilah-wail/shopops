#!/usr/bin/env bash
# Applies scoped RBAC for Jenkins in namespace 'retail' and builds a standalone kubeconfig
# OUTSIDE the repository (~/.kube/shopops-jenkins-kubeconfig, mode 600).
# Run this from your local terminal after the EKS cluster is active.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RBAC_MANIFEST="${PROJECT_ROOT}/deploy/jenkins/jenkins-rbac.yaml"

AWS_REGION="${AWS_REGION:-us-east-1}"
CLUSTER_NAME="${CLUSTER_NAME:-shopops-eks}"
RETAIL_NS="${RETAIL_NAMESPACE:-retail}"
OUT_KUBECONFIG="${OUT_KUBECONFIG:-${HOME}/.kube/shopops-jenkins-kubeconfig}"
AWS_ARGS=(--region "${AWS_REGION}" --cli-connect-timeout 10 --cli-read-timeout 15 --no-cli-pager)

for cmd in aws kubectl jq base64; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "ERROR: Required command '${cmd}' is not installed." >&2
    exit 1
  fi
done

if [[ ! -f "${RBAC_MANIFEST}" ]]; then
  echo "ERROR: RBAC manifest not found: ${RBAC_MANIFEST}" >&2
  exit 1
fi

echo "Ensuring namespace '${RETAIL_NS}' exists..."
kubectl get namespace "${RETAIL_NS}" >/dev/null 2>&1 || kubectl create namespace "${RETAIL_NS}"

echo "Applying Jenkins RBAC manifest..."
kubectl apply -f "${RBAC_MANIFEST}"

echo "Waiting for ServiceAccount token in Secret 'jenkins-deployer-token'..."
token_b64=""
for _ in $(seq 1 15); do
  token_b64="$(kubectl get secret jenkins-deployer-token -n "${RETAIL_NS}" -o jsonpath='{.data.token}' 2>/dev/null || true)"
  if [[ -n "${token_b64}" ]]; then
    break
  fi
  sleep 2
done
if [[ -z "${token_b64}" ]]; then
  echo "ERROR: Timed out waiting for jenkins-deployer-token Secret." >&2
  exit 1
fi

if echo "test" | base64 --decode >/dev/null 2>&1; then
  sa_token="$(printf '%s' "${token_b64}" | base64 --decode)"
else
  sa_token="$(printf '%s' "${token_b64}" | base64 -D)"
fi

echo "Fetching EKS cluster endpoint and CA from AWS..."
cluster_json="$(aws "${AWS_ARGS[@]}" eks describe-cluster --name "${CLUSTER_NAME}" --output json)"
cluster_endpoint="$(echo "${cluster_json}" | jq -r '.cluster.endpoint')"
cluster_ca="$(echo "${cluster_json}" | jq -r '.cluster.certificateAuthority.data')"

mkdir -p "$(dirname "${OUT_KUBECONFIG}")"
umask 077
cat > "${OUT_KUBECONFIG}" <<EOF
apiVersion: v1
kind: Config
current-context: jenkins-deployer@${CLUSTER_NAME}
clusters:
  - name: ${CLUSTER_NAME}
    cluster:
      certificate-authority-data: ${cluster_ca}
      server: ${cluster_endpoint}
contexts:
  - name: jenkins-deployer@${CLUSTER_NAME}
    context:
      cluster: ${CLUSTER_NAME}
      namespace: ${RETAIL_NS}
      user: jenkins-deployer
users:
  - name: jenkins-deployer
    user:
      token: ${sa_token}
EOF
chmod 600 "${OUT_KUBECONFIG}"

echo "============================================================"
echo " Jenkins kubeconfig written outside the repo:"
echo "   ${OUT_KUBECONFIG} (permissions: 600)"
echo ""
echo " Next step in Jenkins UI:"
echo "   Manage Jenkins -> Credentials -> System -> Global credentials"
echo "   -> Add Credentials -> Kind: 'Secret file'"
echo "   -> ID: shopops-jenkins-kubeconfig"
echo "   -> Upload: ${OUT_KUBECONFIG}"
echo "============================================================"
