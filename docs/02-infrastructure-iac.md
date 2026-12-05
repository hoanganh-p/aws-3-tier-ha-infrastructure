# Infrastructure as Code

Terraform provisions the AWS resources for the Todo application. The root module
connects reusable modules, while environment-specific values live in `tfvars`
files.

## At a glance

| Area | Implementation |
|---|---|
| IaC tool | Terraform |
| AWS provider | HashiCorp AWS provider |
| Remote state | Encrypted, versioned S3 bucket |
| State locking | DynamoDB table |
| Environments | Development and production |
| Application image | ECR Public; set `ecr_repository_id` when planning/applying |

## Repository layout

```text
terraform/
├── main.tf                 # Root module, resource wiring, outputs
├── variables.tf            # Root input variables
├── providers.tf            # Provider configuration and common tags
├── versions.tf             # Terraform/provider versions and backend
├── environments/
│   ├── dev.tfvars
│   └── prod.tfvars
└── modules/
    ├── alb/
    ├── asg/
    ├── ec2/
    ├── iam/
    ├── monitoring/
    ├── rds/
    ├── s3_cloudfront/
    ├── security/
    ├── vpc/
    └── waf/
```

## Modules

| Module | What it provisions |
|---|---|
| `vpc` | VPC, public/private subnets, route tables, Internet Gateway and NAT Gateways |
| `alb` | Application Load Balancer, listeners, target group and EC2 security group |
| `asg` | ARM64 launch template, Auto Scaling Group, instance refresh and scaling policy |
| `ec2` | Standalone EC2 instance and Elastic IP; not used by the root ASG deployment |
| `security` | RDS security group |
| `iam` | EC2 instance profile, SSM/CloudWatch permissions and RDS monitoring role |
| `rds` | PostgreSQL, subnet/parameter groups and database endpoint in SSM |
| `s3_cloudfront` | Private frontend bucket, CloudFront distribution, optional DNS records and headers |
| `waf` | CloudFront Web ACL with managed rules and rate limiting |
| `monitoring` | CloudWatch dashboard, log groups, alarms and optional SNS notification |

The root module in `main.tf` wires the production application path:

```text
CloudFront -> S3 (frontend)
           -> ALB -> EC2 Auto Scaling Group -> RDS PostgreSQL
```

## Configure Terraform state

The bootstrap script creates an account-specific S3 state bucket and DynamoDB
lock table, then writes `terraform/backend.hcl`. That generated file is ignored
by Git because its bucket and account settings are specific to each deployment.

```bash
make bootstrap-state
cd terraform
terraform init -reconfigure -backend-config=backend.hcl
```

The state bucket is configured with versioning, encryption and public-access
blocking. Restrict its IAM access to the Terraform operators and CI role.

For CI/CD, set the GitHub repository variable `TF_STATE_BUCKET` to the same
bucket name created by the bootstrap script.

## Plan and apply

The ECR Public registry alias is a required Terraform input. Set it to the
alias used in the backend image URL, not the AWS account ID.

```bash
cd terraform

# Development
terraform plan \
  -var-file=environments/dev.tfvars \
  -var="ecr_repository_id=<ECR-Public-alias>"
terraform apply \
  -var-file=environments/dev.tfvars \
  -var="ecr_repository_id=<ECR-Public-alias>"

# For production, replace dev.tfvars with prod.tfvars in both commands.
```

Before applying, review the plan for unexpected resource replacement or
deletion. Use `terraform output` to inspect provisioned endpoints and resource
names.

## Environment differences

| Setting | Development | Production |
|---|---:|---:|
| NAT Gateways | 1 | 2 |
| ASG desired capacity | 1 | 2 |
| ASG min/max capacity | 1 / 2 | 2 / 4 |
| RDS Multi-AZ | No | Yes |
| Backup retention | 1 day | 30 days |
| RDS/ALB deletion protection | Disabled | Enabled |

The environment files are starting configurations. Review instance sizes,
availability zones and account quotas before deploying.

## Optional custom domain and HTTPS

- Without a custom domain, use the HTTPS domain CloudFront provides.
- To use Route 53 for a custom domain, set `domain_name` and `hosted_zone_id`.
  Terraform creates A/AAAA alias records pointing to CloudFront.
- CloudFront's custom domain requires an ACM certificate in `us-east-1`.
- The ALB HTTPS listener is separate and is created only when
  `alb_certificate_arn` is set. It is not enabled by the default environment
  files.

The CloudFront-to-ALB origin currently uses HTTP. Enabling the ALB HTTPS
listener requires updating the origin protocol and certificate/domain setup as
well; setting only `alb_certificate_arn` is not sufficient.

## Validation and operations

```bash
make validate
make drift-check production
```

For direct validation:

```bash
cd terraform
terraform fmt -check -recursive
terraform validate
```

Drift detection compares the configured Terraform state with deployed AWS
resources. Review the plan before applying any proposed changes.
