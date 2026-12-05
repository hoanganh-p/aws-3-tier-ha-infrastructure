variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
}

variable "common_tags" {
  description = "Common tags for all resources"
  type        = map(string)
}

variable "rate_limit" {
  description = "Maximum requests per 5 minutes per IP"
  type        = number
  default     = 2000
}

variable "log_retention_days" {
  description = "WAF CloudWatch log retention"
  type        = number
  default     = 30
}

variable "log_kms_key_arn" {
  description = "Optional KMS key ARN for WAF logs"
  type        = string
  default     = ""
}
