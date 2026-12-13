# ─── Root Variables ───────────────────────────────────────────────────────────────
variable "aws_region" {
  description = "AWS region for all resources"
  type        = string
  default     = "us-east-1"
}

variable "environment" {
  description = "Environment name (dev, staging, prod)"
  type        = string
  default     = "production"
}

# ─── VPC Variables ────────────────────────────────────────────────────────────────
variable "vpc_cidr" {
  description = "VPC CIDR block"
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidrs" {
  description = "Public subnet CIDR blocks (2 AZs)"
  type        = list(string)
  default     = ["10.0.0.0/24", "10.0.1.0/24"]
}

variable "private_subnet_cidrs" {
  description = "Private App subnet CIDR blocks (2 AZs, for EC2/ASG)"
  type        = list(string)
  default     = ["10.0.2.0/24", "10.0.3.0/24"]
}

variable "db_subnet_cidrs" {
  description = "Private DB subnet CIDR blocks (2 AZs, for RDS)"
  type        = list(string)
  default     = ["10.0.4.0/24", "10.0.5.0/24"]
}

variable "availability_zones" {
  description = "Availability zones for subnets"
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b"]
}

variable "nat_gateways" {
  description = "Number of NAT Gateways (0 = no NAT, saves ~$32/mo)"
  type        = number
  default     = 0
}

# ─── EC2 Variables ────────────────────────────────────────────────────────────────
variable "instance_type" {
  description = "EC2 instance type (t4g.micro = Graviton2 ARM, ~20% cheaper)"
  type        = string
  default     = "t4g.micro"
}

variable "key_pair_name" {
  description = "EC2 Key Pair name for SSH access"
  type        = string
  default     = "todo-app-key"
}

variable "ssh_cidr" {
  description = "CIDR block allowed for SSH access"
  type        = string
  default     = "10.0.0.0/16"
}

variable "volume_size" {
  description = "EBS root volume size in GB"
  type        = number
  default     = 10
}

variable "ecr_repository_id" {
  description = "ECR Public registry alias used in backend image URLs"
  type        = string
  validation {
    condition     = length(trimspace(var.ecr_repository_id)) > 0
    error_message = "Set ecr_repository_id to the ECR Public registry alias."
  }
}

variable "metrics_interval" {
  description = "CloudWatch metrics collection interval in seconds (300 = 5 min, saves cost)"
  type        = number
  default     = 300
}

# ─── RDS Variables ────────────────────────────────────────────────────────────────
variable "db_instance_class" {
  description = "RDS instance class (db.t3.micro, db.t4g.micro for Graviton)"
  type        = string
  default     = "db.t3.micro"
}

variable "db_allocated_storage" {
  description = "Initial storage allocation in GB"
  type        = number
  default     = 20
}

variable "db_max_allocated_storage" {
  description = "Maximum storage for autoscaling (0 = disabled)"
  type        = number
  default     = 100
}

variable "db_backup_retention_period" {
  description = "Backup retention period in days (0 = disabled)"
  type        = number
  default     = 7
}

variable "db_deletion_protection" {
  description = "Enable deletion protection"
  type        = bool
  default     = false
}

variable "db_skip_final_snapshot" {
  description = "Skip final snapshot on deletion (true for dev, false for prod)"
  type        = bool
  default     = true
}

variable "db_multi_az" {
  description = "Enable Multi-AZ deployment (doubles cost)"
  type        = bool
  default     = false
}

variable "db_performance_insights" {
  description = "Enable Performance Insights (costs extra)"
  type        = bool
  default     = false
}

variable "db_monitoring_interval" {
  description = "Enhanced monitoring interval in seconds (0 = disabled, 1, 5, 10, 15, 30, 60)"
  type        = number
  default     = 60
}

variable "db_engine_version" {
  description = "PostgreSQL engine version"
  type        = string
  default     = "15.10"
}

# ─── S3 + CloudFront Variables ───────────────────────────────────────────────────
variable "cloudfront_price_class" {
  description = "CloudFront price class (PriceClass_100 = US/CA/EU, PriceClass_200 = +Asia, PriceClass_All = global)"
  type        = string
  default     = "PriceClass_100"
}

variable "domain_name" {
  description = "Custom domain name for CloudFront (optional)"
  type        = string
  default     = ""
}

variable "acm_certificate_arn" {
  description = "ACM certificate ARN in us-east-1 for the custom CloudFront domain"
  type        = string
  default     = ""
}

variable "hosted_zone_id" {
  description = "Route53 hosted zone ID for the custom domain"
  type        = string
  default     = ""
}

variable "alarm_email" {
  description = "Optional email address for SNS alarm notifications"
  type        = string
  default     = ""
}

# ─── ALB Variables ──────────────────────────────────────────────────────────────────
variable "alb_deletion_protection" {
  description = "Enable ALB deletion protection"
  type        = bool
  default     = true
}

variable "alb_access_logs_bucket" {
  description = "S3 bucket for ALB access logs (optional)"
  type        = string
  default     = ""
}

variable "alb_certificate_arn" {
  description = "ACM certificate ARN for HTTPS (optional, uses HTTP only if not set)"
  type        = string
  default     = ""
}

# ─── ASG Variables ──────────────────────────────────────────────────────────────────
variable "asg_min_size" {
  description = "Minimum number of instances in ASG"
  type        = number
  default     = 2
}

variable "asg_max_size" {
  description = "Maximum number of instances in ASG"
  type        = number
  default     = 4
}

variable "asg_desired_capacity" {
  description = "Desired number of instances in ASG"
  type        = number
  default     = 2
}

# ─── Secrets (set via TF_VAR_ or tfvars) ──────────────────────────────────────────
variable "db_password" {
  description = "Database password (if not set, random password generated)"
  type        = string
  default     = ""
  sensitive   = true
}