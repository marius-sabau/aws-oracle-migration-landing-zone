variable "bucket_name" {
  description = "Globally unique bucket name."
  type        = string
}

variable "kms_key_arn" {
  description = "Customer managed KMS key used for SSE-KMS."
  type        = string
}

variable "transition_to_ia_days" {
  description = "Days before current objects move to S3 Standard-IA. Null keeps them in Standard."
  type        = number
  default     = 30
}

variable "expiration_days" {
  description = "Days before current objects expire. Null keeps them indefinitely (a data lake raw zone); set it for staging buckets."
  type        = number
  default     = null
}

variable "noncurrent_version_expiration_days" {
  description = "Days before overwritten or deleted object versions are removed."
  type        = number
  default     = 90
}

variable "access_log_bucket" {
  description = "Optional bucket name for S3 server access logs."
  type        = string
  default     = null
}

variable "force_destroy" {
  description = "Allow terraform destroy to empty the bucket. Keep false outside sandboxes."
  type        = bool
  default     = false
}
