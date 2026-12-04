# ─── Security Module Variables ────────────────────────────────────────────────────
variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
}

variable "common_tags" {
  description = "Common tags for all resources"
  type        = map(string)
}

variable "vpc_id" {
  description = "VPC ID"
  type        = string
}

variable "instance_security_group_id" {
  description = "Security Group ID for EC2 instances (from ALB module)"
  type        = string
}