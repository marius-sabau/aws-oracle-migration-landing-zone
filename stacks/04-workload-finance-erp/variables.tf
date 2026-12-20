variable "region" {
  description = "Home region."
  type        = string
  default     = "us-east-2"
}

variable "name" {
  description = "Workload and environment, used as the name prefix."
  type        = string
  default     = "finance-erp-prod"
}

variable "azs" {
  description = "Availability Zones."
  type        = list(string)
  default     = ["us-east-2a", "us-east-2b", "us-east-2c"]
}

variable "vpc_cidr" {
  description = "Workload VPC CIDR, unique across AWS and the data center."
  type        = string
  default     = "10.20.0.0/20"
}

variable "transit_gateway_id" {
  description = "stacks/03-network output transit_gateway_id (shared through AWS RAM)."
  type        = string
}

variable "flow_log_bucket_arn" {
  description = "stacks/01-log-archive output log_bucket_arn."
  type        = string
}

variable "onprem_cidrs" {
  description = "Data center networks: the source database and the application servers that stay on premises during the transition."
  type        = list(string)
  default     = ["10.200.0.0/16"]
}

variable "oracle" {
  description = "Target database settings. See the README for choosing the engine and licence model."
  type = object({
    engine                = optional(string, "oracle-ee-cdb")
    engine_version        = optional(string, "19")
    license_model         = optional(string, "bring-your-own-license")
    instance_class        = optional(string, "db.r6i.xlarge")
    allocated_storage     = optional(number, 200)
    max_allocated_storage = optional(number, 1000)
    db_name               = optional(string, "FINPROD")
    character_set_name    = optional(string, "AL32UTF8")
  })
  default = {}
}

variable "migration" {
  description = <<-EOT
    Source database and migration scope. Both secrets are created by the DBA team in this
    account before apply, each holding username, password, host and port, so no password is
    ever written in Terraform code or state.
  EOT
  type = object({
    source_service_name = string
    source_secret_arn   = string
    target_secret_arn   = string
    schemas             = list(string)
    migration_type      = optional(string, "full-load-and-cdc")
    cdc_start_position  = optional(string)
    land_in_data_lake   = optional(bool, true)
  })
}

variable "monthly_budget_usd" {
  description = "Monthly cost budget for the account. Alerts at 80% actual and 100% forecast."
  type        = number
  default     = 6000
}

variable "budget_alert_emails" {
  description = "Who receives budget alerts. Empty skips the budget."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default = {
    Project            = "oracle-migration"
    Workload           = "finance-erp"
    Environment        = "prod"
    CostCenter         = "finance-it"
    DataClassification = "confidential"
    ManagedBy          = "terraform"
  }
}
