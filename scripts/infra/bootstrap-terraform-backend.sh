#!/bin/bash
set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly AWS_REGION="${AWS_REGION:-us-east-1}"
readonly ACCOUNT_ID="${1:-$(aws sts get-caller-identity --query Account --output text)}"
readonly STATE_BUCKET="todo-app-terraform-state-${ACCOUNT_ID}"
readonly LOCK_TABLE="terraform-locks"

if aws s3api head-bucket --bucket "$STATE_BUCKET" 2>/dev/null; then
  echo "Terraform state bucket already exists: $STATE_BUCKET"
else
  if [[ "$AWS_REGION" == "us-east-1" ]]; then
    aws s3api create-bucket --bucket "$STATE_BUCKET" --region "$AWS_REGION"
  else
    aws s3api create-bucket \
      --bucket "$STATE_BUCKET" \
      --region "$AWS_REGION" \
      --create-bucket-configuration LocationConstraint="$AWS_REGION"
  fi
  echo "Created Terraform state bucket: $STATE_BUCKET"
fi

aws s3api put-bucket-versioning \
  --bucket "$STATE_BUCKET" \
  --versioning-configuration Status=Enabled

aws s3api put-public-access-block \
  --bucket "$STATE_BUCKET" \
  --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

aws s3api put-bucket-encryption \
  --bucket "$STATE_BUCKET" \
  --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'

aws dynamodb describe-table --table-name "$LOCK_TABLE" --region "$AWS_REGION" >/dev/null 2>&1 ||
  aws dynamodb create-table \
    --table-name "$LOCK_TABLE" \
    --attribute-definitions AttributeName=LockID,AttributeType=S \
    --key-schema AttributeName=LockID,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST \
    --region "$AWS_REGION" >/dev/null

cat > "$PROJECT_ROOT/terraform/backend.hcl" <<EOF
bucket         = "$STATE_BUCKET"
key            = "todo-app-ec2/terraform.tfstate"
region         = "$AWS_REGION"
dynamodb_table = "$LOCK_TABLE"
encrypt        = true
EOF

echo "Terraform backend bootstrap complete:"
echo "  Bucket: $STATE_BUCKET"
echo "  Lock table: $LOCK_TABLE"
echo "  Backend config: $PROJECT_ROOT/terraform/backend.hcl"
