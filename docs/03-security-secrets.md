# Security and Secrets

## Security controls

| Area | Control |
|---|---|
| Network | Public ALB, private EC2 and RDS subnets |
| Transport | HTTPS at CloudFront; optional ACM certificate and HTTPS origin |
| Identity | GitHub OIDC, IAM roles and EC2 instance profiles |
| Metadata | EC2 IMDSv2 required |
| Storage | Encrypted gp3 EBS, RDS and S3 |
| Application | AWS WAF managed rules and rate limiting |
| Operations | SSM Session Manager instead of shared SSH credentials |
| Secrets | RDS password stored as an SSM SecureString |
| Audit | GitHub Actions and AWS CloudTrail |

## IAM

GitHub Actions assumes a deployment role using OIDC rather than long-lived AWS access keys.

EC2 instances use an instance profile for:

- AWS Systems Manager.
- CloudWatch Agent.
- Read-only access to `/todo-app/*` SSM parameters.

IAM permissions should remain limited to the resources and actions required by the deployment.

## Network isolation

- RDS does not have a public IP.
- EC2 instances do not expose SSH publicly by default.
- RDS accepts PostgreSQL traffic only from the EC2 security group.
- EC2 accepts backend traffic only from the ALB.
- ALB HTTP and API access should be restricted to CloudFront or the configured certificate/hostname.

## Secrets

The RDS module generates a random password when no password is supplied. The password is stored in SSM as `SecureString` and retrieved only by authorized EC2 roles.

Do not store these values in source control:

- Database password.
- AWS access keys.
- ACM private key material.
- Terraform state containing sensitive outputs.
- ECR credentials.

Use environment variables or secret-management workflows for local development.

## Database encryption

RDS storage is encrypted and the backend connects with TLS enabled through `sslmode=require`.

Before production migration, verify:

- RDS certificate chain is valid.
- The database endpoint is resolvable in private DNS.
- Rotation procedures update RDS and SSM consistently.
- The application can reconnect after password rotation.

## Application security

The backend CORS policy, API authentication and request validation must be reviewed before exposing the API publicly.

Recommended additions:

- Authentication and authorization.
- Request size limits.
- Input validation.
- Security logging.
- Dependency vulnerability scanning.
- Container image scanning.