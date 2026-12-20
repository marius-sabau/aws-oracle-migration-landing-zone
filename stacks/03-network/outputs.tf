output "transit_gateway_id" {
  description = "Pass to workload stacks as transit_gateway_id."
  value       = aws_ec2_transit_gateway.this.id
}

output "route_table_ids" {
  description = "Transit Gateway route table per segment."
  value       = { for k, rt in aws_ec2_transit_gateway_route_table.segment : k => rt.id }
}

output "egress_vpc_id" {
  description = "Central egress VPC."
  value       = aws_vpc.egress.id
}
