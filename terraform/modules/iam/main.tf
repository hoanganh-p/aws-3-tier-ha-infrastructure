# ─── IAM Module ───────────────────────────────────────────────────────────────────
# IAM Role for EC2 Instance
resource "aws_iam_role" "instance" {
  name = "${var.name_prefix}-InstanceRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "ec2.amazonaws.com"
      }
    }]
  })

  tags = var.common_tags
}

# Attach AWS Managed Policies
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "cloudwatch" {
  role       = aws_iam_role.instance.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

# Inline Policy for SSM Parameter Store access
resource "aws_iam_role_policy" "ssm_params" {
  name = "${var.name_prefix}-InstanceRole-SSMParamsAccess"
  role = aws_iam_role.instance.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "AllowReadSSMParameters"
      Effect = "Allow"
      Action = [
        "ssm:GetParameter",
        "ssm:GetParameters"
      ]
      Resource = [
        "arn:aws:ssm:${var.aws_region}:${var.account_id}:parameter/todo-app/*"
      ]
    }]
  })
}

# Instance Profile
resource "aws_iam_instance_profile" "instance" {
  name = "${var.name_prefix}-InstanceProfile"
  role = aws_iam_role.instance.name
}

# IAM Role for RDS Enhanced Monitoring
resource "aws_iam_role" "rds_monitoring" {
  name = "${var.name_prefix}-RDSMonitoringRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "monitoring.rds.amazonaws.com"
      }
    }]
  })

  tags = var.common_tags
}

resource "aws_iam_role_policy_attachment" "rds_monitoring" {
  role       = aws_iam_role.rds_monitoring.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

# ─── Outputs ──────────────────────────────────────────────────────────────────────
output "instance_role_arn" {
  description = "EC2 Instance Role ARN"
  value       = aws_iam_role.instance.arn
}

output "instance_profile_arn" {
  description = "EC2 Instance Profile ARN"
  value       = aws_iam_instance_profile.instance.arn
}

output "instance_profile_name" {
  description = "EC2 Instance Profile Name"
  value       = aws_iam_instance_profile.instance.name
}

output "rds_monitoring_role_arn" {
  description = "RDS Monitoring Role ARN"
  value       = aws_iam_role.rds_monitoring.arn
}