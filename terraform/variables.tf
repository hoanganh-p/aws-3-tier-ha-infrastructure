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
  default     = "0.0.0.0/0"
}

variable "domain_name" {
  description = "Domain name for the application (optional)"
  type        = string
  default     = ""
}

variable "certificate_arn" {
  description = "ACM certificate ARN for HTTPS (optional)"
  type        = string
  default     = ""
}

variable "ecr_repository_id" {
  description = "ECR Public registry ID"
  type        = string
  default     = "j1e7s5i4"
}

variable "nat_gateways" {
  description = "Number of NAT Gateways (0 = no NAT, saves $32/mo)"
  type        = number
  default     = 0
}

variable "volume_size" {
  description = "EBS root volume size in GB"
  type        = number
  default     = 10
}

variable "metrics_interval" {
  description = "CloudWatch metrics collection interval in seconds (300 = 5 min, saves cost)"
  type        = number
  default     = 300
}