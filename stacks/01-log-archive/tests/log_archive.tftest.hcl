mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "444455556666" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_organizations_organization" {
    defaults = { id = "o-exampleorg1", master_account_id = "111122223333" }
  }
}

run "logs_are_locked_encrypted_and_kept" {
  command = plan

  assert {
    condition     = aws_s3_bucket.logs.bucket == "example-org-logs-444455556666-us-east-2"
    error_message = "Unexpected bucket name."
  }

  assert {
    condition     = aws_s3_bucket.logs.object_lock_enabled && one(aws_s3_bucket_object_lock_configuration.logs[0].rule).default_retention[0].mode == "GOVERNANCE"
    error_message = "Log objects should be write-protected with Object Lock."
  }

  assert {
    condition     = aws_kms_key.logs.enable_key_rotation
    error_message = "The log key must rotate."
  }

  assert {
    condition     = local.org_trail_arn == "arn:aws:cloudtrail:us-east-2:111122223333:trail/example-org-trail"
    error_message = "Bucket and key policies must name the organization trail in the management account."
  }
}
