# High-Availability 3-Tier Web Infrastructure on AWS

## Project Overview

Designed and automated a highly available 3-tier AWS infrastructure using Terraform, Docker, and GitHub Actions, featuring auto-scaling compute resources, managed database services, secure networking, and automated CI/CD deployment.

The infrastructure provisions:

- **Frontend** — Static assets (React SPA) hosted on S3, delivered globally via CloudFront CDN
- **API** — Containerized REST API running on EC2 instances in an Auto Scaling Group behind an Application Load Balancer
- **Database** — PostgreSQL on Amazon RDS with Multi-AZ for high availability
- **Security** — AWS WAF with managed rules and rate limiting; secrets managed via SSM Parameter Store
- **Observability** — CloudWatch dashboards, custom metrics, and alarms with SNS notifications
- **Networking** — Multi-AZ VPC with public, private app, and private database subnets; per-AZ NAT Gateways

| Area | Technologies |
| --- | --- |
| Frontend | React 18, Vite |
| Backend | Go 1.23, Gin, Docker |
| API and compute | Application Load Balancer, EC2 Auto Scaling Group, Docker |
| Data and secrets | Amazon RDS PostgreSQL, AWS SSM Parameter Store (SecureString) |
| Frontend hosting | Amazon S3, CloudFront |
| Infrastructure and CI/CD | Terraform, GitHub Actions, GitHub OIDC, Amazon ECR Public |
| Local development | Docker Compose |

## Architecture Diagram

![Architecture overview](docs/images/architecture-overview.png)

```text
Browser → CloudFront → S3 (Static Frontend)
                    → /api/* → ALB → EC2 ASG (Private Subnets) → RDS PostgreSQL (Private DB Subnets)
```

## Repository Structure

```text
.
├── .github/
│   ├── workflows/          # CI/CD pipelines (ci.yml, cd.yml, destroy.yml)
│   └── iam/                # IAM trust policy & permissions policy for GitHub OIDC
├── backend/                # Go/Gin REST API
│   ├── Dockerfile          # Multi-stage build (dev/prod targets)
│   ├── go.mod / go.sum
│   └── src/                # Application source
├── frontend/               # React 18 + Vite SPA
│   ├── Dockerfile          # Multi-stage build
│   ├── package.json
│   └── src/                # Components, services, styles
├── scripts/
│   ├── bootstrap/          # One-time AWS resource setup (01-terraform-backend.sh ... 05-verify.sh, bootstrap-all.sh)
│   ├── deploy/             # Deploy, rollback, health-check via SSM
│   ├── infra/              # Terraform validation, drift detection
│   ├── monitoring/         # Log fetching, health checks
│   └── ops/                # Cleanup, secret rotation, backup
├── terraform/
│   ├── environments/       # prod.tfvars (dev.tfvars optional)
│   └── modules/            # 9 reusable modules: vpc, alb, asg, rds, iam, security, s3_cloudfront, waf, monitoring
├── docs/                   # 10 guides + 3 ADRs
│   ├── 01-architecture.md
│   ├── 02-infrastructure-iac.md
│   ├── 03-security-secrets.md
│   ├── 04-cicd-pipeline.md
│   ├── 05-operations-monitoring.md
│   ├── 06-github-actions-setup.md
│   ├── 07-disaster-recovery.md
│   ├── 08-testing.md
│   ├── 09-cost-estimation.md
│   ├── 10-runbook.md
│   ├── adr/
│   └── images/
├── compose.yml             # Base Docker Compose
├── compose.prod.yml        # Production overrides (ECR images, restart policies)
├── compose.override.yml    # Local overrides (git-ignored, from example)
├── compose.override.yml.example
├── .env.example
├── Makefile                # Common operations (validate, test, deploy, rollback, health-check)
└── .gitignore
```

## Prerequisites

**Local development**

- Git
- Docker with Docker Compose
- Go 1.23+ (optional, for running backend outside Docker)
- Node.js 20+ and npm (optional, for running frontend outside Docker)

**AWS deployment**

- AWS account with admin permissions
- AWS CLI configured
- Terraform ≥ 1.9
- Terraform state S3 bucket and DynamoDB lock table (created by bootstrap script)
- ECR Public repository (created by bootstrap script)
- GitHub OIDC / IAM configuration (created by bootstrap script)
- EC2 Key Pair (created by bootstrap script)

See [GitHub Actions Setup](docs/06-github-actions-setup.md) for the complete setup steps and required permissions.

## Setup & Deployment

**Run locally**

From the repository root:

```bash
cp .env.example .env
docker compose up --build -d
```

- Frontend: [http://localhost:3000](http://localhost:3000)
- Backend API: [http://localhost:8080](http://localhost:8080)
- Health check: [http://localhost:8080/health](http://localhost:8080/health)
- Database Adminer: [http://localhost:8081](http://localhost:8081)

Stop containers with `docker compose down`. To remove local data, run `docker compose down -v`.

**Validate and test**

```bash
make validate    # Terraform fmt, validate, TFLint, Checkov
make test        # Go tests + golangci-lint, frontend lint
```

**Bootstrap AWS resources (run once per account)**

```bash
./scripts/bootstrap/bootstrap-all.sh
```

This creates all required AWS resources and outputs the GitHub variables you need to configure. See [GitHub Actions Setup](docs/06-github-actions-setup.md) for details.

**CI/CD**

Pull requests run CI checks (Terraform, Go, frontend, security scanning). A successful CI run for a push to `main` triggers CD: Terraform apply, Docker image build/push to ECR, SSM-based rolling deployment to ASG instances, and post-deploy health checks. The `production` GitHub environment can gate the apply step with required reviewers.

**Deploy to AWS**

Before deploying, complete the AWS and GitHub setup in [GitHub Actions Setup](docs/06-github-actions-setup.md). Configure the required repository variables (`AWS_ROLE_TO_ASSUME`, `TF_STATE_BUCKET`, `ECR_REPOSITORY`, `ECR_PUBLIC_REGISTRY_ID`, `KEY_PAIR_NAME`, optional `alarm_email`).

**Deploy through GitHub Actions**

Push or merge to `main`. After CI succeeds, the CD workflow applies infrastructure and deploys the application. A configured `production` environment reviewer can gate the apply.

**Deploy manually (local Terraform)**

```bash
make bootstrap-state
cd terraform
terraform init -reconfigure -backend-config=backend.hcl
terraform plan -var-file=environments/prod.tfvars -var="ecr_repository_id=<ECR-Public-alias>"
terraform apply -var-file=environments/prod.tfvars -var="ecr_repository_id=<ECR-Public-alias>"
```

- Use `environments/prod.tfvars` for production configuration
- For development, create a `dev.tfvars` with settings like `nat_gateways=0`, `db_multi_az=false`
- `make bootstrap-state` creates `terraform/backend.hcl` (local-only, git-ignored)

**Operations**

```bash
make deploy ENV=production TAG=<image-tag>       # Deploy via SSM to ASG
make rollback ENV=production TAG=<previous-tag>  # Rollback to previous version
make health-check ENV=production                 # Verify all components (ALB, API, Frontend, ASG, RDS, SSM)
```

**Remove AWS resources**

Use the manually triggered **Destroy Infrastructure** workflow in GitHub Actions, or run `terraform destroy` from the production environment. Review the destroy plan before approval. The state backend (S3 + DynamoDB) and ECR repository are retained by default.

## Documentation

- [Architecture](docs/01-architecture.md)
- [Infrastructure and IaC](docs/02-infrastructure-iac.md)
- [Security and Secrets](docs/03-security-secrets.md)
- [CI/CD Pipeline](docs/04-cicd-pipeline.md)
- [Operations and Monitoring](docs/05-operations-monitoring.md)
- [GitHub Actions Setup](docs/06-github-actions-setup.md)
- [Disaster Recovery](docs/07-disaster-recovery.md)
- [Testing](docs/08-testing.md)
- [Cost Estimation](docs/09-cost-estimation.md)
- [Runbook](docs/10-runbook.md)
- [Architecture Decision Records](docs/adr/README.md)