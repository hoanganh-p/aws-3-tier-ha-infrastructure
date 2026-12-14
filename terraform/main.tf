# ─── Root Module: TodoApp Infrastructure ──────────────────────────────────────────
# This file composes all modules together

# ─── Data Sources ─────────────────────────────────────────────────────────────────
data "aws_caller_identity" "current" {}

# ─── Locals ───────────────────────────────────────────────────────────────────────
locals {
  name_prefix = "TodoAppEc2Stack"
  common_tags = {
    Project     = "TodoApp"
    Environment = var.environment
    ManagedBy   = "Terraform"
    Repository  = "github.com/hoanganh-p/aws-3-tier-ha-infrastructure"
  }
}

# ─── Module: VPC ──────────────────────────────────────────────────────────────────
module "vpc" {
  source = "./modules/vpc"

  name_prefix          = local.name_prefix
  common_tags          = local.common_tags
  vpc_cidr             = var.vpc_cidr
  public_subnet_cidrs  = var.public_subnet_cidrs
  private_subnet_cidrs = var.private_subnet_cidrs
  db_subnet_cidrs      = var.db_subnet_cidrs
  availability_zones   = var.availability_zones
  nat_gateways         = var.nat_gateways
}

# ─── Module: ALB ──────────────────────────────────────────────────────────────────
module "alb" {
  source = "./modules/alb"

  name_prefix               = local.name_prefix
  common_tags               = local.common_tags
  vpc_id                    = module.vpc.vpc_id
  public_subnet_ids         = module.vpc.public_subnet_ids
  cloudfront_prefix_list_id = "pl-3e8b8c55" # us-east-1 CloudFront origin-facing
  ssh_cidr                  = var.ssh_cidr
  alb_deletion_protection   = var.alb_deletion_protection
  alb_access_logs_bucket    = var.alb_access_logs_bucket
  alb_certificate_arn       = var.alb_certificate_arn
}

module "waf" {
  source = "./modules/waf"

  name_prefix = local.name_prefix
  common_tags = local.common_tags
}

# ─── Module: Security ─────────────────────────────────────────────────────────────
module "security" {
  source = "./modules/security"

  name_prefix                = local.name_prefix
  common_tags                = local.common_tags
  vpc_id                     = module.vpc.vpc_id
  instance_security_group_id = module.alb.instance_security_group_id
}

# ─── Module: IAM ──────────────────────────────────────────────────────────────────
module "iam" {
  source = "./modules/iam"

  name_prefix = local.name_prefix
  common_tags = local.common_tags
  aws_region  = var.aws_region
  account_id  = data.aws_caller_identity.current.account_id
}

# ─── Module: ASG ──────────────────────────────────────────────────────────────────
module "asg" {
  source = "./modules/asg"

  name_prefix                = local.name_prefix
  common_tags                = local.common_tags
  instance_type              = var.instance_type
  key_pair_name              = var.key_pair_name
  instance_security_group_id = module.alb.instance_security_group_id
  instance_profile_name      = module.iam.instance_profile_name
  private_subnet_ids         = module.vpc.private_app_subnet_ids
  target_group_arn           = module.alb.target_group_arn
  ecr_repository_id          = var.ecr_repository_id
  volume_size                = var.volume_size
  metrics_interval           = var.metrics_interval
  aws_region                 = var.aws_region
  environment                = var.environment
  asg_min_size               = var.asg_min_size
  asg_max_size               = var.asg_max_size
  asg_desired_capacity       = var.asg_desired_capacity
}

# ─── Module: RDS ──────────────────────────────────────────────────────────────────
module "rds" {
  source = "./modules/rds"

  name_prefix                = local.name_prefix
  common_tags                = local.common_tags
  private_subnet_ids         = module.vpc.private_db_subnet_ids
  rds_security_group_id      = module.security.rds_security_group_id
  rds_monitoring_role_arn    = module.iam.rds_monitoring_role_arn
  db_instance_class          = var.db_instance_class
  db_allocated_storage       = var.db_allocated_storage
  db_max_allocated_storage   = var.db_max_allocated_storage
  db_backup_retention_period = var.db_backup_retention_period
  db_deletion_protection     = var.db_deletion_protection
  db_skip_final_snapshot     = var.db_skip_final_snapshot
  db_multi_az                = var.db_multi_az
  db_performance_insights    = var.db_performance_insights
  db_monitoring_interval     = var.db_monitoring_interval
  db_engine_version          = var.db_engine_version
  db_password                = var.db_password
}

# ─── Module: S3 + CloudFront ──────────────────────────────────────────────────────
module "s3_cloudfront" {
  source = "./modules/s3_cloudfront"

  name_prefix            = local.name_prefix
  common_tags            = local.common_tags
  aws_region             = var.aws_region
  account_id             = data.aws_caller_identity.current.account_id
  cloudfront_price_class = var.cloudfront_price_class
  backend_origin_domain  = module.alb.alb_dns_name
  domain_name            = var.domain_name
  acm_certificate_arn    = var.acm_certificate_arn
  hosted_zone_id         = var.hosted_zone_id
  web_acl_id             = module.waf.web_acl_id
}

# ─── Module: Monitoring ───────────────────────────────────────────────────────────
module "monitoring" {
  source = "./modules/monitoring"

  name_prefix = local.name_prefix
  common_tags = local.common_tags
  aws_region  = var.aws_region
  # Wildcard selects all EC2 instances for custom CloudWatch Agent metrics
  instance_id                = "*"
  cloudfront_distribution_id = module.s3_cloudfront.cloudfront_distribution_id
  rds_instance_identifier    = "${local.name_prefix}-db"
  alb_arn                    = module.alb.alb_arn
  target_group_arn           = module.alb.target_group_arn
  asg_name                   = module.asg.asg_name
  alarm_email                = var.alarm_email
}

# ─── SSM Parameters (Secrets & Config) ────────────────────────────────────────────
resource "aws_ssm_parameter" "db_password" {
  name  = "/todo-app/db/password"
  type  = "SecureString"
  value = module.rds.db_password
  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}/DbPassword"
  })
}

resource "aws_ssm_parameter" "db_name" {
  name  = "/todo-app/db/name"
  type  = "String"
  value = "todo_app_aws_ec2_db"
  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}/DbName"
  })
}

resource "aws_ssm_parameter" "db_port" {
  name  = "/todo-app/db/port"
  type  = "String"
  value = "5432"
  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}/DbPort"
  })
}

resource "aws_ssm_parameter" "api_url" {
  name  = "/todo-app/frontend/api-url"
  type  = "String"
  value = "/api"
  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}/ReactApiUrl"
  })
}

# ─── Root Outputs ─────────────────────────────────────────────────────────────────
output "vpc_id" {
  description = "VPC ID"
  value       = module.vpc.vpc_id
}

output "asg_name" {
  description = "Auto Scaling Group Name"
  value       = module.asg.asg_name
}

output "ecr_repository_id" {
  description = "ECR Public registry alias used for backend images"
  value       = var.ecr_repository_id
}

output "alb_dns_name" {
  description = "ALB DNS name"
  value       = module.alb.alb_dns_name
}

output "alb_arn" {
  description = "ALB ARN"
  value       = module.alb.alb_arn
}

output "rds_endpoint" {
  description = "RDS PostgreSQL endpoint"
  value       = module.rds.rds_endpoint
}

output "rds_endpoint_port" {
  description = "RDS PostgreSQL endpoint with port"
  value       = module.rds.rds_endpoint_port
}

output "frontend_bucket_name" {
  description = "S3 Bucket name for frontend"
  value       = module.s3_cloudfront.frontend_bucket_name
}

output "cloudfront_distribution_id" {
  description = "CloudFront Distribution ID"
  value       = module.s3_cloudfront.cloudfront_distribution_id
}

output "cloudfront_distribution_domain" {
  description = "CloudFront Distribution domain name"
  value       = module.s3_cloudfront.cloudfront_distribution_domain
}

output "cloudfront_distribution_url" {
  description = "CloudFront Distribution HTTPS URL"
  value       = module.s3_cloudfront.cloudfront_distribution_url
}

output "db_password_parameter" {
  description = "SSM Parameter Store name for database password"
  value       = aws_ssm_parameter.db_password.name
}

output "dashboard_name" {
  description = "CloudWatch Dashboard name"
  value       = module.monitoring.dashboard_name
}