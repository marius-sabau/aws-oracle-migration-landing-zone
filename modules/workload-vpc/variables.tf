variable "name" {
  description = "Name prefix for every resource, e.g. finance-erp-prod."
  type        = string
}

variable "cidr_block" {
  description = "VPC CIDR. A /20 gives three /24 subnets per tier across three AZs, with room to grow."
  type        = string

  validation {
    condition     = can(cidrhost(var.cidr_block, 0)) && tonumber(split("/", var.cidr_block)[1]) <= 20
    error_message = "cidr_block must be a valid CIDR of /20 or larger."
  }
}

variable "azs" {
  description = "Availability Zones to spread subnets across (two or three)."
  type        = list(string)

  validation {
    condition     = length(var.azs) >= 2 && length(var.azs) <= 3
    error_message = "Use two or three Availability Zones."
  }
}

variable "transit_gateway_id" {
  description = "Transit Gateway shared from the network account through AWS RAM."
  type        = string
}

variable "interface_endpoints" {
  description = "AWS services reached through interface endpoints, so traffic to them never leaves the VPC."
  type        = list(string)
  default     = ["secretsmanager", "kms", "logs", "monitoring", "ssm", "ssmmessages", "ec2messages"]
}

variable "flow_log_bucket_arn" {
  description = "Central log archive bucket that receives VPC flow logs."
  type        = string
}
