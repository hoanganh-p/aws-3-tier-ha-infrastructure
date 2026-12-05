# ─── Production Environment ───────────────────────────────────────────────────────
environment = "production"

# VPC - HA: 2 NAT Gateways (one per AZ)
nat_gateways = 2 # ~$64/mo for HA NAT

# ALB
alb_deletion_protection = true
alb_access_logs_bucket  = "" # Set to bucket name for access logs
alb_certificate_arn     = "" # Set ACM cert ARN for HTTPS

# ASG - HA: 2 instances across 2 AZs
asg_min_size         = 2
asg_max_size         = 4
asg_desired_capacity = 2

# EC2
instance_type    = "t4g.micro"
metrics_interval = 300

# RDS - Production settings with Multi-AZ HA
db_instance_class          = "db.t3.micro" # Use db.t4g.micro for Graviton (~30% cheaper)
db_allocated_storage       = 20
db_max_allocated_storage   = 100
db_backup_retention_period = 30
db_deletion_protection     = true
db_skip_final_snapshot     = false
db_multi_az                = true # HA: Primary + Standby in different AZs
db_performance_insights    = true
db_monitoring_interval     = 60
db_engine_version          = "15.10"

# S3 + CloudFront
cloudfront_price_class = "PriceClass_100"
domain_name            = "" # Set custom domain if available
acm_certificate_arn    = "" # Set an ACM certificate ARN in us-east-1
hosted_zone_id         = "" # Set the Route53 hosted zone ID
alarm_email            = "" # Set an email address for SNS alarms