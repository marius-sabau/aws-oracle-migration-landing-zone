# Production workload account for the finance ERP database: the VPC on the shared
# network, a customer managed key, a Data Pump staging bucket, the data lake landing
# bucket, RDS for Oracle and the DMS replication that moves the data, plus a budget.

data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
}

# --- Encryption key for everything in this workload --------------------------

data "aws_iam_policy_document" "data_key" {
  #checkov:skip=CKV_AWS_109:In a key policy, Resource "*" means this key only.
  #checkov:skip=CKV_AWS_111:In a key policy, Resource "*" means this key only.
  #checkov:skip=CKV_AWS_356:In a key policy, Resource "*" means this key only.
  statement {
    sid       = "AccountAdministration"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
  }
}

resource "aws_kms_key" "data" {
  description             = "${var.name} data: database, backups, secrets, S3, DMS"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.data_key.json
}

resource "aws_kms_alias" "data" {
  name          = "alias/${var.name}-data"
  target_key_id = aws_kms_key.data.key_id
}

# --- Network ------------------------------------------------------------------

module "vpc" {
  source = "../../modules/workload-vpc"

  name                = var.name
  cidr_block          = var.vpc_cidr
  azs                 = var.azs
  transit_gateway_id  = var.transit_gateway_id
  flow_log_bucket_arn = var.flow_log_bucket_arn
}

# --- Buckets ------------------------------------------------------------------

# Data Pump dump files pass through here on the way into RDS. Short-lived by design.
module "staging_bucket" {
  source = "../../modules/landing-bucket"

  bucket_name           = "${var.name}-datapump-${local.account_id}"
  kms_key_arn           = aws_kms_key.data.arn
  transition_to_ia_days = null
  expiration_days       = 30
}

# Raw zone of the data lake: the source tables as Parquet, full load plus every change.
module "landing_bucket" {
  source = "../../modules/landing-bucket"

  bucket_name = "${var.name}-landing-${local.account_id}"
  kms_key_arn = aws_kms_key.data.arn
}

# --- Target database ----------------------------------------------------------

module "oracle" {
  source = "../../modules/oracle-rds"

  name                  = var.name
  vpc_id                = module.vpc.vpc_id
  subnet_ids            = module.vpc.data_subnet_ids
  kms_key_arn           = aws_kms_key.data.arn
  engine                = var.oracle.engine
  engine_version        = var.oracle.engine_version
  license_model         = var.oracle.license_model
  instance_class        = var.oracle.instance_class
  allocated_storage     = var.oracle.allocated_storage
  max_allocated_storage = var.oracle.max_allocated_storage
  db_name               = var.oracle.db_name
  character_set_name    = var.oracle.character_set_name

  # Application tier in AWS, plus application servers still on premises during the transition.
  allowed_cidrs              = concat([var.vpc_cidr], var.onprem_cidrs)
  allowed_security_group_ids = [module.dms.security_group_id]
  s3_integration_bucket_arns = [module.staging_bucket.bucket_arn]
}

# --- Replication --------------------------------------------------------------

module "dms" {
  source = "../../modules/dms-migration"

  name        = var.name
  vpc_id      = module.vpc.vpc_id
  subnet_ids  = module.vpc.data_subnet_ids
  kms_key_arn = aws_kms_key.data.arn

  source_cidrs = var.onprem_cidrs
  source_database = {
    database_name = var.migration.source_service_name
    secret_arn    = var.migration.source_secret_arn
  }

  target_database = {
    database_name     = var.oracle.db_name
    secret_arn        = var.migration.target_secret_arn
    security_group_id = module.oracle.security_group_id
    port              = 1521
  }

  schemas            = var.migration.schemas
  migration_type     = var.migration.migration_type
  cdc_start_position = var.migration.cdc_start_position

  landing_bucket = var.migration.land_in_data_lake ? {
    name   = module.landing_bucket.bucket_name
    arn    = module.landing_bucket.bucket_arn
    folder = "oracle/${lower(var.oracle.db_name)}"
  } : null
}

# --- Cost guardrail -----------------------------------------------------------

resource "aws_budgets_budget" "monthly" {
  count = length(var.budget_alert_emails) > 0 ? 1 : 0

  name         = "${var.name}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = var.budget_alert_emails
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = var.budget_alert_emails
  }
}
