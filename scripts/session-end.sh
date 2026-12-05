#!/usr/bin/env bash
# Read-only AWS resource check for ShopOps.
# Lists billable non-persistent resources in us-east-1 that must be destroyed at session end:
#   EKS clusters, EC2 instances, Load Balancers (ALB/NLB/CLB), EBS volumes,
#   NAT Gateways, Elastic IPs, and RDS instances.
# Also lists allowed persistent items (S3 state buckets, DynamoDB tables, ECR repos) separately.

set -euo pipefail

MODE="end"
if [[ "${1:-}" == "--mode" && -n "${2:-}" ]]; then
  MODE="$2"
fi

AWS_REGION="${AWS_REGION:-us-east-1}"
AWS_ARGS=(--region "${AWS_REGION}" --cli-connect-timeout 10 --cli-read-timeout 15 --no-cli-pager)

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: Required command '$1' is not installed or not in PATH." >&2
    exit 1
  fi
}

require_cmd aws
require_cmd jq

run_aws() {
  local out
  if ! out="$(aws "${AWS_ARGS[@]}" "$@" 2>&1)"; then
    if echo "${out}" | grep -qE "ExpiredToken|InvalidClientTokenId|UnrecognizedClientException|NoCredentials|AccessDenied"; then
      echo "ERROR: AWS authentication/authorization failed during 'aws $*':" >&2
      echo "${out}" >&2
      echo "Please refresh your Learner Lab credentials in ~/.aws/credentials and retry." >&2
      exit 1
    fi
    echo "ERROR: 'aws $*' failed:" >&2
    echo "${out}" >&2
    exit 1
  fi
  printf '%s' "${out}"
}

# Verify credentials are valid before running inventory checks.
run_aws sts get-caller-identity --output json >/dev/null

echo "============================================================"
if [[ "${MODE}" == "start" ]]; then
  echo " ShopOps Session-Start Resource Check (${AWS_REGION})"
else
  echo " ShopOps Session-End Cleanup Check (${AWS_REGION})"
fi
echo " (Read-only inspection of billable resources)"
echo "============================================================"

billable_count=0

# 1. EKS Clusters
eks_json="$(run_aws eks list-clusters --output json)"
eks_count="$(echo "${eks_json}" | jq '.clusters | length')"
echo "[1/7] EKS Clusters: ${eks_count}"
if [[ "${eks_count}" -gt 0 ]]; then
  billable_count=$((billable_count + eks_count))
  echo "${eks_json}" | jq -r '.clusters[] | "  - \(.)"'
  while IFS= read -r cluster; do
    [[ -z "${cluster}" ]] && continue
    ng_json="$(run_aws eks list-nodegroups --cluster-name "${cluster}" --output json)"
    ng_list="$(echo "${ng_json}" | jq -r '.nodegroups | join(", ")')"
    echo "    Nodegroups: ${ng_list:-none}"
  done < <(echo "${eks_json}" | jq -r '.clusters[]')
fi

# 2. EC2 Instances (non-terminated)
ec2_json="$(run_aws ec2 describe-instances \
  --filters "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --output json)"
ec2_count="$(echo "${ec2_json}" | jq '[.Reservations[].Instances[]] | length')"
echo "[2/7] EC2 Instances (non-terminated): ${ec2_count}"
if [[ "${ec2_count}" -gt 0 ]]; then
  billable_count=$((billable_count + ec2_count))
  echo "${ec2_json}" | jq -r '
    .Reservations[].Instances[] |
    "  - \(.InstanceId) | type=\(.InstanceType) | state=\(.State.Name) | name=\(((.Tags // []) | map(select(.Key == "Name") | .Value) | first) // "unnamed")"
  '
fi

# 3. Load Balancers (ELBv2 ALB/NLB/GWLB + Classic ELB)
elbv2_json="$(run_aws elbv2 describe-load-balancers --output json)"
elbv2_count="$(echo "${elbv2_json}" | jq '.LoadBalancers | length')"
elb_json="$(run_aws elb describe-load-balancers --output json)"
elb_count="$(echo "${elb_json}" | jq '.LoadBalancerDescriptions | length')"
lb_total=$((elbv2_count + elb_count))
echo "[3/7] Load Balancers (ALB/NLB/CLB): ${lb_total}"
if [[ "${elbv2_count}" -gt 0 ]]; then
  billable_count=$((billable_count + elbv2_count))
  echo "${elbv2_json}" | jq -r '
    .LoadBalancers[] |
    "  - [ELBv2/\(.Type)] \(.LoadBalancerName) | state=\(.State.Code) | dns=\(.DNSName)"
  '
fi
if [[ "${elb_count}" -gt 0 ]]; then
  billable_count=$((billable_count + elb_count))
  echo "${elb_json}" | jq -r '
    .LoadBalancerDescriptions[] |
    "  - [Classic] \(.LoadBalancerName) | dns=\(.DNSName)"
  '
fi

# 4. EBS Volumes
ebs_json="$(run_aws ec2 describe-volumes --output json)"
ebs_count="$(echo "${ebs_json}" | jq '.Volumes | length')"
echo "[4/7] EBS Volumes: ${ebs_count}"
if [[ "${ebs_count}" -gt 0 ]]; then
  billable_count=$((billable_count + ebs_count))
  echo "${ebs_json}" | jq -r '
    .Volumes[] |
    "  - \(.VolumeId) | \(.Size)GiB \(.VolumeType) | state=\(.State) | name=\(((.Tags // []) | map(select(.Key == "Name") | .Value) | first) // "unnamed")"
  '
fi

# 5. NAT Gateways (non-deleted)
nat_json="$(run_aws ec2 describe-nat-gateways \
  --filter "Name=state,Values=pending,available,deleting" \
  --output json)"
nat_count="$(echo "${nat_json}" | jq '.NatGateways | length')"
echo "[5/7] NAT Gateways: ${nat_count}"
if [[ "${nat_count}" -gt 0 ]]; then
  billable_count=$((billable_count + nat_count))
  echo "${nat_json}" | jq -r '
    .NatGateways[] |
    "  - \(.NatGatewayId) | state=\(.State) | vpc=\(.VpcId)"
  '
fi

# 6. Elastic IPs
eip_json="$(run_aws ec2 describe-addresses --output json)"
eip_count="$(echo "${eip_json}" | jq '.Addresses | length')"
echo "[6/7] Elastic IPs: ${eip_count}"
if [[ "${eip_count}" -gt 0 ]]; then
  billable_count=$((billable_count + eip_count))
  echo "${eip_json}" | jq -r '
    .Addresses[] |
    "  - \(.AllocationId // "classic") | ip=\(.PublicIp) | assoc=\(.AssociationId // "unassociated")"
  '
fi

# 7. RDS Instances
rds_json="$(run_aws rds describe-db-instances --output json)"
rds_count="$(echo "${rds_json}" | jq '.DBInstances | length')"
echo "[7/7] RDS Instances: ${rds_count}"
if [[ "${rds_count}" -gt 0 ]]; then
  billable_count=$((billable_count + rds_count))
  echo "${rds_json}" | jq -r '
    .DBInstances[] |
    "  - \(.DBInstanceIdentifier) | class=\(.DBInstanceClass) | engine=\(.Engine) | status=\(.DBInstanceStatus)"
  '
fi

echo "------------------------------------------------------------"
echo " Allowed Persistent Resources (informational)"
echo "------------------------------------------------------------"
echo "Expected Remote State:"
echo "  - S3 bucket    : shopops-tfstate-737305983202-us-east-1"
echo "  - Lock table   : shopops-tfstate-lock"

s3_json="$(run_aws s3api list-buckets --output json)"
s3_matches="$(echo "${s3_json}" | jq -r '.Buckets[].Name | select(test("shopops|tfstate"; "i"))')"
echo "S3 Buckets (matching shopops/tfstate):"
if [[ -n "${s3_matches}" ]]; then
  echo "${s3_matches}" | while IFS= read -r b; do
    if [[ "${b}" == "shopops-tfstate-737305983202-us-east-1" ]]; then
      echo "  - ${b} (Terraform remote state)"
    elif [[ "${b}" == shopops-incidents-* ]]; then
      echo "  - ${b} (ShopOps incident reports)"
    else
      echo "  - ${b}"
    fi
  done
else
  echo "  (none)"
fi

ddb_json="$(run_aws dynamodb list-tables --output json)"
ddb_count="$(echo "${ddb_json}" | jq '.TableNames | length')"
echo "DynamoDB Tables (${ddb_count}):"
if [[ "${ddb_count}" -gt 0 ]]; then
  echo "${ddb_json}" | jq -r '.TableNames[]' | while IFS= read -r t; do
    case "${t}" in
      shopops-tfstate-lock)
        echo "  - ${t} (Terraform state lock table)"
        ;;
      shopops-carts)
        echo "  - ${t} (ShopOps cart persistence)"
        ;;
      shopops-incidents)
        echo "  - ${t} (ShopOps incident tracking)"
        ;;
      *)
        echo "  - ${t}"
        ;;
    esac
  done
else
  echo "  (none)"
fi

ecr_json="$(run_aws ecr describe-repositories --output json)"
ecr_count="$(echo "${ecr_json}" | jq '.repositories | length')"
echo "ECR Repositories (${ecr_count}):"
if [[ "${ecr_count}" -gt 0 ]]; then
  echo "${ecr_json}" | jq -r '.repositories[] | "  - \(.repositoryName)"'
else
  echo "  (none)"
fi

# Serverless persistent resources (informational; never counted as billable)
sns_matches="$(run_aws sns list-topics --output json | jq -r '.Topics[].TopicArn | select(endswith(":shopops-alerts"))')"
echo "SNS Topics (ShopOps):"
if [[ -n "${sns_matches}" ]]; then
  echo "${sns_matches}" | while IFS= read -r t; do echo "  - ${t}"; done
else
  echo "  (none)"
fi

lambda_matches="$(run_aws lambda list-functions --output json | jq -r '.Functions[] | select(.FunctionName == "shopops-incident-handler") | "\(.FunctionName) (runtime=\(.Runtime))"')"
echo "Lambda Functions (ShopOps):"
if [[ -n "${lambda_matches}" ]]; then
  echo "${lambda_matches}" | while IFS= read -r l; do echo "  - ${l}"; done
else
  echo "  (none)"
fi

lg_matches="$(run_aws logs describe-log-groups --log-group-name-prefix "/aws/lambda/shopops-incident-handler" --output json | jq -r '.logGroups[] | "\(.logGroupName) (retention=\(.retentionInDays // "never")d)"')"
echo "CloudWatch Log Groups (ShopOps Lambda):"
if [[ -n "${lg_matches}" ]]; then
  echo "${lg_matches}" | while IFS= read -r g; do echo "  - ${g}"; done
else
  echo "  (none)"
fi

echo "============================================================"
if [[ "${billable_count}" -eq 0 ]]; then
  echo " CLEAN: 0 billable non-persistent resources found."
else
  echo " NOTICE: ${billable_count} billable non-persistent resource(s) still exist."
  if [[ "${MODE}" == "end" ]]; then
    echo " Do NOT end your session until these are destroyed!"
  fi
fi
echo " Reminder: Check and record the Learner Lab budget display (\$35 ceiling / \$50 cap)."
echo "============================================================"

if [[ "${MODE}" == "end" && "${billable_count}" -ne 0 ]]; then
  exit 2
fi
