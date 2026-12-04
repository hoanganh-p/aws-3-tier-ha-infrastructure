# ─── Security Module ──────────────────────────────────────────────────────────────
# Security Group for RDS
resource "aws_security_group" "rds" {
  name        = "${var.name_prefix}/RDS"
  description = "Security group for RDS PostgreSQL"
  vpc_id      = var.vpc_id

  # PostgreSQL from EC2 instance SG (passed from ALB module)
  ingress {
    description     = "PostgreSQL from EC2 instances (ASG)"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [var.instance_security_group_id]
  }

  # All outbound
  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/RDS"
  })
}

# ─── Outputs ──────────────────────────────────────────────────────────────────────────
output "rds_security_group_id" {
  description = "RDS Security Group ID"
  value       = aws_security_group.rds.id
}