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

variable "domain_name" {
  description = "Optional custom CloudFront domain name"
  type        = string
  default     = ""
}

variable "acm_certificate_arn" {
  description = "Optional ACM certificate ARN in us-east-1 for CloudFront"
  type        = string
  default     = ""
}

variable "hosted_zone_id" {
  description = "Optional Route53 hosted zone ID"
  type        = string
  default     = ""
}

variable "web_acl_id" {
  description = "Optional WAF web ACL ARN"
  type        = string
  default     = ""
}