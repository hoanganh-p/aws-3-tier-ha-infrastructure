# Operations and Monitoring

## CloudWatch dashboard

The monitoring module creates a dashboard for:

- EC2 CPU and memory.
- Disk use and disk I/O.
- Network connection metrics.
- CloudFront requests and error rates.
- RDS CPU, memory, storage and connections.

## CloudWatch alarms

The infrastructure creates alarms for:

- ASG CPU utilization above 80 percent.
- ALB 5xx responses above the threshold.
- Unhealthy ALB targets.
- RDS CPU utilization above 80 percent.

An SNS email subscription is created when `alarm_email` is configured.

## Health checks

Run:

```bash
make health-check ENV=production
make check-health
```

The health checks validate:

- ALB health endpoint.
- Backend API endpoint.
- CloudFront frontend.
- ASG instance state.
- RDS status.
- SSM agent connectivity.

## CloudWatch logs

Log groups:

- `/aws/ec2/<name-prefix>/user-data`
- `/aws/ec2/<name-prefix>/docker-compose` (log group name)
- `aws-waf-logs-<name-prefix>`

Logs contain operational and security data. Apply encryption and IAM restrictions according to the security policy.

## Log retrieval

```bash
make fetch-logs LOG_GROUP=user-data
make fetch-logs LOG_GROUP=compose
```

The scripts can retrieve logs from CloudWatch or collect command output through SSM.

## Backup

RDS automated backups are controlled by `db_backup_retention_period`.

Production uses:

- 30-day backup retention.
- Final snapshot on deletion.
- Deletion protection.
- Multi-AZ deployment.

## Drift

```bash
make drift-check
```

Unexpected infrastructure changes should be reviewed, approved and applied through Terraform rather than manually fixed in the AWS console.

## Cost monitoring

The project should use AWS billing alerts and AWS Cost Explorer. Major cost drivers:

- NAT Gateways.
- RDS Multi-AZ.
- EC2 fleet capacity.
- CloudFront data transfer.
- ALB capacity and requests.
- CloudWatch logs and alarms.

## Incident checklist

1. Check the CloudWatch dashboard.
2. Confirm ASG and target group health.
3. Verify RDS status and connections.
4. Check application and container logs.
5. Verify recent Terraform and GitHub deployments.
6. Roll back the application image if deployment caused the incident.
7. Apply infrastructure fixes only through Terraform.
8. Record the root cause and prevention action.