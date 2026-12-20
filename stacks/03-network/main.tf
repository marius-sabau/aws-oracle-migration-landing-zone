# Network account: a Transit Gateway hub shared with workload accounts, three routing
# segments, a central egress VPC with NAT gateways, and an optional VPN to the data center.
#
# Segments (Transit Gateway route tables):
#   prod     prod VPCs. Default route to egress, on premises via VPN or Direct Connect.
#   nonprod  same shape as prod, but prod and nonprod never learn each other's routes.
#   shared   egress VPC and VPN. Learns every workload route so return traffic works.

locals {
  segments = toset(["prod", "nonprod", "shared"])

  az_index = { for i, az in var.azs : az => i }

  # Egress VPC subnet plan (example for 10.10.0.0/22):
  #   public  10.10.0.0/26, 10.10.0.64/26, 10.10.0.128/26   NAT gateways
  #   tgw     10.10.3.0/28, 10.10.3.16/28, 10.10.3.32/28    attachment ENIs
  public_subnets = { for az, i in local.az_index : az => cidrsubnet(var.egress_vpc_cidr, 4, i) }
  tgw_subnets    = { for az, i in local.az_index : az => cidrsubnet(var.egress_vpc_cidr, 6, 48 + i) }

  nat_azs = var.nat_gateway_per_az ? var.azs : [var.azs[0]]
}

# --- Transit Gateway ----------------------------------------------------------

resource "aws_ec2_transit_gateway" "this" {
  #checkov:skip=CKV_AWS_331:Shared only with the Workloads OU (no external principals), the Sandbox SCP blocks attachments, and an attachment reaches nothing until this stack associates it with a segment.
  description                     = "${var.name_prefix} network hub"
  amazon_side_asn                 = var.amazon_side_asn
  auto_accept_shared_attachments  = "enable"
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  dns_support                     = "enable"
  vpn_ecmp_support                = "enable"

  tags = { Name = "${var.name_prefix}-tgw" }
}

resource "aws_ec2_transit_gateway_route_table" "segment" {
  for_each = local.segments

  transit_gateway_id = aws_ec2_transit_gateway.this.id
  tags               = { Name = "${var.name_prefix}-tgw-${each.key}" }
}

resource "aws_ram_resource_share" "tgw" {
  name                      = "${var.name_prefix}-tgw"
  allow_external_principals = false
}

resource "aws_ram_resource_association" "tgw" {
  resource_share_arn = aws_ram_resource_share.tgw.arn
  resource_arn       = aws_ec2_transit_gateway.this.arn
}

resource "aws_ram_principal_association" "ou" {
  for_each = toset(var.share_with_ou_arns)

  resource_share_arn = aws_ram_resource_share.tgw.arn
  principal          = each.value
}

# --- Egress VPC ---------------------------------------------------------------

resource "aws_vpc" "egress" {
  cidr_block           = var.egress_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${var.name_prefix}-egress" }
}

resource "aws_default_security_group" "egress" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "${var.name_prefix}-egress-default-do-not-use" }
}

resource "aws_internet_gateway" "egress" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "${var.name_prefix}-egress" }
}

resource "aws_subnet" "public" {
  for_each = local.public_subnets

  vpc_id            = aws_vpc.egress.id
  cidr_block        = each.value
  availability_zone = each.key

  tags = { Name = "${var.name_prefix}-egress-public-${each.key}" }
}

resource "aws_subnet" "tgw" {
  for_each = local.tgw_subnets

  vpc_id            = aws_vpc.egress.id
  cidr_block        = each.value
  availability_zone = each.key

  tags = { Name = "${var.name_prefix}-egress-tgw-${each.key}" }
}

resource "aws_eip" "nat" {
  for_each = toset(local.nat_azs)

  domain = "vpc"
  tags   = { Name = "${var.name_prefix}-nat-${each.key}" }
}

resource "aws_nat_gateway" "this" {
  for_each = toset(local.nat_azs)

  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = aws_subnet.public[each.key].id

  tags       = { Name = "${var.name_prefix}-nat-${each.key}" }
  depends_on = [aws_internet_gateway.egress]
}

resource "aws_ec2_transit_gateway_vpc_attachment" "egress" {
  transit_gateway_id = aws_ec2_transit_gateway.this.id
  vpc_id             = aws_vpc.egress.id
  subnet_ids         = [for s in aws_subnet.tgw : s.id]
  dns_support        = "enable"

  transit_gateway_default_route_table_association = false
  transit_gateway_default_route_table_propagation = false

  tags = { Name = "${var.name_prefix}-egress" }
}

# Public subnets: internet through the IGW, private networks back through the TGW.
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "${var.name_prefix}-egress-public" }
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.egress.id
}

resource "aws_route" "public_internal" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = var.internal_supernet
  transit_gateway_id     = aws_ec2_transit_gateway.this.id

  depends_on = [aws_ec2_transit_gateway_vpc_attachment.egress]
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# TGW subnets: everything goes to the NAT gateway in the same AZ (or the single one).
resource "aws_route_table" "tgw" {
  for_each = local.tgw_subnets

  vpc_id = aws_vpc.egress.id
  tags   = { Name = "${var.name_prefix}-egress-tgw-${each.key}" }
}

resource "aws_route" "tgw_to_nat" {
  for_each = local.tgw_subnets

  route_table_id         = aws_route_table.tgw[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this[var.nat_gateway_per_az ? each.key : var.azs[0]].id
}

resource "aws_route_table_association" "tgw" {
  for_each = aws_subnet.tgw

  subnet_id      = each.value.id
  route_table_id = aws_route_table.tgw[each.key].id
}

resource "aws_flow_log" "egress" {
  vpc_id                   = aws_vpc.egress.id
  traffic_type             = "ALL"
  log_destination_type     = "s3"
  log_destination          = var.flow_log_bucket_arn
  max_aggregation_interval = 60

  destination_options {
    file_format        = "parquet"
    per_hour_partition = true
  }

  tags = { Name = "${var.name_prefix}-egress-flow-logs" }
}

# --- Site-to-site VPN (optional) ----------------------------------------------

resource "aws_customer_gateway" "dc" {
  count = var.vpn == null ? 0 : 1

  bgp_asn    = var.vpn.bgp_asn
  ip_address = var.vpn.customer_gateway_ip
  type       = "ipsec.1"

  tags = { Name = "${var.name_prefix}-datacenter" }
}

resource "aws_vpn_connection" "dc" {
  count = var.vpn == null ? 0 : 1

  customer_gateway_id = aws_customer_gateway.dc[0].id
  transit_gateway_id  = aws_ec2_transit_gateway.this.id
  type                = "ipsec.1"
  static_routes_only  = false

  tunnel1_ike_versions                 = ["ikev2"]
  tunnel1_phase1_encryption_algorithms = ["AES256"]
  tunnel1_phase1_integrity_algorithms  = ["SHA2-256"]
  tunnel1_phase1_dh_group_numbers      = [20]
  tunnel1_phase2_encryption_algorithms = ["AES256"]
  tunnel1_phase2_integrity_algorithms  = ["SHA2-256"]
  tunnel1_phase2_dh_group_numbers      = [20]

  tunnel2_ike_versions                 = ["ikev2"]
  tunnel2_phase1_encryption_algorithms = ["AES256"]
  tunnel2_phase1_integrity_algorithms  = ["SHA2-256"]
  tunnel2_phase1_dh_group_numbers      = [20]
  tunnel2_phase2_encryption_algorithms = ["AES256"]
  tunnel2_phase2_integrity_algorithms  = ["SHA2-256"]
  tunnel2_phase2_dh_group_numbers      = [20]

  tags = { Name = "${var.name_prefix}-datacenter" }
}

# --- Segment routing ----------------------------------------------------------

locals {
  # Attachments that live in the shared segment: the egress VPC and the VPN.
  shared_attachments = merge(
    { egress = aws_ec2_transit_gateway_vpc_attachment.egress.id },
    var.vpn == null ? {} : { vpn = aws_vpn_connection.dc[0].transit_gateway_attachment_id },
  )

  # Every workload segment learns the VPN's on-premises routes (BGP).
  vpn_propagations = var.vpn == null ? {} : {
    for seg in ["prod", "nonprod"] : seg => aws_vpn_connection.dc[0].transit_gateway_attachment_id
  }
}

resource "aws_ec2_transit_gateway_route_table_association" "shared" {
  for_each = local.shared_attachments

  transit_gateway_attachment_id  = each.value
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.segment["shared"].id
}

resource "aws_ec2_transit_gateway_route" "default_to_egress" {
  for_each = toset(["prod", "nonprod"])

  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.egress.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.segment[each.key].id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "vpn" {
  for_each = local.vpn_propagations

  transit_gateway_attachment_id  = each.value
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.segment[each.key].id
}

resource "aws_ec2_transit_gateway_route_table_association" "workload" {
  for_each = var.workload_attachments

  transit_gateway_attachment_id  = each.value.attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.segment[each.value.segment].id
}

# Workload routes go only to the shared segment, never to the other workload segment.
resource "aws_ec2_transit_gateway_route_table_propagation" "workload" {
  for_each = var.workload_attachments

  transit_gateway_attachment_id  = each.value.attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.segment["shared"].id
}
