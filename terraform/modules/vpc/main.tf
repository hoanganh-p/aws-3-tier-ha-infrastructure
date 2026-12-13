# ─── VPC Module ───────────────────────────────────────────────────────────────────
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/VPC"
  })
}

# Internet Gateway
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/IGW"
  })
}

# Public Subnets
resource "aws_subnet" "public" {
  count                   = length(var.public_subnet_cidrs)
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnet_cidrs[count.index]
  availability_zone       = var.availability_zones[count.index]
  map_public_ip_on_launch = true

  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/PublicSubnet${count.index + 1}"
    Type = "Public"
  })
}

# Private App Subnets (for EC2/ASG)
resource "aws_subnet" "private_app" {
  count                   = length(var.private_subnet_cidrs)
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.private_subnet_cidrs[count.index]
  availability_zone       = var.availability_zones[count.index]
  map_public_ip_on_launch = false

  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/PrivateAppSubnet${count.index + 1}"
    Type = "PrivateApp"
  })
}

# Private DB Subnets (for RDS) - no NAT route, fully isolated
resource "aws_subnet" "private_db" {
  count                   = length(var.db_subnet_cidrs)
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.db_subnet_cidrs[count.index]
  availability_zone       = var.availability_zones[count.index]
  map_public_ip_on_launch = false

  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/PrivateDBSubnet${count.index + 1}"
    Type = "PrivateDB"
  })
}

# NAT Gateways (one per AZ for HA)
resource "aws_eip" "nat" {
  count  = var.nat_gateways > 0 ? var.nat_gateways : 0
  domain = "vpc"

  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/NAT-EIP-${count.index + 1}"
  })
}

resource "aws_nat_gateway" "main" {
  count         = var.nat_gateways > 0 ? var.nat_gateways : 0
  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id

  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/NAT-${count.index + 1}"
  })

  depends_on = [aws_internet_gateway.main]
}

# Public Route Table
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/PublicRT"
  })
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.main.id
}

resource "aws_route_table_association" "public" {
  count          = length(var.public_subnet_cidrs)
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# Private App Route Tables (route each AZ through a NAT Gateway)
resource "aws_route_table" "private_app" {
  count  = var.nat_gateways > 0 ? length(var.private_subnet_cidrs) : 0
  vpc_id = aws_vpc.main.id

  tags = merge(var.common_tags, {
    Name = "${var.name_prefix}/PrivateAppRT-${count.index + 1}"
  })
}

resource "aws_route" "private_app_nat" {
  count                  = var.nat_gateways > 0 ? length(var.private_subnet_cidrs) : 0
  route_table_id         = aws_route_table.private_app[count.index].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.main[min(count.index, var.nat_gateways - 1)].id
}

resource "aws_route_table_association" "private_app" {
  count          = var.nat_gateways > 0 ? length(var.private_subnet_cidrs) : 0
  subnet_id      = aws_subnet.private_app[count.index].id
  route_table_id = aws_route_table.private_app[count.index].id
}

# Private DB Subnets have NO route table (fully isolated, no NAT, no IGW)

# ─── Outputs ──────────────────────────────────────────────────────────────────────────
output "vpc_id" {
  description = "VPC ID"
  value       = aws_vpc.main.id
}

output "vpc_cidr_block" {
  description = "VPC CIDR block"
  value       = aws_vpc.main.cidr_block
}

output "public_subnet_ids" {
  description = "Public Subnet IDs"
  value       = aws_subnet.public[*].id
}

output "private_app_subnet_ids" {
  description = "Private App Subnet IDs (for EC2/ASG)"
  value       = aws_subnet.private_app[*].id
}

output "private_db_subnet_ids" {
  description = "Private DB Subnet IDs (for RDS)"
  value       = aws_subnet.private_db[*].id
}

# Deprecated: use private_app_subnet_ids or private_db_subnet_ids
output "private_subnet_ids" {
  description = "Private Subnet IDs (legacy - maps to private_app_subnet_ids)"
  value       = aws_subnet.private_app[*].id
}

output "availability_zones" {
  description = "Availability Zones used"
  value       = var.availability_zones
}

output "nat_gateway_ids" {
  description = "NAT Gateway IDs"
  value       = var.nat_gateways > 0 ? aws_nat_gateway.main[*].id : []
}

output "nat_eip_ids" {
  description = "NAT EIP IDs"
  value       = var.nat_gateways > 0 ? aws_eip.nat[*].id : []
}