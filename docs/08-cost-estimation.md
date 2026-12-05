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

## Development optimization

The development environment uses:

- One NAT Gateway.
- One desired EC2 instance.
- No RDS Multi-AZ.
- One-day backup retention.
- No deletion protection.
- T4g and t3/t4g burstable instances.

## Production cost drivers

The production environment increases cost with:

- Two NAT Gateways.
- Two or more EC2 instances.
- RDS Multi-AZ.
- Performance Insights.
- Enhanced RDS monitoring.
- Thirty-day backup retention.
- CloudWatch logging and alarms.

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
- Check for idle development environments.
- Enable budgets and cost anomaly alerts.
