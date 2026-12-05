#!/usr/bin/env bash
# Safe, idempotent session-end teardown for ShopOps.
# Never destroys terraform/shopops/persistent (ECR repos & DynamoDB tables).
#
# Execution order:
#   1. Delete Kubernetes LoadBalancer services in namespace 'retail'
#   2. Helm uninstall 'monitoring' in namespace 'monitoring'
#   3. Delete PVCs in namespace 'monitoring'
#   4. Wait for Load Balancers and CSI/cluster EBS volumes to disappear
#   5. Terraform destroy of terraform/shopops/cluster only
#   6. Run scripts/session-end.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
JENKINS_TF_DIR="${PROJECT_ROOT}/terraform/shopops/jenkins"
CLUSTER_TF_DIR="${PROJECT_ROOT}/terraform/shopops/cluster"

AWS_REGION="${AWS_REGION:-us-east-1}"
CLUSTER_NAME="${CLUSTER_NAME:-shopops-eks}"
RETAIL_NAMESPACE="${RETAIL_NAMESPACE:-retail}"
MONITORING_NAMESPACE="${MONITORING_NAMESPACE:-monitoring}"
MONITORING_RELEASE="${MONITORING_RELEASE:-monitoring}"
WAIT_TIMEOUT_SECS="${WAIT_TIMEOUT_SECS:-180}"
AWS_ARGS=(--region "${AWS_REGION}" --cli-connect-timeout 10 --cli-read-timeout 15 --no-cli-pager)

for cmd in aws kubectl helm terraform jq; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "ERROR: Required command '${cmd}' is not installed or not in PATH." >&2
    exit 1
  fi
done

KUBECONFIG_TMP="$(mktemp "${TMPDIR:-/tmp}/shopops-kubeconfig.XXXXXX")"
export KUBECONFIG="${KUBECONFIG_TMP}"
cleanup() {
  rm -f "${KUBECONFIG_TMP}"
}
trap cleanup EXIT

run_aws() {
  local out
  if ! out="$(aws "${AWS_ARGS[@]}" "$@" 2>&1)"; then
    if echo "${out}" | grep -qE "ExpiredToken|InvalidClientTokenId|UnrecognizedClientException|NoCredentials|AccessDenied"; then
      echo "ERROR: AWS authentication/authorization failed during 'aws $*':" >&2
      echo "${out}" >&2
      echo "Refresh Learner Lab credentials in ~/.aws/credentials and retry." >&2
      exit 1
    fi
    return 1
  fi
  printf '%s' "${out}"
}

echo "============================================================"
echo " ShopOps Session Teardown (${AWS_REGION})"
echo "============================================================"

# Verify AWS identity first.
if ! run_aws sts get-caller-identity --output json >/dev/null; then
  echo "ERROR: Unable to verify AWS identity." >&2
  exit 1
fi

# Check whether the EKS cluster exists.
cluster_vpc_id=""
set +e
cluster_json="$(aws "${AWS_ARGS[@]}" eks describe-cluster --name "${CLUSTER_NAME}" --output json 2>&1)"
cluster_rc=$?
set -e

if [[ "${cluster_rc}" -eq 0 ]]; then
  cluster_vpc_id="$(echo "${cluster_json}" | jq -r '.cluster.resourcesVpcConfig.vpcId // empty')"
  echo "[Cluster] Found EKS cluster '${CLUSTER_NAME}' (vpc=${cluster_vpc_id:-unknown})."

  echo "[1/6] Configuring temporary kubeconfig for '${CLUSTER_NAME}'..."
  aws "${AWS_ARGS[@]}" eks update-kubeconfig --name "${CLUSTER_NAME}" --kubeconfig "${KUBECONFIG_TMP}" >/dev/null

  echo "[2/6] Deleting Kubernetes LoadBalancer services in namespace '${RETAIL_NAMESPACE}'..."
  if kubectl get namespace "${RETAIL_NAMESPACE}" >/dev/null 2>&1; then
    lb_svcs="$(kubectl get svc -n "${RETAIL_NAMESPACE}" -o json | jq -r '.items[] | select(.spec.type == "LoadBalancer") | .metadata.name')"
    if [[ -n "${lb_svcs}" ]]; then
      while IFS= read -r svc; do
        [[ -z "${svc}" ]] && continue
        echo "  Deleting LoadBalancer service '${RETAIL_NAMESPACE}/${svc}'..."
        kubectl delete svc "${svc}" -n "${RETAIL_NAMESPACE}" --ignore-not-found --wait=true
      done <<< "${lb_svcs}"
    else
      echo "  No LoadBalancer services found in '${RETAIL_NAMESPACE}'."
    fi
  else
    echo "  Namespace '${RETAIL_NAMESPACE}' not found; skipping."
  fi

  echo "[3/6] Uninstalling Helm release '${MONITORING_RELEASE}' in namespace '${MONITORING_NAMESPACE}'..."
  if helm status "${MONITORING_RELEASE}" -n "${MONITORING_NAMESPACE}" >/dev/null 2>&1; then
    helm uninstall "${MONITORING_RELEASE}" -n "${MONITORING_NAMESPACE}" --wait
  else
    echo "  Helm release '${MONITORING_RELEASE}' not installed; skipping."
  fi

  echo "[4/6] Deleting PVCs in namespace '${MONITORING_NAMESPACE}' and any load-test namespace..."
  if kubectl get namespace "${MONITORING_NAMESPACE}" >/dev/null 2>&1; then
    kubectl delete pvc --all -n "${MONITORING_NAMESPACE}" --ignore-not-found --wait=true
  else
    echo "  Namespace '${MONITORING_NAMESPACE}' not found; skipping."
  fi
  if kubectl get namespace load-test >/dev/null 2>&1; then
    echo "  Deleting namespace 'load-test'..."
    kubectl delete namespace load-test --ignore-not-found --wait=true
  fi

  echo "[4b/6] Waiting for AWS Load Balancers and cluster EBS volumes to disappear (timeout ${WAIT_TIMEOUT_SECS}s)..."
  elapsed=0
  while true; do
    remaining_lbs=0
    if [[ -n "${cluster_vpc_id}" ]]; then
      elbv2_in_vpc="$(run_aws elbv2 describe-load-balancers --output json | jq --arg vpc "${cluster_vpc_id}" '[.LoadBalancers[] | select(.VpcId == $vpc)] | length')"
      elb_in_vpc="$(run_aws elb describe-load-balancers --output json | jq --arg vpc "${cluster_vpc_id}" '[.LoadBalancerDescriptions[] | select(.VPCId == $vpc)] | length')"
      remaining_lbs=$((elbv2_in_vpc + elb_in_vpc))
    fi

    # Check dynamically provisioned CSI volumes or volumes tagged for this cluster.
    remaining_csi_vols="$(run_aws ec2 describe-volumes \
      --filters "Name=tag-key,Values=ebs.csi.aws.com/cluster,kubernetes.io/cluster/${CLUSTER_NAME}" \
      --output json | jq '[.Volumes[] | select(.State != "deleting")] | length')"

    if [[ "${remaining_lbs}" -eq 0 && "${remaining_csi_vols}" -eq 0 ]]; then
      echo "  All cluster Load Balancers and CSI EBS volumes have disappeared."
      break
    fi

    if [[ "${elapsed}" -ge "${WAIT_TIMEOUT_SECS}" ]]; then
      echo "  WARNING: Timed out waiting after ${WAIT_TIMEOUT_SECS}s (LBs=${remaining_lbs}, CSI_EBS=${remaining_csi_vols}). Proceeding to Terraform destroy..." >&2
      break
    fi

    echo "  Waiting... (LBs=${remaining_lbs}, CSI_EBS=${remaining_csi_vols}, elapsed=${elapsed}s)"
    sleep 10
    elapsed=$((elapsed + 10))
  done
elif echo "${cluster_json}" | grep -q "ResourceNotFoundException"; then
  echo "[Cluster] EKS cluster '${CLUSTER_NAME}' does not exist; skipping Kubernetes/Helm teardown."
else
  if echo "${cluster_json}" | grep -qE "ExpiredToken|InvalidClientTokenId|UnrecognizedClientException|NoCredentials|AccessDenied"; then
    echo "ERROR: AWS authentication/authorization failed:" >&2
    echo "${cluster_json}" >&2
    exit 1
  fi
  echo "ERROR: Unexpected error checking EKS cluster '${CLUSTER_NAME}':" >&2
  echo "${cluster_json}" >&2
  exit 1
fi

echo "[5/6] Destroying Jenkins module first (if state exists), then cluster module (never persistent)..."
if [[ -d "${JENKINS_TF_DIR}" ]]; then
  terraform -chdir="${JENKINS_TF_DIR}" init -input=false
  if [[ -n "$(terraform -chdir="${JENKINS_TF_DIR}" state list 2>/dev/null || true)" ]]; then
    terraform -chdir="${JENKINS_TF_DIR}" destroy -auto-approve -input=false
  else
    echo "  No resources in Jenkins state; skipping Jenkins destroy."
  fi
fi

if [[ -d "${CLUSTER_TF_DIR}" ]]; then
  terraform -chdir="${CLUSTER_TF_DIR}" init -input=false
  terraform -chdir="${CLUSTER_TF_DIR}" destroy -auto-approve -input=false
else
  echo "ERROR: Cluster Terraform directory not found: ${CLUSTER_TF_DIR}" >&2
  exit 1
fi

echo "[6/6] Running final read-only cleanup verification..."
"${SCRIPT_DIR}/session-end.sh" --mode end
