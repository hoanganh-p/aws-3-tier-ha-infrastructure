# Architecture

## Project name

**Automated High-Availability 3-Tier Web Infrastructure on AWS**

## System context

![System context diagram showing request flow, AWS resources, and deployment pipeline](images/architecture-overview.png)

The diagram shows the configured architecture. Route 53 custom DNS and
custom-domain certificates are optional; the application can use CloudFront's
default domain and certificate.

The System context diagram (updated 2026-12-12) now includes:

- **NAT Gateway** — provides outbound internet access for private EC2 instances, required to pull images from ECR.
- **SSM Parameter Store** — EC2 instances fetch the RDS password at startup via a dashed credential flow, keeping secrets out of images and environment variables.
- **Frontend deploy arrow** — the delivery pipeline syncs React build artifacts to S3 and invalidates CloudFront, completing the full CI/CD picture.

## Architecture goals

- Serve a React frontend globally through CloudFront and S3.
- Run the Go REST API on a highly available EC2 Auto Scaling Group.
- Store application data in a Multi-AZ RDS PostgreSQL deployment.
- Protect public traffic with an Application Load Balancer and AWS WAF.
- Provision and update infrastructure through Terraform and GitHub Actions.
- Keep database credentials out of source code and application images.

## Request flow

```text
User
  -> Route53 custom domain, optional
  -> CloudFront
       -> S3 origin: React assets
       -> /api/* origin: Application Load Balancer
                        -> EC2 instances in private subnets
                        -> Dockerized Go API
                        -> RDS PostgreSQL

GitHub Actions
  -> OIDC to AWS
  -> Terraform apply
  -> ECR image build/push
  -> SSM Run Command
  -> ASG instances
```

## Components

| Layer | AWS resources | Responsibility |
|---|---|---|
| Presentation | S3, CloudFront, Route53, ACM | Static frontend delivery, DNS and HTTPS |
| Application | ALB, EC2 ASG, launch template, Docker | API routing, EC2 capacity and application runtime |
| Data | RDS PostgreSQL, parameter store | Durable application data and database configuration |
| Operations | CloudWatch, SNS, SSM, CloudTrail | Metrics, alarms, secure operations and audit |
| Delivery | GitHub Actions, Amazon ECR | Validation, build, deployment and rollback |

## Network design

- **VPC** with DNS hostnames/support enabled.
- **6 subnets across 2 AZs** (3 tiers × 2 AZs):
  - **Public** (2): ALB, NAT Gateways — route table → Internet Gateway.
  - **PrivateApp** (2): EC2/ASG — route table → NAT Gateway (per-AZ for HA).
  - **PrivateDB** (2): RDS Multi-AZ — **no route table**, fully isolated (no NAT, no IGW).
- **Internet Gateway** on public route table.
- **NAT Gateways** (1 per AZ) on public subnets; each PrivateApp subnet routes 0.0.0.0/0 through its AZ's NAT.
- **Security groups** (least privilege):
  - ALB SG: inbound HTTPS from CloudFront managed prefix list; outbound to EC2 SG.
  - EC2 SG: inbound from ALB SG only; outbound to RDS SG + SSM/CloudWatch.
  - RDS SG: inbound PostgreSQL from EC2 SG only.

## High availability

- CloudFront caches and serves the frontend from AWS edge locations.
- The ALB distributes API traffic across EC2 instances in multiple AZs.
- The ASG maintains the configured minimum and desired capacity.
- RDS Multi-AZ is enabled in the production environment.
- RDS storage, EC2 root volumes and frontend objects use durable or encrypted storage.
- ELB health checks remove unhealthy targets from traffic.

## Production environment settings

| Setting | Value |
|---|---|
| NAT Gateways | Two (one per AZ) |
| ASG capacity | 2 desired, 2-4 maximum |
| RDS | Multi-AZ |
| Backup retention | 30 days |
| Deletion protection | Enabled |
| CloudFront | Enabled |

## Limits

- EC2 is a valid HA application tier but does not provide container orchestration or automatic cross-region recovery.
- The CloudFront origin uses the ALB DNS unless a custom ALB HTTPS origin is configured.
- Route53 and ACM resources are optional variables and must be populated with account-specific values.
- Cross-region RDS disaster recovery is not configured by default.