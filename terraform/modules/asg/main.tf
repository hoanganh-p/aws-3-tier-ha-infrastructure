# ─── ASG Module ──────────────────────────────────────────────────────────────────────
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

# IAM Role for EC2 Instances in ASG (reuses IAM module outputs)
# Note: We use the instance profile from the IAM module

# Launch Template for ASG
resource "aws_launch_template" "asg" {
  name_prefix   = "${var.name_prefix}-asg-"
  image_id      = data.aws_ami.amazon_linux_2023.id
  instance_type = var.instance_type

  key_name = var.key_pair_name

  vpc_security_group_ids = [var.instance_security_group_id]

  iam_instance_profile {
    name = var.instance_profile_name
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  user_data = base64encode(templatefile("${path.module}/user_data.sh.tftpl", {
    ecr_repository_id = var.ecr_repository_id
    db_password_param = "/todo-app/db/password"
    db_endpoint_param = "/todo-app/db/endpoint"
    db_port_param     = "/todo-app/db/port"
    metrics_interval  = var.metrics_interval
    aws_region        = var.aws_region
    environment       = var.environment
  }))

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = var.volume_size
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  tag_specifications {
    resource_type = "instance"
    tags = merge(var.common_tags, {
      Name = "${var.name_prefix}/ASG-Instance"
    })
  }

  lifecycle {
    create_before_destroy = true
  }
}

# Auto Scaling Group
resource "aws_autoscaling_group" "main" {
  name = "${var.name_prefix}-asg"
  launch_template {
    id      = aws_launch_template.asg.id
    version = "$Latest"
  }

  min_size         = var.asg_min_size
  max_size         = var.asg_max_size
  desired_capacity = var.asg_desired_capacity

  vpc_zone_identifier = var.private_subnet_ids

  target_group_arns = [var.target_group_arn]

  health_check_type         = "ELB"
  health_check_grace_period = 300

  termination_policies = ["Default"]

  tag {
    key                 = "Name"
    value               = "${var.name_prefix}/ASG"
    propagate_at_launch = false
  }

  dynamic "tag" {
    for_each = var.common_tags
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  lifecycle {
    ignore_changes = [desired_capacity]
  }

  instance_refresh {
    strategy = "Rolling"

    preferences {
      min_healthy_percentage = 50
      instance_warmup        = 300
    }

    triggers = ["tag"]
  }
}

# Lifecycle hook for graceful shutdown (separate resource)
resource "aws_autoscaling_lifecycle_hook" "termination" {
  name                   = "${var.name_prefix}-termination-hook"
  autoscaling_group_name = aws_autoscaling_group.main.name
  lifecycle_transition   = "autoscaling:EC2_INSTANCE_TERMINATING"
  heartbeat_timeout      = 300
  default_result         = "CONTINUE"
}

# ASG Attachment to Target Group (explicit, though target_group_arns handles it)
resource "aws_autoscaling_attachment" "asg_tg" {
  autoscaling_group_name = aws_autoscaling_group.main.name
  lb_target_group_arn    = var.target_group_arn
}

resource "aws_autoscaling_policy" "cpu_target_tracking" {
  name                   = "${var.name_prefix}-cpu-target-tracking"
  autoscaling_group_name = aws_autoscaling_group.main.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }

    target_value     = 70
    disable_scale_in = false
  }
}



# ─── Outputs ──────────────────────────────────────────────────────────────────────────
output "asg_name" {
  description = "Auto Scaling Group Name"
  value       = aws_autoscaling_group.main.name
}

output "asg_arn" {
  description = "Auto Scaling Group ARN"
  value       = aws_autoscaling_group.main.arn
}

output "launch_template_id" {
  description = "Launch Template ID"
  value       = aws_launch_template.asg.id
}

output "launch_template_latest_version" {
  description = "Launch Template Latest Version"
  value       = aws_launch_template.asg.latest_version
}