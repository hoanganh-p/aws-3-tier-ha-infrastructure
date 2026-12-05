# CI/CD Pipeline

## Deployment flow

![Deployment flow from GitHub Actions to AWS](images/deployment-flow.png)

## CI workflow

The CI workflow runs on pushes to `main` and `develop`, and on pull requests to `main`.

Stages:

1. Checkout source.
2. Configure AWS credentials through OIDC.
3. Initialize Terraform.
4. Format-check and validate Terraform.
5. Run TFLint and Checkov.
6. Run Go tests, build and lint.
7. Build and test the React frontend.
8. Build the ARM64 backend image.
9. Push immutable image tags to Amazon ECR Public.
10. Deploy frontend files to S3 and invalidate CloudFront.

## CD workflow

The CD workflow starts after a successful CI run or manual dispatch.

Stages:

1. Deploy Terraform infrastructure.
2. Read ASG instances from Terraform outputs.
3. Send deployment commands through SSM.
4. Wait for each SSM command invocation.
5. Check command status and return an error on failure.
6. Verify backend health on each instance and through CloudFront.
7. Verify frontend availability through CloudFront.

CD and destroy workflows use GitHub protected environments.

## Image versioning

Backend images are published using the Git SHA and `latest`.

Recommended deployment rule:

- Deploy the Git SHA tag for traceability.
- Keep `latest` only for convenience.
- Never roll back by relying on mutable `latest`.
- Pin all scripts and ECS/Docker deployments to an immutable tag.

## Deployment to ASG

The deployment command:

```text
Clone or pull repository
-> Fetch database parameters from SSM
-> Export deployment environment
-> Pull immutable Docker image
-> Recreate backend container
-> Verify Docker health
-> Verify local endpoint and CloudFront API route
```

## Rollback

Rollback should deploy a previously validated image SHA rather than recreating infrastructure.

```bash
make rollback ENV=production TAG=<previous-git-sha>
```

The rollback workflow validates that the target image exists before sending SSM commands.

## Required GitHub settings

Configure repository variables:

- `AWS_ROLE_TO_ASSUME`
- `TF_STATE_BUCKET`
- `ECR_REPOSITORY`
- `ECR_PUBLIC_REGISTRY_ID`
- `KEY_PAIR_NAME`

Configure an AWS deployment role trusted through GitHub OIDC. The trust policy must
match this repository and the AWS account where the role is created.

Optional protection:

- Production environment approval.
- Required reviewers.
- Protected `main` branch.