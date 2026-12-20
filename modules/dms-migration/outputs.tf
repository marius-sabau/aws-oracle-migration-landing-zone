output "security_group_id" {
  description = "Security group of the replication instance. Allow it on the target listener."
  value       = aws_security_group.this.id
}

output "replication_instance_arn" {
  description = "Replication instance ARN."
  value       = aws_dms_replication_instance.this.replication_instance_arn
}

output "task_arns" {
  description = "Replication task ARNs. Tasks are created stopped; start them from the runbook."
  value = merge(
    { to_rds = aws_dms_replication_task.to_rds.replication_task_arn },
    var.landing_bucket == null ? {} : { to_s3 = aws_dms_replication_task.to_s3[0].replication_task_arn },
  )
}

output "table_mappings" {
  description = "Rendered table mappings, for review."
  value       = local.table_mappings
}
