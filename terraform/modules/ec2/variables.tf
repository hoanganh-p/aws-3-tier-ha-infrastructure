# ─── EC2 Module Variables ─────────────────────────────────────────────────────────
variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
}

variable "common_tags" {
  description = "Common tags for all resources"
  type        = map(string)
}

variable "instance_type" {
  description = "EC2 instance type"
  type        = string
}

variable "key_pair_name" {
  description = "EC2 Key Pair name for SSH access"
  type        = string
}

variable "public_subnet_ids" {
  description = "Public Subnet IDs"
  type        = list(string)
}

variable "instance_security_group_id" {
  description = "EC2 Instance Security Group ID"
  type        = string
}

variable "instance_profile_name" {
  description = "EC2 Instance Profile Name"
  type        = string
}

variable "ecr_repository_id" {
  description = "ECR Public registry ID"
  type        = string
}

variable "volume_size" {
  description = "EBS root volume size in GB"
  type        = number
}

variable "metrics_interval" {
  description = "CloudWatch metrics collection interval in seconds"
  type        = number
}

variable "aws_region" {
  description = "AWS region"
  type        = string
}