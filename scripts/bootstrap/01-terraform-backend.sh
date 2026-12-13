#!/bin/bash
# Bootstrap Terraform backend (S3 bucket + DynamoDB lock table)
# Usage: ./01-terraform-backend.sh [account_id] [region]
#   account_id: AWS Account ID (default: from STS)
#   region: AWS region (default: us-east-1)

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly AWS_REGION="${2:-${AWS_REGION:-us-east-1}}"
readonly ACCOUNT_ID="${1:-$(aws sts get-caller-identity --query Account --output text)}"
readonly STATE_BUCKET="todo-app-terraform-state-${ACCOUNT_ID}"
readonly LOCK_TABLE="terraform-locks"

echo "=== Terraform Backend Bootstrap ==="
echo "Account: $ACCOUNT_ID"
echo "Region:  $AWS_REGION"
echo "Bucket:  $STATE_BUCKET"
echo "Table:   $LOCK_TABLE"
echo ""

# S3 bucket
if aws s3api head-bucket --bucket "$STATE_BUCKET" 2>/dev/null; then
  echo "✓ Terraform state bucket already exists: $STATE_BUCKET"
else
  echo "Creating S3 bucket: $STATE_BUCKET"
  if [[ "$AWS_REGION" == "us-east-1" ]]; then
    aws s3api create-bucket --bucket "$STATE_BUCKET" --region "$AWS_REGION"
  else
    aws s3api create-bucket \
      --bucket "$STATE_BUCKET" \
      --region "$AWS_REGION" \
      --create-bucket-configuration LocationConstraint="$AWS_REGION"
  fi
  echo "✓ Created bucket: $STATE_BUCKET"
fi

# Versioning
aws s3api put-bucket-versioning \
  --bucket "$STATE_BUCKET" \
  --versioning-configuration Status=Enabled
echo "✓ Versioning enabled"

# Public access block
aws s3api put-public-access-block \
  --bucket "$STATE_BUCKET" \
  --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
echo "✓ Public access blocked"

# Encryption
aws s3api put-bucket-encryption \
  --bucket "$STATE_BUCKET" \
  --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
echo "✓ Encryption enabled (AES256)"

# DynamoDB lock table
if aws dynamodb describe-table --table-name "$LOCK_TABLE" --region "$AWS_REGION" >/dev/null 2>&1; then
  echo "✓ DynamoDB lock table already exists: $LOCK_TABLE"
else
  echo "Creating DynamoDB table: $LOCK_TABLE"
  aws dynamodb create-table \
    --table-name "$LOCK_TABLE" \
    --attribute-definitions AttributeName=LockID,AttributeType=S \
    --key-schema AttributeName=LockID,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST \
    --region "$AWS_REGION" >/dev/null

  # Wait for table to be active
  aws dynamodb wait table-exists --table-name "$LOCK_TABLE" --region "$AWS_REGION"
  echo "✓ Created table: $LOCK_TABLE"
fi

# Write backend.hcl (local only, not committed)
cat > "$PROJECT_ROOT/terraform/backend.hcl" <<EOF
bucket         = "$STATE_BUCKET"
key            = "todo-app-ec2/terraform.tfstate"
region         = "$AWS_REGION"
dynamodb_table = "$LOCK_TABLE"
encrypt        = true
EOF
echo "✓ Written backend.hcl to terraform/backend.hcl"

echo ""
echo "=== Done ==="
echo "State bucket:  $STATE_BUCKET"
echo "Lock table:    $LOCK_TABLE"
echo "Backend config: $PROJECT_ROOT/terraform/backend.hcl"
echo ""
echo "Next: Set GitHub variable TF_STATE_BUCKET=$STATE_BUCKET"