variable "name" {
  description = "Identifier prefix, e.g. finance-erp-prod."
  type        = string
}

variable "vpc_id" {
  description = "VPC for the database."
  type        = string
}

variable "subnet_ids" {
  description = "Data tier subnets in at least two Availability Zones."
  type        = list(string)
}

variable "engine" {
  description = "RDS for Oracle engine. The -cdb engines use the multitenant architecture, which is the only one supported after 19c."
  type        = string
  default     = "oracle-ee-cdb"

  validation {
    condition     = contains(["oracle-ee", "oracle-ee-cdb", "oracle-se2", "oracle-se2-cdb"], var.engine)
    error_message = "engine must be oracle-ee, oracle-ee-cdb, oracle-se2 or oracle-se2-cdb."
  }
}

variable "engine_version" {
  description = "Oracle version. A major version such as 19 lets RDS pick the current release update."
  type        = string
  default     = "19"
}

variable "license_model" {
  description = "bring-your-own-license, or license-included (Standard Edition 2 only)."
  type        = string
  default     = "bring-your-own-license"

  validation {
    condition     = contains(["bring-your-own-license", "license-included"], var.license_model)
    error_message = "license_model must be bring-your-own-license or license-included."
  }

  # License Included exists only for Standard Edition 2. Enterprise Edition on RDS is always BYOL.
  validation {
    condition     = var.license_model == "bring-your-own-license" || startswith(var.engine, "oracle-se2")
    error_message = "license-included is only available for oracle-se2 and oracle-se2-cdb. Enterprise Edition on RDS is bring-your-own-license."
  }
}

variable "instance_class" {
  description = "Instance class. Under BYOL every vCPU counts toward the Oracle licence, so size from AWR data, not from the old server."
  type        = string
  default     = "db.r6i.xlarge"
}

variable "allocated_storage" {
  description = "Initial gp3 storage in GiB."
  type        = number
  default     = 200
}

variable "max_allocated_storage" {
  description = "Storage autoscaling ceiling in GiB."
  type        = number
  default     = 1000
}

variable "multi_az" {
  description = "Synchronous standby in a second AZ. Keep true for production."
  type        = bool
  default     = true
}

variable "db_name" {
  description = "Oracle database name (up to 8 characters)."
  type        = string
  default     = "FINPROD"

  validation {
    condition     = can(regex("^[A-Za-z][A-Za-z0-9]{0,7}$", var.db_name))
    error_message = "db_name must start with a letter and be at most 8 letters or digits."
  }
}

variable "character_set_name" {
  description = "Database character set. Match the source unless the migration plan includes a conversion."
  type        = string
  default     = "AL32UTF8"
}

variable "kms_key_arn" {
  description = "KMS key for storage, the managed master password secret and Performance Insights."
  type        = string
}

variable "allowed_cidrs" {
  description = "Networks allowed to reach the listener, e.g. application subnets and on-premises."
  type        = list(string)
  default     = []
}

variable "allowed_security_group_ids" {
  description = "Security groups allowed to reach the listener, e.g. the DMS replication instance."
  type        = list(string)
  default     = []
}

variable "port" {
  description = "Listener port."
  type        = number
  default     = 1521
}

variable "backup_retention_days" {
  description = "Automated backup retention in days."
  type        = number
  default     = 14
}

variable "s3_integration_bucket_arns" {
  description = "Buckets the database may read and write for Data Pump files. Empty disables S3 integration."
  type        = list(string)
  default     = []
}

variable "deletion_protection" {
  description = "Block deletes. Keep true outside sandboxes."
  type        = bool
  default     = true
}
