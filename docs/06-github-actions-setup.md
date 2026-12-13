# GitHub Actions Setup Guide

Complete step-by-step setup for CI/CD pipeline to deploy to AWS.

## Prerequisites

- AWS CLI configured with admin permissions
- GitHub repository with Actions enabled
- Domain in Route 53 (optional, for custom HTTPS)

---

## 1. Create Terraform State Backend

Run once per AWS account to create S3 bucket + DynamoDB lock table:

```bash
# Unique bucket name (must be globally unique)
BUCKET_NAME="my-terraform-state-bucket-$(date +%s)"

# Create S3 bucket
aws s3api create-bucket \
  --bucket "$BUCKET_NAME" \
  --region us-east-1

# Enable versioning (required for state recovery)
aws s3api put-bucket-versioning \
  --bucket "$BUCKET_NAME" \
  --versioning-configuration Status=Enabled

# Enable server-side encryption
aws s3api put-bucket-encryption \
  --bucket "$BUCKET_NAME" \
  --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'

# Block public access
aws s3api put-public-access-block \
  --bucket "$BUCKET_NAME" \
  --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

# Create DynamoDB lock table
aws dynamodb create-table \
  --table-name terraform-locks \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST \
  --region us-east-1

echo "TF_STATE_BUCKET=$BUCKET_NAME"
```

**Output:** Note the bucket name for GitHub variable `TF_STATE_BUCKET`.

---

## 2. Create GitHub OIDC IAM Role

This role allows GitHub Actions to assume AWS permissions without storing access keys.

### 2.1 Create trust policy

Save as `github-oidc-trust-policy.json`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::${AWS_ACCOUNT_ID}:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
        },
        "StringLike": {
          "token.actions.githubusercontent.com:sub": "repo:${GITHUB_ORG}/${GITHUB_REPO}:*"
        }
      }
    }
  ]
}
```

Replace:
- `${AWS_ACCOUNT_ID}` — your 12-digit AWS account ID
- `${GITHUB_ORG}` — your GitHub username/org
- `${GITHUB_REPO}` — repository name

### 2.2 Create the role

```bash
aws iam create-role \
  --role-name GitHubActionsRole \
  --assume-role-policy-document file://github-oidc-trust-policy.json \
  --description "GitHub Actions OIDC role for todo-app deployment"
```

### 2.3 Attach permissions

**Option A: Broad (AdministratorAccess) — for quick setup**
```bash
aws iam attach-role-policy \
  --role-name GitHubActionsRole \
  --policy-arn arn:aws:iam::aws:policy/AdministratorAccess
```

**Option B: Least-privilege — create custom policy**

Create `github-actions-policy.json`:

```json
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
      "Resource": "arn:aws:dynamodb:us-east-1:${AWS_ACCOUNT_ID}:table/terraform-locks"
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
      "Resource": "arn:aws:ssm:us-east-1:${AWS_ACCOUNT_ID}:parameter/todo-app/*"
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
```

Then:
```bash
aws iam create-policy \
  --policy-name GitHubActionsTodoAppPolicy \
  --policy-document file://github-actions-policy.json

aws iam attach-role-policy \
  --role-name GitHubActionsRole \
  --policy-arn arn:aws:iam::${AWS_ACCOUNT_ID}:policy/GitHubActionsTodoAppPolicy
```

### 2.4 Get Role ARN

```bash
aws iam get-role --role-name GitHubActionsRole --query 'Role.Arn' --output text
```

**Output:** Use for GitHub variable `AWS_ROLE_TO_ASSUME`.

---

## 3. Create ECR Public Repository

```bash
# Create public repository for backend image
aws ecr-public create-repository \
  --repository-name todo-app-backend \
  --region us-east-1

# Get registry alias (ECR_REPOSITORY)
aws ecr-public describe-registries \
  --region us-east-1 \
  --query 'registries[0].registryAlias' \
  --output text
```

**Output:**
- `ECR_REPOSITORY` — the registry alias (e.g., `abc123def456`)

---

## 4. Create EC2 Key Pair

```bash
aws ec2 create-key-pair \
  --key-name todo-app-key \
  --key-type rsa \
  --key-format pem \
  --query 'KeyMaterial' \
  --output text > todo-app-key.pem

chmod 400 todo-app-key.pem
```

**Output:** Save `todo-app-key.pem` securely. Use `todo-app-key` for GitHub variable `KEY_PAIR_NAME`.

---

## 5. Configure GitHub Repository Variables

Go to: **GitHub Repository → Settings → Secrets and variables → Actions → Variables**

Add each:

| Variable | Value | Source |
|----------|-------|--------|
| `TF_STATE_BUCKET` | `my-terraform-state-bucket-xyz` | Step 1 output |
| `AWS_ROLE_TO_ASSUME` | `arn:aws:iam::123456789012:role/GitHubActionsRole` | Step 2.4 output |
| `ECR_REPOSITORY` | `abc123def456` | Step 3 output |
| `KEY_PAIR_NAME` | `todo-app-key` | Step 4 |
| `alarm_email` | `your-email@example.com` | Optional (for SNS alarms) |

---

## 6. Verify Setup

### Local Terraform test
```bash
cd terraform

TF_STATE_BUCKET=<your-bucket> \
ECR_REPOSITORY=<your-ecr-alias> \
terraform init -upgrade -reconfigure \
  -backend-config="bucket=$TF_STATE_BUCKET" \
  -backend-config="key=todo-app-ec2/terraform.tfstate" \
  -backend-config="region=us-east-1" \
  -backend-config="dynamodb_table=terraform-locks" \
  -backend-config="encrypt=true"
```

### Trigger CI/CD
```bash
git push origin main
```

Check: **GitHub Actions → CI - Build & Test** workflow runs.

---

## Troubleshooting

| Error | Fix |
|-------|-----|
| `Error configuring Terraform AWS Provider: no valid credential sources` | Check `AWS_ROLE_TO_ASSUME` ARN, trust policy `sub` condition matches repo |
| `AccessDenied: User: arn:aws:sts::... is not authorized to perform: s3:PutObject` | Verify IAM policy has S3 permissions on correct bucket ARN |
| `terraform-locks` table not found | Create DynamoDB table in same region (us-east-1) |
| `OIDC provider not found` | Ensure GitHub OIDC provider exists in IAM (auto-created by AWS) |

---

## Security Notes

- Never commit AWS credentials to Git
- Rotate IAM role policies periodically
- Use least-privilege policies in production
- Enable MFA for AWS console access
- Review CloudTrail for AssumeRole events