#!/usr/bin/env bash
# Idempotent bootstrap for ShopOps Terraform remote state in AWS (us-east-1).
# Creates (or verifies/updates):
#   1. S3 bucket: shopops-tfstate-<account_id>-us-east-1
#      - Versioning enabled, SSE-S3 AES256 encryption, all 4 public access blocks,
#        and 30-day noncurrent version expiration lifecycle rule.
#   2. DynamoDB lock table: shopops-tfstate-lock
#      - Billing mode PAY_PER_REQUEST, hash key LockID (String).
#
# Uses AWS CLI (not Terraform) so `terraform destroy` can never delete remote state.

set -euo pipefail

AWS_REGION="${AWS_REGION:-us-east-1}"
AWS_ARGS=(--region "${AWS_REGION}" --cli-connect-timeout 10 --cli-read-timeout 15 --no-cli-pager)

for cmd in aws jq; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "ERROR: Required command '${cmd}' is not installed or not in PATH." >&2
    exit 1
  fi
done

check_auth_error() {
  local output="$1"
  local label="$2"
  if echo "${output}" | grep -qE "ExpiredToken|InvalidClientTokenId|UnrecognizedClientException|NoCredentials|AccessDenied"; then
    echo "ERROR: AWS authentication/authorization failed during '${label}':" >&2
    echo "${output}" >&2
    echo "Refresh Learner Lab credentials in ~/.aws/credentials and retry." >&2
    exit 1
  fi
}

if ! identity_json="$(aws "${AWS_ARGS[@]}" sts get-caller-identity --output json 2>&1)"; then
  check_auth_error "${identity_json}" "sts get-caller-identity"
  echo "ERROR: sts get-caller-identity failed: ${identity_json}" >&2
  exit 1
fi

ACCOUNT_ID="$(echo "${identity_json}" | jq -r '.Account')"
BUCKET_NAME="${TF_STATE_BUCKET:-shopops-tfstate-${ACCOUNT_ID}-${AWS_REGION}}"
INCIDENTS_BUCKET="${INCIDENTS_BUCKET:-shopops-incidents-${ACCOUNT_ID}-${AWS_REGION}}"
LOCK_TABLE="${TF_LOCK_TABLE:-shopops-tfstate-lock}"

ensure_bucket_exists() {
  local b="$1"
  set +e
  local head_out
  head_out="$(aws "${AWS_ARGS[@]}" s3api head-bucket --bucket "${b}" 2>&1)"
  local head_rc=$?
  set -e

  if [[ "${head_rc}" -eq 0 ]]; then
    echo "[S3] Bucket '${b}' already exists and is accessible."
  elif echo "${head_out}" | grep -qE "404|Not Found|NoSuchBucket"; then
    echo "[S3] Creating bucket '${b}' in '${AWS_REGION}'..."
    if [[ "${AWS_REGION}" == "us-east-1" ]]; then
      create_out="$(aws "${AWS_ARGS[@]}" s3api create-bucket --bucket "${b}" 2>&1)" || {
        check_auth_error "${create_out}" "s3api create-bucket (${b})"
        echo "ERROR: create-bucket failed: ${create_out}" >&2
        exit 1
      }
    else
      create_out="$(aws "${AWS_ARGS[@]}" s3api create-bucket \
        --bucket "${b}" \
        --create-bucket-configuration "LocationConstraint=${AWS_REGION}" 2>&1)" || {
        check_auth_error "${create_out}" "s3api create-bucket (${b})"
        echo "ERROR: create-bucket failed: ${create_out}" >&2
        exit 1
      }
    fi
    echo "[S3] Created bucket '${b}'."
  else
    check_auth_error "${head_out}" "s3api head-bucket (${b})"
    echo "ERROR: Unable to access bucket '${b}': ${head_out}" >&2
    exit 1
  fi
}

echo "============================================================"
echo " ShopOps Remote-State & Persistent Buckets Bootstrap (${AWS_REGION})"
echo " Account : ${ACCOUNT_ID}"
echo " StateBkt: ${BUCKET_NAME}"
echo " IncidBkt: ${INCIDENTS_BUCKET}"
echo " LockTbl : ${LOCK_TABLE}"
echo "============================================================"

# 1. S3 State Bucket (idempotent)
ensure_bucket_exists "${BUCKET_NAME}"

echo "[S3] Ensuring versioning, AES256 encryption, public access blocks, and 30d noncurrent lifecycle..."
aws "${AWS_ARGS[@]}" s3api put-bucket-versioning \
  --bucket "${BUCKET_NAME}" \
  --versioning-configuration Status=Enabled

aws "${AWS_ARGS[@]}" s3api put-bucket-encryption \
  --bucket "${BUCKET_NAME}" \
  --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'

aws "${AWS_ARGS[@]}" s3api put-public-access-block \
  --bucket "${BUCKET_NAME}" \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

aws "${AWS_ARGS[@]}" s3api put-bucket-lifecycle-configuration \
  --bucket "${BUCKET_NAME}" \
  --lifecycle-configuration '{"Rules":[{"ID":"expire-noncurrent-tfstate-versions-30d","Status":"Enabled","Filter":{"Prefix":""},"NoncurrentVersionExpiration":{"NoncurrentDays":30}}]}'

# 1b. S3 Incidents Bucket (idempotent; managed here because Learner Lab SCP denies s3:GetBucketObjectLockConfiguration)
ensure_bucket_exists "${INCIDENTS_BUCKET}"
echo "[S3] Ensuring AES256 encryption, public access blocks, and 30d incidents/ expiration on '${INCIDENTS_BUCKET}'..."
aws "${AWS_ARGS[@]}" s3api put-bucket-encryption \
  --bucket "${INCIDENTS_BUCKET}" \
  --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'

aws "${AWS_ARGS[@]}" s3api put-public-access-block \
  --bucket "${INCIDENTS_BUCKET}" \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

aws "${AWS_ARGS[@]}" s3api put-bucket-lifecycle-configuration \
  --bucket "${INCIDENTS_BUCKET}" \
  --lifecycle-configuration '{"Rules":[{"ID":"expire-incidents-30d","Status":"Enabled","Filter":{"Prefix":"incidents/"},"Expiration":{"Days":30}}]}'

# 2. DynamoDB Lock Table (idempotent)
set +e
ddb_out="$(aws "${AWS_ARGS[@]}" dynamodb describe-table --table-name "${LOCK_TABLE}" --output json 2>&1)"
ddb_rc=$?
set -e

if [[ "${ddb_rc}" -eq 0 ]]; then
  ddb_status="$(echo "${ddb_out}" | jq -r '.Table.TableStatus')"
  echo "[DynamoDB] Table '${LOCK_TABLE}' already exists (status=${ddb_status})."
elif echo "${ddb_out}" | grep -q "ResourceNotFoundException"; then
  echo "[DynamoDB] Creating lock table '${LOCK_TABLE}' (PAY_PER_REQUEST, LockID:S)..."
  create_ddb_out="$(aws "${AWS_ARGS[@]}" dynamodb create-table \
    --table-name "${LOCK_TABLE}" \
    --attribute-definitions AttributeName=LockID,AttributeType=S \
    --key-schema AttributeName=LockID,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST \
    --output json 2>&1)" || {
    check_auth_error "${create_ddb_out}" "dynamodb create-table"
    echo "ERROR: create-table failed: ${create_ddb_out}" >&2
    exit 1
  }
  echo "[DynamoDB] Waiting for '${LOCK_TABLE}' to become ACTIVE..."
  aws "${AWS_ARGS[@]}" dynamodb wait table-exists --table-name "${LOCK_TABLE}"
  echo "[DynamoDB] Table '${LOCK_TABLE}' is ACTIVE."
else
  check_auth_error "${ddb_out}" "dynamodb describe-table"
  echo "ERROR: describe-table failed: ${ddb_out}" >&2
  exit 1
fi

# 3. Verification summary
echo ""
echo "------------------------------------------------------------"
echo " Verification"
echo "------------------------------------------------------------"
ver_status="$(aws "${AWS_ARGS[@]}" s3api get-bucket-versioning --bucket "${BUCKET_NAME}" --query 'Status' --output text)"
enc_algo="$(aws "${AWS_ARGS[@]}" s3api get-bucket-encryption --bucket "${BUCKET_NAME}" --query 'ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm' --output text)"
pab_json="$(aws "${AWS_ARGS[@]}" s3api get-public-access-block --bucket "${BUCKET_NAME}" --query 'PublicAccessBlockConfiguration' --output json)"
lc_days="$(aws "${AWS_ARGS[@]}" s3api get-bucket-lifecycle-configuration --bucket "${BUCKET_NAME}" --query 'Rules[0].NoncurrentVersionExpiration.NoncurrentDays' --output text)"
ddb_verify="$(aws "${AWS_ARGS[@]}" dynamodb describe-table --table-name "${LOCK_TABLE}" --query '{Status:Table.TableStatus,BillingMode:Table.BillingModeSummary.BillingMode,KeySchema:Table.KeySchema}' --output json)"

echo "S3 Versioning : ${ver_status}"
echo "S3 Encryption : ${enc_algo}"
echo "S3 PublicBlock: $(echo "${pab_json}" | jq -c '.')"
echo "S3 Lifecycle  : NoncurrentVersionExpiration=${lc_days}d"

inc_enc="$(aws "${AWS_ARGS[@]}" s3api get-bucket-encryption --bucket "${INCIDENTS_BUCKET}" --query 'ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm' --output text)"
inc_pab="$(aws "${AWS_ARGS[@]}" s3api get-public-access-block --bucket "${INCIDENTS_BUCKET}" --query 'PublicAccessBlockConfiguration' --output json)"
inc_lc="$(aws "${AWS_ARGS[@]}" s3api get-bucket-lifecycle-configuration --bucket "${INCIDENTS_BUCKET}" --query 'Rules[0].{ID:ID,Prefix:Filter.Prefix,Days:Expiration.Days,Status:Status}' --output json)"
echo "Incidents Enc : ${inc_enc}"
echo "Incidents PAB : $(echo "${inc_pab}" | jq -c '.')"
echo "Incidents LC  : $(echo "${inc_lc}" | jq -c '.')"
echo "DynamoDB Table: $(echo "${ddb_verify}" | jq -c '.')"
echo "============================================================"
