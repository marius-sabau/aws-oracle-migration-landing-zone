output "transit_gateway_attachment_id" {
  description = "Add to stacks/03-network workload_attachments with segment = \"prod\"."
  value       = module.vpc.transit_gateway_attachment_id
}

output "oracle_endpoint" {
  description = "Target database host and port."
  value       = "${module.oracle.address}:${module.oracle.port}"
}

output "oracle_master_secret_arn" {
  description = "Secret that RDS manages for the master user. Rotate it; do not copy it."
  value       = module.oracle.master_user_secret_arn
}

output "dms_task_arns" {
  description = "Replication tasks (created stopped)."
  value       = module.dms.task_arns
}

output "datapump_bucket" {
  description = "Staging bucket for Data Pump files."
  value       = module.staging_bucket.bucket_name
}

output "landing_bucket" {
  description = "Data lake landing bucket."
  value       = module.landing_bucket.bucket_name
}
