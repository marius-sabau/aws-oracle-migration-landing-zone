# AWS DMS skeleton for an Oracle migration: one replication instance, a source endpoint
# on premises (reached over the Transit Gateway), an RDS for Oracle target with data
# validation, and optionally a second task that lands the same change stream in S3 for
# analytics. Credentials come from Secrets Manager. Tasks are created stopped.

data "aws_region" "current" {}

# --- Account-wide service roles that DMS expects by name ----------------------

data "aws_iam_policy_document" "dms_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["dms.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "dms_vpc" {
  count = var.create_service_roles ? 1 : 0

  name               = "dms-vpc-role"
  assume_role_policy = data.aws_iam_policy_document.dms_trust.json
}

resource "aws_iam_role_policy_attachment" "dms_vpc" {
  count = var.create_service_roles ? 1 : 0

  role       = aws_iam_role.dms_vpc[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonDMSVPCManagementRole"
}

resource "aws_iam_role" "dms_logs" {
  count = var.create_service_roles ? 1 : 0

  name               = "dms-cloudwatch-logs-role"
  assume_role_policy = data.aws_iam_policy_document.dms_trust.json
}

resource "aws_iam_role_policy_attachment" "dms_logs" {
  count = var.create_service_roles ? 1 : 0

  role       = aws_iam_role.dms_logs[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonDMSCloudWatchLogsRole"
}

# --- Secrets access -----------------------------------------------------------

# DMS reads endpoint secrets through a role whose trust names the regional service principal.
data "aws_iam_policy_document" "secrets_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["dms.${data.aws_region.current.region}.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "secrets" {
  statement {
    sid       = "ReadEndpointSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [var.source_database.secret_arn, var.target_database.secret_arn]
  }

  statement {
    sid       = "DecryptEndpointSecrets"
    actions   = ["kms:Decrypt"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role" "secrets" {
  name               = "${var.name}-dms-secrets"
  assume_role_policy = data.aws_iam_policy_document.secrets_trust.json
}

resource "aws_iam_role_policy" "secrets" {
  name   = "endpoint-secrets"
  role   = aws_iam_role.secrets.id
  policy = data.aws_iam_policy_document.secrets.json
}

# --- Network ------------------------------------------------------------------

resource "aws_security_group" "this" {
  name        = "${var.name}-dms"
  description = "DMS replication instance for ${var.name}"
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name}-dms" }
}

resource "aws_vpc_security_group_egress_rule" "source" {
  for_each = toset(var.source_cidrs)

  security_group_id = aws_security_group.this.id
  description       = "Source Oracle listener on premises"
  cidr_ipv4         = each.value
  ip_protocol       = "tcp"
  from_port         = var.source_port
  to_port           = var.source_port
}

resource "aws_vpc_security_group_egress_rule" "target" {
  security_group_id            = aws_security_group.this.id
  description                  = "Target RDS for Oracle listener"
  referenced_security_group_id = var.target_database.security_group_id
  ip_protocol                  = "tcp"
  from_port                    = var.target_database.port
  to_port                      = var.target_database.port
}

resource "aws_vpc_security_group_egress_rule" "https" {
  security_group_id = aws_security_group.this.id
  description       = "AWS APIs through VPC endpoints (Secrets Manager, KMS, S3, CloudWatch)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_dms_replication_subnet_group" "this" {
  replication_subnet_group_id          = "${var.name}-dms"
  replication_subnet_group_description = "DMS subnets for ${var.name}"
  subnet_ids                           = var.subnet_ids

  depends_on = [aws_iam_role_policy_attachment.dms_vpc]
}

resource "aws_dms_replication_instance" "this" {
  replication_instance_id     = "${var.name}-dms"
  replication_instance_class  = var.replication_instance_class
  allocated_storage           = var.allocated_storage
  multi_az                    = var.multi_az
  kms_key_arn                 = var.kms_key_arn
  publicly_accessible         = false
  replication_subnet_group_id = aws_dms_replication_subnet_group.this.id
  vpc_security_group_ids      = [aws_security_group.this.id]
  auto_minor_version_upgrade  = true
  apply_immediately           = false

  preferred_maintenance_window = "sun:08:00-sun:09:00"

  depends_on = [aws_iam_role_policy_attachment.dms_logs]
}

# --- Endpoints ----------------------------------------------------------------

# Transport encryption to and from Oracle comes from Oracle native network encryption,
# which the target requires through its option group, so ssl_mode stays "none" here.
resource "aws_dms_endpoint" "source" {
  endpoint_id                     = "${var.name}-src-oracle"
  endpoint_type                   = "source"
  engine_name                     = "oracle"
  database_name                   = var.source_database.database_name
  secrets_manager_arn             = var.source_database.secret_arn
  secrets_manager_access_role_arn = aws_iam_role.secrets.arn
  kms_key_arn                     = var.kms_key_arn

  # Binary Reader reads redo and archived logs directly: lower load on the source than LogMiner.
  extra_connection_attributes = "useLogMinerReader=N;useBfile=Y;addSupplementalLogging=N"

  depends_on = [aws_iam_role_policy.secrets]
}

resource "aws_dms_endpoint" "target" {
  endpoint_id                     = "${var.name}-tgt-rds-oracle"
  endpoint_type                   = "target"
  engine_name                     = "oracle"
  database_name                   = var.target_database.database_name
  secrets_manager_arn             = var.target_database.secret_arn
  secrets_manager_access_role_arn = aws_iam_role.secrets.arn
  kms_key_arn                     = var.kms_key_arn

  depends_on = [aws_iam_role_policy.secrets]
}

locals {
  table_mappings = jsonencode({
    rules = concat(
      [for i, schema in var.schemas : {
        "rule-type"      = "selection"
        "rule-id"        = tostring(i + 1)
        "rule-name"      = "include-${lower(schema)}"
        "object-locator" = { "schema-name" = upper(schema), "table-name" = "%" }
        "rule-action"    = "include"
      }],
      flatten([for i, schema in var.schemas : [
        for j, pattern in var.exclude_tables : {
          "rule-type"      = "selection"
          "rule-id"        = tostring(100 + i * 50 + j)
          "rule-name"      = "exclude-${lower(schema)}-${j}"
          "object-locator" = { "schema-name" = upper(schema), "table-name" = upper(pattern) }
          "rule-action"    = "exclude"
        }
      ]])
    )
  })

  base_settings = {
    Logging = {
      EnableLogging = true
    }
    FullLoadSettings = {
      # The schema is created ahead of time (Data Pump metadata export or DDL scripts),
      # so DMS loads data into existing tables and never drops them.
      TargetTablePrepMode = "DO_NOTHING"
      MaxFullLoadSubTasks = 8
    }
    ErrorBehavior = {
      DataErrorPolicy  = "LOG_ERROR"
      TableErrorPolicy = "SUSPEND_TABLE"
    }
  }
}

resource "aws_dms_replication_task" "to_rds" {
  replication_task_id      = "${var.name}-oracle-to-rds"
  migration_type           = var.migration_type
  cdc_start_position       = var.migration_type == "cdc" ? var.cdc_start_position : null
  replication_instance_arn = aws_dms_replication_instance.this.replication_instance_arn
  source_endpoint_arn      = aws_dms_endpoint.source.endpoint_arn
  target_endpoint_arn      = aws_dms_endpoint.target.endpoint_arn
  table_mappings           = local.table_mappings
  start_replication_task   = false

  replication_task_settings = jsonencode(merge(local.base_settings, {
    TargetMetadata = {
      SupportLobs  = true
      FullLobMode  = false
      LobChunkSize = 64
      LobMaxSize   = 32
    }
    # Row-level comparison of source and target: the evidence a finance owner signs off on.
    ValidationSettings = {
      EnableValidation = true
      ThreadCount      = 5
    }
  }))
}

# --- Optional: the same changes into the data lake ---------------------------

data "aws_iam_policy_document" "s3_target" {
  count = var.landing_bucket == null ? 0 : 1

  statement {
    sid       = "WriteLandingFolder"
    actions   = ["s3:PutObject", "s3:DeleteObject", "s3:PutObjectTagging"]
    resources = ["${var.landing_bucket.arn}/${var.landing_bucket.folder}/*"]
  }

  statement {
    sid       = "ListLandingBucket"
    actions   = ["s3:ListBucket"]
    resources = [var.landing_bucket.arn]
  }

  statement {
    sid       = "EncryptWithBucketKey"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role" "s3_target" {
  count = var.landing_bucket == null ? 0 : 1

  name               = "${var.name}-dms-s3-target"
  assume_role_policy = data.aws_iam_policy_document.dms_trust.json
}

resource "aws_iam_role_policy" "s3_target" {
  count = var.landing_bucket == null ? 0 : 1

  name   = "landing-bucket"
  role   = aws_iam_role.s3_target[0].id
  policy = data.aws_iam_policy_document.s3_target[0].json
}

resource "aws_dms_s3_endpoint" "landing" {
  count = var.landing_bucket == null ? 0 : 1

  endpoint_id             = "${var.name}-tgt-s3-landing"
  endpoint_type           = "target"
  bucket_name             = var.landing_bucket.name
  bucket_folder           = var.landing_bucket.folder
  service_access_role_arn = aws_iam_role.s3_target[0].arn
  kms_key_arn             = var.kms_key_arn

  data_format                       = "parquet"
  parquet_version                   = "parquet-2-0"
  encryption_mode                   = "SSE_KMS"
  server_side_encryption_kms_key_id = var.kms_key_arn
  date_partition_enabled            = true
  include_op_for_full_load          = true
  timestamp_column_name             = "dms_commit_ts"
  add_column_name                   = true

  depends_on = [aws_iam_role_policy.s3_target]
}

resource "aws_dms_replication_task" "to_s3" {
  count = var.landing_bucket == null ? 0 : 1

  replication_task_id      = "${var.name}-oracle-to-s3"
  migration_type           = "full-load-and-cdc"
  replication_instance_arn = aws_dms_replication_instance.this.replication_instance_arn
  source_endpoint_arn      = aws_dms_endpoint.source.endpoint_arn
  target_endpoint_arn      = aws_dms_s3_endpoint.landing[0].endpoint_arn
  table_mappings           = local.table_mappings
  start_replication_task   = false

  replication_task_settings = jsonencode(merge(local.base_settings, {
    FullLoadSettings = {
      TargetTablePrepMode = "DROP_AND_CREATE"
      MaxFullLoadSubTasks = 8
    }
  }))
}
