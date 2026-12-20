variable "region" {
  description = "Home region."
  type        = string
  default     = "us-east-2"
}

variable "name_prefix" {
  description = "Short prefix for resource names."
  type        = string
  default     = "example"
}

variable "amazon_side_asn" {
  description = "BGP ASN of the Transit Gateway."
  type        = number
  default     = 64512
}

variable "azs" {
  description = "Availability Zones for the egress VPC."
  type        = list(string)
  default     = ["us-east-2a", "us-east-2b", "us-east-2c"]
}

variable "egress_vpc_cidr" {
  description = "CIDR of the central egress VPC."
  type        = string
  default     = "10.10.0.0/22"
}

variable "internal_supernet" {
  description = "Summary of every private network (AWS and on premises). Return traffic for it goes back to the Transit Gateway."
  type        = string
  default     = "10.0.0.0/8"
}

variable "nat_gateway_per_az" {
  description = "One NAT gateway per AZ (resilient) or a single one (cheaper, fine for non-production)."
  type        = bool
  default     = true
}

variable "share_with_ou_arns" {
  description = "OU ARNs the Transit Gateway is shared with through AWS RAM (stacks/02-organization output workloads_ou_arn)."
  type        = list(string)
}

variable "flow_log_bucket_arn" {
  description = "Central log archive bucket (stacks/01-log-archive output log_bucket_arn)."
  type        = string
}

variable "vpn" {
  description = <<-EOT
    Optional site-to-site VPN to the data center, attached to the Transit Gateway.
    In production, Direct Connect is the primary path and this VPN is the backup.
  EOT
  type = object({
    customer_gateway_ip = string
    bgp_asn             = number
  })
  default = null
}

variable "workload_attachments" {
  description = <<-EOT
    Transit Gateway attachments created by workload accounts, and the segment each one joins.
    Fill in after each workload stack is applied (its output transit_gateway_attachment_id).
  EOT
  type = map(object({
    attachment_id = string
    segment       = string
  }))
  default = {}

  validation {
    condition     = alltrue([for a in values(var.workload_attachments) : contains(["prod", "nonprod"], a.segment)])
    error_message = "segment must be prod or nonprod."
  }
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
