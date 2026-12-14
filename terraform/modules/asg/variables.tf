# ─── ASG Module Variables ────────────────────────────────────────────────────────────
variable "name_prefix" {
  description = "Prefix for all resource names"
  type        = string
}

variable "common_tags" {
  description = "Common tags for all resources"
  type        = map(string)
}

variable "instance_type" {
  description = "EC2 instance type (t4g.micro = Graviton2 ARM)"
  type        = string
  default     = "t4g.micro"
}

variable "key_pair_name" {
  description = "EC2 Key Pair name for SSH access"
  type        = string
}

variable "instance_security_group_id" {
  description = "Security Group ID for instances"
  type        = string
}

variable "instance_profile_name" {
  description = "IAM Instance Profile Name"
  type        = string
}

variable "private_subnet_ids" {
  description = "Private subnet IDs for ASG instances"
  type        = list(string)
}

variable "target_group_arn" {
  description = "ALB Target Group ARN"
  type        = string
}

variable "ecr_repository_id" {
  description = "ECR Public registry ID"
  type        = string
}

variable "volume_size" {
  description = "EBS root volume size in GB"
  type        = number
  default     = 10
}

variable "metrics_interval" {
  description = "CloudWatch metrics collection interval in seconds"
  type        = number
  default     = 300
}

variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "environment" {
  description = "Environment name (prod, dev)"
  type        = string
  default     = "prod"
}

# ASG Scaling Configuration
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