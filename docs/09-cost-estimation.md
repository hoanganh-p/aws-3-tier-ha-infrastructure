# Cost Estimation

## Major cost categories

| Resource | Cost consideration |
|---|---|
| NAT Gateway | Hourly charge plus processed data |
| ALB | Hourly charge plus LCUs |
| EC2 | Instance size, OS and running time |
| RDS | Instance class, Multi-AZ, storage and I/O |
| S3 | Storage and requests |
| CloudFront | Cache egress and requests |
| CloudWatch | Logs, metrics and dashboard usage |
| WAF | Web ACL and rule/request charges |
| SNS | Notification delivery |
| ECR Public | Registry and data transfer |

## Production cost drivers

- Two NAT Gateways (HA).
- Two or more EC2 instances (ASG).
- RDS Multi-AZ.
- Performance Insights.
- Enhanced RDS monitoring.
- Thirty-day backup retention.
- CloudWatch logging and alarms.
- T4g/t3 burstable instances (cost-optimized).

## Cost workflow

Use AWS Cost Explorer and AWS Budgets for deployed resources.

Local estimate:

```bash
make cost-estimate
make cost-estimate ENV=production --detailed
```

Tag all resources with project and environment tags so costs can be filtered by `Project`, `Environment` and `ManagedBy`.

## Cost review checklist

- Remove unused Elastic IPs.
- Review NAT Gateway traffic.
- Right-size EC2 and RDS instances.
- Delete old container images.
- Review CloudWatch log retention.
- Review RDS backup and storage growth.
- Check for idle non-production environments.
- Enable budgets and cost anomaly alerts.
