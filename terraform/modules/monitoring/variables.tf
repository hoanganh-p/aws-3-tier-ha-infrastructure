# ─── Monitoring Module Variables ──────────────────────────────────────────────────
variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
}

variable "common_tags" {
  description = "Common tags for all resources"
  type        = map(string)
}

variable "aws_region" {
  description = "AWS region"
  type        = string
}

variable "instance_id" {
  description = "EC2 Instance ID"
  type        = string
}

variable "cloudfront_distribution_id" {
  description = "CloudFront Distribution ID"
  type        = string
}

variable "rds_instance_identifier" {
  description = "RDS Instance Identifier"
  type        = string
}

variable "alb_arn" {
  description = "Application Load Balancer ARN"
  type        = string
  default     = ""
}

variable "target_group_arn" {
  description = "ALB target group ARN"
  type        = string
  default     = ""
}

variable "asg_name" {
  description = "Auto Scaling Group name"
  type        = string
  default     = ""
}

variable "alarm_email" {
  description = "Optional email address for alarm notifications"
  type        = string
  default     = ""
}