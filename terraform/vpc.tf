# ─── VPC ──────────────────────────────────────────────────────────────────────
resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "TodoAppEc2Stack/Vpc"
  }
}

# Internet Gateway
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "TodoAppEc2Stack/Vpc"
  }
}

# Public Subnets (2 AZs)
resource "aws_subnet" "public_1" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.0.0/24"
  availability_zone       = "us-east-1a"
  map_public_ip_on_launch = true

  tags = {
    "aws-cdk:subnet-name" = "public"
    "aws-cdk:subnet-type" = "Public"
    Name                  = "TodoAppEc2Stack/Vpc/publicSubnet1"
  }
}

resource "aws_subnet" "public_2" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = "us-east-1b"
  map_public_ip_on_launch = true

  tags = {
    "aws-cdk:subnet-name" = "public"
    "aws-cdk:subnet-type" = "Public"
    Name                  = "TodoAppEc2Stack/Vpc/publicSubnet2"
  }
}

# Private Subnets (2 AZs)
resource "aws_subnet" "private_1" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.2.0/24"
  availability_zone       = "us-east-1a"
  map_public_ip_on_launch = false

  tags = {
    "aws-cdk:subnet-name" = "private"
    "aws-cdk:subnet-type" = "Private"
    Name                  = "TodoAppEc2Stack/Vpc/privateSubnet1"
  }
}

resource "aws_subnet" "private_2" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.3.0/24"
  availability_zone       = "us-east-1b"
  map_public_ip_on_launch = false

  tags = {
    "aws-cdk:subnet-name" = "private"
    "aws-cdk:subnet-type" = "Private"
    Name                  = "TodoAppEc2Stack/Vpc/privateSubnet2"
  }
}

# NAT Gateway (conditional - only if nat_gateways > 0)
resource "aws_eip" "nat" {
  count = var.nat_gateways > 0 ? 1 : 0
  domain = "vpc"
  tags = {
    Name = "TodoAppEc2Stack/Vpc/publicSubnet1"
  }
}

resource "aws_nat_gateway" "main" {
  count = var.nat_gateways > 0 ? 1 : 0
  allocation_id = aws_eip.nat[0].id
  subnet_id     = aws_subnet.public_1.id

  tags = {
    Name = "TodoAppEc2Stack/Vpc/publicSubnet1"
  }

  depends_on = [aws_internet_gateway.main]
}

# Public Route Table
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "TodoAppEc2Stack/Vpc/publicSubnet1"
  }
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.main.id
}

resource "aws_route_table_association" "public_1" {
  subnet_id      = aws_subnet.public_1.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "public_2" {
  subnet_id      = aws_subnet.public_2.id
  route_table_id = aws_route_table.public.id
}

# Private Route Table (via NAT if enabled)
resource "aws_route_table" "private" {
  count = var.nat_gateways > 0 ? 1 : 0
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "TodoAppEc2Stack/Vpc/privateSubnet1"
  }
}

resource "aws_route" "private_nat" {
  count = var.nat_gateways > 0 ? 1 : 0
  route_table_id         = aws_route_table.private[0].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.main[0].id
}

resource "aws_route_table_association" "private_1" {
  count = var.nat_gateways > 0 ? 1 : 0
  subnet_id      = aws_subnet.private_1.id
  route_table_id = aws_route_table.private[0].id
}

resource "aws_route_table_association" "private_2" {
  count = var.nat_gateways > 0 ? 1 : 0
  subnet_id      = aws_subnet.private_2.id
  route_table_id = aws_route_table.private[0].id
}

