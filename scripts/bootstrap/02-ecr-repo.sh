#!/bin/bash
# Bootstrap ECR Public repository for backend image
# Usage: ./02-ecr-repo.sh [region]
#   region: AWS region (default: us-east-1, must be us-east-1 for ECR Public)

set -euo pipefail

readonly AWS_REGION="${1:-${AWS_REGION:-us-east-1}}"
readonly REPO_NAME="todo-app-backend"

echo "=== ECR Public Repository Bootstrap ==="
echo "Region: $AWS_REGION"
echo "Repo:   $REPO_NAME"
echo ""

if [[ "$AWS_REGION" != "us-east-1" ]]; then
  echo "⚠ ECR Public only works in us-east-1. Forcing region to us-east-1."
fi

# Create repository
if aws ecr-public describe-repositories --repository-names "$REPO_NAME" --region us-east-1 >/dev/null 2>&1; then
  echo "✓ Repository already exists: $REPO_NAME"
else
  echo "Creating ECR Public repository: $REPO_NAME"
  aws ecr-public create-repository \
    --repository-name "$REPO_NAME" \
    --region us-east-1 >/dev/null
  echo "✓ Created repository: $REPO_NAME"
fi

# Get registry alias
REGISTRY_ALIAS=$(aws ecr-public describe-registries \
  --region us-east-1 \
  --query 'registries[0].registryAlias' \
  --output text)

echo ""
echo "=== Done ==="
echo "Registry alias (ECR_REPOSITORY): $REGISTRY_ALIAS"
echo "Image URI format: public.ecr.aws/$REGISTRY_ALIAS/$REPO_NAME:<tag>"
echo ""
echo "Next: Set GitHub variable ECR_REPOSITORY=$REGISTRY_ALIAS"
echo "      Set GitHub variable ECR_PUBLIC_REGISTRY_ID=$(aws sts get-caller-identity --query Account --output text)"