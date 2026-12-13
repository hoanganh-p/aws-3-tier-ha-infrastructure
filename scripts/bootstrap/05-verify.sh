#!/bin/bash
# Verify all bootstrap resources exist and are configured correctly
# Usage: ./05-verify.sh [account_id] [region]

set -euo pipefail

readonly ACCOUNT_ID="${1:-$(aws sts get-caller-identity --query Account --output text)}"
readonly AWS_REGION="${2:-${AWS_REGION:-us-east-1}}"
readonly STATE_BUCKET="todo-app-terraform-state-${ACCOUNT_ID}"
readonly LOCK_TABLE="terraform-locks"
readonly REPO_NAME="todo-app-backend"
readonly KEY_NAME="todo-app-key"
readonly ROLE_NAME="GitHubActionsRole"
readonly POLICY_NAME="GitHubActionsTodoAppPolicy"

echo "=== Bootstrap Verification ==="
echo "Account: $ACCOUNT_ID"
echo "Region:  $AWS_REGION"
echo ""

ALL_OK=true

check() {
  local name="$1"
  local cmd="$2"
  if eval "$cmd" >/dev/null 2>&1; then
    echo "✓ $name"
    return 0
  else
    echo "✗ $name"
    ALL_OK=false
    return 1
  fi
}

# 1. Terraform backend
echo "--- Terraform Backend ---"
check "S3 bucket ($STATE_BUCKET)" "aws s3api head-bucket --bucket $STATE_BUCKET"
check "Bucket versioning" "aws s3api get-bucket-versioning --bucket $STATE_BUCKET --query 'Status' --output text | grep -q Enabled"
check "Bucket public access blocked" "aws s3api get-public-access-block --bucket $STATE_BUCKET --query 'PublicAccessBlockConfiguration.BlockPublicAcls' --output text | grep -q true"
check "Bucket encryption" "aws s3api get-bucket-encryption --bucket $STATE_BUCKET --query 'ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm' --output text | grep -q AES256"
check "DynamoDB lock table ($LOCK_TABLE)" "aws dynamodb describe-table --table-name $LOCK_TABLE --region $AWS_REGION --query 'Table.TableStatus' --output text | grep -q ACTIVE"

# 2. ECR Public
echo ""
echo "--- ECR Public ---"
check "Repository ($REPO_NAME)" "aws ecr-public describe-repositories --repository-names $REPO_NAME --region us-east-1"

# Get registry alias
REGISTRY_ALIAS=$(aws ecr-public describe-registries --region us-east-1 --query 'registries[0].registryAlias' --output text 2>/dev/null || echo "")
if [[ -n "$REGISTRY_ALIAS" ]]; then
  echo "✓ Registry alias: $REGISTRY_ALIAS"
else
  echo "✗ Registry alias"
  ALL_OK=false
fi

# 3. EC2 Key Pair
echo ""
echo "--- EC2 Key Pair ---"
check "Key pair ($KEY_NAME)" "aws ec2 describe-key-pairs --key-names $KEY_NAME --region $AWS_REGION"

# 4. IAM Role + Policy
echo ""
echo "--- IAM Role & Policy ---"
check "Role ($ROLE_NAME)" "aws iam get-role --role-name $ROLE_NAME"
check "Trust policy valid" "aws iam get-role --role-name $ROLE_NAME --query 'Role.AssumeRolePolicyDocument' --output json | jq -e '.Statement[0].Effect == \"Allow\"'"
check "Policy ($POLICY_NAME)" "aws iam get-policy --policy-arn arn:aws:iam::$ACCOUNT_ID:policy/$POLICY_NAME"
check "Policy attached to role" "aws iam list-attached-role-policies --role-name $ROLE_NAME --query 'AttachedPolicies[?PolicyName==\`$POLICY_NAME\`]' --output text | grep -q $POLICY_NAME"

# 5. Role ARN output
echo ""
echo "--- Outputs ---"
ROLE_ARN=$(aws iam get-role --role-name "$ROLE_NAME" --query 'Role.Arn' --output text 2>/dev/null || echo "")
if [[ -n "$ROLE_ARN" ]]; then
  echo "AWS_ROLE_TO_ASSUME=$ROLE_ARN"
  echo "TF_STATE_BUCKET=$STATE_BUCKET"
  echo "ECR_REPOSITORY=$REGISTRY_ALIAS"
  echo "ECR_PUBLIC_REGISTRY_ID=$ACCOUNT_ID"
  echo "KEY_PAIR_NAME=$KEY_NAME"
fi

# Summary
echo ""
echo "=== Summary ==="
if [[ "$ALL_OK" == "true" ]]; then
  echo "✓ All checks passed!"
  exit 0
else
  echo "✗ Some checks failed"
  exit 1
fi