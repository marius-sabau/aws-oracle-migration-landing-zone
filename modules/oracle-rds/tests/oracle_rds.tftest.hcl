# Plan-only tests with a mocked AWS provider: no account or credentials needed.

mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

variables {
  name        = "test"
  vpc_id      = "vpc-0123456789abcdef0"
  subnet_ids  = ["subnet-0aaaaaaaaaaaaaaa1", "subnet-0bbbbbbbbbbbbbbb2"]
  kms_key_arn = "arn:aws:kms:us-east-2:111122223333:key/11111111-2222-3333-4444-555555555555"
}

run "enterprise_byol_defaults_are_production_safe" {
  command = plan

  assert {
    condition     = aws_db_instance.this.storage_encrypted && !aws_db_instance.this.publicly_accessible
    error_message = "The database must be encrypted and private."
  }

  assert {
    condition     = aws_db_instance.this.multi_az && aws_db_instance.this.deletion_protection
    error_message = "Production defaults must be Multi-AZ with deletion protection."
  }

  assert {
    condition     = aws_db_instance.this.manage_master_user_password
    error_message = "The master password must be managed by RDS in Secrets Manager, never set in code."
  }

  assert {
    condition     = aws_db_parameter_group.this.family == "oracle-ee-cdb-19"
    error_message = "Parameter group family should follow engine and major version."
  }

  assert {
    condition     = contains([for o in aws_db_option_group.this.option : o.option_name], "NATIVE_NETWORK_ENCRYPTION")
    error_message = "Native network encryption must be configured."
  }

  assert {
    condition     = length(aws_db_instance_role_association.s3_integration) == 0
    error_message = "S3 integration must stay off when no staging bucket is given."
  }
}

run "license_included_is_rejected_for_enterprise_edition" {
  command = plan

  variables {
    license_model = "license-included"
  }

  expect_failures = [var.license_model]
}

run "standard_edition_can_be_license_included" {
  command = plan

  variables {
    engine        = "oracle-se2-cdb"
    license_model = "license-included"
  }

  assert {
    condition     = aws_db_parameter_group.this.family == "oracle-se2-cdb-19"
    error_message = "Family should be oracle-se2-cdb-19."
  }
}

run "s3_integration_for_data_pump" {
  command = plan

  variables {
    s3_integration_bucket_arns = ["arn:aws:s3:::example-datapump"]
  }

  assert {
    condition     = length(aws_db_instance_role_association.s3_integration) == 1
    error_message = "The S3 integration role should be associated with the instance."
  }

  assert {
    condition     = contains([for o in aws_db_option_group.this.option : o.option_name], "S3_INTEGRATION")
    error_message = "The S3_INTEGRATION option should be added."
  }
}
