# ─── Monitoring Module ────────────────────────────────────────────────────────────
# CloudWatch Log Groups
resource "aws_cloudwatch_log_group" "user_data" {
  name              = "/aws/ec2/${var.name_prefix}/user-data"
  retention_in_days = 30
}

resource "aws_cloudwatch_log_group" "docker_compose" {
  name              = "/aws/ec2/${var.name_prefix}/docker-compose"
  retention_in_days = 30
}

# CloudWatch Dashboard
resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "${var.name_prefix}-Dashboard"

  dashboard_body = jsonencode({
    widgets = [
      # Row 1: EC2 CPU & Memory
      {
        type   = "metric"
        x      = 0
        y      = 0
        width  = 12
        height = 6
        properties = {
          metrics = [
            ["${var.name_prefix}/EC2", "cpu_usage_idle", "InstanceId", var.instance_id],
            [".", "cpu_usage_user", ".", "."],
            [".", "cpu_usage_system", ".", "."]
          ]
          view    = "timeSeries"
          stacked = false
          region  = var.aws_region
          title   = "CPU Utilization"
          period  = 60
          stat    = "Average"
          yAxis   = { left = { min = 0, max = 100 } }
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 0
        width  = 12
        height = 6
        properties = {
          metrics = [
            ["${var.name_prefix}/EC2", "mem_used_percent", "InstanceId", var.instance_id]
          ]
          view    = "timeSeries"
          stacked = false
          region  = var.aws_region
          title   = "Memory Utilization"
          period  = 60
          stat    = "Average"
          yAxis   = { left = { min = 0, max = 100 } }
        }
      },
      # Row 2: EC2 Disk & Disk I/O
      {
        type   = "metric"
        x      = 0
        y      = 6
        width  = 12
        height = 6
        properties = {
          metrics = [
            ["${var.name_prefix}/EC2", "used_percent", "InstanceId", var.instance_id, "path", "/"]
          ]
          view    = "timeSeries"
          stacked = false
          region  = var.aws_region
          title   = "Disk Usage"
          period  = 60
          stat    = "Average"
          yAxis   = { left = { min = 0, max = 100 } }
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 6
        width  = 12
        height = 6
        properties = {
          metrics = [
            ["${var.name_prefix}/EC2", "read_bytes", "InstanceId", var.instance_id],
            [".", "write_bytes", ".", "."]
          ]
          view    = "timeSeries"
          stacked = false
          region  = var.aws_region
          title   = "Disk I/O"
          period  = 60
          stat    = "Average"
        }
      },
      # Row 3: EC2 Network & CloudFront
      {
        type   = "metric"
        x      = 0
        y      = 12
        width  = 12
        height = 6
        properties = {
          metrics = [
            ["${var.name_prefix}/EC2", "tcp_established", "InstanceId", var.instance_id],
            [".", "tcp_time_wait", ".", "."]
          ]
          view    = "timeSeries"
          stacked = false
          region  = var.aws_region
          title   = "Network Connections"
          period  = 60
          stat    = "Average"
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 12
        width  = 12
        height = 6
        properties = {
          metrics = [
            ["AWS/CloudFront", "Requests", "DistributionId", var.cloudfront_distribution_id],
            [".", "BytesDownloaded", ".", "."],
            [".", "4xxErrorRate", ".", "."],
            [".", "5xxErrorRate", ".", "."]
          ]
          view    = "timeSeries"
          stacked = false
          region  = "us-east-1"
          title   = "CloudFront Metrics"
          period  = 300
          stat    = "Sum"
        }
      },
      # Row 4: RDS Metrics
      {
        type   = "metric"
        x      = 0
        y      = 18
        width  = 12
        height = 6
        properties = {
          metrics = [
            ["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", var.rds_instance_identifier],
            [".", "FreeableMemory", ".", "."],
            [".", "FreeStorageSpace", ".", "."]
          ]
          view    = "timeSeries"
          stacked = false
          region  = var.aws_region
          title   = "RDS CPU, Memory, Storage"
          period  = 60
          stat    = "Average"
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 18
        width  = 12
        height = 6
        properties = {
          metrics = [
            ["AWS/RDS", "DatabaseConnections", "DBInstanceIdentifier", var.rds_instance_identifier],
            [".", "ReadIOPS", ".", "."],
            [".", "WriteIOPS", ".", "."],
            [".", "ReadLatency", ".", "."],
            [".", "WriteLatency", ".", "."]
          ]
          view    = "timeSeries"
          stacked = false
          region  = var.aws_region
          title   = "RDS Connections & I/O"
          period  = 60
          stat    = "Average"
        }
      }
    ]
  })
}

# ─── Outputs ──────────────────────────────────────────────────────────────────────────
output "dashboard_name" {
  description = "CloudWatch Dashboard name"
  value       = aws_cloudwatch_dashboard.main.dashboard_name
}