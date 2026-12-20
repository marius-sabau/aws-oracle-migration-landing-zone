# RDS for Oracle as the replatform target: Multi-AZ, encrypted with a customer key,
# no public endpoint, native network encryption required, the master password kept in
# Secrets Manager by RDS (never in Terraform state), and S3 integration for Data Pump.

locals {
  major_version  = split(".", var.engine_version)[0]
  family         = "${var.engine}-${local.major_version}"
  s3_integration = length(var.s3_integration_bucket_arns) > 0
}

resource "aws_db_subnet_group" "this" {
  name       = "${var.name}-oracle"
  subnet_ids = var.subnet_ids

  tags = { Name = "${var.name}-oracle" }
}

resource "aws_security_group" "this" {
  name        = "${var.name}-oracle"
  description = "Oracle listener for ${var.name}"
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name}-oracle" }
}

resource "aws_vpc_security_group_ingress_rule" "cidr" {
  for_each = toset(var.allowed_cidrs)

  security_group_id = aws_security_group.this.id
  description       = "Oracle listener from ${each.value}"
  cidr_ipv4         = each.value
  ip_protocol       = "tcp"
  from_port         = var.port
  to_port           = var.port
}

resource "aws_vpc_security_group_ingress_rule" "sg" {
  for_each = { for i, id in var.allowed_security_group_ids : tostring(i) => id }

  security_group_id            = aws_security_group.this.id
  description                  = "Oracle listener from a peer security group"
  referenced_security_group_id = each.value
  ip_protocol                  = "tcp"
  from_port                    = var.port
  to_port                      = var.port
}

resource "aws_db_parameter_group" "this" {
  name        = "${var.name}-${local.family}"
  family      = local.family
  description = "Oracle parameters for ${var.name}"

  # Unified auditing writes to the database; extended keeps SQL text for the audit trail.
  parameter {
    name         = "audit_trail"
    value        = "DB,EXTENDED"
    apply_method = "pending-reboot"
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_db_option_group" "this" {
  name                     = "${var.name}-${local.family}"
  option_group_description = "Oracle options for ${var.name}"
  engine_name              = var.engine
  major_engine_version     = local.major_version

  # Encrypt every client connection, including DMS, without managing TLS wallets.
  option {
    option_name = "NATIVE_NETWORK_ENCRYPTION"

    option_settings {
      name  = "SQLNET.ENCRYPTION_SERVER"
      value = "REQUIRED"
    }
    option_settings {
      name  = "SQLNET.ENCRYPTION_TYPES_SERVER"
      value = "AES256"
    }
    option_settings {
      name  = "SQLNET.CRYPTO_CHECKSUM_SERVER"
      value = "REQUIRED"
    }
    option_settings {
      name  = "SQLNET.CRYPTO_CHECKSUM_TYPES_SERVER"
      value = "SHA256"
    }
  }

  # Lets DBMS_DATAPUMP and rdsadmin.rdsadmin_s3_tasks move dump files through S3.
  dynamic "option" {
    for_each = local.s3_integration ? [1] : []
    content {
      option_name = "S3_INTEGRATION"
      version     = "1.0"
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

# --- IAM ---------------------------------------------------------------------

data "aws_iam_policy_document" "monitoring_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["monitoring.rds.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "monitoring" {
  name               = "${var.name}-rds-monitoring"
  assume_role_policy = data.aws_iam_policy_document.monitoring_trust.json
}

resource "aws_iam_role_policy_attachment" "monitoring" {
  role       = aws_iam_role.monitoring.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

data "aws_iam_policy_document" "rds_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["rds.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "s3_integration" {
  count = local.s3_integration ? 1 : 0

  statement {
    sid       = "ListStagingBuckets"
    actions   = ["s3:ListBucket"]
    resources = var.s3_integration_bucket_arns
  }

  statement {
    sid       = "ReadWriteDumpFiles"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:AbortMultipartUpload"]
    resources = [for arn in var.s3_integration_bucket_arns : "${arn}/*"]
  }

  statement {
    sid       = "UseBucketKey"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role" "s3_integration" {
  count = local.s3_integration ? 1 : 0

  name               = "${var.name}-oracle-s3-integration"
  assume_role_policy = data.aws_iam_policy_document.rds_trust.json
}

resource "aws_iam_role_policy" "s3_integration" {
  count = local.s3_integration ? 1 : 0

  name   = "datapump-staging"
  role   = aws_iam_role.s3_integration[0].id
  policy = data.aws_iam_policy_document.s3_integration[0].json
}

# --- Database ----------------------------------------------------------------

resource "aws_db_instance" "this" {
  identifier     = "${var.name}-oracle"
  engine         = var.engine
  engine_version = var.engine_version
  license_model  = var.license_model
  instance_class = var.instance_class
  db_name        = upper(var.db_name)
  port           = var.port

  username                      = "dbadmin"
  manage_master_user_password   = true
  master_user_secret_kms_key_id = var.kms_key_arn

  character_set_name = var.character_set_name

  storage_type          = "gp3"
  allocated_storage     = var.allocated_storage
  max_allocated_storage = var.max_allocated_storage
  storage_encrypted     = true
  kms_key_id            = var.kms_key_arn

  multi_az               = var.multi_az
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.this.id]
  publicly_accessible    = false
  ca_cert_identifier     = "rds-ca-rsa2048-g1"

  parameter_group_name = aws_db_parameter_group.this.name
  option_group_name    = aws_db_option_group.this.name

  backup_retention_period   = var.backup_retention_days
  backup_window             = "05:00-06:00"
  maintenance_window        = "sun:07:00-sun:08:00"
  copy_tags_to_snapshot     = true
  deletion_protection       = var.deletion_protection
  skip_final_snapshot       = false
  final_snapshot_identifier = "${var.name}-oracle-final"

  auto_minor_version_upgrade = true
  apply_immediately          = false

  enabled_cloudwatch_logs_exports       = ["alert", "audit", "listener", "trace"]
  monitoring_interval                   = 60
  monitoring_role_arn                   = aws_iam_role.monitoring.arn
  performance_insights_enabled          = true
  performance_insights_kms_key_id       = var.kms_key_arn
  performance_insights_retention_period = 7

  tags = { Name = "${var.name}-oracle" }

  depends_on = [aws_iam_role_policy_attachment.monitoring]
}

resource "aws_db_instance_role_association" "s3_integration" {
  count = local.s3_integration ? 1 : 0

  db_instance_identifier = aws_db_instance.this.identifier
  feature_name           = "S3_INTEGRATION"
  role_arn               = aws_iam_role.s3_integration[0].arn
}
