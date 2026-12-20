output "vpc_id" {
  description = "VPC ID."
  value       = aws_vpc.this.id
}

output "cidr_block" {
  description = "VPC CIDR."
  value       = aws_vpc.this.cidr_block
}

output "app_subnet_ids" {
  description = "Application tier subnets, one per AZ."
  value       = [for k, s in aws_subnet.this : s.id if local.subnets[k].tier == "app"]
}

output "data_subnet_ids" {
  description = "Data tier subnets, one per AZ (databases and replication instances)."
  value       = [for k, s in aws_subnet.this : s.id if local.subnets[k].tier == "data"]
}

output "transit_gateway_attachment_id" {
  description = "Give this to the network stack so it can associate the attachment with the right segment."
  value       = aws_ec2_transit_gateway_vpc_attachment.this.id
}

output "private_route_table_id" {
  description = "Route table for the app and data tiers."
  value       = aws_route_table.private.id
}
