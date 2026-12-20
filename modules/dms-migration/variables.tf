variable "name" {
  description = "Name prefix, e.g. finance-erp-prod."
  type        = string
}

variable "vpc_id" {
  description = "VPC for the replication instance."
  type        = string
}

variable "subnet_ids" {
  description = "Data tier subnets in at least two Availability Zones."
  type        = list(string)
}

variable "kms_key_arn" {
  description = "KMS key for replication instance storage, the endpoint secrets and the S3 target."
  type        = string
}

variable "replication_instance_class" {
  description = "Replication instance class. Size for the CDC peak, not the full load average."
  type        = string
  default     = "dms.r6i.large"
}

variable "allocated_storage" {
  description = "Replication instance storage in GiB (holds cached changes during full load)."
  type        = number
  default     = 200
}

variable "multi_az" {
  description = "Standby replication instance in a second AZ, so CDC survives an AZ failure."
  type        = bool
  default     = true
}

variable "source_database" {
  description = <<-EOT
    Source Oracle database on premises. The secret holds username, password, host and port
    for a dedicated migration user, and is created by the DBA team outside Terraform so the
    password never appears in code or state.
  EOT
  type = object({
    database_name = string # service name
    secret_arn    = string
  })
}

variable "source_cidrs" {
  description = "On-premises networks where the source database listens."
  type        = list(string)
}

variable "source_port" {
  description = "Source listener port."
  type        = number
  default     = 1521
}

variable "target_database" {
  description = "RDS for Oracle target. The secret holds the DMS user's username, password, host and port."
  type = object({
    database_name     = string
    secret_arn        = string
    security_group_id = string
    port              = number
  })
}

variable "schemas" {
  description = "Source schemas to migrate. Table selection is by schema; exclusions go in exclude_tables."
  type        = list(string)

  validation {
    condition     = length(var.schemas) > 0
    error_message = "List at least one schema."
  }
}

variable "exclude_tables" {
  description = "Table name patterns to leave behind in every schema (scratch and staging tables)."
  type        = list(string)
  default     = ["%_TMP", "%_BKP", "TOAD_PLAN_TABLE"]
}

variable "migration_type" {
  description = <<-EOT
    full-load-and-cdc for small and mid-size schemas. For large databases, load with
    Data Pump first and use cdc from the export SCN (see docs/cutover-runbook.md).
  EOT
  type        = string
  default     = "full-load-and-cdc"

  validation {
    condition     = contains(["full-load", "cdc", "full-load-and-cdc"], var.migration_type)
    error_message = "migration_type must be full-load, cdc or full-load-and-cdc."
  }
}

variable "cdc_start_position" {
  description = "With migration_type = cdc: where change capture starts, e.g. the Data Pump export SCN as \"scn:123456789\". Null starts from now."
  type        = string
  default     = null
}

variable "landing_bucket" {
  description = "Optional data lake landing bucket. When set, a second task streams the same changes to S3 as Parquet."
  type = object({
    name   = string
    arn    = string
    folder = string
  })
  default = null
}

variable "create_service_roles" {
  description = "Create the account-wide dms-vpc-role and dms-cloudwatch-logs-role. Set false if they already exist in the account."
  type        = bool
  default     = true
}
