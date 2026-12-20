output "log_bucket_name" {
  description = "Pass to stacks/02-organization as log_bucket_name."
  value       = aws_s3_bucket.logs.id
}

output "log_bucket_arn" {
  description = "Pass to the network and workload stacks as flow_log_bucket_arn."
  value       = aws_s3_bucket.logs.arn
}

output "log_kms_key_arn" {
  description = "Pass to stacks/02-organization as log_kms_key_arn."
  value       = aws_kms_key.logs.arn
}
