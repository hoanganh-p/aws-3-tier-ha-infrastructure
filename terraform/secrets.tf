# ─── SSM Parameters (Secrets & Config) ────────────────────────────────────────────
# Random password for database
resource "random_password" "db_password" {
  length  = 32
  special = true
}

# SSM SecureString parameter for DB password (free alternative to Secrets Manager)
resource "aws_ssm_parameter" "db_password" {
  name  = "/todo-app/db/password"
  type  = "SecureString"
  value = random_password.db_password.result
  tags = {
    Project     = "TodoApp"
    Environment = "production"
    ManagedBy   = "Terraform"
    Name        = "TodoAppEc2Stack/DbPassword"
  }
}

# SSM Parameters for application configuration
resource "aws_ssm_parameter" "db_name" {
  name  = "/todo-app/db/name"
  type  = "String"
  value = "todo_app_aws_ec2_db"
  tags = {
    Name = "TodoAppEc2Stack/DbName"
  }
}

resource "aws_ssm_parameter" "db_port" {
  name  = "/todo-app/db/port"
  type  = "String"
  value = "5432"
  tags = {
    Name = "TodoAppEc2Stack/DbPort"
  }
}

resource "aws_ssm_parameter" "api_url" {
  name  = "/todo-app/frontend/api-url"
  type  = "String"
  value = "/api"
  tags = {
    Name = "TodoAppEc2Stack/ReactApiUrl"
  }
}