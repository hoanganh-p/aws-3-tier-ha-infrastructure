# ─── EC2 Module ───────────────────────────────────────────────────────────────────
# Data source for latest Amazon Linux 2023 AMI (ARM64 for Graviton/t4g)
data "aws_ami" "amazon_linux_2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-*-arm64"]
  }

  filter {
    name   = "architecture"
    values = ["arm64"]
  }
}

# Data source for Key Pair
data "aws_key_pair" "deploy_key" {
  key_name = var.key_pair_name
}

# Elastic IP for the instance
resource "aws_eip" "instance" {
  domain   = "vpc"
  instance = aws_instance.main.id

  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/InstanceEIP"
  })
}

# EC2 Instance
resource "aws_instance" "main" {
  ami                         = data.aws_ami.amazon_linux_2023.id
  instance_type               = var.instance_type
  key_name                    = var.key_pair_name
  subnet_id                   = var.public_subnet_ids[0]
  vpc_security_group_ids      = [var.instance_security_group_id]
  iam_instance_profile        = var.instance_profile_name
  user_data_replace_on_change = true

  root_block_device {
    volume_size           = var.volume_size
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true
  }

  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    ecr_repository_id = var.ecr_repository_id
    db_password_param = "/todo-app/db/password"
    db_endpoint_param = "/todo-app/db/endpoint"
    db_port_param     = "/todo-app/db/port"
    metrics_interval  = var.metrics_interval
    aws_region        = var.aws_region
  })

  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/Instance"
  })

  depends_on = [
    aws_ssm_parameter.db_password,
    aws_ssm_parameter.db_name,
    aws_ssm_parameter.db_port,
    aws_ssm_parameter.api_url,
    aws_ssm_parameter.db_endpoint,
  ]
}

# ─── Outputs ──────────────────────────────────────────────────────────────────────
output "instance_id" {
  description = "EC2 Instance ID"
  value       = aws_instance.main.id
}

output "instance_public_ip" {
  description = "EC2 Instance Public IP"
  value       = aws_instance.main.public_ip
}

output "instance_public_dns" {
  description = "EC2 Instance Public DNS"
  value       = aws_instance.main.public_dns
}

output "elastic_ip" {
  description = "Elastic IP allocated to the instance"
  value       = aws_eip.instance.public_ip
}

output "ssh_command" {
  description = "SSH command to connect to the instance"
  value       = "ssh -i ~/.ssh/${var.key_pair_name}.pem ec2-user@${aws_instance.main.public_ip}"
}