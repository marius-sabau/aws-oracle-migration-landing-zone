output "organizational_unit_ids" {
  description = "OU IDs, for moving accounts into place."
  value = {
    security          = aws_organizations_organizational_unit.security.id
    infrastructure    = aws_organizations_organizational_unit.infrastructure.id
    workloads         = aws_organizations_organizational_unit.workloads.id
    workloads_prod    = aws_organizations_organizational_unit.workloads_prod.id
    workloads_nonprod = aws_organizations_organizational_unit.workloads_nonprod.id
    sandbox           = aws_organizations_organizational_unit.sandbox.id
  }
}

output "workloads_ou_arn" {
  description = "Pass to stacks/03-network so the Transit Gateway is shared with every workload account."
  value       = aws_organizations_organizational_unit.workloads.arn
}

output "scp_ids" {
  description = "Service control policy IDs."
  value       = { for k, p in aws_organizations_policy.scp : k => p.id }
}

output "rendered_scps" {
  description = "Rendered SCP documents, for review and size checks (SCPs are limited to 5,120 characters)."
  value       = { for k, s in local.scps : k => s.content }
}
