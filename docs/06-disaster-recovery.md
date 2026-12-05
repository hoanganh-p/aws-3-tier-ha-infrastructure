# Disaster Recovery

## Current recovery capabilities

The production configuration includes:

- EC2 Multi-AZ capacity through the ALB and ASG.
- RDS Multi-AZ deployment.
- RDS automated backups.
- RDS final snapshot for deletion.
- S3 frontend bucket versioning.
- Terraform state stored in versioned S3.
- Immutable application image tags.
- Deployment rollback scripts.

## Recovery objectives

Before production use, define and document measurable objectives:

- RTO: target time to restore service.
- RPO: maximum acceptable data loss.
- RTO for application deployment.
- RTO for database failover.
- RPO for database and S3 objects.

The defaults are not a substitute for a tested RTO/RPO plan.

## EC2 and application recovery

If one EC2 instance fails:

1. ASG marks the instance unhealthy or launches a replacement.
2. ALB stops routing traffic to unhealthy targets.
3. A replacement instance starts from the launch template.
4. SSM deployment automation restores the application container.

For regional replacement, redeploy Terraform and application images into the target region.

## RDS recovery

For a RDS availability failure:

1. AWS performs a Multi-AZ failover for supported failures.
2. Verify application database connectivity.
3. Monitor DNS endpoint and RDS status.

For data deletion or corruption:

1. Identify the last valid backup or snapshot.
2. Restore to a new RDS instance.
3. Update SSM endpoint parameters.
4. Redeploy or restart the application tier.
5. Validate application behavior before routing production traffic.

## Frontend recovery

The frontend can be rebuilt and uploaded to S3:

```bash
cd frontend
npm ci
npm run build
aws s3 sync build/ s3://<frontend-bucket>/ --delete
aws cloudfront create-invalidation --distribution-id <distribution-id> --paths "/*"
```

## Cross-region recovery

Cross-region deployment is not enabled by default. To add it:

- Replicate Terraform state securely.
- Replicate or restore RDS data.
- Replicate frontend assets.
- Add Route53 failover routing.
- Automate application image availability in each region.
- Perform regular failover exercises.
