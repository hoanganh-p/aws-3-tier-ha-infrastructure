# ─── RDS Module ───────────────────────────────────────────────────────────────────
# RDS Subnet Group (private subnets)
resource "aws_db_subnet_group" "main" {
  name       = "${var.name_prefix}-db-subnet-group"
  subnet_ids = var.private_subnet_ids

  tags = var.common_tags
}

# RDS Parameter Group
resource "aws_db_parameter_group" "main" {
  name        = "${var.name_prefix}-db-pg15"
  family      = "postgres15"
  description = "Parameter group for ${var.name_prefix} PostgreSQL 15"

  parameter {
    name  = "log_min_duration_statement"
    value = "1000"
  }

  parameter {
    name  = "shared_preload_libraries"
    value = "pg_stat_statements"
  }
}

# RDS Instance
resource "aws_db_instance" "main" {
  identifier            = "${var.name_prefix}-db"
  engine                = "postgres"
  engine_version        = var.db_engine_version
  instance_class        = var.db_instance_class
  allocated_storage     = var.db_allocated_storage
  max_allocated_storage = var.db_max_allocated_storage
  storage_type          = "gp3"
  storage_encrypted     = true

  db_name  = "todo_app_aws_ec2_db"
  username = "todo_user"
  password = var.db_password != "" ? var.db_password : random_password.db_password[0].result

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [var.rds_security_group_id]
  parameter_group_name   = aws_db_parameter_group.main.name

  backup_retention_period = var.db_backup_retention_period
  backup_window           = "03:00-04:00"
  maintenance_window      = "sun:04:00-sun:05:00"

  deletion_protection = var.db_deletion_protection
  skip_final_snapshot = var.db_skip_final_snapshot
  multi_az            = var.db_multi_az

  performance_insights_enabled = var.db_performance_insights

  monitoring_interval = var.db_monitoring_interval
  monitoring_role_arn = var.rds_monitoring_role_arn

  publicly_accessible = false

  tags = var.common_tags
}

# Random password (only if not provided)
resource "random_password" "db_password" {
  count   = var.db_password == "" ? 1 : 0
  length  = 32
  special = false
}

# Store RDS endpoint in SSM Parameter Store
resource "aws_ssm_parameter" "db_endpoint" {
  name  = "/todo-app/db/endpoint"
  type  = "String"
  value = aws_db_instance.main.endpoint
  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/DbEndpoint"
  })
}

resource "aws_ssm_parameter" "db_port" {
  name  = "/todo-app/db/port"
  type  = "String"
  value = "5432"
  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/DbPort"
  })
}

# ─── Outputs ──────────────────────────────────────────────────────────────────────────
output "rds_endpoint" {
  description = "RDS PostgreSQL endpoint"
  value       = aws_db_instance.main.endpoint
}

output "rds_endpoint_port" {
  description = "RDS PostgreSQL endpoint with port"
  value       = "${aws_db_instance.main.endpoint}:5432"
}

output "db_password" {
  description = "Database password (generated or provided)"
  value       = var.db_password != "" ? var.db_password : random_password.db_password[0].result
  sensitive   = true
}

output "db_instance_identifier" {
  description = "RDS DB Instance Identifier"
  value       = aws_db_instance.main.identifier
}

output "db_instance_arn" {
  description = "RDS DB Instance ARN"
  value       = aws_db_instance.main.arn
}