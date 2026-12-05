# ─── Development Environment ──────────────────────────────────────────────────────
environment = "development"

# VPC - Single NAT (dev, no HA)
nat_gateways = 1

# ALB
alb_deletion_protection = false
alb_access_logs_bucket  = ""
alb_certificate_arn     = ""

# ASG - Single instance (dev, no HA)
asg_min_size         = 1
asg_max_size         = 2
asg_desired_capacity = 1

# EC2
instance_type    = "t4g.micro"
metrics_interval = 300

# RDS - Dev settings (cheaper)
db_instance_class          = "db.t3.micro"
db_allocated_storage       = 20
db_max_allocated_storage   = 50
db_backup_retention_period = 1
db_deletion_protection     = false
db_skip_final_snapshot     = true
db_multi_az                = false
db_performance_insights    = false
db_monitoring_interval     = 0 # Disable enhanced monitoring
db_engine_version          = "15.10"

# S3 + CloudFront
cloudfront_price_class = "PriceClass_100"
domain_name            = ""
acm_certificate_arn    = ""
hosted_zone_id         = ""
alarm_email            = ""