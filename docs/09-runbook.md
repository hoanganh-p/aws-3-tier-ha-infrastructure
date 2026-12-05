# Operations Runbook

## Deployment

```bash
make deploy ENV=production TAG=<git-sha>
```

The deployment applies infrastructure and updates every in-service ASG instance through SSM.

## Rollback

```bash
make rollback ENV=production TAG=<previous-git-sha>
```

Confirm the image exists in ECR before rollback.

## Health check

```bash
make health-check ENV=production
make check-health
```

## ASG has unhealthy targets

1. Check target group health in the AWS console.
2. Verify `/health` is reachable inside the instance.
3. Check Docker container status.
4. Fetch user-data and Docker logs.
5. Verify RDS DNS and security groups.
6. Replace unhealthy instances through ASG if OS-level recovery fails.

```bash
make fetch-logs LOG_GROUP=user-data
make fetch-logs LOG_GROUP=docker-compose
```

## RDS unavailable

1. Check RDS status and event logs.
2. Confirm the EC2 security group can reach port 5432.
3. Confirm RDS is in the expected subnet group.
4. Check database connection logs.
5. Trigger a controlled Multi-AZ failover only if the runbook owner approves.
6. Restore from snapshot when data recovery is required.

## CloudFront frontend unavailable

1. Verify the S3 bucket exists.
2. Verify the CloudFront origin and OAC policy.
3. Verify CloudFront distribution status.
4. Check invalidation and index object.
5. Rebuild and sync the frontend.

## WAF blocking legitimate traffic

1. Check WAF sampled requests.
2. Identify the matched rule.
3. Use COUNT mode for testing before changing to BLOCK.
4. Scope an exception as narrowly as possible.
5. Re-enable blocking after validation.

## Terraform state conflict

1. Stop concurrent Terraform operations.
2. Confirm DynamoDB lock status.
3. Wait for or remove the stale lock only after verifying no process is running.
4. Reinitialize the backend.
5. Run plan before applying.

## Database secret rotation

1. Create or set a new RDS password.
2. Update the SSM SecureString.
3. Restart or redeploy the application tier.
4. Verify database connectivity.
5. Rotate credentials and logs according to account policy.
