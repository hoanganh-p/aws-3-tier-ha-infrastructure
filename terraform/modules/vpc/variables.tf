# ─── VPC Module Variables ─────────────────────────────────────────────────────────
variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
}

variable "common_tags" {
  description = "Common tags for all resources"
  type        = map(string)
}

variable "vpc_cidr" {
  description = "VPC CIDR block"
  type        = string
}

variable "public_subnet_cidrs" {
  description = "Public subnet CIDR blocks"
  type        = list(string)
}

variable "private_subnet_cidrs" {
  description = "Private App subnet CIDR blocks (for EC2/ASG)"
  type        = list(string)
}

variable "db_subnet_cidrs" {
  description = "Private DB subnet CIDR blocks (for RDS)"
  type        = list(string)
  default     = []
}

variable "availability_zones" {
  description = "Availability zones"
  type        = list(string)
}

variable "nat_gateways" {
  description = "Number of NAT Gateways"
  type        = number
  default     = 0
}