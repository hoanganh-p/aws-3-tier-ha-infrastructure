# Infrastructure as Code

## Terraform structure

```text
terraform/
├── main.tf
├── variables.tf
├── providers.tf
├── versions.tf
├── environments/
│   ├── dev.tfvars
│   └── prod.tfvars
└── modules/
    ├── vpc
    ├── alb
    ├── asg
    ├── security
    ├── iam
    ├── rds
    ├── s3_cloudfront
    ├── waf
    └── monitoring
```

## State management

Terraform stores state in an encrypted S3 bucket. DynamoDB is used for state locking, and the bootstrap script creates the bucket and lock table.

```bash
make bootstrap-state
cd terraform
terraform init -reconfigure -backend-config=backend.hcl.example
```

The state bucket should have:

- Versioning enabled.
- Encryption enabled.
- Public access blocked.
- Restricted IAM access.
- DynamoDB lock table access.

## Common commands

```bash
make validate
make plan
make apply
make drift-check
make cost-estimate
```

Direct Terraform commands:

```bash
cd terraform
terraform fmt -recursive
terraform validate
terraform plan -var-file=environments/prod.tfvars
terraform apply -var-file=environments/prod.tfvars
```

## Module responsibilities

### VPC

Creates public/private subnets, route tables, Internet Gateway, NAT Gateways and Elastic IPs.

### ALB

Creates the internet-facing Application Load Balancer, target group, listeners and instance security group.

### ASG

Creates the ARM64 launch template and Auto Scaling Group. The launch template uses IMDSv2, encrypted gp3 storage and an instance profile.

### RDS

Creates the PostgreSQL instance, subnet group, parameter group and SSM endpoint parameter.

### S3 and CloudFront

Creates the private frontend bucket, Origin Access Control, CloudFront distribution, optional Route53 records and security headers.

### WAF

Creates a CloudFront scope web ACL with Common Rule Set, Known Bad Inputs and a rate-based IP rule.

### Monitoring

Creates CloudWatch logs, dashboard, alarms and an optional SNS email subscription.

## Environment variables

The environment tfvars files control:

- ASG minimum, maximum and desired capacity.
- EC2 and RDS instance classes.
- Backup retention and deletion protection.
- Multi-AZ availability.
- NAT Gateway count.
- CloudFront price class.
- Optional custom domain and certificate values.
- Optional SNS alarm email.

## Drift detection

Run regular drift checks in GitHub Actions or manually:

```bash
make drift-check
```

The operational script compares the Terraform plan against the deployed AWS resources and reports unexpected changes.