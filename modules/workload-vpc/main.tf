# A workload VPC with no internet gateway: private subnets only, a default route to the
# shared Transit Gateway (which sends internet-bound traffic through the central egress VPC
# and on-premises traffic over VPN or Direct Connect), and VPC endpoints for AWS APIs.

data "aws_region" "current" {}

locals {
  # Subnet plan inside the VPC CIDR (example for 10.20.0.0/20):
  #   app  tier  10.20.0.0/24 .. 10.20.2.0/24   one per AZ
  #   data tier  10.20.4.0/24 .. 10.20.6.0/24   one per AZ
  #   tgw  tier  10.20.15.0/28 ..               small, one per AZ, attachment ENIs only
  az_index = { for i, az in var.azs : az => i }

  subnets = merge(
    { for az, i in local.az_index : "app-${az}" => { tier = "app", az = az, cidr = cidrsubnet(var.cidr_block, 4, i) } },
    { for az, i in local.az_index : "data-${az}" => { tier = "data", az = az, cidr = cidrsubnet(var.cidr_block, 4, 4 + i) } },
    { for az, i in local.az_index : "tgw-${az}" => { tier = "tgw", az = az, cidr = cidrsubnet(cidrsubnet(var.cidr_block, 4, 15), 4, i) } },
  )
}

resource "aws_vpc" "this" {
  cidr_block           = var.cidr_block
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = var.name }
}

# Lock down the default security group so nothing can use it by accident.
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name}-default-do-not-use" }
}

resource "aws_subnet" "this" {
  for_each = local.subnets

  vpc_id            = aws_vpc.this.id
  cidr_block        = each.value.cidr
  availability_zone = each.value.az

  tags = { Name = "${var.name}-${each.key}", Tier = each.value.tier }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "this" {
  transit_gateway_id = var.transit_gateway_id
  vpc_id             = aws_vpc.this.id
  subnet_ids         = [for k, s in aws_subnet.this : s.id if local.subnets[k].tier == "tgw"]
  dns_support        = "enable"

  # Route table association and propagation belong to the Transit Gateway owner
  # (the network account), so they are set in stacks/03-network, not here.
  tags = { Name = "${var.name}-tgw" }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name}-private" }
}

resource "aws_route" "default_to_tgw" {
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  transit_gateway_id     = var.transit_gateway_id

  depends_on = [aws_ec2_transit_gateway_vpc_attachment.this]
}

resource "aws_route_table_association" "private" {
  for_each = { for k, s in aws_subnet.this : k => s.id if local.subnets[k].tier != "tgw" }

  subnet_id      = each.value
  route_table_id = aws_route_table.private.id
}

# --- VPC endpoints -----------------------------------------------------------

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${data.aws_region.current.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]

  tags = { Name = "${var.name}-s3" }
}

resource "aws_security_group" "endpoints" {
  name        = "${var.name}-vpc-endpoints"
  description = "HTTPS from inside the VPC to interface endpoints"
  vpc_id      = aws_vpc.this.id

  tags = { Name = "${var.name}-vpc-endpoints" }
}

resource "aws_vpc_security_group_ingress_rule" "endpoints_https" {
  security_group_id = aws_security_group.endpoints.id
  description       = "HTTPS from the VPC"
  cidr_ipv4         = var.cidr_block
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_endpoint" "interface" {
  for_each = toset(var.interface_endpoints)

  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${data.aws_region.current.region}.${each.value}"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = [for k, s in aws_subnet.this : s.id if local.subnets[k].tier == "app"]
  security_group_ids  = [aws_security_group.endpoints.id]

  tags = { Name = "${var.name}-${each.value}" }
}

# --- Flow logs to the central log archive -------------------------------------

resource "aws_flow_log" "this" {
  vpc_id                   = aws_vpc.this.id
  traffic_type             = "ALL"
  log_destination_type     = "s3"
  log_destination          = var.flow_log_bucket_arn
  max_aggregation_interval = 60

  destination_options {
    file_format        = "parquet"
    per_hour_partition = true
  }

  tags = { Name = "${var.name}-flow-logs" }
}
