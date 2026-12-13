# Automated High-Availability 3-Tier Web Infrastructure on AWS

A full-stack Todo application deployed on AWS with Terraform, Docker and GitHub Actions.

## Architecture

![Architecture overview of the AWS 3-tier application](docs/images/architecture-overview.png)

- React frontend hosted in S3 and delivered through CloudFront.
- Go/Gin REST API running in Docker on EC2 instances.
- PostgreSQL provided by Amazon RDS.
- Application Load Balancer with an EC2 Auto Scaling Group.
- Infrastructure and secrets managed with Terraform and AWS SSM Parameter Store.
- AWS WAF protects CloudFront with managed rules and per-IP rate limiting.
- CloudWatch dashboards and alarms provide infrastructure and application visibility.
- Optional Route53 and ACM configuration supports a custom HTTPS domain.
- S3 with DynamoDB locking provides remote Terraform state storage.

```text
Browser -> CloudFront -> S3 (React)
                      -> /api/* -> ALB -> EC2 ASG -> RDS PostgreSQL
```

## Local development

```bash
cp .env.example .env
docker compose up --build
```

- Frontend: `http://localhost:3000`
- Backend: `http://localhost:8080`
- Database Adminer: `http://localhost:8081`

## Infrastructure

```bash
make bootstrap-state
cd terraform
terraform init -reconfigure -backend-config=backend.hcl
terraform plan -var-file=environments/prod.tfvars -var="ecr_repository_id=<ECR-Public-alias>"
terraform apply -var-file=environments/prod.tfvars -var="ecr_repository_id=<ECR-Public-alias>"
```

Use `environments/prod.tfvars` for the production configuration. For development, create a `dev.tfvars` with appropriate settings (e.g., `nat_gateways=0`, `db_multi_az=false`).
`make bootstrap-state` creates `terraform/backend.hcl`; it is local-only and ignored by Git.

## CI/CD

GitHub Actions performs Terraform formatting, validation, TFLint, Checkov, Go tests, frontend builds and backend Docker image builds. CD uses protected GitHub environments and SSM to update all in-service ASG instances.

Configure these GitHub repository variables before running the workflows:

- `AWS_ROLE_TO_ASSUME`: full IAM role ARN trusted by GitHub OIDC.
- `TF_STATE_BUCKET`: S3 bucket created by `make bootstrap-state`.
- `ECR_REPOSITORY`: ECR Public registry alias used in image URLs.
- `ECR_PUBLIC_REGISTRY_ID`: AWS account ID that owns the ECR Public repositories.
- `KEY_PAIR_NAME`: EC2 key pair name.

## Operations

```bash
make help
make validate
make test
make deploy ENV=production TAG=<image-tag>
make rollback ENV=production TAG=<previous-image-tag>
make health-check ENV=production
```

## Documentation

- [Architecture](docs/01-architecture.md)
- [Infrastructure and IaC](docs/02-infrastructure-iac.md)
- [Security and secrets](docs/03-security-secrets.md)
- [CI/CD pipeline](docs/04-cicd-pipeline.md)
- [Operations and monitoring](docs/05-operations-monitoring.md)
- [GitHub Actions Setup](docs/06-github-actions-setup.md)
- [Documentation index](docs/README.md)