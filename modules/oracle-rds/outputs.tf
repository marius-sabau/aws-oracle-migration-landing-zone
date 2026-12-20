output "address" {
  description = "Database host name."
  value       = aws_db_instance.this.address
}

output "port" {
  description = "Listener port."
  value       = aws_db_instance.this.port
}

output "db_instance_arn" {
  description = "Database ARN."
  value       = aws_db_instance.this.arn
}

output "security_group_id" {
  description = "Security group on the listener."
  value       = aws_security_group.this.id
}

output "master_user_secret_arn" {
  description = "Secrets Manager secret that RDS manages for the master user."
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
}

output "parameter_group_family" {
  description = "Parameter group family derived from engine and version."
  value       = local.family
}
