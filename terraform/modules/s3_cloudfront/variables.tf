# ─── S3 + CloudFront Module Variables ─────────────────────────────────────────────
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

variable "account_id" {
  description = "AWS account ID"
  type        = string
}

variable "cloudfront_price_class" {
  description = "CloudFront price class"
  type        = string
}

variable "backend_origin_domain" {
  description = "Backend origin domain (EC2 public IP or ALB DNS)"
  type        = string
}