# Architecture

## Project name

**Automated High-Availability 3-Tier Web Infrastructure on AWS**

## System context

![System context diagram showing request flow, AWS resources, and deployment pipeline](images/system-context.png)

The diagram shows the configured architecture. Route 53 custom DNS and
custom-domain certificates are optional; the application can use CloudFront's
default domain and certificate.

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

- Two public subnets for the internet-facing ALB.
- Two private subnets for EC2 and RDS.
- Internet Gateway provides public subnet connectivity.
- NAT Gateways provide outbound internet access for private instances.
- The ALB security group accepts internet traffic through managed CloudFront prefixes.
- The EC2 security group accepts backend traffic only from the ALB.
- The RDS security group accepts PostgreSQL traffic only from EC2 instances.

## High availability

- CloudFront caches and serves the frontend from AWS edge locations.
- The ALB distributes API traffic across EC2 instances in multiple AZs.
- The ASG maintains the configured minimum and desired capacity.
- RDS Multi-AZ is enabled in the production environment.
- RDS storage, EC2 root volumes and frontend objects use durable or encrypted storage.
- ELB health checks remove unhealthy targets from traffic.

## Development and production

| Setting | Development | Production |
|---|---|---|
| NAT Gateways | One | Two |
| ASG capacity | 1 desired, 1-2 maximum | 2 desired, 2-4 maximum |
| RDS | Single-AZ | Multi-AZ |
| Backup retention | 1 day | 30 days |
| Deletion protection | Disabled | Enabled |
| CloudFront | Enabled | Enabled |

## Limits

- EC2 is a valid HA application tier but does not provide container orchestration or automatic cross-region recovery.
- The CloudFront origin uses the ALB DNS unless a custom ALB HTTPS origin is configured.
- Route53 and ACM resources are optional variables and must be populated with account-specific values.
- Cross-region RDS disaster recovery is not configured by default.