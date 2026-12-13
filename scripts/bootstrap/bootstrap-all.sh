#!/bin/bash
# Bootstrap all AWS resources for todo-app CI/CD
# Usage: ./bootstrap-all.sh [github_org] [github_repo]
#   github_org: GitHub org/user (default: hoanganh-p)
#   github_repo: GitHub repo name (default: aws-3-tier-ha-infrastructure)

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly GITHUB_ORG="${1:-hoanganh-p}"
readonly GITHUB_REPO="${2:-aws-3-tier-ha-infrastructure}"

echo "========================================"
echo "  TodoApp Bootstrap - All Resources"
echo "========================================"
echo "GitHub: $GITHUB_ORG/$GITHUB_REPO"
echo ""

# Check AWS credentials
if ! aws sts get-caller-identity >/dev/null 2>&1; then
  echo "✗ AWS credentials not configured"
  echo "  Run: aws configure  OR  aws sso login"
  exit 1
fi

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
echo "✓ AWS Account: $ACCOUNT_ID"
echo ""

# Run each bootstrap script
run_step() {
  local script="$1"
  local name="$2"
  echo "========================================"
  echo "  $name"
  echo "========================================"
  if bash "$SCRIPT_DIR/$script"; then
    echo "✓ $name completed"
  else
    echo "✗ $name failed"
    exit 1
  fi
  echo ""
}

run_step "01-terraform-backend.sh" "Terraform Backend (S3 + DynamoDB)"
run_step "02-ecr-repo.sh" "ECR Public Repository"
run_step "03-key-pair.sh" "EC2 Key Pair"
run_step "04-iam-role.sh" "IAM Role + Policy" "$GITHUB_ORG" "$GITHUB_REPO"
run_step "05-verify.sh" "Verification"

echo "========================================"
echo "  All Bootstrap Steps Completed! 🎉"
echo "========================================"
echo ""
echo "Next steps:"
echo "1. Add GitHub Repository Variables (Settings → Secrets and variables → Actions → Variables):"
echo "   - TF_STATE_BUCKET"
echo "   - AWS_ROLE_TO_ASSUME"
echo "   - ECR_REPOSITORY"
echo "   - ECR_PUBLIC_REGISTRY_ID"
echo "   - KEY_PAIR_NAME"
echo "   - alarm_email (optional)"
echo ""
echo "2. Push to main to trigger CI/CD:"
echo "   git push origin main"
echo ""
echo "3. Monitor: GitHub Actions → CI - Build & Test"