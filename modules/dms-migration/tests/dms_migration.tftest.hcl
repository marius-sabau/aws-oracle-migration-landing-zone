mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-east-2" }
  }
}

variables {
  name        = "test"
  vpc_id      = "vpc-0123456789abcdef0"
  subnet_ids  = ["subnet-0aaaaaaaaaaaaaaa1", "subnet-0bbbbbbbbbbbbbbb2"]
  kms_key_arn = "arn:aws:kms:us-east-2:111122223333:key/11111111-2222-3333-4444-555555555555"

  source_cidrs = ["10.200.0.0/16"]
  source_database = {
    database_name = "FINPRD.example.internal"
    secret_arn    = "arn:aws:secretsmanager:us-east-2:111122223333:secret:dms-source-abc123"
  }
  target_database = {
    database_name     = "FINPROD"
    secret_arn        = "arn:aws:secretsmanager:us-east-2:111122223333:secret:dms-target-def456"
    security_group_id = "sg-0123456789abcdef0"
    port              = 1521
  }
  schemas = ["GL", "AP"]
}

run "tasks_are_created_stopped_with_validation" {
  command = plan

  assert {
    condition     = aws_dms_replication_task.to_rds.start_replication_task == false
    error_message = "Tasks must not start on apply; the runbook starts them."
  }

  assert {
    condition     = jsondecode(aws_dms_replication_task.to_rds.replication_task_settings).ValidationSettings.EnableValidation
    error_message = "Data validation must be on for the Oracle target."
  }

  assert {
    condition     = length(jsondecode(local.table_mappings).rules) == 2 + 2 * 3
    error_message = "Expected one include rule per schema and one exclude rule per schema and pattern."
  }

  assert {
    condition     = length(aws_dms_replication_task.to_s3) == 0
    error_message = "No S3 task without a landing bucket."
  }

  assert {
    condition     = one(one(data.aws_iam_policy_document.secrets_trust.statement).principals).identifiers == toset(["dms.us-east-2.amazonaws.com"])
    error_message = "Secrets access role must trust the regional DMS principal."
  }
}

run "cdc_from_the_data_pump_scn" {
  command = plan

  variables {
    migration_type     = "cdc"
    cdc_start_position = "scn:123456789"
  }

  assert {
    condition     = aws_dms_replication_task.to_rds.cdc_start_position == "scn:123456789"
    error_message = "CDC should start at the export SCN."
  }
}

run "lands_changes_in_s3_when_asked" {
  command = plan

  variables {
    landing_bucket = {
      name   = "example-landing"
      arn    = "arn:aws:s3:::example-landing"
      folder = "oracle/finprod"
    }
  }

  assert {
    condition     = length(aws_dms_replication_task.to_s3) == 1 && aws_dms_s3_endpoint.landing[0].data_format == "parquet"
    error_message = "Expected a Parquet S3 target and a second task."
  }

  assert {
    condition     = aws_dms_s3_endpoint.landing[0].encryption_mode == "SSE_KMS"
    error_message = "Landing files must be encrypted with the workload key."
  }
}
