variable "region" {
  description = "Home region of the landing zone (where the organization trail lives)."
  type        = string
  default     = "us-east-2"
}

variable "name_prefix" {
  description = "Short prefix for resource names. Must match stacks/01-log-archive."
  type        = string
  default     = "example"
}

variable "allowed_regions" {
  description = "Regions where workloads may run. Global services are exempt in the region guardrail."
  type        = list(string)
  default     = ["us-east-2", "us-east-1"]
}

variable "platform_role_name" {
  description = "Role the platform team uses to run Terraform. Guardrails exempt it so the baseline can be maintained."
  type        = string
  default     = "platform-terraform"
}

variable "log_bucket_name" {
  description = "Output log_bucket_name of stacks/01-log-archive."
  type        = string
}

variable "log_kms_key_arn" {
  description = "Output log_kms_key_arn of stacks/01-log-archive."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default = {
    Project    = "landing-zone"
    ManagedBy  = "terraform"
    CostCenter = "platform"
  }
}
