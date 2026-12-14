#!/bin/bash
# Bootstrap IAM Role + Policy for GitHub Actions OIDC
# Usage: ./04-iam-role.sh [role_name] [policy_name] [tf_state_bucket] [github_org] [github_repo]
#   role_name: IAM role name (default: GitHubActionsRole)
#   policy_name: IAM policy name (default: GitHubActionsTodoAppPolicy)
#   tf_state_bucket: Terraform state bucket name (default: from SSM or prompt)
#   github_org: GitHub org/user (default: hoanganh-p)
#   github_repo: GitHub repo name (default: aws-3-tier-ha-infrastructure)

set -euo pipefail

readonly ROLE_NAME="${1:-GitHubActionsRole}"
readonly POLICY_NAME="${2:-GitHubActionsTodoAppPolicy}"
readonly TF_STATE_BUCKET="${3:-}"
readonly GITHUB_ORG="${4:-hoanganh-p}"
readonly GITHUB_REPO="${5:-aws-3-tier-ha-infrastructure}"
readonly ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"

echo "=== IAM Role + Policy Bootstrap ==="
echo "Account:      $ACCOUNT_ID"
echo "Role:         $ROLE_NAME"
echo "Policy:       $POLICY_NAME"
echo "TF Bucket:    $TF_STATE_BUCKET"
echo "GitHub Org:   $GITHUB_ORG"
echo "GitHub Repo:  $GITHUB_REPO"
echo ""

# Get TF_STATE_BUCKET if not provided
if [[ -z "$TF_STATE_BUCKET" ]]; then
  if [[ -f "$PROJECT_ROOT/terraform/backend.hcl" ]]; then
    TF_STATE_BUCKET=$(grep '^bucket' "$PROJECT_ROOT/terraform/backend.hcl" | cut -d'=' -f2 | tr -d ' "')
    echo "✓ Read TF_STATE_BUCKET from backend.hcl: $TF_STATE_BUCKET"
  else
    read -rp "Enter Terraform state bucket name: " TF_STATE_BUCKET
  fi
fi

if [[ -z "$TF_STATE_BUCKET" ]]; then
  echo "✗ TF_STATE_BUCKET is required"
  exit 1
fi

# 1. Create/Update Role
echo ""
echo "--- Creating/Updating IAM Role ---"

TRUST_POLICY=$(cat <<EOF
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": {
      "Federated": "arn:aws:iam::${ACCOUNT_ID}:oidc-provider/token.actions.githubusercontent.com"
    },
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": {
        "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
      },
      "StringLike": {
        "token.actions.githubusercontent.com:sub": [
          "repo:${GITHUB_ORG}/${GITHUB_REPO}:ref:refs/heads/main",
          "repo:${GITHUB_ORG}/${GITHUB_REPO}:ref:refs/heads/dev"
        ]
      }
    }
  }]
}
EOF
)

if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  echo "✓ Role exists, updating trust policy..."
  aws iam update-assume-role-policy \
    --role-name "$ROLE_NAME" \
    --policy-document "$TRUST_POLICY"
else
  echo "Creating role: $ROLE_NAME"
  aws iam create-role \
    --role-name "$ROLE_NAME" \
    --assume-role-policy-document "$TRUST_POLICY" \
    --description "GitHub Actions OIDC role for todo-app deployment"
  echo "✓ Created role: $ROLE_NAME"
fi

# 2. Create/Update Policy
echo ""
echo "--- Creating/Updating IAM Policy ---"

PERMISSIONS_POLICY=$(cat <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "TerraformState",
      "Effect": "Allow",
      "Action": [
        "s3:ListBucket",
        "s3:GetObject",
        "s3:PutObject",
        "s3:DeleteObject"
      ],
      "Resource": [
        "arn:aws:s3:::${TF_STATE_BUCKET}",
        "arn:aws:s3:::${TF_STATE_BUCKET}/*"
      ]
    },
    {
      "Sid": "DynamoDBLocks",
      "Effect": "Allow",
      "Action": [
        "dynamodb:GetItem",
        "dynamodb:PutItem",
        "dynamodb:DeleteItem"
      ],
      "Resource": "arn:aws:dynamodb:us-east-1:${ACCOUNT_ID}:table/terraform-locks"
    },
    {
      "Sid": "EC2Resources",
      "Effect": "Allow",
      "Action": [
        "ec2:Describe*",
        "ec2:CreateLaunchTemplate",
        "ec2:DeleteLaunchTemplate",
        "ec2:CreateKeyPair",
        "ec2:DeleteKeyPair",
        "ec2:ImportKeyPair"
      ],
      "Resource": "*"
    },
    {
      "Sid": "ASGResources",
      "Effect": "Allow",
      "Action": [
        "autoscaling:*"
      ],
      "Resource": "*"
    },
    {
      "Sid": "ALBResources",
      "Effect": "Allow",
      "Action": [
        "elasticloadbalancing:*"
      ],
      "Resource": "*"
    },
    {
      "Sid": "RDSResources",
      "Effect": "Allow",
      "Action": [
        "rds:*"
      ],
      "Resource": "*"
    },
    {
      "Sid": "S3CloudFront",
      "Effect": "Allow",
      "Action": [
        "s3:*",
        "cloudfront:*"
      ],
      "Resource": "*"
    },
    {
      "Sid": "IAMResources",
      "Effect": "Allow",
      "Action": [
        "iam:CreateRole",
        "iam:DeleteRole",
        "iam:AttachRolePolicy",
        "iam:DetachRolePolicy",
        "iam:PutRolePolicy",
        "iam:DeleteRolePolicy",
        "iam:GetRole",
        "iam:PassRole",
        "iam:CreateInstanceProfile",
        "iam:DeleteInstanceProfile",
        "iam:AddRoleToInstanceProfile",
        "iam:RemoveRoleFromInstanceProfile"
      ],
      "Resource": "*"
    },
    {
      "Sid": "ECRPublic",
      "Effect": "Allow",
      "Action": [
        "ecr-public:*"
      ],
      "Resource": "*"
    },
    {
      "Sid": "SSMParameters",
      "Effect": "Allow",
      "Action": [
        "ssm:GetParameter",
        "ssm:GetParameters",
        "ssm:PutParameter",
        "ssm:DeleteParameter"
      ],
      "Resource": "arn:aws:ssm:us-east-1:${ACCOUNT_ID}:parameter/todo-app/*"
    },
    {
      "Sid": "CloudWatch",
      "Effect": "Allow",
      "Action": [
        "cloudwatch:*",
        "logs:*"
      ],
      "Resource": "*"
    },
    {
      "Sid": "SNS",
      "Effect": "Allow",
      "Action": [
        "sns:CreateTopic",
        "sns:DeleteTopic",
        "sns:Subscribe",
        "sns:Publish"
      ],
      "Resource": "*"
    }
  ]
}
EOF
)

POLICY_ARN="arn:aws:iam::${ACCOUNT_ID}:policy/${POLICY_NAME}"

if aws iam get-policy --policy-arn "$POLICY_ARN" >/dev/null 2>&1; then
  echo "✓ Policy exists, creating new version..."
  aws iam create-policy-version \
    --policy-arn "$POLICY_ARN" \
    --policy-document "$PERMISSIONS_POLICY" \
    --set-as-default >/dev/null
  echo "✓ Updated policy: $POLICY_NAME"
else
  echo "Creating policy: $POLICY_NAME"
  aws iam create-policy \
    --policy-name "$POLICY_NAME" \
    --policy-document "$PERMISSIONS_POLICY" >/dev/null
  echo "✓ Created policy: $POLICY_NAME"
fi

# 3. Attach policy to role
echo ""
echo "--- Attaching policy to role ---"
aws iam attach-role-policy \
  --role-name "$ROLE_NAME" \
  --policy-arn "$POLICY_ARN"
echo "✓ Attached policy to role"

# 4. Output role ARN
ROLE_ARN=$(aws iam get-role --role-name "$ROLE_NAME" --query 'Role.Arn' --output text)
echo ""
echo "=== Done ==="
echo "Role ARN: $ROLE_ARN"
echo ""
echo "Next: Set GitHub variable AWS_ROLE_TO_ASSUME=$ROLE_ARN"