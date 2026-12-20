variable "region" {
  description = "Home region of the landing zone."
  type        = string
  default     = "us-east-2"
}

variable "name_prefix" {
  description = "Short prefix for resource names."
  type        = string
  default     = "example"
}

variable "log_retention_days" {
  description = "How long audit logs are kept. Seven years covers most financial record-keeping rules."
  type        = number
  default     = 2557
}

variable "object_lock_days" {
  description = "Days each log object is write-protected (Object Lock, governance mode). 0 disables it."
  type        = number
  default     = 365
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
